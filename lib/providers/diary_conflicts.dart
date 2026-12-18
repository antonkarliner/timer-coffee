part of 'user_stat_provider.dart';

extension DiaryReview on UserStatProvider {
  ValueNotifier<Map<String, DiaryConflict>> get _reviewsForLibrary =>
      diaryReviews(db);

  ValueListenable<Map<String, DiaryConflict>> get diaryConflicts =>
      _reviewsForLibrary;

  bool get canReviewDiary =>
      _currentUser?.id == diaryConflicts.value.values.firstOrNull?.owner &&
      _currentUser?.isAnonymous == false;

  void _forgetConflict(String uuid) {
    final reviews = _reviewsForLibrary;
    if (reviews.value.containsKey(uuid)) {
      reviews.value = {...reviews.value}..remove(uuid);
    }
  }

  // An inherited vector alone can't distinguish two branches. Keep a digest
  // of the pre-edit row across offline edits, and also the immediately prior
  // edit in case it reaches the server while the next edit is being made.
  // Never put this metadata, notes or other user text into a filter URL.
  String _fingerprint(UserStatsModel row) {
    final data = _userStatModelToJson(row)
      ..['created_at'] = row.createdAt.millisecondsSinceEpoch ~/ 1000
      ..['deleted_at'] = row.deletedAt == null
          ? null
          : row.deletedAt!.millisecondsSinceEpoch ~/ 1000;
    return sha256.convert(utf8.encode(jsonEncode(data))).toString();
  }

  String _editVersion(UserStatsModel current) {
    final next = current.versionVectorObject.increment();
    if (db.accountScope?.userId == null) return next.toString();
    final pending = diaryEditInfo(current.versionVector);
    final parent = _fingerprint(current);
    return jsonEncode({
      ...next.toJson(),
      'localBase': pending['localBase'] ?? parent,
      if (pending.isNotEmpty) 'localParent': parent,
      if (current.isDeleted)
        'undoOf': parent
      else if (pending['undoOf'] != null)
        'undoOf': pending['undoOf'],
    });
  }

  // SQLite stores seconds. The integer row id never goes to the server.
  bool _sameBrew(UserStatsModel local, UserStatsModel remote) =>
      local.createdAt.millisecondsSinceEpoch ~/ 1000 ==
          remote.createdAt.millisecondsSinceEpoch ~/ 1000 &&
      remote.copyWith(
            id: local.id,
            createdAt: local.createdAt,
            versionVector: local.versionVector,
          ) ==
          local;

  Future<void> _compareBrew(
    UserStatsModel local,
    UserStatsModel remote,
    String owner,
  ) async {
    final uuid = local.statUuid;
    if (remote.statUuid != uuid || _currentUser?.id != owner) return;
    if (local == remote) return;
    final pending = diaryEditInfo(local.versionVector);
    final lv = local.versionVectorObject;
    final rv = remote.versionVectorObject;
    final identicalBrew = _sameBrew(local, remote);

    if (identicalBrew && pending.isEmpty && lv == rv) return;
    if (await db.userStatsDao.fetchStatByUuidIncludingDeleted(uuid) != local ||
        _currentUser?.id != owner) {
      return;
    }

    if (local.isDeleted) {
      // A pending deletion outranks even several unobserved live edits.
      // Patch flags only, then retire the marker so a later Undo can arrive.
      if (remote.isDeleted) {
        if (rv.version >= lv.version) {
          await _acknowledgeDeletion(local, remote.versionVector);
        }
      } else {
        final version = lv.version > rv.version ? lv : rv.increment();
        if (await _patchBrew(remote, owner, {
              'is_deleted': true,
              'deleted_at': local.deletedAt?.toUtc().toIso8601String(),
              'version_vector': version.toString(),
            }) &&
            _currentUser?.id == owner) {
          await _acknowledgeDeletion(local, version.toString());
        }
      }
      return;
    }

    final base = _fingerprint(remote);
    if (remote.isDeleted && pending['undoOf'] != base) {
      // Even a higher edit counter isn't proof of an Undo. Hide the brew
      // without replacing a pending local edit with the tombstone's fields.
      await db.userStatsDao.replaceUnchangedStat(
        local,
        local.copyWith(
          isDeleted: true,
          deletedAt: remote.deletedAt,
          versionVector: remote.versionVector,
        ),
      );
      _forgetConflict(uuid);
      return;
    }

    if (identicalBrew && lv.version <= rv.version) {
      if (await db.userStatsDao.replaceUnchangedStat(
        local,
        local.copyWith(versionVector: remote.versionVector),
      )) {
        _forgetConflict(uuid);
      }
      return;
    }

    if (lv.version > rv.version &&
        (identicalBrew ||
            pending['localBase'] == base ||
            pending['localParent'] == base ||
            remote.isDeleted)) {
      await _commitCompared(
        local,
        remote,
        owner,
        local.copyWith(versionVector: lv.toString()),
      );
      return;
    }

    final left = local.notes;
    final right = remote.notes;
    if (lv == rv &&
        left != null &&
        right != null &&
        left.trim().isNotEmpty &&
        right.trim().isNotEmpty &&
        _sameBrew(local, remote.copyWith(notes: left))) {
      // Keep the existing deterministic notes-only merge. Never infer intent
      // from an empty value, or combine a second field without a common base.
      await _commitCompared(
        local,
        remote,
        owner,
        local.copyWith(
          notes: ([left, right]..sort()).join('\n\n---\n\n'),
          versionVector: lv.increment().toString(),
        ),
      );
      return;
    }

    // Mark previously untracked ties too. If the cloud advances while
    // review is pending it still cannot eclipse this device's alternative.
    var snapshot = local;
    if (pending.isEmpty) {
      snapshot = local.copyWith(
        versionVector: jsonEncode({...lv.toJson(), 'localBase': ''}),
      );
      if (!await db.userStatsDao.replaceUnchangedStat(local, snapshot)) return;
    }
    if (_currentUser?.id != owner) return;
    final reviews = _reviewsForLibrary;
    reviews.value = {
      ...reviews.value,
      uuid: DiaryConflict(owner, snapshot, remote),
    };
  }

  Future<void> _acknowledgeDeletion(
    UserStatsModel local,
    String version,
  ) async {
    await db.userStatsDao.replaceUnchangedStat(
      local,
      local.copyWith(versionVector: version),
    );
  }

  /// Re-read both snapshots. The same counter can also hide a changed note
  /// from an older client. Saving either choice advances both revisions.
  Future<bool> resolveDiaryConflict(
    DiaryConflict conflict, {
    required bool keepLocal,
  }) async {
    final local = conflict.local;
    final owner = conflict.owner;
    final uuid = local.statUuid;
    if (conflict.affectsInventory ||
        _currentUser?.id != owner ||
        diaryConflicts.value[uuid] != conflict) {
      return false;
    }
    try {
      final rows = await _fetchFullRemoteStats([uuid]);
      if (rows.length != 1 || _currentUser?.id != owner) return false;
      final remote = rows.single;
      final current = await db.userStatsDao.fetchStatByUuid(uuid);
      if (_currentUser?.id != owner || diaryConflicts.value[uuid] != conflict) {
        return false;
      }
      if (current == null || remote.isDeleted) {
        _forgetConflict(uuid);
        return false;
      }
      if (current != local || remote != conflict.cloud) {
        // A stale confirmation must never trigger even an automatic merge.
        final reviews = _reviewsForLibrary;
        reviews.value = {
          ...reviews.value,
          uuid: DiaryConflict(owner, current, remote),
        };
        return false;
      }
      final choice = keepLocal ? local : remote;
      final lv = local.versionVectorObject;
      final rv = remote.versionVectorObject;
      final next = (lv.version > rv.version ? lv : rv).increment();
      return await _commitCompared(
        local,
        remote,
        owner,
        choice.copyWith(id: local.id, versionVector: next.toString()),
      );
    } catch (_) {
      AppLogger.warning('Could not confirm diary conflict resolution');
      return false;
    }
  }

  Future<bool> _commitCompared(
    UserStatsModel local,
    UserStatsModel remote,
    String owner,
    UserStatsModel choice,
  ) async {
    if (await db.userStatsDao.fetchStatByUuid(local.statUuid) != local ||
        _currentUser?.id != owner) {
      return false;
    }
    final previous = _userStatModelToJson(remote);
    final patch = _userStatModelToJson(choice)
      ..removeWhere((key, value) => previous[key] == value);
    if (choice.createdAt.millisecondsSinceEpoch ~/ 1000 ==
        remote.createdAt.millisecondsSinceEpoch ~/ 1000) {
      patch.remove('created_at');
    }
    if (!await _patchBrew(remote, owner, patch) || _currentUser?.id != owner) {
      return false;
    }
    // Bag weights have independent revisions. Never replay a dose delta.
    if (!await db.userStatsDao.replaceUnchangedStat(local, choice)) {
      return false;
    }
    _forgetConflict(local.statUuid);
    return true;
  }

  Future<bool> _patchBrew(
    UserStatsModel remote,
    String owner,
    Map<String, dynamic> patch,
  ) async {
    final rows = await _client
        .from('user_stats')
        .update(patch)
        .eq('user_id', owner)
        .eq('stat_uuid', remote.statUuid)
        .eq('version_vector', remote.versionVector)
        .eq('is_deleted', remote.isDeleted)
        .select('stat_uuid,version_vector,is_deleted')
        .timeout(NetworkTimeouts.smallSync);
    return rows.length == 1 &&
        rows.single['stat_uuid'] == remote.statUuid &&
        rows.single['version_vector'] == patch['version_vector'] &&
        rows.single['is_deleted'] == (patch['is_deleted'] ?? false);
  }
}
