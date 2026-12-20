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
  static const _importPrefix = 'deviceLibraryImported.';
  String? _approved;
  Future<void>? _opening;
  bool _ready = false;
  bool _legacyImportFailed = false;
  Future<void>? _transfer;

  // Absence of the completion marker alone does not establish a failure.
  // Only a failed copy of db.sqlite can enable the manual fallback.
  LegacyImportStatus legacyImportStatus() {
    if (prefs.getBool('${_importPrefix}db.sqlite') == true) {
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

  Future<void> _import(AppDatabase db) async {
    // Let the delayed connection finish before probing for old databases.
    // Concurrent Drift workers can contend for the OPFS compatibility file
    // and falsely report that only IndexedDB is available.
    await db.customSelect('SELECT 1').getSingle();
    final active = AccountDatabaseScope.databaseNameFor(
      db.accountScope!.partitionId,
    );
    final names = await libraryDatabaseNames(active);
    final migrated = <String, String>{
      for (final key in prefs.getKeys().where(
        (k) => k.startsWith('accountDataMigrated.'),
      ))
        if (prefs.get(key) case final String destination)
          'usr-${key.substring('accountDataMigrated.'.length)}':
              'usr-$destination',
    };
    final destinations = migrated.values.map(
      (vendor) => AccountDatabaseScope.databaseNameFor(
        AccountDatabaseScope.userPartition(vendor.substring(4)),
      ),
    );
    final pending = <String>{
      // Completed guest handoffs already have a copy under the member ID.
      if (names.contains(active)) active,
      ...destinations.where(names.contains),
      ...names.where(_isPartition),
      if (names.contains('db.sqlite')) 'db.sqlite',
    }..removeWhere((name) => prefs.getBool('$_importPrefix$name') == true);
    for (final name in pending) {
      final source = AppDatabase(DatabaseConnection.delayed(connect(name)));
      var copied = false;
      try {
        await _mergeDeviceLibrary(source, db, migrated);
        copied = true;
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

  static bool _isPartition(String name) {
    if (!RegExp(r'^account-[A-Za-z0-9_=-]+\.sqlite$').hasMatch(name)) {
      return false;
    }
    try {
      final id = utf8.decode(
        base64Url.decode(name.substring(8, name.length - 7)),
      );
      return (id.startsWith('user:') || id.startsWith('offline:')) &&
          AccountDatabaseScope.databaseNameFor(id) == name;
    } on FormatException {
      return false;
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
    final changeAlbum = prefs.getString(_albumKey) != destination;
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
    _approved = destination;
  }
}

/// Import parents before their children. On a retry, an existing parent
/// (including a tombstone) wins as a unit, without appending stale steps.
Future<void> _mergeDeviceLibrary(
  AppDatabase source,
  AppDatabase target,
  Map<String, String> migrated,
) {
  return source.transaction(() async {
    final methods = await source.select(source.brewingMethods).get();
    final locales = await source.select(source.supportedLocales).get();
    final recipes = await source.select(source.recipes).get();
    final steps = await source.select(source.steps).get();
    final translations = await source.select(source.recipeLocalizations).get();
    final beans = await source.select(source.coffeeBeans).get();
    final brews = await source.select(source.userStats).get();
    final preferences = await source.select(source.userRecipePreferences).get();
    final prints = await source.select(source.recapPrints).get();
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
      final added = recipes
          .where((r) => !existing.contains(r.id) && !aliases.containsKey(r.id))
          .toList();
      final ids = added.map((r) => r.id).toSet();
      final stepIds = (await target.select(target.steps).get())
          .map((r) => r.id)
          .toSet();
      final locIds = (await target.select(target.recipeLocalizations).get())
          .map((r) => r.id)
          .toSet();
      const ignore = InsertMode.insertOrIgnore;
      await target.batch((b) {
        b.insertAll(target.brewingMethods, methods, mode: ignore);
        b.insertAll(target.supportedLocales, locales, mode: ignore);
        b.insertAll(target.recipes, added);
        b.insertAll(target.steps, [
          for (final s in steps)
            if (ids.contains(s.recipeId))
              stepIds.contains(s.id) ? s.copyWith(id: const Uuid().v4()) : s,
        ]);
        b.insertAll(target.recipeLocalizations, [
          for (final l in translations)
            if (ids.contains(l.recipeId))
              locIds.contains(l.id) ? l.copyWith(id: const Uuid().v4()) : l,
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
