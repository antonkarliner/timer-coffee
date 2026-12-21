import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/database/device_library_removal.dart';
import 'package:coffee_timer/database/shared_device_library.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/brewing_method_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/roaster_profile_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/recap/album_reset.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/services/auth/project_session_storage.dart';
import 'package:coffee_timer/services/authentication_service.dart';
import 'package:coffee_timer/services/data_export_service.dart';
import 'package:coffee_timer/services/library_check/preview.dart';
import 'package:coffee_timer/services/moments_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/widgets/recipe_detail/recipe_content_builder.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Documents extends PathProviderPlatform {
  _Documents(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

class _DeviceAuth extends Fake implements GoTrueClient {
  @override
  Session? currentSession;
  @override
  User? get currentUser => currentSession?.user;
}

Session _session(String id, {bool anonymous = false}) => Session(
  accessToken: 'token-for-$id',
  tokenType: 'bearer',
  user: User(
    id: id,
    isAnonymous: anonymous,
    appMetadata: {},
    userMetadata: {},
    aud: 'authenticated',
    createdAt: '',
  ),
);

Future<void> _populate(
  AppDatabase db,
  String owner, {
  bool recipeOnly = false,
}) async {
  final recipe = 'usr-$owner-brew';
  await db.batch((batch) {
    const mode = InsertMode.insertOrIgnore;
    batch.insert(
      db.brewingMethods,
      BrewingMethodsCompanion.insert(
        brewingMethodId: 'method',
        brewingMethod: 'Pour over',
      ),
      mode: mode,
    );
    batch.insert(
      db.supportedLocales,
      SupportedLocalesCompanion.insert(locale: 'en', localeName: 'English'),
      mode: mode,
    );
    batch.insert(
      db.recipes,
      RecipesCompanion.insert(
        id: recipe,
        brewingMethodId: 'method',
        coffeeAmount: 15,
        waterAmount: 225,
        waterTemp: 94,
        brewTime: 180,
        vendorId: Value('usr-$owner'),
      ),
    );
    batch.insert(
      db.steps,
      StepsCompanion.insert(
        id: 'step-$owner',
        recipeId: recipe,
        stepOrder: 1,
        description: '$owner step',
        time: '30',
        locale: 'en',
      ),
    );
    batch.insert(
      db.recipeLocalizations,
      RecipeLocalizationsCompanion.insert(
        id: 'locale-$owner',
        recipeId: recipe,
        locale: 'en',
        name: '$owner recipe',
        grindSize: 'medium',
        shortDescription: '',
      ),
    );
    if (recipeOnly) return;
    batch.insert(
      db.coffeeBeans,
      CoffeeBeansCompanion.insert(
        beansUuid: 'bean-$owner',
        roaster: 'Roaster',
        name: '$owner beans',
        origin: 'Origin',
        versionVector: '',
      ),
    );
    batch.insert(
      db.userStats,
      UserStatsCompanion.insert(
        statUuid: 'stat-$owner',
        recipeId: recipe,
        coffeeAmount: 15,
        waterAmount: 225,
        sweetnessSliderPosition: 0,
        strengthSliderPosition: 0,
        brewingMethodId: 'method',
        notes: Value('$owner notes'),
        versionVector: '',
      ),
    );
    batch.insert(
      db.userRecipePreferences,
      UserRecipePreferencesCompanion.insert(recipeId: recipe, isFavorite: true),
    );
  });
}

Future<void> _restoreSession(GoTrueClient auth, String userId, {bool anonymous = true}) async {
  final expiry = DateTime.now().add(const Duration(hours: 1));
  final claims = base64Url
      .encode(
        utf8.encode(
          jsonEncode({
            'exp': expiry.millisecondsSinceEpoch ~/ 1000,
            'sub': userId,
            'role': 'authenticated',
          }),
        ),
      )
      .replaceAll('=', '');
  await auth.recoverSession(
    jsonEncode({
      'access_token': 'test.$claims.signature',
      'expires_in': 3600,
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'user': {
        'id': userId,
        'aud': 'authenticated',
        'app_metadata': {'provider': anonymous ? 'anonymous' : 'email'},
        'user_metadata': <String, dynamic>{},
        'is_anonymous': anonymous,
        'created_at': '2026-01-01T00:00:00Z',
      },
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('3.12.0 shared library upgrade', () {
    late Directory dir;
    late SharedPreferences prefs;
    late _DeviceAuth auth;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      dir = await Directory.systemTemp.createTemp('library-upgrade');
      addTearDown(() => dir.delete(recursive: true));
      final paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Documents(dir.path);
      addTearDown(() => PathProviderPlatform.instance = paths);
      auth = _DeviceAuth();
    });

    AccountDataStore launch({bool old = false, http.Client? client}) {
      final store = AccountDataStore(
        auth: auth,
        prefs: prefs,
        supabaseUrl: 'https://account.example',
        supabaseKey: 'test-key',
        sharedLibrary: old ? null : SharedDeviceLibrary(prefs),
        databaseFactory: client == null
            ? null
            : (scope) {
                addTearDown(scope.client.dispose);
                return AppDatabase.withDefault(
                  accountScope: AccountDatabaseScope(
                    userId: scope.userId,
                    partitionId: scope.partitionId,
                    supabaseUrl: 'https://account.example',
                    supabaseKey: 'test-key',
                    currentSession: () => auth.currentSession,
                    localPartitionIsActive: () => scope.isLocalLibraryActive,
                    librarySyncAllowed: scope.librarySyncAllowed,
                    httpClient: client,
                  ),
                );
              },
      );
      addTearDown(store.closeDatabases);
      return store;
    }

    for (final choice in ['keep', 'remove', 'pending removal']) {
      test('upgrade after sign-out with $choice', () async {
        final legacy = AppDatabase.withDefault();
        await _populate(legacy, 'alice');
        await _populate(legacy, 'unclaimed', recipeOnly: true);
        await legacy.close();
        auth.currentSession = _session('alice');
        final old = launch(old: true);
        final alice = await old.openCurrent();
        await old.adoptLegacyData('alice');
        await old.recoverLegacyRecipes('alice');
        expect(await alice.select(alice.recipes).get(), hasLength(1));
        await old.beginExplicitSignOut();
        final keep = choice == 'keep';
        if (!keep) await old.prepareLibraryRemoval('alice');
        auth.currentSession = null;
        if (choice == 'remove') await old.removeLibraryFromDevice('alice');
        await old.closeDatabases();

        auth.currentSession = _session('new-guest', anonymous: true);
        final current = launch();
        final guest = await current.openCurrent();
        expect(
          (await guest.select(guest.recipes).get()).map((r) => r.id),
          unorderedEquals(['usr-unclaimed-brew', if (keep) 'usr-alice-brew']),
        );
        expect(
          await guest.select(guest.userStats).get(),
          hasLength(keep ? 1 : 0),
        );
        expect(
          await guest.select(guest.coffeeBeans).get(),
          hasLength(keep ? 1 : 0),
        );
        expect(
          await guest.select(guest.userRecipePreferences).get(),
          hasLength(keep ? 1 : 0),
        );
        auth.currentSession = _session('bob');
        final bob = await current.openCurrent();
        expect(current.needsLibraryTransfer, isFalse);
        expect(bob.accountScope!.syncUser?.id, 'bob');
        expect(
          await bob.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
      });
    }

    test('a completed guest handoff cannot undo local removal', () async {
      final old = launch(old: true);
      auth.currentSession = _session('guest', anonymous: true);
      await _populate(await old.openCurrent(), 'guest');
      auth.currentSession = _session('alice');
      await old.migrateVerifiedGuest('guest', 'alice');
      await old.openCurrent();
      await old.beginExplicitSignOut();
      await old.prepareLibraryRemoval('alice');
      auth.currentSession = null;
      await old.resumePendingLibraryRemovals();
      await old.closeDatabases();
      final db = await launch().openCurrent();
      expect(await db.select(db.recipes).get(), isEmpty);
      expect(await db.select(db.userStats).get(), isEmpty);
      expect(await db.select(db.coffeeBeans).get(), isEmpty);
    });

    for (final state in [
      'unclaimed',
      'active',
      'pending handoff',
      'pending sign-in',
    ]) {
      test('after removal the $state offline file stays on disk', () async {
        final old = launch(old: true);
        final offline = await old.openCurrent();
        final partition = offline.accountScope!.partitionId;
        final name = offline.accountScope!.databaseName;
        await _populate(offline, 'anonymous');
        await old.prepareOfflineSignIn(partition);
        auth.currentSession = _session('alice');
        final alice = await old.openCurrent();
        expect(await alice.select(alice.userStats).get(), hasLength(1));
        await old.beginExplicitSignOut();
        await old.prepareLibraryRemoval('alice');
        auth.currentSession = null;
        await old.resumePendingLibraryRemovals();
        await old.closeDatabases();
        final key = switch (state) {
          'active' => 'accountDataGuestPartition',
          'pending handoff' => 'accountDataGuestHandoff.next',
          'pending sign-in' => 'accountOfflineSignIn',
          _ => null,
        };
        if (key != null) await prefs.setString(key, partition);
        final file = File('${dir.path}/$name');
        final original = await file.readAsBytes();
        for (var attempt = 0; attempt < 2; attempt++) {
          final store = launch();
          final db = await store.openCurrent();
          final expected = key == null ? 0 : 1;
          expect(await db.select(db.recipes).get(), hasLength(expected));
          expect(await db.select(db.userStats).get(), hasLength(expected));
          expect(await db.select(db.coffeeBeans).get(), hasLength(expected));
          await store.closeDatabases();
        }
        expect(file.existsSync(), isTrue);
        if (key == null) {
          expect(await file.readAsBytes(), orderedEquals(original));
        }
      });
    }

    for (final edited in [false, true]) {
      test(
        'offline handoff keeps the member copy once, edited: $edited',
        () async {
          final old = launch(old: true);
          final offline = await old.openCurrent();
          await _populate(offline, 'anonymous');
          await old.prepareOfflineSignIn(offline.accountScope!.partitionId);
          auth.currentSession = _session('alice');
          final member = await old.openCurrent();
          if (edited) {
            await member.customStatement(
              "UPDATE steps SET id='new', description='edited'",
            );
            await member.customStatement(
              "UPDATE recipe_localizations SET id='new'",
            );
          }
          await old.closeDatabases();
          final db = await launch().openCurrent();
          expect(
            (await db.select(db.recipes).getSingle()).id,
            'usr-alice-brew',
          );
          expect(
            (await db.select(db.steps).getSingle()).description,
            edited ? 'edited' : 'anonymous step',
          );
          expect(
            (await db.select(db.userStats).getSingle()).recipeId,
            'usr-alice-brew',
          );
          expect(
            (await db.select(db.userRecipePreferences).getSingle()).recipeId,
            'usr-alice-brew',
          );
        },
      );
    }

    test(
      'losing an import marker after rebinding cannot duplicate a recipe',
      () async {
        final legacy = AppDatabase.withDefault();
        await _populate(legacy, 'anonymous', recipeOnly: true);
        await legacy.close();
        auth.currentSession = _session('alice');
        final store = launch();
        await store.openCurrent();
        await store.closeDatabases();
        await prefs.remove('deviceLibraryImported.db.sqlite');
        final db = await launch().openCurrent();
        expect((await db.select(db.recipes).getSingle()).id, 'usr-alice-brew');
        expect(
          db.accountScope!.legacyImportStatus!(),
          LegacyImportStatus.completed,
        );
      },
    );

    test(
      'reset generations follow the member through guest upgrade and transfers',
      () async {
        final old = launch(old: true);
        for (final (owner, generation) in [('alice', 3), ('bob', 7)]) {
          await old.openAccount(owner).customStatement(
            "INSERT INTO recap_prints(edition_key,snapshot,cloud_revision) VALUES ('sync:reset','done',?)",
            [generation],
          );
        }
        await old.closeDatabases();
        final store = launch();
        expect(await AlbumReset.generation(await store.openCurrent()), 0);
        for (final (owner, generation) in [
          ('alice', 3),
          ('bob', 7),
          ('carol', 0),
          ('alice', 3),
        ]) {
          auth.currentSession = _session(owner);
          final db = await store.openCurrent();
          if (store.needsLibraryTransfer) {
            await store.confirmLibraryTransfer(owner);
          }
          expect(await AlbumReset.generation(db), generation);
        }
      },
    );

    for (final destination in ['alice', 'bob']) {
      test(
        'late bag and favorite replies after removal and login as $destination',
        () async {
          final waiting = Completer<void>();
          final release = Completer<void>();
          var held = 0;
          final store = launch(
            client: MockClient((req) async {
              final bag = req.url.path.endsWith('user_coffee_beans');
              final metadata =
                  bag && !req.url.queryParameters.containsKey('beans_uuid');
              if (!metadata) {
                if (++held == 2) waiting.complete();
                await release.future;
              }
              return http.Response(
                jsonEncode([
                  if (bag)
                    {
                      'beans_uuid': 'alice-private',
                      'version_vector': '',
                      'is_deleted': false,
                      if (!metadata) 'name': 'Alice',
                    }
                  else
                    {
                      'recipe_id': '101',
                      'is_favorite': true,
                      'custom_coffee_amount': 29,
                    },
                ]),
                200,
                request: req,
                headers: {'content-type': 'application/json'},
              );
            }),
          );
          auth.currentSession = _session('alice');
          final db = await store.openCurrent();
          await db.customStatement(
            "INSERT INTO brewing_methods VALUES('m','V60')",
          );
          await db.customStatement(
            "INSERT INTO recipes(id,brewing_method_id,coffee_amount,water_amount,water_temp,brew_time) VALUES('101','m',15,250,93,180)",
          );
          final provider = DatabaseProvider(db);
          final downloads = Future.wait([
            CoffeeBeansProvider(db, provider).syncNewCoffeeBeans(),
            provider.reconcileUserPreferences(),
          ]);
          await waiting.future.timeout(const Duration(seconds: 5));
          await store.beginExplicitSignOut();
          await store.prepareLibraryRemoval('alice');
          auth.currentSession = null;
          await store.openCurrent();
          auth.currentSession = _session(destination);
          final next = await store.openCurrent();
          if (store.needsLibraryTransfer) {
            await store.confirmLibraryTransfer(destination);
          }
          expect(next.accountScope!.syncUser?.id, destination);
          release.complete();
          await downloads;
          expect(await next.select(next.coffeeBeans).get(), isEmpty);
          expect(await next.select(next.userRecipePreferences).get(), isEmpty);
        },
      );
    }
  });

  for (final guest in [true, false]) {
    test(
      'manual recovery follows a failed legacy import (guest: $guest)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final dir = await Directory.systemTemp.createTemp('manual-recovery');
        addTearDown(() => dir.delete(recursive: true));
        final paths = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _Documents(dir.path);
        addTearDown(() => PathProviderPlatform.instance = paths);
        final auth = _DeviceAuth()
          ..currentSession = _session('member', anonymous: guest);
        Future<AppDatabase> launch() async {
          final store = AccountDataStore(
            auth: auth,
            prefs: prefs,
            supabaseUrl: 'https://account.example',
            supabaseKey: 'test-key',
            sharedLibrary: SharedDeviceLibrary(prefs),
          );
          addTearDown(store.closeDatabases);
          return store.openCurrent();
        }

        final file = File('${dir.path}/db.sqlite');
        final legacy = AppDatabase(NativeDatabase(file));
        await _populate(legacy, 'member');
        // The invalid brew rolls back the automatic copy. The manual plan
        // should still be able to rescue the independent recipe and bag.
        await legacy.customStatement('PRAGMA foreign_keys=OFF');
        await legacy.customStatement(
          "UPDATE user_stats SET recipe_id='missing'",
        );
        await legacy.close();
        final db = await launch();
        final scope = db.accountScope!;
        expect(scope.legacyImportStatus!(), LegacyImportStatus.failed);
        expect(await db.select(db.recipes).get(), isEmpty);
        final preview = await previewAccountRecovery(scope, guest, 'member');
        expect(preview.text, contains('Ready to add: custom recipes: 1'));
        expect(
          preview.text,
          contains('Held for review among legacy-only records: brews: 1'),
        );
        final token = preview.token!;
        final backups = Directory('${dir.path}/recovery-backups');
        expect(backups.existsSync(), isFalse);
        // A call without evidence of failure must remain read-only.
        final unverified = runGuestRecovery(
          dir,
          scope.databaseName,
          'member',
          restoreToken: token,
        );
        expect(unverified.token, isNull);
        expect(unverified.applied, isFalse);
        expect(backups.existsSync(), isFalse);
        final result = await previewAccountRecovery(
          scope,
          guest,
          'member',
          restoreToken: token,
        );
        expect(result.applied, isTrue);
        expect(await db.select(db.recipes).get(), hasLength(1));
        expect(await db.select(db.coffeeBeans).get(), hasLength(1));
        expect(await db.select(db.userStats).get(), isEmpty);
        expect(backups.listSync(), hasLength(1));

        final repaired = AppDatabase(NativeDatabase(file));
        await repaired.customStatement(
          "UPDATE user_stats SET recipe_id='usr-member-brew'",
        );
        await repaired.close();
        final retry = await launch();
        expect(await retry.select(retry.userStats).get(), hasLength(1));
        expect(
          retry.accountScope!.legacyImportStatus!(),
          LegacyImportStatus.completed,
        );
        // Simulate removing local records after a successful retry. The old
        // file still has data, but the report must not offer to copy it again.
        await retry.delete(retry.userStats).go();
        await retry.delete(retry.recipes).go();
        await retry.delete(retry.coffeeBeans).go();
        for (final oldToken in [null, token]) {
          final report = await previewAccountRecovery(
            scope,
            guest,
            'member',
            restoreToken: oldToken,
          );
          expect(report.text, contains('Automatic legacy import completed'));
          expect(
            report.text,
            contains('Matching active recipe titles: legacy 1'),
          );
          expect(report.token, isNull);
          expect(report.applied, isFalse);
        }
        expect(await retry.select(retry.recipes).get(), isEmpty);
        expect(backups.listSync(), hasLength(1));
      },
    );
  }

  test('an existing account upgrades and reconnects without a transfer', () async {
    SharedPreferences.setMockInitialValues({
      ProjectSessionStorage.ownerKey: 'existing',
    });
    final prefs = await SharedPreferences.getInstance();
    final dir = await Directory.systemTemp.createTemp('upgrade-library');
    addTearDown(() => dir.delete(recursive: true));
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Documents(dir.path);
    addTearDown(() => PathProviderPlatform.instance = paths);
    final legacy = AppDatabase(NativeDatabase(File('${dir.path}/db.sqlite')));
    await _populate(legacy, 'anonymous');
    await legacy.close();
    final auth = _DeviceAuth()..currentSession = _session('existing');
    final store = AccountDataStore(
      auth: auth,
      prefs: prefs,
      supabaseUrl: 'https://account.example',
      supabaseKey: 'test-key',
      sharedLibrary: SharedDeviceLibrary(prefs),
    );
    addTearDown(store.closeDatabases);
    final db = await store.openCurrent();
    expect(store.needsLibraryTransfer, isFalse);
    expect(db.accountScope!.syncUser?.id, 'existing');
    expect((await db.select(db.recipes).getSingle()).vendorId, 'usr-existing');
    auth.currentSession = null;
    await store.observeAuthState();
    expect(db.accountScope!.syncUser, isNull);
    auth.currentSession = _session('existing');
    await store.observeAuthState();
    expect(db.accountScope!.syncUser?.id, 'existing');
    expect(store.needsLibraryTransfer, isFalse);
    auth.currentSession = _session('different');
    final switched = await store.openCurrent();
    expect(store.needsLibraryTransfer, isTrue);
    expect(switched.accountScope!.syncUser, isNull);
    expect(db.accountScope!.syncUser, isNull);
    expect((await switched.select(switched.recipes).getSingle()).vendorId,
        'usr-existing');
  });

  test(
    'a shared library syncs automatically and prompts on account switches',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final dir = await Directory.systemTemp.createTemp('shared-library');
      addTearDown(() => dir.delete(recursive: true));
      final paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Documents(dir.path);
      addTearDown(() => PathProviderPlatform.instance = paths);
      final auth = _DeviceAuth();
      final requests = <http.Request>[];
      AppDatabase monitored(AccountDatabaseScope scope) {
        addTearDown(scope.client.dispose);
        final monitoredScope = AccountDatabaseScope(
          userId: scope.userId,
          partitionId: scope.partitionId,
          supabaseUrl: 'https://account.example',
          supabaseKey: 'test-key',
          currentSession: () => auth.currentSession,
          localPartitionIsActive: () => scope.isLocalLibraryActive,
          librarySyncAllowed: scope.librarySyncAllowed,
          httpClient: MockClient((req) async {
            requests.add(req);
            return http.Response(
              req.url.path.endsWith('/save_recipe_revision') ? 'true' : '[]',
              200,
              headers: {'content-type': 'application/json'},
              request: req,
            );
          }),
        );
        return AppDatabase.withDefault(accountScope: monitoredScope);
      }

      AccountDataStore create() => AccountDataStore(
        auth: auth,
        prefs: prefs,
        supabaseUrl: 'https://account.example',
        supabaseKey: 'test-key',
        sharedLibrary: SharedDeviceLibrary(prefs),
        databaseFactory: monitored,
      );
      for (final (name, author) in [
        ('db.sqlite', 'legacy'),
        (AccountDatabaseScope.databaseNameFor('user:lost'), 'lost'),
        (AccountDatabaseScope.databaseNameFor('offline:old'), 'anonymous'),
      ]) {
        final old = AppDatabase(NativeDatabase(File('${dir.path}/$name')));
        await _populate(old, author);
        await old.close();
      }
      final store = create();
      final offline = await store.openCurrent();
      expect(await offline.select(offline.recipes).get(), hasLength(3));
      expect(offline.accountScope!.syncUser, isNull);
      auth.currentSession = _session('guest', anonymous: true);
      final anonymous = await store.openCurrent();
      expect(offline.accountScope!.isLocalLibraryActive, isFalse);
      expect(anonymous.accountScope!.syncUser, isNull);
      expect(store.needsLibraryTransfer, isFalse);
      auth.currentSession = _session('alice');
      final alice = await store.openCurrent();
      expect(await alice.select(alice.userStats).get(), hasLength(3));
      final bags = CoffeeBeansProvider(alice, DatabaseProvider(alice));
      expect(store.needsLibraryTransfer, isFalse);
      expect(alice.accountScope!.syncUser?.id, 'alice');
      final ids = (await alice.select(alice.recipes).get())
          .map((r) => r.id)
          .toSet();
      expect(ids, hasLength(3));
      await DatabaseProvider(alice).syncUserRecipes('alice');
      final uploads = requests.where(
        (r) => r.url.path.endsWith('/save_recipe_revision'),
      );
      expect(
        uploads.map((r) => jsonDecode(r.body)['p_snapshot']['recipe']['id']),
        unorderedEquals(ids),
      );
      expect(
        uploads.every(
          (r) => r.headers['Authorization'] == 'Bearer token-for-alice',
        ),
        isTrue,
      );
      expect(ids.every((id) => id.startsWith('usr-alice-')), isTrue);
      await DatabaseProvider(alice).reconcileUserPreferences();
      await bags.syncNewCoffeeBeans();
      await UserStatProvider(alice, bags).syncNewUserStats();
      for (final table in [
        'user_recipe_preferences',
        'user_coffee_beans',
        'user_stats',
      ]) {
        final post = requests.singleWhere(
          (r) => r.method == 'POST' && r.url.path.endsWith('/$table'),
        );
        expect(post.headers['Authorization'], 'Bearer token-for-alice');
        final rows = jsonDecode(post.body) as List;
        expect(rows, hasLength(3));
        expect(rows.map((r) => r['user_id']), everyElement('alice'));
        if (table != 'user_coffee_beans') {
          expect(rows.map((r) => r['recipe_id']), unorderedEquals(ids));
        }
      }
      expect(
        (await alice.select(alice.userStats).get()).map((b) => b.recipeId),
        unorderedEquals(ids),
      );
      expect(
        (await alice.select(alice.steps).get()).map((s) => s.recipeId),
        unorderedEquals(ids),
      );
      expect(
        (await alice.select(alice.recipeLocalizations).get()).map(
          (l) => l.recipeId,
        ),
        unorderedEquals(ids),
      );
      expect(
        (await alice.select(alice.userRecipePreferences).get()).map(
          (p) => p.recipeId,
        ),
        unorderedEquals(ids),
      );
      expect(
        await alice.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );
      await store.closeDatabases();

      var restarted = create();
      final restored = await restarted.openCurrent();
      expect(restored.accountScope!.syncUser?.id, 'alice');
      expect(await restored.select(restored.recipes).get(), hasLength(3));
      await restarted.beginExplicitSignOut();
      auth.currentSession = null;
      final guest = await restarted.openCurrent();
      expect(await guest.select(guest.coffeeBeans).get(), hasLength(3));
      expect(await guest.select(guest.recipes).get(), hasLength(3));
      await _populate(guest, 'anonymous', recipeOnly: true);
      auth.currentSession = _session('alice');
      final returning = await restarted.openCurrent();
      expect(returning.accountScope!.syncUser?.id, 'alice');
      expect(restarted.needsLibraryTransfer, isFalse);
      expect(
        (await returning.select(returning.recipes).get()).map((r) => r.vendorId),
        everyElement('usr-alice'),
      );
      await restarted.beginExplicitSignOut();
      auth.currentSession = _session('new-guest', anonymous: true);
      await restarted.openCurrent();
      auth.currentSession = _session('bob');
      var bob = await restarted.openCurrent();
      expect(restarted.needsLibraryTransfer, isTrue);
      expect(bob.accountScope!.syncUser, isNull);
      expect(restored.accountScope!.syncUser, isNull);
      await restarted.closeDatabases();
      restarted = create();
      bob = await restarted.openCurrent();
      expect(restarted.needsLibraryTransfer, isTrue);
      expect(await bob.select(bob.userStats).get(), hasLength(3));
      expect(bob.accountScope!.syncUser, isNull);
      requests.clear();
      expect(await restarted.unconfirmedLibraryRecords('bob'), isNull);
      await DatabaseProvider(bob).syncUserRecipes('bob');
      await DatabaseProvider(bob).reconcileUserPreferences();
      final pausedBags = CoffeeBeansProvider(bob, DatabaseProvider(bob));
      await pausedBags.syncNewCoffeeBeans();
      await UserStatProvider(bob, pausedBags).syncNewUserStats();
      expect(requests, isEmpty);
      await expectLater(
        restarted.confirmLibraryTransfer('alice'),
        throwsStateError,
      );
      expect(bob.accountScope!.syncUser, isNull);
      await restarted.confirmLibraryTransfer('bob');
      expect(bob.accountScope!.syncUser?.id, 'bob');
      final export = await DataExportService(database: bob).buildLocalDump();
      expect(export['customRecipes'], hasLength(4));
      expect(export['recipeSteps'], hasLength(4));
      await restarted.beginExplicitSignOut();
      await restarted.prepareLibraryRemoval('bob');
      auth.currentSession = null;
      final cleared = await restarted.openCurrent();
      expect(await cleared.select(cleared.recipes).get(), isEmpty);
      await restarted.closeDatabases();
      final finalStore = create();
      final afterRemoval = await finalStore.openCurrent();
      expect(await afterRemoval.select(afterRemoval.recipes).get(), isEmpty);
      await finalStore.closeDatabases();
    },
  );

  group('Last Recipe after legacy adoption', () {
    const url = 'https://account.example';
    const recipeId = 'usr-author-brew';
    late SharedPreferences prefs;
    late AccountDataStore store;
    late List<http.Request> requests;
    var shared = false;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: url,
        anonKey: 'test-key',
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(Supabase.instance.dispose);
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      final dir = await Directory.systemTemp.createTemp('recent-recipe');
      addTearDown(() => dir.delete(recursive: true));
      AppDatabase openLegacy() =>
          AppDatabase(NativeDatabase(File('${dir.path}/db.sqlite')));
      final legacy = openLegacy();
      await _populate(legacy, 'author');
      await legacy
          .update(legacy.userRecipePreferences)
          .write(
            UserRecipePreferencesCompanion(lastUsed: Value(DateTime.utc(2026))),
          );
      await legacy.close();

      requests = [];
      shared = false;
      final auth = Supabase.instance.client.auth;
      store = AccountDataStore(
        auth: auth,
        prefs: prefs,
        supabaseUrl: url,
        supabaseKey: 'test-key',
        legacyDatabaseFactory: openLegacy,
        databaseFactory: (scope) {
          addTearDown(scope.client.dispose);
          final testScope = AccountDatabaseScope(
            userId: scope.userId,
            partitionId: scope.partitionId,
            supabaseUrl: url,
            supabaseKey: 'test-key',
            currentSession: () => auth.currentSession,
            localPartitionIsActive: () => scope.isLocalLibraryActive,
            librarySyncAllowed: shared ? () => false : null,
            httpClient: MockClient((request) async {
              requests.add(request);
              return http.Response(
                '[]',
                200,
                headers: {'content-type': 'application/json'},
                request: request,
              );
            }),
          );
          addTearDown(testScope.client.dispose);
          final db = AppDatabase(
            NativeDatabase.memory(),
            accountScope: testScope,
          );
          addTearDown(db.close);
          return db;
        },
      );
    });

    Future<void> openShortcut(WidgetTester tester, String userId, {bool pauseSync = false}) async {
      late AppDatabase db;
      await tester.runAsync(() async {
        await _restoreSession(Supabase.instance.client.auth, userId, anonymous: !pauseSync);
        db = await store.openCurrent();
        await store.adoptLegacyData(userId);
        await store.recoverLegacyRecipes(userId);
        if (pauseSync) {
          // A signedOut event without the user's deliberate sign-out intent.
          await Supabase.instance.client.auth.signOut();
          expect(await store.openCurrent(), same(db));
        }
      });
      final row = await db.select(db.recipes).getSingle();
      expect(row.vendorId, 'usr-author');
      expect(row.isPublic, isFalse);
      expect((await db.select(db.userStats).getSingle()).recipeId, recipeId);
      expect(
        (await db.select(db.steps).getSingle()).description,
        'author step',
      );

      final databaseProvider = DatabaseProvider(db);
      final recipes = RecipeProvider(
        const Locale('en'),
        [],
        db,
        databaseProvider,
      );
      await recipes.ensureDataReady();
      final router = _RecentRecipeRouter();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            Provider<DatabaseProvider>.value(value: databaseProvider),
            ChangeNotifierProvider<RecipeProvider>(create: (_) => recipes),
            Provider<List<BrewingMethodModel>>.value(value: const []),
            ChangeNotifierProvider(create: (_) => OnboardingService(prefs)),
            ChangeNotifierProvider(
              create: (_) =>
                  MomentsService(prefs: prefs, database: db)
                    ..testNowOverride = DateTime(2026, 11, 1),
            ),
            ChangeNotifierProvider(
              create: (_) => CoffeeBeansProvider(db, databaseProvider),
            ),
            ChangeNotifierProvider(create: (_) => RoasterProfileProvider()),
          ],
          child: MaterialApp.router(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (_, child) => Scaffold(body: child),
            routerConfig: router.config(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final shortcut = find.bySemanticsIdentifier('lastRecipe_$recipeId');
      expect(
        find.descendant(
          of: shortcut,
          matching: find.textContaining('author recipe'),
        ),
        findsOneWidget,
      );
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(router.current.name, RecipeDetailRoute.name);
    }

    testWidgets('another owner’s private recipe requires a public snapshot', (
      tester,
    ) async {
      await openShortcut(tester, 'guest');
      expect(requests.single.method, 'GET');
      expect(requests.single.url.path, '/rest/v1/user_recipes');
      expect(
        requests.single.url.queryParameters,
        containsPair('id', 'eq.$recipeId'),
      );
      expect(
        requests.single.url.queryParameters,
        containsPair('ispublic', 'eq.true'),
      );
      expect(
        find.text('Recipe not found in the cloud or is not public.'),
        findsOneWidget,
      );
      expect(find.byType(RecipeContentBuilder), findsNothing);

      // If the original account returns later, its per-owner recovery can
      // still read the preserved legacy file. It does not inherit the diary.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await _restoreSession(Supabase.instance.client.auth, 'author');
        final author = await store.openCurrent();
        await store.adoptLegacyData('author');
        await store.recoverLegacyRecipes('author');
        expect((await author.select(author.recipes).getSingle()).id, recipeId);
        expect(
          (await author.select(author.steps).getSingle()).description,
          'author step',
        );
        expect(await author.select(author.userStats).get(), isEmpty);
        expect(
          await author.select(author.userRecipePreferences).get(),
          isEmpty,
        );
      });
    });

    testWidgets(
      'shared library opens a previous private recipe from Recents without a cloud lookup',
      (tester) async {
        shared = true;
        await openShortcut(tester, 'guest');
        final detail = tester.widget<RecipeContentBuilder>(
          find.byType(RecipeContentBuilder),
        );
        expect(detail.recipe.name, 'author recipe');
        expect(detail.recipe.steps.single.description, 'author step');
        expect(requests, isEmpty);
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets('the returning owner opens Recents while sync is paused', (tester) async {
      await openShortcut(tester, 'author', pauseSync: true);
      final content = tester.widget<RecipeContentBuilder>(find.byType(RecipeContentBuilder));
      expect(content.recipe.name, 'author recipe');
      expect(requests, isEmpty);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('the original owner opens the private recipe locally', (
      tester,
    ) async {
      await openShortcut(tester, 'author');
      final detail = tester.widget<RecipeContentBuilder>(
        find.byType(RecipeContentBuilder),
      );
      expect(detail.recipe.name, 'author recipe');
      expect(detail.recipe.steps.single.description, 'author step');
      expect(requests, isEmpty);
      await tester.pump(
        const Duration(seconds: 3),
      ); // BeanSelectionRow fallback.
    });
  });

  test('a late anonymous sign-in restores the offline partition it created', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final signup = Completer<http.Response>();
    final auth = GoTrueClient(
      url: 'https://account.example/auth/v1',
      autoRefreshToken: false,
      httpClient: MockClient((request) => signup.future),
    );
    final scopes = <AccountDatabaseScope>[];
    final databases = <AppDatabase>[];
    final store = AccountDataStore(
      auth: auth,
      prefs: prefs,
      supabaseUrl: 'https://account.example',
      supabaseKey: 'anon-key',
      databaseFactory: (scope) {
        scopes.add(scope);
        final database = AppDatabase(
          NativeDatabase.memory(),
          accountScope: scope,
        );
        databases.add(database);
        return database;
      },
    );
    addTearDown(() async {
      auth.dispose();
      for (final db in databases) {
        await db.close();
      }
      for (final scope in scopes) {
        await scope.client.dispose();
      }
    });

    final startup = store.startAnonymousSession();
    final offline = await store.openCurrent();
    await _populate(offline, 'anonymous');
    await (offline.update(offline.recipes)
          ..where((recipe) => recipe.id.equals('usr-anonymous-brew')))
        .write(const RecipesCompanion(vendorId: Value(null)));
    await _populate(offline, 'different-owner', recipeOnly: true);

    final mountedGuest = Completer<AppDatabase>();
    final subscription = auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.signedIn) {
        mountedGuest.complete(store.openCurrent());
      }
    });
    addTearDown(subscription.cancel);
    const guestId = 'd7252b03-4f3b-4938-aeec-5d050287a732';
    signup.complete(http.Response(jsonEncode({
      'access_token': 'fixture-access-token',
      'token_type': 'bearer',
      'refresh_token': 'fixture-refresh-token',
      'expires_in': 3600,
      'user': {
        'id': guestId,
        'aud': 'authenticated',
        'app_metadata': {'provider': 'anonymous'},
        'user_metadata': <String, dynamic>{},
        'is_anonymous': true,
        'created_at': '2026-01-01T00:00:00Z',
      },
    }), 200, headers: {'content-type': 'application/json'}));
    await startup;

    final guest = await mountedGuest.future;
    expect(guest.accountScope?.userId, guestId);
    final recipe = await guest.select(guest.recipes).getSingle();
    expect(recipe.id, 'usr-$guestId-brew');
    expect(recipe.vendorId, 'usr-$guestId');
    expect((await guest.select(guest.userStats).getSingle()).recipeId, recipe.id);
    expect(
      (await guest.select(guest.userRecipePreferences).getSingle()).recipeId,
      recipe.id,
    );
    expect(await guest.select(guest.coffeeBeans).get(), hasLength(1));
    expect(await offline.select(offline.recipes).get(), hasLength(2));
  });

  test('a new account sees and syncs only its own rows', () async {
    Session? active = _session('alice');
    final requests = <http.Request>[];

    AppDatabase partition(String id) {
      final scope = AccountDatabaseScope(
        userId: id,
        partitionId: 'user:$id',
        supabaseUrl: 'https://example.test',
        supabaseKey: 'test-key',
        currentSession: () => active,
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final database = AppDatabase(
        NativeDatabase.memory(),
        accountScope: scope,
      );
      addTearDown(scope.client.dispose);
      addTearDown(database.close);
      return database;
    }

    final alice = partition('alice');
    final bob = partition('bob');
    await _populate(alice, 'alice');
    await _populate(bob, 'bob');
    // A cached recipe from a different owner also has no place in an export.
    await _populate(bob, 'carol', recipeOnly: true);

    final aliceExport = DataExportService(database: alice);
    final bobExport = DataExportService(database: bob);
    expect(
      alice.accountScope!.databaseName,
      isNot(bob.accountScope!.databaseName),
    );
    await aliceExport.requestCode('owner@example.com');
    expect(requests.single.headers['authorization'], 'Bearer token-for-alice');
    requests.clear();

    final staleExport = aliceExport.confirmAndSend('123456');
    active = _session('bob');
    expect(await staleExport, isA<DataExportExpiredOrNoRequest>());
    expect(requests, isEmpty);
    expect((await bob.userStatsDao.fetchAllStats()).single.notes, 'bob notes');

    final preferences = DatabaseProvider(bob);
    final beans = CoffeeBeansProvider(bob, preferences);
    final brews = UserStatProvider(bob, beans);
    await preferences.uploadUserPreferencesToSupabase();
    await beans.batchUploadCoffeeBeans();
    await brews.batchUploadUserStats();
    expect(await bobExport.confirmAndSend('123456'), isA<DataExportSuccess>());
    expect(requests, hasLength(4));
    for (final request in requests) {
      expect(request.headers['authorization'], 'Bearer token-for-bob');
      expect(request.body, isNot(contains('alice')));
      expect(request.body, isNot(contains('carol')));
    }
    final payload = jsonDecode(requests.last.body) as Map;
    final dump = payload['localData'] as Map;
    expect(dump['brews'].single['notes'], 'bob notes');
    expect(dump['beans'].single['name'], 'bob beans');
    expect(dump['customRecipes'].single['id'], 'usr-bob-brew');
    expect(dump['recipeSteps'].single['description'], 'bob step');
    expect(dump['recipeLocalizations'].single['name'], 'bob recipe');

    // An already-created database request also cannot obtain Bob's token.
    await expectLater(
      alice.accountScope!.client.from('user_stats').select(),
      throwsA(isA<StateError>()),
    );
    expect(requests, hasLength(4));

    active = _session('alice');
    expect(
      (await alice.userStatsDao.fetchAllStats()).single.notes,
      'alice notes',
    );
    expect(
      await aliceExport.confirmAndSend('123456'),
      isA<DataExportSuccess>(),
    );
    expect(requests.last.headers['authorization'], 'Bearer token-for-alice');
  });

  test(
    'legacy recovery retains unknown ownership offline and copies exact-owner recipes',
    () async {
      final legacy = AppDatabase(NativeDatabase.memory());
      final current = AppDatabase(NativeDatabase.memory());
      addTearDown(legacy.close);
      addTearDown(current.close);
      await _populate(legacy, 'owner');
      await _populate(legacy, 'different-owner');

      await copyAccountData(
        source: legacy,
        destination: current,
        sourceUserId: 'owner',
        destinationUserId: 'owner',
        includePrivateRows: false,
      );

      expect(
        (await current.select(current.recipes).get()).single.id,
        'usr-owner-brew',
      );
      expect(
        (await current.select(current.steps).get()).single.description,
        'owner step',
      );
      expect(await current.select(current.userStats).get(), isEmpty);
      expect(await current.select(current.coffeeBeans).get(), isEmpty);
      expect(
        await current.select(current.userRecipePreferences).get(),
        isEmpty,
      );
      expect(await legacy.select(legacy.userStats).get(), hasLength(2));
    },
  );

  for (final partial in [false, true]) {
    test(
      'guest libraries exclude offline brews and unowned legacy rows (partial cleanup: $partial)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final dir = await Directory.systemTemp.createTemp('guest-selection');
        addTearDown(() => dir.delete(recursive: true));
        const url = 'https://project.example';
        AppDatabase legacy() =>
            AppDatabase(NativeDatabase(File('${dir.path}/db.sqlite')));
        final seed = legacy();
        await _populate(seed, 'direct');
        await _populate(seed, 'proxy');
        await seed.close();
        GoTrueClient client() {
          final auth = GoTrueClient(
            url: '$url/auth/v1',
            autoRefreshToken: false,
            httpClient: MockClient(
              (_) async => throw StateError('Unexpected request'),
            ),
          );
          addTearDown(auth.dispose);
          return auth;
        }

        final old = client();
        for (final (host, id) in [('project', 'direct'), ('api', 'proxy')]) {
          await _restoreSession(old, id);
          await prefs.setString(
            'sb-$host-auth-token',
            jsonEncode(old.currentSession),
          );
        }
        if (partial) {
          await prefs.setBool(
            'accountSessionStorageMigrated.project.example',
            true,
          );
          await prefs.setBool(ProjectSessionStorage.selectionKey, true);
          await prefs.remove('sb-project-auth-token');
        }
        final databases = <AppDatabase>[];
        Future<void> closeDatabases() async {
          for (final db in databases) {
            await db.close();
          }
          databases.clear();
        }

        addTearDown(closeDatabases);
        late LocalStorage storage;
        Future<AccountDataStore> launch() async {
          await closeDatabases();
          await prefs.reload();
          storage = await ProjectSessionStorage.prepare(
            directUrl: url,
            proxyUrl: 'https://api.example',
            prefs: prefs,
          );
          final auth = client();
          final raw = await storage.accessToken();
          if (raw != null) await auth.recoverSession(raw);
          return AccountDataStore(
            auth: auth,
            prefs: prefs,
            supabaseUrl: url,
            supabaseKey: 'fixture',
            legacyDatabaseFactory: legacy,
            databaseFactory: (scope) {
              addTearDown(scope.client.dispose);
              final db = AppDatabase(
                NativeDatabase(File('${dir.path}/${scope.databaseName}')),
                accountScope: scope,
              );
              databases.add(db);
              return db;
            },
          );
        }

        var store = await launch();
        Future<bool> choose(GuestLibrary choice) => http.runWithClient(
          () => store.restorePreviousGuest(choice: choice),
          () => MockClient((request) async {
            expect(request.url.path, '/auth/v1/user');
            final claims = request.headers['authorization']!.split('.')[1];
            final payload = jsonDecode(
              utf8.decode(base64Url.decode(base64Url.normalize(claims))),
            );
            return http.Response(
              jsonEncode({'id': payload['sub'], 'is_anonymous': true}),
              200,
            );
          }),
        );
        expect(store.needsAccountSelection, isTrue);
        await store.startAnonymousSession();
        final offline = await store.openCurrent();
        final offlineId = offline.accountScope!.partitionId;
        await _populate(offline, 'offline');
        expect(
          await choose(partial ? GuestLibrary.single : GuestLibrary.proxy),
          isTrue,
        );
        final proxy = await store.openCurrent();
        expect(proxy.accountScope!.userId, 'proxy');
        expect(offline.accountScope!.isLocalLibraryActive, isFalse);
        await store.adoptLegacyData('proxy');
        await store.recoverLegacyRecipes('proxy');
        expect(
          (await proxy.select(proxy.recipes).getSingle()).id,
          'usr-proxy-brew',
        );
        expect(await proxy.select(proxy.userStats).get(), isEmpty);
        expect(await proxy.select(proxy.coffeeBeans).get(), isEmpty);
        // The recipe was recovered above. Only the new private rows belong
        // to this guest's partition.
        await proxy.batch((batch) {
          batch.insert(
            proxy.coffeeBeans,
            CoffeeBeansCompanion.insert(
              beansUuid: 'proxy-bag',
              roaster: 'Roaster',
              name: 'proxy beans',
              origin: 'Origin',
              versionVector: '',
            ),
          );
          batch.insert(
            proxy.userStats,
            UserStatsCompanion.insert(
              statUuid: 'proxy-brew',
              recipeId: 'usr-proxy-brew',
              coffeeAmount: 15,
              waterAmount: 225,
              sweetnessSliderPosition: 0,
              strengthSliderPosition: 0,
              brewingMethodId: 'method',
              notes: const Value('proxy notes'),
              versionVector: '',
            ),
          );
          batch.insert(
            proxy.userRecipePreferences,
            UserRecipePreferencesCompanion.insert(
              recipeId: 'usr-proxy-brew',
              isFavorite: true,
            ),
          );
        });
        // Flutter's auth listener normally persists this to the stable key.
        await storage.persistSession(jsonEncode(store.auth.currentSession));

        store = await launch();
        final resumed = await store.openCurrent();
        expect(
          (await resumed.select(resumed.userStats).getSingle()).notes,
          'proxy notes',
        );
        if (partial) {
          await storage.removePersistedSession();
          store = await launch();
          final returned = await store.openCurrent();
          expect(returned.accountScope!.partitionId, offlineId);
          expect(
            (await returned.select(returned.userStats).getSingle()).notes,
            'offline notes',
          );
          expect(store.guestLibraries, [GuestLibrary.single]);
          return;
        }
        expect(store.guestLibraries, [GuestLibrary.direct]);
        expect(await choose(GuestLibrary.direct), isTrue);
        final direct = await store.openCurrent();
        expect(resumed.accountScope!.isLocalLibraryActive, isFalse);
        expect(resumed.accountScope!.currentUser, null);
        await store.adoptLegacyData('direct');
        await store.recoverLegacyRecipes('direct');
        expect(
          (await direct.select(direct.recipes).getSingle()).id,
          'usr-direct-brew',
        );
        expect(await direct.select(direct.userStats).get(), isEmpty);
        expect(await direct.select(direct.coffeeBeans).get(), isEmpty);
        await storage.persistSession(jsonEncode(store.auth.currentSession));
        await store.beginExplicitSignOut();

        store = await launch();
        expect(store.localOwnerId, null);
        expect(store.guestLibraries, [GuestLibrary.single]);
        final reopened = await store.openCurrent();
        expect(reopened.accountScope!.partitionId, offlineId);
        expect(
          (await reopened.select(reopened.userStats).getSingle()).notes,
          'offline notes',
        );
        expect(await choose(GuestLibrary.single), isTrue);
        expect(store.currentUserId, 'proxy');
        expect((await store.openCurrent()).accountScope!.userId, 'proxy');
        expect(prefs.containsKey('sb-project-auth-token'), isFalse);
      },
    );
  }

  test(
    'the first launch after the upgrade gives every legacy entry to the current user, once',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final dir = await Directory.systemTemp.createTemp('legacy-adopt');
      addTearDown(() => dir.delete(recursive: true));
      final legacyFile = File('${dir.path}/db.sqlite');
      AppDatabase openLegacy() => AppDatabase(NativeDatabase(legacyFile));

      final seed = openLegacy();
      await _populate(seed, 'guest');
      // A brew of someone else's unlisted shared recipe.
      await _populate(seed, 'sharer');
      await seed.close();

      final auth = GoTrueClient(
        url: 'https://account.example/auth/v1',
        autoRefreshToken: false,
        httpClient: MockClient(
          (_) async => throw StateError('Unexpected request'),
        ),
      );
      addTearDown(auth.dispose);
      final store = AccountDataStore(
        auth: auth,
        prefs: prefs,
        supabaseUrl: 'https://account.example',
        supabaseKey: 'anon-key',
        legacyDatabaseFactory: openLegacy,
        databaseFactory: (scope) {
          addTearDown(scope.client.dispose);
          final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
          addTearDown(db.close);
          return db;
        },
      );

      await _restoreSession(auth, 'guest');
      final guest = await store.openCurrent();
      await store.adoptLegacyData('guest');
      await store.recoverLegacyRecipes('guest');

      expect(
        (await guest.select(guest.coffeeBeans).get()).map((b) => b.beansUuid),
        unorderedEquals(['bean-guest', 'bean-sharer']),
      );
      final brews = await guest.select(guest.userStats).get();
      expect(
        {for (final b in brews) b.statUuid: b.recipeId},
        {'stat-guest': 'usr-guest-brew', 'stat-sharer': 'usr-sharer-brew'},
      );
      expect(await guest.select(guest.userRecipePreferences).get(), hasLength(2));
      final sharedRecipe = await (guest.select(
        guest.recipes,
      )..where((r) => r.id.equals('usr-sharer-brew'))).getSingle();
      // Kept for the brew, still owned by its author, so sync never uploads it.
      expect(sharedRecipe.vendorId, 'usr-sharer');
      expect(
        await (guest.select(
          guest.steps,
        )..where((s) => s.recipeId.equals('usr-sharer-brew'))).get(),
        hasLength(1),
      );

      // Runs once per installation: a later account on this device starts empty.
      await _restoreSession(auth, 'second');
      final second = await store.openCurrent();
      await store.adoptLegacyData('second');
      expect(await second.select(second.coffeeBeans).get(), isEmpty);
      expect(await second.select(second.userStats).get(), isEmpty);

      final legacy = openLegacy();
      addTearDown(legacy.close);
      expect(await legacy.select(legacy.userStats).get(), hasLength(2));
    },
  );

  test(
    'proved guest transfer preserves beans, diary, preferences and recipe links',
    () async {
      final guest = AppDatabase(NativeDatabase.memory());
      final account = AppDatabase(NativeDatabase.memory());
      addTearDown(guest.close);
      addTearDown(account.close);
      await _populate(guest, 'guest');
      await _populate(account, 'account');

      await copyAccountData(
        source: guest,
        destination: account,
        sourceUserId: 'guest',
        destinationUserId: 'account-upgrade',
        includePrivateRows: true,
      );
      final migratedBrew = await (account.select(
        account.userStats,
      )..where((row) => row.statUuid.equals('stat-guest'))).getSingle();

      expect(migratedBrew.recipeId, 'usr-account-upgrade-brew');
      expect(migratedBrew.notes, 'guest notes');
      expect(await account.select(account.coffeeBeans).get(), hasLength(2));
      expect(
        (await account.select(account.steps).get())
            .where((row) => row.recipeId == 'usr-account-upgrade-brew')
            .single
            .description,
        'guest step',
      );
      expect(
        (await account.select(account.userRecipePreferences).get()).any(
          (row) => row.recipeId == 'usr-account-upgrade-brew',
        ),
        isTrue,
      );
      expect(
        (await guest.select(guest.recipes).get()).single.id,
        'usr-guest-brew',
      );

      expect(
        AuthenticationService.isVerifiedGuestMigration({
          'skipped': 'source_proof_required',
        }),
        isFalse,
      );
      expect(
        AuthenticationService.isVerifiedGuestMigration({
          'skipped': 'old_user_not_anonymous',
        }),
        isFalse,
      );
      expect(
        AuthenticationService.isVerifiedGuestMigration({
          'oldUserDeleted': true,
        }),
        isTrue,
      );
      expect(
        AuthenticationService.isVerifiedGuestMigration({
          'skipped': 'already_migrated',
        }),
        isTrue,
      );
    },
  );

  test(
    'a recap reset stays local to the destination during guest handoff',
    () async {
      SharedPreferences.setMockInitialValues({
        'legacyRecipesRecovered.guest': true,
      });
      final auth = GoTrueClient(
        url: 'https://account.example/auth/v1',
        autoRefreshToken: false,
        httpClient: MockClient(
          (_) async => throw StateError('Unexpected request'),
        ),
      );
      addTearDown(auth.dispose);
      await _restoreSession(auth, 'owner', anonymous: false);
      final store = AccountDataStore(
        auth: auth,
        prefs: await SharedPreferences.getInstance(),
        supabaseUrl: 'https://account.example',
        supabaseKey: 'anon-key',
        databaseFactory: (scope) {
          addTearDown(scope.client.dispose);
          final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
          addTearDown(db.close);
          return db;
        },
      );
      final guest = store.openAccount('guest');
      final owner = store.openAccount('owner');
      await _populate(guest, 'guest');
      final prints = [
        for (final year in [2024, 2025, 2026])
          RecapPrint(editionKey: '$year:opened', snapshot: '1', pinned: false),
        RecapPrint(
          editionKey: '2026:wb.001',
          snapshot: Award(1, DateTime(2026, 12, 1), '1').encode(),
          pinned: true,
        ),
        const RecapPrint(
          editionKey: '2026:read.01',
          snapshot: '1',
          pinned: false,
        ),
        const RecapPrint(
          editionKey: '2026:reservation',
          snapshot: 'usr-guest-brew',
          pinned: false,
        ),
      ];
      await guest.batch((batch) => batch.insertAll(guest.recapPrints, prints));
      const reset = RecapPrint(
        editionKey: AlbumReset.key,
        snapshot: 'done',
        pinned: false,
        cloudRevision: 1,
      );
      await owner.into(owner.recapPrints).insert(reset);
      expect(await store.libraryRemovalSummary('owner'), 0);

      await store.migrateVerifiedGuest('guest', 'owner');
      expect(await owner.select(owner.recapPrints).get(), [reset]);
      expect(await store.libraryRemovalSummary('owner'), 4);
      final brew = await owner.select(owner.userStats).getSingle();
      expect(brew.recipeId, 'usr-owner-brew');
      expect(brew.notes, 'guest notes');
      expect(
        (await owner.select(owner.coffeeBeans).getSingle()).beansUuid,
        'bean-guest',
      );

      // A marker in the source must never reset a different library.
      final other = store.openAccount('other');
      await guest.into(guest.recapPrints).insert(reset);
      await copyAccountData(
        source: guest,
        destination: other,
        sourceUserId: 'guest',
        destinationUserId: 'other',
        includePrivateRows: true,
      );
      final copied = await other.select(other.recapPrints).get();
      expect(
        copied.map((p) => p.editionKey),
        unorderedEquals(prints.map((p) => p.editionKey)),
      );
    },
  );

  test('a verified handoff retries only for its recorded destination', () async {
    SharedPreferences.setMockInitialValues({'legacyRecipesRecovered.guest': true});
    final prefs = await SharedPreferences.getInstance();
    final auth = GoTrueClient(
      url: 'https://account.example/auth/v1',
      autoRefreshToken: false,
      httpClient: MockClient((_) async => throw StateError('Unexpected request')),
    );
    addTearDown(auth.dispose);

    Future<void> restoreSession(String userId) async {
      final expiry = DateTime.now().add(const Duration(hours: 1));
      final claims = base64Url.encode(utf8.encode(jsonEncode({
        'exp': expiry.millisecondsSinceEpoch ~/ 1000,
        'sub': userId,
        'role': 'authenticated',
      }))).replaceAll('=', '');
      await auth.recoverSession(jsonEncode({
        'access_token': 'test.$claims.signature',
        'expires_in': 3600,
        'refresh_token': 'test-refresh',
        'token_type': 'bearer',
        'user': {
          'id': userId,
          'aud': 'authenticated',
          'app_metadata': {'provider': 'email'},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }));
    }

    final source = AppDatabase(NativeDatabase.memory());
    addTearDown(source.close);
    await _populate(source, 'guest');
    final firstAttempt = AccountDataStore(
      auth: auth,
      prefs: prefs,
      supabaseUrl: 'https://account.example',
      supabaseKey: 'anon-key',
      databaseFactory: (scope) {
        addTearDown(scope.client.dispose);
        if (scope.userId == 'guest') return source;
        throw StateError('Destination storage temporarily unavailable');
      },
    );
    await restoreSession('destination');
    await expectLater(
      firstAttempt.migrateVerifiedGuest('guest', 'destination'),
      throwsStateError,
    );

    final restarted = AccountDataStore(
      auth: auth,
      prefs: prefs,
      supabaseUrl: 'https://account.example',
      supabaseKey: 'anon-key',
      databaseFactory: (scope) {
        addTearDown(scope.client.dispose);
        if (scope.userId == 'guest') return source;
        final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
        addTearDown(db.close);
        return db;
      },
    );
    await restoreSession('unrelated-account');
    final unrelated = await restarted.openCurrent();
    expect(await unrelated.select(unrelated.recipes).get(), isEmpty);

    await restoreSession('destination');
    final destination = await restarted.openCurrent();
    final copied = await destination.select(destination.recipes).getSingle();
    expect(copied.id, 'usr-destination-brew');
    expect((await destination.select(destination.userStats).getSingle()).recipeId, copied.id);
    expect((await source.select(source.recipes).getSingle()).id, 'usr-guest-brew');
  });
}

class _RecentRecipeRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: BrewingMethodsRoute.page, path: '/'),
    AutoRoute(
      page: RecipeDetailRoute.page,
      path: '/recipes/:brewingMethodId/:recipeId',
    ),
  ];
}
