import 'package:drift/drift.dart';

import '../config/network_timeouts.dart';
import '../recap/album_reset.dart';
import '../recap/fig_reminders.dart';
import '../services/local_notification_scheduler_service.dart';
import '../utils/app_logger.dart';
import '../utils/diary_revision.dart';
import 'account_data_store.dart';
import 'extensions.dart';

const _oldRemovalPrefix = 'removeLocalLibrary.';
// The auth listener and the sign-out button can both finish the same request.
final _activeRemovals = Expando<Map<String, Future<void>>>();

/// The SDK can deliver signedOut, rebuild the app, or lose the process between
/// the user's confirmation and local cleanup. Persist the selected owner first.
extension DeviceLibraryRemoval on AccountDataStore {
  String get _removalPrefix =>
      sharedLibrary == null ? _oldRemovalPrefix : 'removeSharedLibrary.';

  Future<int> libraryRemovalSummary(String ownerId) async {
    if (currentUserId != ownerId) throw StateError('Account changed');
    final db = openAccount(ownerId);
    final result = await db.customSelect('''
      SELECT (SELECT COUNT(*) FROM user_stats)
           + (SELECT COUNT(*) FROM recap_prints WHERE edition_key <> '${AlbumReset.key}')
           + (SELECT COUNT(*) FROM coffee_beans)
           + (SELECT COUNT(*) FROM recipes WHERE id LIKE 'usr-%')
           + (SELECT COUNT(*) FROM user_recipe_preferences) AS total
    ''').getSingle();
    return result.read<int>('total');
  }

  /// Read-only preflight. A failed check leaves the general loss warning in
  /// place. Matching cloud revision and deletion state are both required.
  Future<int?> unconfirmedLibraryRecords(String ownerId) async {
    // Even the read-only check sends the local record IDs to the account.
    if (sharedLibrary?.allows(ownerId) == false) return null;
    final db = openAccount(ownerId);
    final client = db.accountScope?.client;
    if (currentUserId != ownerId || client == null) return null;
    final deadline = DateTime.now().add(NetworkTimeouts.smallSync);
    Future<int> check({
      required String localQuery,
      required String remoteTable,
      required String id,
      required String columns,
      String ownerColumn = 'user_id',
      String? ownerValue,
    }) async {
      final rows = await db.customSelect(localQuery).get();
      final local = {for (final row in rows) row.read<String>(id): row.data};
      final ids = local.keys.toList();
      for (var index = 0; index < ids.length; index += 40) {
        final remaining = deadline.difference(DateTime.now());
        if (currentUserId != ownerId || remaining <= Duration.zero) {
          throw StateError('Cloud copy could not be verified');
        }
        final remote = await client
            .from(remoteTable)
            .select(columns)
            .eq(ownerColumn, ownerValue ?? ownerId)
            .inFilter(id, ids.skip(index).take(40).toList())
            .timeout(remaining);
        for (final row in remote) {
          final key = row[id];
          final snapshot = local[key];
          if (snapshot != null &&
              snapshot.entries.every(
                (field) =>
                    _matchesCloudField(field.key, field.value, row[field.key]),
              )) {
            local.remove(key);
          }
        }
      }
      return local.length;
    }

    try {
      // Two offline edits can share a version. Verify every synced diary
      // field before reporting that this device's copy is backed up.
      const diaryFields =
          'stat_uuid,recipe_id,coffee_amount,water_amount,sweetness_slider_position,'
          'strength_slider_position,brewing_method_id,created_at,notes,beans,roaster,'
          'rating,coffee_beans_id,is_marked,coffee_beans_uuid,grind_size,tds_percent,'
          'extraction_yield_percent,water_temp,taste_balance,entry_source,tags,'
          'version_vector,is_deleted,deleted_at';
      const preferenceFields =
          'recipe_id,last_used,is_favorite,sweetness_slider_position,'
          'strength_slider_position,coffee_chronicler_slider_position,custom_coffee_amount,'
          'custom_water_amount,custom_grind_size,custom_water_temp';
      final counts = await Future.wait([
        // Reservations stay local. Unsent cards and pins need a loss warning.
        (db.select(db.recapPrints)
              ..where((p) => p.cloudRevision.isNull() | p.pinEdit.isNotNull()))
            .get()
            .then((rows) => rows.length),
        check(
          localQuery: 'SELECT $diaryFields FROM user_stats',
          remoteTable: 'user_stats',
          id: 'stat_uuid',
          columns: diaryFields,
        ),
        check(
          localQuery:
              'SELECT beans_uuid, version_vector, is_deleted, package_weight_grams, is_favorite FROM coffee_beans',
          remoteTable: 'user_coffee_beans',
          id: 'beans_uuid',
          columns:
              'beans_uuid,version_vector,is_deleted,package_weight_grams,is_favorite',
        ),
        check(
          localQuery:
              "SELECT id, last_modified, is_deleted FROM recipes WHERE id LIKE 'usr-%'",
          remoteTable: 'user_recipes',
          id: 'id',
          columns: 'id,last_modified,is_deleted',
          ownerColumn: 'vendor_id',
          ownerValue: 'usr-$ownerId',
        ),
        check(
          localQuery: 'SELECT $preferenceFields FROM user_recipe_preferences',
          remoteTable: 'user_recipe_preferences',
          id: 'recipe_id',
          columns: preferenceFields,
        ),
      ]);
      return currentUserId == ownerId ? counts.reduce((a, b) => a + b) : null;
    } catch (error) {
      // Offline devices can still deliberately remove their local library.
      AppLogger.warning(
        'Could not verify local library cloud copies',
        errorObject: error,
      );
      return null;
    }
  }

  Future<void> prepareLibraryRemoval(String ownerId) async {
    final user = auth.currentUser;
    if (user == null || user.id != ownerId || user.isAnonymous) {
      throw StateError('Only the current account can remove its local library');
    }
    if (!await prefs.setBool('$_removalPrefix$ownerId', true)) {
      throw StateError('Could not save the library removal request');
    }
  }

  Future<void> cancelLibraryRemoval(String ownerId) async {
    if (!await prefs.remove('$_removalPrefix$ownerId')) {
      throw StateError('Could not cancel the library removal request');
    }
  }

  Future<void> resumePendingLibraryRemovals() async {
    if (sharedLibrary != null &&
        prefs.getKeys().any((k) => k.startsWith(_oldRemovalPrefix))) {
      // A confirmation from an older app only authorizes removal from that
      // account file. It must never be applied to the new shared library.
      final previous = AccountDataStore(
        auth: auth,
        prefs: prefs,
        supabaseUrl: supabaseUrl,
        supabaseKey: supabaseKey,
      );
      try {
        await previous.resumePendingLibraryRemovals();
      } finally {
        await previous.closeDatabases();
        previous.dispose();
      }
    }
    await LocalNotificationSchedulerService.instance.releaseInactiveLibrary(
      prefs,
      localOwnerId,
    );
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith(_removalPrefix),
    )) {
      final ownerId = key.substring(_removalPrefix.length);
      if (ownerId != currentUserId) await removeLibraryFromDevice(ownerId);
    }
  }

  Future<void> removeLibraryFromDevice(String ownerId) {
    final active = _activeRemovals[this] ??= {};
    return active.putIfAbsent(
      ownerId,
      () => _removeConfirmedLibrary(ownerId).whenComplete(() {
        active.remove(ownerId);
      }),
    );
  }

  Future<void> _removeConfirmedLibrary(String ownerId) async {
    if (prefs.getBool('$_removalPrefix$ownerId') != true) return;
    if (ownerId == currentUserId) throw StateError('Sign out before removal');
    final db = openAccount(ownerId);
    db.accountScope?.invalidateSync();
    await LocalNotificationSchedulerService.instance.forgetLibrary(prefs, db);
    // Clear the confirmed file only. Keep bundled recipes and the
    // migration ledger, which prevents previously adopted rows reappearing.
    await db.transaction(() async {
      await db.delete(db.userStats).go();
      await db.delete(db.recapPrints).go();
      await db.delete(db.userRecipePreferences).go();
      await db.delete(db.coffeeBeans).go();
      final customIds = db.selectOnly(db.recipes)
        ..addColumns([db.recipes.id])
        ..where(db.recipes.id.like('usr-%'));
      await (db.delete(
        db.steps,
      )..where((r) => r.recipeId.isInQuery(customIds))).go();
      await (db.delete(
        db.recipeLocalizations,
      )..where((r) => r.recipeId.isInQuery(customIds))).go();
      await (db.delete(
        db.recipeCollectionMembers,
      )..where((r) => r.recipeId.isInQuery(customIds))).go();
      await (db.delete(db.recipes)..where((r) => r.id.like('usr-%'))).go();
    });
    clearDiaryReviews(db);
    final scope = db.accountScope;
    if (scope != null) {
      await FigReminders(
        prefs,
        FigReminders.libraryScope(scope.databaseName),
        FigAlerts(),
      ).forgetLibrary();
    }
    final keys = prefs.getKeys().where(
      (k) =>
          k.endsWith('.user:$ownerId') ||
          k.startsWith('pendingRecipeWithdrawal:$ownerId:') ||
          k.startsWith('pendingRecipeDeletion:$ownerId:') ||
          k == 'user_display_name_$ownerId' ||
          k == 'user_profile_picture_url_$ownerId',
    );
    for (final key in keys) {
      if (!await prefs.remove(key)) {
        throw StateError('Could not clear account preferences');
      }
    }
    if (!await prefs.setBool('legacyRecipesRecovered.$ownerId', true)) {
      throw StateError('Could not retire the legacy recipe recovery');
    }
    await cancelLibraryRemoval(ownerId);
  }
}

bool _matchesCloudField(String key, Object? local, Object? remote) {
  if (local is int && remote is bool) return local == (remote ? 1 : 0);
  if (key == 'last_used' ||
      key == 'last_modified' ||
      key == 'created_at' ||
      key == 'deleted_at') {
    if (local is int && remote is String) {
      // Zone-less cloud timestamps are UTC, as in the sync code.
      try {
        final time = parseCloudTimestamp(remote);
        return time.millisecondsSinceEpoch ~/ 1000 == local;
      } on FormatException {
        return false;
      }
    }
  }
  return local == remote;
}
