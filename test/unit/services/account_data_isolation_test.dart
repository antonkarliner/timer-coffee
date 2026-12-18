import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/database/device_library_removal.dart';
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
import 'package:coffee_timer/services/moments_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/widgets/recipe_detail/recipe_content_builder.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Session _session(String id) => Session(
  accessToken: 'token-for-$id',
  tokenType: 'bearer',
  user: User(
    id: id,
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

  group('Last Recipe after legacy adoption', () {
    const url = 'https://account.example';
    const recipeId = 'usr-author-brew';
    late SharedPreferences prefs;
    late AccountDataStore store;
    late List<http.Request> requests;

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
