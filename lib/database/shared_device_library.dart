import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../recap/album_reset.dart';
import '../recap/diary.dart';
import '../services/recipe_publication.dart';
import '../utils/app_logger.dart';
import 'account_database_scope.dart';
import 'connection/connection.dart';
import 'database.dart';

/// One local file, independent of the session. Old databases are migration
/// inputs only. Never open a path supplied by a session or a backup archive.
class SharedDeviceLibrary {
  SharedDeviceLibrary(this.prefs);

  final SharedPreferences prefs;
  static const _syncKey = 'deviceLibrarySyncOwner';
  static const _albumKey = 'deviceLibraryAlbumOwner';
  static const _boundSources = 'deviceLibraryBoundSources';
  static const _resetPrefix = 'deviceLibraryAlbumReset.';
  static const _importPrefix = 'deviceLibraryImported.';
  String? _approved;
  Future<void>? _opening;
  bool _ready = false;
  bool _legacyImportFailed = false;
  Future<void>? _transfer;

  // Absence of the completion marker alone does not establish a failure.
  // Only a failed copy of db.sqlite can enable the manual fallback.
  LegacyImportStatus legacyImportStatus() {
    if (_imported('db.sqlite')) {
      return LegacyImportStatus.completed;
    }
    return _ready && _legacyImportFailed
        ? LegacyImportStatus.failed
        : LegacyImportStatus.unknown;
  }

  bool allows(String? id) => _ready && id != null && id == _approved;
  bool get transferring => _transfer != null;

  // Keep the last destination through sign-out and guest sessions. Capture
  // the pre-upgrade owner before auth replaces it with the incoming account.
  Future<void> observeAccount(String? id, String? previous) async {
    if (_approved != id) pause();
    final initial = prefs.getString(_albumKey) ?? previous ?? id;
    if (initial != null &&
        !prefs.containsKey(_syncKey) &&
        !await prefs.setString(_syncKey, initial)) {
      throw StateError('Could not remember the library account');
    }
  }

  void pause() => _approved = null;

  bool needsTransfer(String id) {
    final previous = prefs.getString(_syncKey);
    return (previous != null && previous != id) ||
        (_ready && !allows(id) && !transferring);
  }

  Future<void> prepare(AppDatabase db) async {
    if (!_ready) {
      await (_opening ??= _import(db).whenComplete(() => _opening = null));
    }
    await resumeSync(db);
  }

  Future<void> resumeSync(AppDatabase db) async {
    final scope = db.accountScope!;
    final id = scope.userId;
    if (!_ready || id == null) return;
    bool active() =>
        scope.currentUser?.isAnonymous == false &&
        scope.isLocalLibraryActive &&
        prefs.getString(_syncKey) == id;
    if (!active() || allows(id)) return;
    try {
      if (_transfer != null) await _transfer;
      if (active() && !allows(id)) await confirm(db, id, active);
    } catch (error) {
      // Local use must survive a failed upgrade. Leave the existing transfer
      // action available for retry, without starting a partial upload.
      AppLogger.warning('Library sync deferred', errorObject: error);
    }
  }

  bool _imported(String name) =>
      prefs.getBool('$_importPrefix$name') == true ||
      (prefs.getStringList(_boundSources)?.contains(name) ?? false);

  // The reset counter belongs to one account even while the device is
  // offline. Do not mix it into the shared set of cards or send it to the
  // next member. Keep pending reminder cleanup with its original counter.
  Future<void> _rememberReset(AppDatabase db, String owner) async {
    final marker = await (db.select(
      db.recapPrints,
    )..where((p) => p.editionKey.equals(AlbumReset.key))).getSingleOrNull();
    final revision = marker?.cloudRevision;
    if (marker == null || revision == null || revision <= 0) return;
    final key = '$_resetPrefix$owner';
    final prior = prefs.getStringList(key);
    if (prior != null && int.parse(prior.first) > revision) return;
    if (!await prefs.setStringList(key, ['$revision', marker.snapshot])) {
      throw StateError('Could not retain the album reset');
    }
  }

  Future<void> _import(AppDatabase db) async {
    // Let the delayed connection finish before probing for old databases.
    // Concurrent Drift workers can contend for the OPFS compatibility file
    // and falsely report that only IndexedDB is available.
    await db.customSelect('SELECT 1').getSingle();
    final active = AccountDatabaseScope.databaseNameFor(
      db.accountScope!.partitionId,
    );
    final names = await libraryDatabaseNames(active);
    final partitions = {
      for (final name in names)
        if (_partition(name) case final String id) name: id,
    };
    final users = {
      for (final entry in partitions.entries)
        if (entry.value.startsWith('user:'))
          entry.value.substring(5): entry.key,
    };
    final migrated = <String, String>{
      for (final key in prefs.getKeys().where(
        (k) => k.startsWith('accountDataMigrated.'),
      ))
        if (prefs.get(key) case final String destination)
          'usr-${key.substring('accountDataMigrated.'.length)}':
              'usr-$destination',
    };
    final recovered = {
      for (final owner in users.keys)
        if (prefs.getBool('legacyRecipesRecovered.$owner') == true) owner,
    };
    final claimed = {
      prefs.getString('accountDataGuestPartition'),
      prefs.getString('accountOfflineSignIn'),
      for (final key in prefs.getKeys())
        if (key.startsWith('accountDataGuestHandoff.')) prefs.getString(key),
    };
    final unclaimed = {
      for (final entry in partitions.entries)
        if (entry.value.startsWith('offline:') &&
            !claimed.contains(entry.value) &&
            !_imported(entry.key))
          entry.key,
    };
    final pending = <String>{
      // Process the receiving member before any retained handoff sources.
      if (names.contains(active)) active,
      for (final id in migrated.values)
        if (users[id.substring(4)] case final String name) name,
      ...users.values,
      ...partitions.keys,
      if (names.contains('db.sqlite')) 'db.sqlite',
    };
    for (final name in pending) {
      if (_imported(name)) continue;
      final partition = partitions[name];
      final owner = partition != null && partition.startsWith('user:')
          ? partition.substring(5)
          : null;
      final destination = owner == null ? null : migrated['usr-$owner'];
      final handedOff =
          destination != null && users.containsKey(destination.substring(4));
      final legacy = name == 'db.sqlite';
      final source = AppDatabase(DatabaseConnection.delayed(connect(name)));
      var copied = false;
      try {
        if (owner != null && !handedOff) await _rememberReset(source, owner);
        final empty = await _mergeDeviceLibrary(
          source,
          db,
          migrated,
          recoveredOwners: legacy ? recovered : const {},
          adopted:
              legacy &&
              users.isNotEmpty &&
              prefs.getBool('legacyPrivateDataAdopted') == true,
          offline: partition?.startsWith('offline:') ?? false,
          handedOff: handedOff ? owner : null,
        );
        copied = true;
        // 3.12.0 removed the offline handoff key after copying. If a
        // previously migrated account was cleared, its abandoned source
        // must not repopulate it. Retire only unclaimed files, in place,
        // before marking the account complete so a restart is safe.
        if (empty && !handedOff && recovered.contains(owner)) {
          for (final file in unclaimed) {
            if (!await prefs.setBool('$_importPrefix$file', true)) {
              throw StateError('Could not retire the offline copy');
            }
          }
          unclaimed.clear();
        }
        if (!await prefs.setBool('$_importPrefix$name', true)) {
          throw StateError('Could not record library migration');
        }
      } catch (error) {
        if (name == 'db.sqlite') _legacyImportFailed = !copied;
        // A damaged older file must not make the working library unavailable.
        // Leave the marker unset so a subsequent launch can retry it.
        AppLogger.warning(
          'Local library migration deferred',
          errorObject: error,
        );
      } finally {
        await source.close();
      }
    }
    _ready = true;
  }

  static String? _partition(String name) {
    if (!RegExp(r'^account-[A-Za-z0-9_=-]+\.sqlite$').hasMatch(name)) {
      return null;
    }
    try {
      final id = utf8.decode(
        base64Url.decode(name.substring(8, name.length - 7)),
      );
      return (id.startsWith('user:') || id.startsWith('offline:')) &&
              AccountDatabaseScope.databaseNameFor(id) == name
          ? id
          : null;
    } on FormatException {
      return null;
    }
  }

  /// Commit local IDs before allowing any upload, including on first sign-in.
  Future<void> confirm(
    AppDatabase db,
    String destination,
    bool Function() active,
  ) {
    if (!_ready ||
        transferring ||
        !active() ||
        db.accountScope?.userId != destination) {
      throw StateError('Library or account changed');
    }
    return _transfer = _bind(
      db,
      destination,
      active,
    ).whenComplete(() => _transfer = null);
  }

  Future<void> _bind(
    AppDatabase db,
    String destination,
    bool Function() active,
  ) async {
    // Once IDs have changed, a retry cannot safely treat the old file as
    // new input. Persist the complete set before rebinding any recipe.
    final bound = prefs.getStringList(_boundSources) ?? [];
    final completed = prefs
        .getKeys()
        .where((k) => k.startsWith(_importPrefix) && prefs.get(k) == true)
        .map((k) => k.substring(_importPrefix.length));
    final sources = {...bound, ...completed};
    if (sources.length != bound.length &&
        !await prefs.setStringList(_boundSources, sources.toList())) {
      throw StateError('Could not record library sources');
    }
    final previous = prefs.getString(_albumKey);
    final changeAlbum = previous != destination;
    if (changeAlbum && previous != null) await _rememberReset(db, previous);
    final reset = prefs.getStringList('$_resetPrefix$destination');
    await db.transaction(() async {
      await _prepareRecipes(db, destination);
      if (changeAlbum) {
        await (db.delete(
          db.recapPrints,
        )..where((p) => p.editionKey.equals(AlbumReset.key))).go();
        await db
            .update(db.recapPrints)
            .write(
              const RecapPrintsCompanion(
                cloudRevision: Value(null),
                pinEdit: Value(null),
              ),
            );
      }
      if (!active()) throw StateError('Account changed');
    });
    if (!active() ||
        (changeAlbum && !await prefs.setString(_albumKey, destination)) ||
        !active() ||
        (prefs.getString(_syncKey) != destination &&
            !await prefs.setString(_syncKey, destination)) ||
        !active()) {
      pause();
      throw StateError('Could not confirm transfer');
    }
    // Write the new counter only after its owner is durable. A quit between
    // the SQLite commit and preference writes must never assign a counter
    // to the account that just left.
    if (reset != null) {
      await db
          .into(db.recapPrints)
          .insert(
            RecapPrintsCompanion.insert(
              editionKey: AlbumReset.key,
              snapshot: reset.last,
              cloudRevision: Value(int.parse(reset.first)),
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
    if (!active()) throw StateError('Account changed');
    _approved = destination;
  }
}

/// Import parents before their children. On a retry, an existing parent
/// (including a tombstone) wins as a unit, without appending stale steps.
/// Returns whether the source had no private rows eligible for import.
Future<bool> _mergeDeviceLibrary(
  AppDatabase source,
  AppDatabase target,
  Map<String, String> migrated, {
  required Set<String> recoveredOwners,
  required bool adopted,
  required bool offline,
  required String? handedOff,
}) {
  return source.transaction(() async {
    final methods = await source.select(source.brewingMethods).get();
    final locales = await source.select(source.supportedLocales).get();
    // 3.12.0 kept original files after copying their private rows. The
    // receiving file is authoritative even when the member cleared it.
    // Recipes never copied by the old ownership filter must still surface.
    final retired = adopted || handedOff != null;
    final recipes = (await source.select(source.recipes).get()).where((r) {
      final vendor = r.vendorId;
      if (vendor == null ||
          !vendor.startsWith('usr-') ||
          !r.id.startsWith('$vendor-')) {
        return true;
      }
      final owner = vendor.substring(4);
      return owner != handedOff && !recoveredOwners.contains(owner);
    }).toList();
    final steps = await source.select(source.steps).get();
    final translations = await source.select(source.recipeLocalizations).get();
    final beans = retired
        ? <CoffeeBean>[]
        : await source.select(source.coffeeBeans).get();
    final brews = retired
        ? <UserStat>[]
        : await source.select(source.userStats).get();
    final preferences = retired
        ? <UserRecipePreference>[]
        : await source.select(source.userRecipePreferences).get();
    final prints = handedOff != null
        ? <RecapPrint>[]
        : await source.select(source.recapPrints).get();
    await target.transaction(() async {
      final existing = (await target.select(target.recipes).get())
          .map((r) => r.id)
          .toSet();
      final aliases = <String, String>{};
      for (final recipe in recipes) {
        final vendor = recipe.vendorId;
        final destination = migrated[vendor];
        if (vendor == null ||
            destination == null ||
            !recipe.id.startsWith('$vendor-')) {
          continue;
        }
        final mapped = '$destination${recipe.id.substring(vendor.length)}';
        if (existing.contains(mapped)) aliases[recipe.id] = mapped;
      }
      final stepParents = {
        for (final s in await target.select(target.steps).get())
          s.id: s.recipeId,
      };
      final locParents = {
        for (final l in await target.select(target.recipeLocalizations).get())
          l.id: l.recipeId,
      };
      if (offline) {
        // Old offline handoffs changed the owner prefix but retained child
        // IDs. An edit may replace the children but keep the brew links.
        // Matching suffixes alone are not proof of a copied recipe.
        final brewParents = {
          if (brews.isNotEmpty)
            for (final row
                in await target
                    .customSelect('SELECT stat_uuid, recipe_id FROM user_stats')
                    .get())
              row.read<String>('stat_uuid'): row.read<String>('recipe_id'),
        };
        final parents = {
          for (final s in steps)
            if (stepParents[s.id] case final String id) s.recipeId: id,
          for (final l in translations)
            if (locParents[l.id] case final String id) l.recipeId: id,
          for (final b in brews)
            if (brewParents[b.statUuid] case final String id) b.recipeId: id,
        };
        for (final recipe in recipes) {
          final id = parents[recipe.id];
          final vendor = recipe.vendorId ?? 'usr-anonymous';
          if (id != null &&
              id.startsWith('usr-') &&
              recipe.id.startsWith('$vendor-') &&
              id.endsWith(recipe.id.substring(vendor.length)) &&
              existing.contains(id)) {
            aliases[recipe.id] = id;
          }
        }
      }
      final added = recipes
          .where((r) => !existing.contains(r.id) && !aliases.containsKey(r.id))
          .toList();
      final ids = added.map((r) => r.id).toSet();
      const ignore = InsertMode.insertOrIgnore;
      await target.batch((b) {
        b.insertAll(target.brewingMethods, methods, mode: ignore);
        b.insertAll(target.supportedLocales, locales, mode: ignore);
        b.insertAll(target.recipes, added);
        b.insertAll(target.steps, [
          for (final s in steps)
            if (ids.contains(s.recipeId))
              stepParents.containsKey(s.id)
                  ? s.copyWith(id: const Uuid().v4())
                  : s,
        ]);
        b.insertAll(target.recipeLocalizations, [
          for (final l in translations)
            if (ids.contains(l.recipeId))
              locParents.containsKey(l.id)
                  ? l.copyWith(id: const Uuid().v4())
                  : l,
        ]);
        b.insertAll(target.coffeeBeans, beans, mode: ignore);
        b.insertAll(
          target.userStats,
          brews.map(
            (r) => r.copyWith(recipeId: aliases[r.recipeId] ?? r.recipeId),
          ),
          mode: ignore,
        );
        b.insertAll(
          target.userRecipePreferences,
          preferences.map(
            (r) => r.copyWith(recipeId: aliases[r.recipeId] ?? r.recipeId),
          ),
          mode: ignore,
        );
        b.insertAll(
          target.recapPrints,
          prints.where((p) => p.editionKey != AlbumReset.key),
          mode: ignore,
        );
      });
    });
    return beans.isEmpty &&
        brews.isEmpty &&
        preferences.isEmpty &&
        prints.isEmpty &&
        !recipes.any((r) => r.id.startsWith('usr-'));
  });
}

/// The server accepts user recipes only under the destination's vendor ID.
/// Move the references in the same transaction, leaving the source account's
/// cloud records alone. Child IDs are globally unique on the server.
Future<void> _prepareRecipes(AppDatabase db, String owner) async {
  final rows = await (db.select(
    db.recipes,
  )..where((r) => r.id.like('usr-%'))).get();
  final ids = rows.map((r) => r.id).toSet();
  final remap = <String, String>{};
  for (final row in rows) {
    if (ownsUserRecipe(row.id, row.vendorId, owner)) continue;
    final vendor = row.vendorId;
    final suffix =
        vendor != null &&
            vendor.startsWith('usr-') &&
            row.id.startsWith('$vendor-')
        ? row.id.substring(vendor.length + 1)
        : const Uuid().v4();
    var id = 'usr-$owner-$suffix';
    if (id.length > 255 || !ids.add(id)) id = 'usr-$owner-${const Uuid().v4()}';
    remap[row.id] = id;
    await db
        .into(db.recipes)
        .insert(
          row.copyWith(
            id: id,
            vendorId: Value('usr-$owner'),
            isPublic: false,
            needsModerationReview: false,
            lastModified: Value(row.lastModified ?? DateTime.now().toUtc()),
          ),
        );
    for (final table in ['steps', 'recipe_localizations']) {
      await db.customUpdate(
        'UPDATE $table SET recipe_id = ?, id = lower(hex(randomblob(16))) WHERE recipe_id = ?',
        variables: [Variable(id), Variable(row.id)],
      );
    }
    for (final table in [
      'user_recipe_preferences',
      'user_stats',
      'recipe_collection_members',
    ]) {
      await db.customUpdate(
        'UPDATE $table SET recipe_id = ? WHERE recipe_id = ?',
        variables: [Variable(id), Variable(row.id)],
      );
    }
    await (db.update(db.recapPrints)..where(
          (p) =>
              p.editionKey.equals('2026:reservation') &
              p.snapshot.equals(row.id),
        ))
        .write(RecapPrintsCompanion(snapshot: Value(id)));
    await (db.delete(db.recipes)..where((r) => r.id.equals(row.id))).go();
  }
  if (remap.isEmpty) return;
  final print = await (db.select(
    db.recapPrints,
  )..where((p) => p.editionKey.equals('2024:wb.113'))).getSingleOrNull();
  if (print == null) return;
  final award = Award.decode(print.snapshot);
  if (award == null || !award.refs.any(remap.containsKey)) return;
  final updated = Award(
    award.no,
    award.at,
    award.value,
    trail: award.trail,
    postscript: award.postscript,
    refs: [for (final id in award.refs) remap[id] ?? id],
  );
  await (db.update(db.recapPrints)
        ..where((p) => p.editionKey.equals(print.editionKey)))
      .write(RecapPrintsCompanion(snapshot: Value(updated.encode())));
}
