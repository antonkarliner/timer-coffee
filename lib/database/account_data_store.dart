import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../config/network_timeouts.dart';
import '../recap/album_reset.dart';
import '../recap/diary.dart';
import '../recap/letters.dart';
import '../utils/app_logger.dart';
import '../services/auth/project_session_storage.dart';
import 'device_library_removal.dart';
import 'account_database_scope.dart';
import 'database.dart';
import 'shared_device_library.dart';

/// Owns the databases for this running installation. A database and its
/// providers stay bound to their original account even during an auth change.
class AccountDataStore extends ChangeNotifier {
  AccountDataStore({
    required this.auth,
    required this.prefs,
    required this.supabaseUrl,
    required this.supabaseKey,
    this.sharedLibrary,
    AppDatabase Function(AccountDatabaseScope)? databaseFactory,
    AppDatabase Function()? legacyDatabaseFactory,
  }) : _databaseFactory = databaseFactory ?? _openDatabase,
       _legacyDatabaseFactory =
           legacyDatabaseFactory ?? AppDatabase.withDefault;

  final SharedDeviceLibrary? sharedLibrary;
  int _libraryRevision = 0;
  int get libraryRevision => _libraryRevision;
  bool get needsLibraryTransfer {
    final user = auth.currentSession?.user;
    return sharedLibrary != null &&
        user != null &&
        !user.isAnonymous &&
        sharedLibrary!.needsTransfer(user.id);
  }

  Future<void> confirmLibraryTransfer(String destination) async {
    bool active() =>
        currentUserId == destination &&
        auth.currentSession?.user.isAnonymous == false &&
        _departure == null;
    if (!active() || !needsLibraryTransfer) throw StateError('Account changed');
    await sharedLibrary!.confirm(openAccount(destination), destination, active);
    _libraryRevision++;
    notifyListeners();
  }

  final GoTrueClient auth;
  final SharedPreferences prefs;
  final String supabaseUrl;
  final String supabaseKey;
  final AppDatabase Function(AccountDatabaseScope) _databaseFactory;
  final AppDatabase Function() _legacyDatabaseFactory;
  final _databases = <String, AppDatabase>{};
  static const _legacyAdoptedKey = 'legacyPrivateDataAdopted';
  static const _offlineKey = 'accountDataGuestPartition';
  static const _offlineHandoffPrefix = 'accountDataGuestHandoff.';
  static const _verifiedHandoffPrefix = 'accountDataVerifiedGuestHandoff.';
  static const _offlineSignInKey = 'accountOfflineSignIn';
  static const _interruptedKey = 'accountInterruptedLibrary';
  static const _dismissedKey = 'accountDismissedSyncBanner';
  Future<void>? _anonymousStartup;
  bool _restoringGuest = false;
  bool _observedDeparture = false;
  final _handoffs = <Completer<void>, String?>{};
  final _libraryNotices = <String, List<String>>{};

  static AppDatabase _openDatabase(AccountDatabaseScope scope) =>
      AppDatabase.withDefault(accountScope: scope);

  String? get currentUserId => auth.currentSession?.user.id;

  String? get _rememberedOwner =>
      prefs.getString(ProjectSessionStorage.ownerKey);
  String? get _departure =>
      prefs.getString(ProjectSessionStorage.explicitSignOutKey);
  bool get needsAccountSelection =>
      prefs.getBool(ProjectSessionStorage.selectionKey) == true &&
      currentUserId == null;
  List<GuestLibrary> get guestLibraries =>
      _departure == null || _observedDeparture
      ? ProjectSessionStorage.choices(prefs, auth.currentSession?.user)
      : const [];
  bool get canRestorePreviousGuest => guestLibraries.isNotEmpty;
  bool get restoringGuest => _restoringGuest;

  Future<bool> restorePreviousGuest({
    GuestLibrary choice = GuestLibrary.single,
  }) async {
    if (_restoringGuest ||
        _handoffs.isNotEmpty ||
        !guestLibraries.contains(choice)) {
      return false;
    }
    _restoringGuest = true;
    notifyListeners();
    try {
      final current = auth.currentSession;
      bool stillChoosing() =>
          current == auth.currentSession &&
          _handoffs.isEmpty &&
          guestLibraries.contains(choice);
      final raw = await ProjectSessionStorage.readPreviousGuest(
        prefs,
        choice: choice,
      );
      if (raw == null || !stillChoosing()) return false;
      final candidate = await ProjectSessionStorage.verifyGuest(
        raw,
        supabaseUrl: supabaseUrl,
        supabaseKey: supabaseKey,
      );
      if (candidate == null || !stillChoosing()) return false;
      await ProjectSessionStorage.saveCurrentGuest(prefs, candidate);
      if (current != null) {
        await ProjectSessionStorage.saveCurrentGuest(prefs, current);
      }
      if (candidate.isExpired || !stillChoosing()) return false;
      // The session has already been checked and, if needed, refreshed.
      // Install it without letting recoverSession start another refresh.
      await auth.setInitialSession(jsonEncode(candidate));
      return currentUserId == candidate.user.id;
    } on AuthException {
      return false;
    } on http.ClientException {
      return false;
    } on TimeoutException {
      return false;
    } on FormatException {
      return false;
    } on TypeError {
      // Malformed auth responses must not replace the current session.
      return false;
    } finally {
      _restoringGuest = false;
      notifyListeners();
    }
  }

  String? get localOwnerId =>
      currentUserId ??
      (_departure == null && !needsAccountSelection ? _rememberedOwner : null);
  bool get needsSignIn => currentUserId == null && localOwnerId != null;
  bool get showInterruptionBanner =>
      needsSignIn && prefs.getString(_dismissedKey) != localOwnerId;

  Future<void> dismissInterruptionBanner() async {
    if (!showInterruptionBanner) return;
    if (!await prefs.setString(_dismissedKey, localOwnerId!)) {
      throw StateError('Could not save the sync warning preference');
    }
    notifyListeners();
  }

  String? get interruptedOwnerId =>
      needsSignIn ? localOwnerId : prefs.getString(_interruptedKey);

  /// Run before mounting a new partition, and on a session change even when
  /// the same library stays mounted (e.g. a brew is in progress).
  Future<void> observeAuthState() async {
    final user = auth.currentSession?.user;
    final writes = <Future<bool>>[];
    if (sharedLibrary != null) {
      for (final db in _databases.values) {
        final scope = db.accountScope!;
        if (scope.userId != user?.id || user?.isAnonymous != false) {
          scope.invalidateSync();
        }
      }
      await sharedLibrary!.observeAccount(
        user == null || user.isAnonymous ? null : user.id,
        _rememberedOwner ?? prefs.getString(_interruptedKey),
      );
      if (currentUserId != user?.id) return;
    }
    if (user == null) {
      final departing = _departure;
      if (departing != null) {
        await ProjectSessionStorage.forgetDepartedGuest(prefs, departing);
        _observedDeparture = true;
      }
      if (needsSignIn && prefs.getString(_interruptedKey) != localOwnerId) {
        writes.add(prefs.setString(_interruptedKey, localOwnerId!));
      }
    } else if (!_observedDeparture && _departure == user.id) {
      // SDK sign-out has not finished. A token refresh must not undo intent.
      return;
    } else {
      if (_departure != null) {
        writes.add(prefs.remove(ProjectSessionStorage.explicitSignOutKey));
      }
      _observedDeparture = false;
      // A successful sign-in ends the interruption. Merely reopening the
      // offline library or receiving another null-session event does not.
      if (prefs.containsKey(_dismissedKey)) {
        writes.add(prefs.remove(_dismissedKey));
      }
      if (prefs.containsKey(ProjectSessionStorage.selectionKey) &&
          (!user.isAnonymous ||
              !ProjectSessionStorage.hasGuestLibraries(prefs))) {
        if (!await prefs.remove(ProjectSessionStorage.selectionKey)) {
          throw StateError('Could not persist library selection');
        }
        await ProjectSessionStorage.clearPreviousGuest(prefs);
        if (user.id != currentUserId) return;
      }
      if (user.isAnonymous) {
        if (_rememberedOwner != null) {
          writes.add(prefs.remove(ProjectSessionStorage.ownerKey));
        }
      } else {
        if (_rememberedOwner != user.id) {
          writes.add(prefs.setString(ProjectSessionStorage.ownerKey, user.id));
        }
        if (prefs.getString(_interruptedKey) == user.id) {
          writes.add(prefs.remove(_interruptedKey));
        }
      }
    }
    if ((await Future.wait(writes)).contains(false)) {
      throw StateError('Could not persist library selection');
    }
    // Reconnecting to an already mounted library does not rebuild the app.
    if (sharedLibrary != null &&
        user != null &&
        !user.isAnonymous &&
        currentUserId == user.id &&
        _departure == null) {
      final db = _databases[AccountDatabaseScope.userPartition(user.id)];
      if (db != null) await sharedLibrary!.resumeSync(db);
    }
    notifyListeners();
  }

  Future<void> beginExplicitSignOut() async {
    final owner = localOwnerId;
    if (owner == null) return;
    if (!await prefs.setString(
      ProjectSessionStorage.explicitSignOutKey,
      owner,
    )) {
      throw StateError('Could not persist sign-out intent');
    }
    sharedLibrary?.pause();
    _databases[AccountDatabaseScope.userPartition(owner)]?.accountScope
        ?.invalidateSync();
    _libraryNotices.remove(owner);
    _observedDeparture = false;
    if ((await Future.wait([
      prefs.remove(ProjectSessionStorage.ownerKey),
      prefs.remove(_interruptedKey),
      prefs.remove(_dismissedKey),
    ])).contains(false)) {
      throw StateError('Could not forget the active library');
    }
  }

  Future<void> cancelExplicitSignOut() async {
    if (currentUserId == null || _departure != currentUserId) return;
    await prefs.remove(ProjectSessionStorage.explicitSignOutKey);
    await observeAuthState();
  }

  AppDatabase openAccount(String userId) =>
      _open(AccountDatabaseScope.userPartition(userId), userId);

  Future<AppDatabase> openCurrent() async {
    await resumePendingLibraryRemovals();
    await observeAuthState();
    if (sharedLibrary != null) {
      final id = localOwnerId;
      final db = id == null ? _open('device', null) : openAccount(id);
      await sharedLibrary!.prepare(db);
      return db;
    }
    final user = auth.currentSession?.user;
    if (user != null) {
      if (user.isAnonymous) {
        // Auth emits the new session before the startup call returns. Wait for
        // that call to bind the offline partition before mounting the guest.
        await _anonymousStartup;
      } else {
        await _awaitSignInHandoff(user.id);
      }
      await completeOfflineSignIn(user.id);
      for (final key in prefs.getKeys().where(
        (key) => key.startsWith(_verifiedHandoffPrefix),
      )) {
        if (prefs.getString(key) != user.id) continue;
        try {
          await _restoreVerifiedGuest(
            key.substring(_verifiedHandoffPrefix.length),
            user.id,
          );
        } catch (error) {
          AppLogger.warning(
            'Could not restore verified guest data',
            errorObject: error,
          );
        }
      }
      if (currentUserId == user.id) {
        // A guest chosen from the old routes owns neither the offline
        // interval nor the other guest's rows. Keep it for the next time
        // the selector opens, including after a restart.
        if (!ProjectSessionStorage.hasGuestLibraries(prefs)) {
          await prefs.remove(_offlineKey);
        }
        await prefs.remove(_offlineSignInKey);
      }
      return openAccount(user.id);
    }
    final retained = localOwnerId;
    if (retained != null) return openAccount(retained);
    var partitionId = prefs.getString(_offlineKey);
    if (partitionId == null || _isClaimedOfflinePartition(partitionId)) {
      partitionId = 'offline:${const Uuid().v4()}';
      await prefs.setString(_offlineKey, partitionId);
    }
    return _open(partitionId, null);
  }

  /// A pending handoff makes openCurrent allocate a different guest library.
  static bool retainsOfflinePartition(SharedPreferences prefs, String id) =>
      id.startsWith('offline:') &&
      prefs.get(_offlineKey) == id &&
      !_hasOfflineHandoff(prefs, id);

  bool _isClaimedOfflinePartition(String partitionId) =>
      _hasOfflineHandoff(prefs, partitionId);

  static bool _hasOfflineHandoff(SharedPreferences prefs, String partitionId) =>
      prefs.getKeys().any(
        (key) =>
            key.startsWith(_offlineHandoffPrefix) &&
            prefs.getString(key) == partitionId,
      );

  Future<void> startAnonymousSession() => _anonymousStartup ??=
      _claimOfflinePartition().whenComplete(() => _anonymousStartup = null);

  Future<void> _claimOfflinePartition() async {
    if (localOwnerId != null || needsAccountSelection) return;
    final result = await auth.signInAnonymously();
    final user = result.user;
    // The bounded startup wait can expire while guest creation is in flight.
    // At that point the app may have opened an offline partition already.
    if (sharedLibrary != null) return;
    final offlinePartition = prefs.getString(_offlineKey);
    if (user == null ||
        !user.isAnonymous ||
        currentUserId != user.id ||
        offlinePartition == null ||
        _isClaimedOfflinePartition(offlinePartition)) {
      return;
    }

    // Only this fresh guest can recover the offline rows, including if this
    // process exits before copying finishes.
    final saved = await prefs.setString(
      '$_offlineHandoffPrefix${user.id}',
      offlinePartition,
    );
    if (!saved) throw StateError('Could not persist the offline handoff');
  }

  /// Record the exact signed-out interval before handing off to an identity
  /// provider. The marker survives a redirect or process death.
  Future<void> prepareOfflineSignIn(String? partition) async {
    if (partition == null ||
        !partition.startsWith('offline:') ||
        localOwnerId != null ||
        prefs.getString(_offlineKey) != partition) {
      return;
    }
    if (!await prefs.setString(_offlineSignInKey, partition)) {
      throw StateError('Could not record the source library for sign-in');
    }
  }

  Future<void> cancelOfflineSignIn(String? partition) async {
    if (_handoffs.isEmpty &&
        partition != null &&
        localOwnerId == null &&
        prefs.getString(_offlineSignInKey) == partition) {
      await prefs.remove(_offlineSignInKey);
    }
  }

  /// Opens the interval in which a sign-in moves the guest library into the
  /// account. Auth emits the account before the sign-in call returns, so
  /// [openCurrent] lets the account's mount wait for the interval to end
  /// rather than read the library mid-copy.
  void Function() beginSignInHandoff() {
    final handoff = Completer<void>();
    _handoffs[handoff] = currentUserId;
    return () {
      if (handoff.isCompleted) return;
      _handoffs.remove(handoff);
      handoff.complete();
    };
  }

  Future<void> _awaitSignInHandoff(String userId) async {
    final pending = [
      for (final entry in _handoffs.entries)
        if (entry.value != userId) entry.key.future,
    ];
    if (pending.isEmpty) return;
    try {
      await Future.wait(pending).timeout(NetworkTimeouts.smallSync);
    } on TimeoutException {
      AppLogger.warning(
        'A sign-in handoff did not settle in time; opening the account '
        'library without waiting for it',
      );
    }
  }

  /// Keeps [message] for [ownerId]'s tree to show: a sign-in that swapped
  /// accounts has no messenger of its own left. The tree shows it when it
  /// mounts, or now if it is mounted.
  void postLibraryNotice(String ownerId, String message) {
    if (_departure == ownerId) return;
    (_libraryNotices[ownerId] ??= []).add(message);
    notifyListeners();
  }

  /// Returns and clears the messages kept for [ownerId].
  List<String> drainLibraryNotices(String ownerId) =>
      _libraryNotices.remove(ownerId) ?? const [];

  final _pendingCopies = <String, Future<void>>{};

  /// A registered account can adopt only the offline interval in which the
  /// sign-in was initiated. This never selects a cached registered library.
  Future<void> completeOfflineSignIn(String destination) =>
      _pendingCopies.putIfAbsent(
        destination,
        () => _finishOfflineSignIn(destination).whenComplete(() {
          _pendingCopies.remove(destination);
        }),
      );

  Future<void> _finishOfflineSignIn(String destination) async {
    if (sharedLibrary != null) return;
    final partition = prefs.getString(_offlineSignInKey);
    if (currentUserId != destination) return;
    if (partition != null &&
        partition.startsWith('offline:') &&
        auth.currentSession?.user.isAnonymous == false &&
        prefs.getString(_offlineKey) == partition &&
        !_isClaimedOfflinePartition(partition)) {
      if (!await prefs.setString(
        '$_offlineHandoffPrefix$destination',
        partition,
      )) {
        throw StateError('Could not persist offline sign-in handoff');
      }
    }
    await _restoreOfflinePartition(destination);
  }

  Future<void> _restoreOfflinePartition(String guestUserId) async {
    final key = '$_offlineHandoffPrefix$guestUserId';
    final partition = prefs.getString(key);
    if (partition == null) return;
    await copyAccountData(
      source: _open(partition, null),
      destination: openAccount(guestUserId),
      sourceUserId: partition,
      destinationUserId: guestUserId,
      includePrivateRows: true,
    );
    if (prefs.getString(_offlineKey) == partition &&
        !await prefs.remove(_offlineKey)) {
      throw StateError('Could not retire the previous offline partition');
    }
    await prefs.remove(key);
  }

  AppDatabase _open(String partitionId, String? userId) =>
      _databases.putIfAbsent(
        partitionId,
        () => _databaseFactory(
          AccountDatabaseScope(
            userId: userId,
            partitionId: partitionId,
            supabaseUrl: supabaseUrl,
            supabaseKey: supabaseKey,
            currentSession: () => auth.currentSession,
            legacyImportStatus: sharedLibrary?.legacyImportStatus,
            librarySyncAllowed: sharedLibrary == null
                ? null
                : () => sharedLibrary!.allows(userId) && _departure == null,
            localPartitionIsActive: () => sharedLibrary != null
                ? localOwnerId == userId
                : userId == null
                ? localOwnerId == null &&
                      prefs.getString(_offlineKey) == partitionId
                : localOwnerId == userId,
          ),
        ),
      );

  /// Close a temporary store after completing pre-upgrade removal requests.
  Future<void> closeDatabases() async {
    for (final db in _databases.values) {
      await db.close();
      await db.accountScope?.client.dispose();
    }
    _databases.clear();
  }

  /// The old database has no owners for beans, brews or recipe preferences.
  /// Keep their original file intact and recover only explicitly owned recipes.
  Future<void> recoverLegacyRecipes(String userId) async {
    final key = 'legacyRecipesRecovered.$userId';
    if (prefs.getBool(key) == true) return;
    final legacy = _legacyDatabaseFactory();
    try {
      await copyAccountData(
        source: legacy,
        destination: openAccount(userId),
        sourceUserId: userId,
        destinationUserId: userId,
        includePrivateRows: false,
      );
      await prefs.setBool(key, true);
    } catch (error) {
      AppLogger.warning('Could not recover legacy recipes', errorObject: error);
    } finally {
      await legacy.close();
    }
  }

  /// Runs once per installation, on the first launch after the upgrade that
  /// introduced per-account databases. The old database has no owners for
  /// beans, brews or recipe preferences; a device is almost always used by one
  /// person, so all of them go to the account signed in at that moment. Later
  /// accounts on this device start empty. The old file stays intact.
  Future<void> adoptLegacyData(String userId) async {
    // Two distinct guest sessions give no proof of ownership for unscoped
    // records. The separate per-owner recipe recovery remains available.
    if (prefs.getBool(_legacyAdoptedKey) == true ||
        prefs.getBool(ProjectSessionStorage.ambiguousLegacyDataKey) == true) {
      return;
    }
    final legacy = _legacyDatabaseFactory();
    try {
      await copyAccountData(
        source: legacy,
        destination: openAccount(userId),
        sourceUserId: userId,
        destinationUserId: userId,
        includePrivateRows: true,
        keepReferencedRecipes: true,
      );
      await prefs.setBool(_legacyAdoptedKey, true);
    } catch (error) {
      AppLogger.warning('Could not adopt legacy data', errorObject: error);
    } finally {
      await legacy.close();
    }
  }

  /// Carries a fully scoped guest partition to the destination authenticated by
  /// the account migration service. The source stays intact for retry/recovery.
  Future<void> migrateVerifiedGuest(
    String sourceUserId,
    String destinationUserId,
  ) async {
    if (sharedLibrary != null || sourceUserId == destinationUserId) return;
    final pendingKey = '$_verifiedHandoffPrefix$sourceUserId';
    if (prefs.containsKey('accountDataMigrated.$sourceUserId')) return;
    final pendingDestination = prefs.getString(pendingKey);
    if (pendingDestination != null && pendingDestination != destinationUserId) {
      throw StateError('Guest handoff already belongs to another destination');
    }
    if (!await prefs.setString(pendingKey, destinationUserId)) {
      throw StateError('Could not persist the verified guest handoff');
    }
    await _restoreVerifiedGuest(sourceUserId, destinationUserId);
  }

  Future<void> _restoreVerifiedGuest(
    String sourceUserId,
    String destinationUserId,
  ) async {
    final pendingKey = '$_verifiedHandoffPrefix$sourceUserId';
    final completedKey = 'accountDataMigrated.$sourceUserId';
    if (prefs.getString(pendingKey) != destinationUserId) return;
    if (prefs.getString(completedKey) == destinationUserId) {
      await prefs.remove(pendingKey);
      return;
    }
    await recoverLegacyRecipes(sourceUserId);
    await copyAccountData(
      source: openAccount(sourceUserId),
      destination: openAccount(destinationUserId),
      sourceUserId: sourceUserId,
      destinationUserId: destinationUserId,
      includePrivateRows: true,
    );
    openAccount(destinationUserId).accountScope?.recordGuestCopy();
    if (!await prefs.setString(completedKey, destinationUserId)) {
      throw StateError('Could not persist the completed guest handoff');
    }
    await prefs.remove(pendingKey);
  }
}

/// Copy data in a single destination transaction. Recipe dependencies are
/// selected from the same source snapshot. Only a proven partition can supply
/// ownerless rows, and only its own custom recipes can be renamed.
///
/// [keepReferencedRecipes] also copies other people's private recipes that a
/// copied brew or preference points at, unchanged, so the entry keeps its
/// recipe. Recipe sync uploads only the owner's own recipes, so these stay
/// local. Used only for the one-time legacy adoption.
Future<void> copyAccountData({
  required AppDatabase source,
  required AppDatabase destination,
  required String sourceUserId,
  required String destinationUserId,
  required bool includePrivateRows,
  bool keepReferencedRecipes = false,
}) async {
  final sourceVendor = 'usr-$sourceUserId';
  final destinationVendor = 'usr-$destinationUserId';
  final isOfflineSource =
      includePrivateRows &&
      source.accountScope?.userId == null &&
      source.accountScope?.partitionId == sourceUserId &&
      sourceUserId.startsWith('offline:');
  const legacyOfflineVendor = 'usr-anonymous';
  await source.transaction(() async {
    final brews = includePrivateRows
        ? await source.select(source.userStats).get()
        : <UserStat>[];
    final beans = includePrivateRows
        ? await source.select(source.coffeeBeans).get()
        : <CoffeeBean>[];
    final preferences = includePrivateRows
        ? await source.select(source.userRecipePreferences).get()
        : <UserRecipePreference>[];
    final referencedIds = {
      ...brews.map((brew) => brew.recipeId),
      ...preferences.map((pref) => pref.recipeId),
    };
    final recipes =
        await (source.select(source.recipes)..where(
              (table) =>
                  table.vendorId.equals(sourceVendor) |
                  (isOfflineSource
                      ? table.id.like('$legacyOfflineVendor-%') &
                            (table.vendorId.isNull() |
                                table.vendorId.equals(legacyOfflineVendor))
                      : const Constant(false)) |
                  table.id.isIn(referencedIds),
            ))
            .get();
    final ids = <String, String>{};
    final recipesToCopy = <Recipe>[];
    for (final recipe in recipes) {
      final isScopedOwner =
          recipe.vendorId == sourceVendor &&
          recipe.id.startsWith('$sourceVendor-');
      final isLegacyOfflineOwner =
          isOfflineSource &&
          recipe.id.startsWith('$legacyOfflineVendor-') &&
          (recipe.vendorId == null || recipe.vendorId == legacyOfflineVendor);
      final isOwned = isScopedOwner || isLegacyOfflineOwner;
      final originalVendor = isLegacyOfflineOwner
          ? legacyOfflineVendor
          : sourceVendor;
      final keepAsReferenced =
          keepReferencedRecipes && referencedIds.contains(recipe.id);
      if (!isOwned &&
          !keepAsReferenced &&
          (!includePrivateRows ||
              (recipe.id.startsWith('usr-') && !recipe.isPublic))) {
        continue;
      }
      final newId = isOwned && sourceUserId != destinationUserId
          ? '$destinationVendor${recipe.id.substring(originalVendor.length)}'
          : recipe.id;
      ids[recipe.id] = newId;
      recipesToCopy.add(
        recipe.copyWith(
          id: newId,
          vendorId: isOwned ? Value(destinationVendor) : Value(recipe.vendorId),
          lastModified: newId == recipe.id
              ? Value(recipe.lastModified)
              : Value(DateTime.now().toUtc()),
        ),
      );
    }

    final steps = await (source.select(
      source.steps,
    )..where((table) => table.recipeId.isIn(ids.keys))).get();
    final localizations = await (source.select(
      source.recipeLocalizations,
    )..where((table) => table.recipeId.isIn(ids.keys))).get();
    final methods = await source.select(source.brewingMethods).get();
    final locales = await source.select(source.supportedLocales).get();
    // Only a proven private handoff can move keepsakes. Leave a destination
    // print frozen, but preserve a guest pin even on a duplicate.
    final guestPrints = includePrivateRows && source.accountScope != null
        ? await (source.select(
            source.recapPrints,
          )..where((p) => p.editionKey.equals(AlbumReset.key).not())).get()
        : <RecapPrint>[];

    await destination.transaction(() async {
      await destination.coffeeBeansDao.mergeCoffeeBeans(
        beans.map((row) => row.toCompanion(false)),
      );
      final progress = <String, String>{};
      // Guest prints have no account generation. A delayed handoff cannot
      // prove that they were issued after a member's reset.
      final prints =
          guestPrints.isNotEmpty &&
              await AlbumReset.generation(destination) != 0
          ? <RecapPrint>[]
          : guestPrints;
      if (prints.isNotEmpty) {
        final host =
            await (destination.select(destination.recapPrints)
                  ..where((p) => p.editionKey.equals(FigPost.hostKey)))
                .getSingleOrNull();
        progress.addAll(
          FigPost.transfer({
            for (final p in prints) p.editionKey: p.snapshot,
          }, host?.snapshot),
        );
      }
      await destination.batch((batch) {
        const mode = InsertMode.insertOrIgnore;
        for (final e in progress.entries) {
          batch.insert(
            destination.recapPrints,
            RecapPrintsCompanion.insert(editionKey: e.key, snapshot: e.value),
            mode: mode,
          );
        }
        for (final print in prints) {
          if (FigPost.marker(print.editionKey, print.snapshot)) continue;
          var row = print;
          if (print.editionKey == '2026:reservation') {
            row = print.copyWith(
              snapshot: ids[print.snapshot] ?? print.snapshot,
            );
          } else if (print.editionKey == '2024:wb.113') {
            final award = Award.decode(print.snapshot);
            if (award != null &&
                award.no == 113 &&
                award.refs.any((id) => ids[id] != null && ids[id] != id)) {
              final remapped = Award(
                award.no,
                award.at,
                award.value,
                trail: award.trail,
                refs: [for (final id in award.refs) ids[id] ?? id],
              );
              row = print.copyWith(snapshot: remapped.encode());
            }
          }
          // Acknowledgements belong to the source account only.
          batch.insert(
            destination.recapPrints,
            row.copyWith(
              cloudRevision: const Value(null),
              pinEdit: const Value(null),
            ),
            mode: mode,
          );
          if (row.pinned) {
            batch.update(
              destination.recapPrints,
              RecapPrintsCompanion(
                pinned: const Value(true),
                pinEdit: Value(const Uuid().v4()),
              ),
              where: (p) =>
                  p.editionKey.equals(row.editionKey) & p.pinned.equals(false),
            );
          }
        }
        batch.insertAll(destination.brewingMethods, methods, mode: mode);
        batch.insertAll(destination.supportedLocales, locales, mode: mode);
        batch.insertAll(destination.recipes, recipesToCopy, mode: mode);
        batch.insertAll(
          destination.steps,
          steps.map((step) => step.copyWith(recipeId: ids[step.recipeId]!)),
          mode: mode,
        );
        batch.insertAll(
          destination.recipeLocalizations,
          localizations.map(
            (loc) => loc.copyWith(recipeId: ids[loc.recipeId]!),
          ),
          mode: mode,
        );
        batch.insertAll(
          destination.userStats,
          brews
              .where((brew) => ids.containsKey(brew.recipeId))
              .map((brew) => brew.copyWith(recipeId: ids[brew.recipeId]!)),
          mode: mode,
        );
        for (final preference in preferences) {
          final id = ids[preference.recipeId];
          if (id == null) continue;
          final row = preference.copyWith(recipeId: id);
          final modified = row.lastUsed;
          final lastUsed = destination.userRecipePreferences.lastUsed;
          batch.insert(
            destination.userRecipePreferences,
            row,
            onConflict: DoUpdate(
              (_) => row,
              where: (_) => modified == null
                  ? const Constant(false)
                  : lastUsed.isNull() | lastUsed.isSmallerThanValue(modified),
            ),
          );
        }
      });
    });
  });
}
