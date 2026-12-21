import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/network_timeouts.dart';
import '../database/database.dart';
import '../services/analytics_service.dart';
import '../services/supporter_status_service.dart';
import 'album_reset.dart';
import 'album_sync.dart';
import 'diary.dart';
import 'earn.dart';
import 'edition.dart';
import 'letters.dart';
import 'postscript_history.dart';
import 'preview.dart';

/// Identifies a specific sealed letter, including after a library restore.
typedef FigEnvelope = ({int index, int total, int sent, List<int> ids});

extension EnvelopeIdentity on FigEnvelope {
  String get key => '$sent.$index.${ids.join(".")}';
}

class Album extends ChangeNotifier {
  /// An explicitly supplied diary is a fixed snapshot. Albums loaded from
  /// the library can read the original sources again at first issue.
  Album(
    this.db,
    this._diary,
    this.labels,
    this.bagNames,
    this.recipes,
    this.supported,
  ) : _locale = null,
      _today = null;
  Album._library(this.db, this._locale, this._today, this.supported)
    : labels = {},
      bagNames = {},
      recipes = {};
  final AppDatabase db;
  AppDatabase get _prints => printsFor(db);
  final String? _locale;
  final DateTime? _today;
  late Diary _diary;
  Diary get diary => _diary;
  final Map<String, String> labels, bagNames;
  final Map<String, Recipe> recipes;
  final bool supported;
  final cards = <int, Award>{};
  final pins = <int>{};
  final stamps = <int, List<Award>>{};
  FigPost? _post;
  final _marks = <String, int>{};
  final _unread = <int, List<int>>{};
  bool _hasPostscript = false;
  bool get showFinalNote =>
      opened &&
      _hasPostscript &&
      _unread.isEmpty &&
      (_today ?? (_locale == null ? diary.now : DateTime.now())).year >= 2027;

  /// The original schedule never grows. Extra mail has its own queue.
  int get letterCount => _post?.letters.length ?? 0;
  bool _readLetter(int i) =>
      _marks.containsKey(FigPost.mark('read', i)) || contents(i).isEmpty;
  int? get nextLetter =>
      opened && _unread.isNotEmpty ? _unread.keys.first : _nextScheduled;

  int? get _nextScheduled {
    if (!opened) return null;
    for (int i = 0; i < letterCount; i++) {
      if (!_readLetter(i)) return i;
    }
    return null;
  }

  bool ready(int i) => FigPost.isPostscript(i)
      ? _unread.containsKey(i)
      : i == 0 || _marks.containsKey(FigPost.mark('ready', i));
  List<int> contents(int i) => List.unmodifiable(
    FigPost.isPostscript(i)
        ? _unread[i] ?? const <int>[]
        : _post!.letters[i].where((n) => !_marks.containsKey(FigPost.seen(n))),
  );
  List<Award> get opening => _post == null
      ? highlights(cards.values)
      : [for (final n in _post!.first) ?cards[n]];
  Iterable<Award> get visible {
    final hidden = {
      ..._unread.values.expand((batch) => batch),
      for (int i = 0; i < letterCount; i++)
        if (!_readLetter(i)) ...contents(i),
    };
    return cards.values.where(
      (c) => !hidden.contains(c.no) || pins.contains(c.no),
    );
  }

  bool opened = false;
  bool kept = false;
  final openedArchives = <int>{};
  bool _synced = false, _pending = false;
  bool get confirmed => _synced && !_pending;
  bool syncing = false;
  bool get signedIn => AlbumSync.signedIn(db);
  Iterable<int> get archives => [2025, 2024].where(
    (year) =>
        diary.earlier.containsKey(year) ||
        cards.values.any((p) => p.design.year == year),
  );
  String? booking;
  static const reservationKey = '2026:reservation';
  static const openKey = '2026:opened';
  static const keptKey = '2026:sealed';
  int? _generation;
  bool _stale = false;
  bool get active => !_stale && (db.accountScope?.isLocalLibraryActive ?? true);

  // An old story, envelope animation or settings sheet must not reissue
  // anything after the album has been reset, even for the same account.
  void _checkGeneration(int current) {
    _generation ??= current;
    if (_generation != current) _stale = true;
  }

  Future<bool> isCurrent() async {
    if (!active) return false;
    _checkGeneration(await AlbumReset.generation(_prints));
    return active;
  }

  static Future<Album> load(
    AppDatabase db,
    String locale, {
    DateTime? today,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    // Resolve the print store before the diary transaction. Its lifetime
    // must follow the library, not the transaction's update stream.
    final confirmed = await AlbumSync.run(printsFor(db), refresh: true);
    final album = Album._library(
      db,
      locale,
      today,
      SupporterStatusService(prefs: prefs).hasSupported,
    );
    final updated = await db.transaction(() async {
      final (cups, bags) = await album._readDiary();
      await album._read();
      if ((!album.opened && !album.kept) || !album.active) return false;
      return album._deliver(cups, bags);
    });
    album._synced = confirmed && !updated;
    if (updated && album.signedIn) await album.sync();
    return album;
  }

  Future<(List<Cup>, List<Bag>)> _readDiary() async {
    final locale = _locale!;
    final now = _today ?? DateTime.now();
    final rows =
        await (db.select(db.userStats)
              ..where(
                (s) =>
                    s.isDeleted.equals(false) &
                    s.createdAt.isBiggerOrEqualValue(DateTime(2024)) &
                    s.createdAt.isSmallerThanValue(DateTime(now.year + 1)),
              )
              ..orderBy([
                (s) => OrderingTerm.asc(s.createdAt),
                (s) => OrderingTerm.asc(s.statUuid),
              ]))
            .get();
    final beans = await (db.select(
      db.coffeeBeans,
    )..where((t) => t.isDeleted.equals(false))).get();
    final allRecipes = await db.select(db.recipes).get();
    // A soft-deleted recipe must not erase a logged Stagg brew. A saved
    // import is also a custom recipe, unlike the built-in vendor recipes.
    final custom = {
      for (final r in allRecipes)
        if (r.vendorId?.startsWith('usr-') == true) r.id,
    };
    final names = await (db.select(
      db.recipeLocalizations,
    )..where((t) => t.locale.isIn(['en', locale]))).get();
    labels
      ..clear()
      ..addAll({
        for (final r in names)
          if (r.locale == 'en') r.recipeId: r.name,
        for (final r in names)
          if (r.locale == locale) r.recipeId: r.name,
      });
    final cups = <Cup>[
      for (final r in rows)
        Cup(
          r.createdAt.toLocal(),
          r.brewingMethodId,
          r.recipeId,
          r.coffeeAmount.isFinite ? r.coffeeAmount : 0,
          r.waterAmount.isFinite ? r.waterAmount : 0,
          balance: r.tasteBalance,
          bag: r.coffeeBeansUuid,
          timer: r.entrySource == 0,
          custom: custom.contains(r.recipeId),
        ),
    ];
    final bags = <Bag>[
      for (final b in beans)
        if (bagDate(b.beansUuid) case final at?)
          (id: b.beansUuid, at: at, roaster: b.roaster),
    ];
    recipes
      ..clear()
      ..addAll({
        for (final r in allRecipes)
          if (!r.isDeleted) r.id: r,
      });
    bagNames
      ..clear()
      ..addAll({for (final b in beans) b.beansUuid: b.name});
    _diary = Diary(cups, bags, now);
    return (cups, bags);
  }

  FigEnvelope? get envelope {
    final i = nextLetter;
    if (i == null || !ready(i)) return null;
    return (
      index: i,
      total: letterCount,
      sent: _post!.sent.millisecondsSinceEpoch,
      ids: contents(i),
    );
  }

  /// During the season a single new brew can earn a card even in an
  /// album with no scheduled mail. Later, only check for unlock dates.
  static Future<
    ({
      FigEnvelope? letter,
      bool more,
      bool hasRead,
      bool watchActivity,
      int generation,
    })
  >
  checkMail(AppDatabase db, DateTime now, {bool checkHistory = true}) async {
    final a = Album(db, Diary([], [], now), {}, {}, {}, false);
    final prints = printsFor(db);
    bool inSeason() =>
        a._post != null &&
        (a.opened || a.kept) &&
        now.isBefore(DateTime(2027, 2));
    bool waiting() => a._nextScheduled != null && !a.ready(a.letterCount - 1);
    final changed = await prints.transaction(() async {
      await a._read();
      if (!a.active) return false;
      if (inSeason() && checkHistory) {
        final history = await postscriptHistory(db, now);
        if (!a.active) return false;
        return a._persist({
          ...a._additions(history.diary),
          if (waiting()) ...a._deliveries(history.activity),
        });
      }
      if (!waiting()) return false;
      final stats = db.userStats;
      final dates =
          await (db.selectOnly(stats)
                ..addColumns([stats.createdAt])
                ..where(
                  stats.isDeleted.equals(false) &
                      stats.createdAt.isBiggerOrEqualValue(a._post!.sent),
                ))
              .map((row) => row.read(stats.createdAt)!)
              .get();
      final beans = db.coffeeBeans;
      final ids =
          await (db.selectOnly(beans)
                ..addColumns([beans.beansUuid])
                ..where(beans.isDeleted.equals(false)))
              .map((row) => row.read(beans.beansUuid)!)
              .get();
      if (!a.active) return false;
      return a._persist(
        a._deliveries(dates.followedBy(ids.map(bagDate).whereType<DateTime>())),
      );
    });
    if (changed && a.signedIn) unawaited(AlbumSync.run(prints));
    final next = a.nextLetter;
    return (
      letter: a.envelope,
      generation: a._generation!,
      more: next != null,
      watchActivity: inSeason() || waiting(),
      hasRead:
          a.opened &&
          ((a.letterCount > 0 && a._nextScheduled != 0) ||
              a.cards.values.any(
                (c) =>
                    c.postscript != null &&
                    a._marks.containsKey(FigPost.seen(c.no)),
              )),
    );
  }

  Map<String, String> _deliveries(Iterable<DateTime> activity) {
    final now = diary.now;
    final pending = <String, String>{};
    final post = _post;
    if (post != null && _nextScheduled != null) {
      // Count late arrivals against the full diary, but also credit new
      // activity since delivery even if earlier records are missing here.
      var last = letterCount - 1;
      while (last > 0 && !ready(last)) {
        last--;
      }
      final since =
          _marks[FigPost.mark('ready', last)] ??
          post.sent.millisecondsSinceEpoch;
      var total = 0, recent = last;
      for (final at in activity) {
        if (at.isAfter(now) || !at.isAfter(post.sent)) continue;
        total++;
        if (at.millisecondsSinceEpoch > since) recent++;
      }
      for (
        var i = last + 1;
        i < letterCount && (i <= total || i <= recent);
        i++
      ) {
        pending[FigPost.mark('ready', i)] = now.millisecondsSinceEpoch
            .toString();
      }
    }
    return pending;
  }

  Map<String, String> _additions(Diary history) =>
      _post?.additions(earn(history).values, cards) ?? {};

  /// Persist delivery progress before revealing anything. Once delivered,
  /// removing a diary entry or restoring an empty device cannot retract mail.
  Future<bool> _deliver(List<Cup> cups, List<Bag> bags) async {
    final now = diary.now;
    final pending = _additions(diary);
    if (!opened) return _persist(pending);
    pending.addAll(
      _deliveries(cups.map((c) => c.at).followedBy(bags.map((b) => b.at))),
    );
    final years = {
      for (final c in cups) c.at.year,
      for (final b in bags) b.at.year,
    };
    for (final y in years.where(
      (y) => y >= 2027 && y <= now.year && y <= 2099,
    )) {
      final history = Diary(cups, bags, now, year: y);
      for (final c in earn(history).values) {
        if (!repeats(c.no) ||
            (!cards.containsKey(c.no) && !pending.containsKey(c.design.key)) ||
            stamps[c.no]?.any((s) => s.at.year == y) == true) {
          continue;
        }
        pending[stampKey(c)] = Award(c.no, c.at, c.value).encode();
      }
    }
    return _persist(pending);
  }

  Future<bool> _persist(Map<String, String> pending) async {
    if (pending.isEmpty) return false;
    await _prints.batch((b) {
      for (final e in pending.entries) {
        b.insert(
          _prints.recapPrints,
          RecapPrintsCompanion.insert(editionKey: e.key, snapshot: e.value),
          mode: InsertMode.insertOrIgnore,
        );
      }
    });
    await _read();
    return true;
  }

  Future<List<int>> openLetter(int index) async {
    if (!active || index != nextLetter || !ready(index)) return [];
    final letter = envelope!;
    final inserted = await _prints.transaction(() async {
      // A restore may have replaced the Host during the tear animation.
      await _read();
      if (!active || envelope?.key != letter.key) return false;
      if (FigPost.isPostscript(index)) {
        return _persist({for (final n in letter.ids) FigPost.seen(n): '1'});
      }
      final key = FigPost.mark('read', index);
      final row = await _prints
          .into(_prints.recapPrints)
          .insertReturningOrNull(
            RecapPrintsCompanion.insert(editionKey: key, snapshot: '1'),
            mode: InsertMode.insertOrIgnore,
          );
      await _read();
      return row != null;
    });
    if (!active) return [];
    _synced = false;
    notifyListeners();
    unawaited(sync());
    return inserted ? letter.ids : [];
  }

  // FigMailbox writes deliveries here for both guests and members. Watch
  // while the collection is mounted, including an initial read after returning
  // from another room. Checking the mailbox itself must never start a watch.
  StreamSubscription<Set<TableUpdate>>? _watch;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_watch != null) return;
    _watch = _prints
        .tableUpdates(TableUpdateQuery.onTable(_prints.recapPrints))
        .listen((_) => _refreshPrints());
    unawaited(_refreshPrints());
  }

  Future<void> _refreshPrints() async {
    if (!opened || !active || !hasListeners) return;
    final watch = _watch;
    try {
      final rows = await _prints.select(_prints.recapPrints).get();
      if (watch != _watch || !active || !hasListeners) return;
      _apply(rows);
      notifyListeners();
    } catch (error) {
      if (active) debugPrint('Album refresh skipped (${error.runtimeType})');
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      unawaited(_watch?.cancel());
      _watch = null;
    }
  }

  @override
  void dispose() {
    unawaited(_watch?.cancel());
    super.dispose();
  }

  Future<void> _read() async =>
      _apply(await _prints.select(_prints.recapPrints).get());

  void _apply(List<RecapPrint> rows) {
    _checkGeneration(
      rows
              .where((r) => r.editionKey == AlbumReset.key)
              .firstOrNull
              ?.cloudRevision ??
          0,
    );
    if (_stale) return;
    _pending = rows.any(
      (row) =>
          row.editionKey != reservationKey &&
          (row.cloudRevision == null || row.pinEdit != null),
    );
    cards.clear();
    pins.clear();
    stamps.clear();
    _marks.clear();
    _post = null;
    openedArchives.clear();
    opened = false;
    kept = false;
    booking = null;
    for (final r in rows) {
      if (r.editionKey == AlbumReset.key) continue;
      if (r.editionKey == '2024:opened' || r.editionKey == '2025:opened') {
        openedArchives.add(int.parse(r.editionKey.substring(0, 4)));
        continue;
      }
      if (r.editionKey == keptKey) {
        kept = true;
        continue;
      }
      if (r.editionKey == openKey) {
        opened = true;
        continue;
      }
      if (r.editionKey == reservationKey) {
        booking = r.snapshot;
        continue;
      }
      if (r.editionKey.contains(':stamp.')) {
        final stamp = readStamp(r.editionKey, r.snapshot);
        if (stamp != null) stamps.putIfAbsent(stamp.no, () => []).add(stamp);
        continue;
      }
      if (FigPost.marker(r.editionKey, r.snapshot)) {
        _marks[r.editionKey] = int.parse(r.snapshot);
        continue;
      }
      final card = Award.decode(r.snapshot);
      if (card == null || card.design.key != r.editionKey) continue;
      cards[card.no] = card;
      if (r.pinned) pins.add(card.no);
      if (card.no == 109) _post = FigPost.fromHost(r.snapshot);
    }
    for (final list in stamps.values) {
      list.sort((a, b) => a.at.compareTo(b.at));
    }
    final post = _post;
    if (post != null &&
        (!post.first.every(cards.containsKey) ||
            post.letters.any((l) => !l.every(cards.containsKey)))) {
      _post = null;
    }
    _unread.clear();
    final batches = _post?.postscripts(cards.values) ?? [];
    _hasPostscript = batches.isNotEmpty;
    for (final batch in batches) {
      final unread = [
        for (final n in batch)
          if (!_marks.containsKey(FigPost.seen(n)) && !pins.contains(n)) n,
      ];
      if (unread.isNotEmpty) {
        _unread[FigPost.maxLetters + cards[batch.first]!.postscript!] = unread;
      }
    }
  }

  Future<void> sync({bool refresh = false}) async {
    if (!active) return;
    if (!signedIn) {
      if (refresh) {
        await _read();
        if (active) notifyListeners();
      }
      return;
    }
    final token = ++_request;
    syncing = true;
    notifyListeners();
    final ok = await AlbumSync.run(db, refresh: refresh);
    if (token != _request || !active) return;
    try {
      await _read();
      _synced = ok;
    } finally {
      if (token == _request) {
        syncing = false;
        notifyListeners();
      }
    }
  }

  int _request = 0;

  /// The feather is just a hint. Watching it must never issue an award.
  static Stream<bool> scoutAvailable(AppDatabase library) {
    final db = printsFor(library);
    final keys = [openKey, edition[112]!.key];
    return (db.select(db.recapPrints)..where((r) => r.editionKey.isIn(keys)))
        .watch()
        .map((rows) => rows.length == 1 && rows.single.editionKey == openKey)
        .distinct();
  }

  /// Visiting Explore must never open or freeze the main pack. The check and
  /// insert share one local transaction, including when two visits coincide.
  static Future<Award?> discoverScout(
    AppDatabase library, {
    required bool Function() visible,
  }) async {
    final db = printsFor(library);
    bool active() =>
        (library.accountScope?.isLocalLibraryActive ?? true) && visible();
    if (!active()) return null;
    final key = edition[112]!.key;
    final award = await db.transaction<Award?>(() async {
      final rows = await (db.select(
        db.recapPrints,
      )..where((r) => r.editionKey.isIn([openKey, key]))).get();
      if (rows.length != 1 || rows.single.editionKey != openKey || !active()) {
        return null;
      }
      final card = Award(112, DateTime.now(), '✦');
      await db
          .into(db.recapPrints)
          .insert(
            RecapPrintsCompanion.insert(
              editionKey: key,
              snapshot: card.encode(),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      return card;
    });
    if (award != null && AlbumSync.signedIn(db)) unawaited(AlbumSync.run(db));
    return award;
  }

  Future<void> collect({bool keep = false, int year = 2026}) async {
    if (!active) return;
    if (year != 2026 && !archives.contains(year)) return;
    if (year == 2026 && !opened && !kept && _locale != null && signedIn) {
      // Wait outside the transaction so the restore can write. If it is
      // still busy, let the existing retry UI handle the timeout without
      // permanently issuing a partial pack.
      await db.accountScope?.initialHistorySync?.timeout(
        NetworkTimeouts.handshake,
      );
      if (!active) return;
    }
    await _prints.transaction(() async {
      // History or an already issued pack may have arrived during the story.
      // Check both in the transaction that freezes the first opening or seal.
      await _read();
      if (!active) return;
      final frozen = year == 2026
          ? opened || kept
          : openedArchives.contains(year);
      if (year == 2026 && _locale != null && (!frozen || !opened)) {
        await _readDiary();
      }
      if (!active) return;
      final earned = frozen ? <int, Award>{} : earn(diary);
      // Store eligible back issues with the initial pack. Their independent
      // opened markers stay absent until the collector tears each wrapper.
      if (year != 2026) earned.removeWhere((_, a) => a.design.year != year);
      if (year == 2026 && kept && !opened && !keep) {
        await _persist(_additions(diary));
      }
      await _prints.batch((b) {
        for (final a in earned.values) {
          b.insert(
            _prints.recapPrints,
            RecapPrintsCompanion.insert(
              editionKey: a.design.key,
              snapshot: a.no == 109
                  ? FigPost.seal(earned, diary.now)
                  : a.encode(),
            ),
            mode: InsertMode.insertOrIgnore,
          );
        }
        b.insert(
          _prints.recapPrints,
          RecapPrintsCompanion.insert(
            editionKey: keep ? keptKey : '$year:opened',
            snapshot: '1',
          ),
          mode: InsertMode.insertOrIgnore,
        );
      });
      await _read();
    });
    if (active) {
      _synced = false;
      notifyListeners();
      await sync();
    }
  }

  Future<void> pin(int no) async {
    if (!active || !cards.containsKey(no)) return;
    final key = edition[no]!.key;
    final add = await _prints.transaction(() async {
      if (!await isCurrent()) return null;
      final row = await (_prints.select(
        _prints.recapPrints,
      )..where((p) => p.editionKey.equals(key))).getSingleOrNull();
      if (row == null || !active) return null;
      await (_prints.update(
        _prints.recapPrints,
      )..where((p) => p.editionKey.equals(key))).write(
        RecapPrintsCompanion(
          pinned: Value(!row.pinned),
          pinEdit: Value(AlbumSync.newPinEdit(row.pinEdit)),
        ),
      );
      return !row.pinned;
    });
    if (add == null || !active) return;
    (add ? WildBrewsEvent.cardPinned : WildBrewsEvent.cardUnpinned).track();
    if (add) {
      pins.add(no);
    } else {
      pins.remove(no);
    }
    _synced = false;
    notifyListeners();
    await sync();
  }

  Future<void> reserve(String? id) async {
    if (!active) return;
    await _prints.transaction(() async {
      if (!await isCurrent()) return;
      if (id == null) {
        await (_prints.delete(
          _prints.recapPrints,
        )..where((p) => p.editionKey.equals(reservationKey))).go();
      } else {
        await _prints
            .into(_prints.recapPrints)
            .insertOnConflictUpdate(
              RecapPrintsCompanion.insert(
                editionKey: reservationKey,
                snapshot: id,
              ),
            );
      }
    });
    if (!active) return;
    booking = id;
    notifyListeners();
  }
}
