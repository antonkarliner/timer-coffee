import 'dart:convert';
import 'dart:io';

import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/models/brew_step_model.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_recipe_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/brew_recording_service.dart';
import 'package:coffee_timer/services/recipe_publication.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const owner = 'owner-a';
const recipeId = 'usr-owner-a-coffee';
String vector(int n) => VersionVector('device', n).toString();

Session session(String id) => Session(
  accessToken: 'token-$id',
  tokenType: 'bearer',
  user: User(
    id: id,
    aud: 'authenticated',
    appMetadata: {},
    userMetadata: {},
    createdAt: '',
  ),
);

Map<String, dynamic> cloudBag(String id, double grams, int revision) => {
  'beans_uuid': id,
  'roaster': 'Roaster',
  'name': 'Bag',
  'origin': 'Origin',
  'is_deleted': false,
  'is_favorite': false,
  'package_weight_grams': grams,
  'version_vector': vector(revision),
  'user_id': owner,
};

Future<void> addRecipe(AppDatabase db) async {
  await db
      .into(db.brewingMethods)
      .insert(
        BrewingMethodsCompanion.insert(
          brewingMethodId: 'm',
          brewingMethod: 'V60',
        ),
      );
  await db
      .into(db.supportedLocales)
      .insert(
        SupportedLocalesCompanion.insert(locale: 'en', localeName: 'English'),
      );
  await UserRecipeProvider(db).createUserRecipe(
    RecipeModel(
      id: recipeId,
      name: 'My private recipe',
      brewingMethodId: 'm',
      coffeeAmount: 20,
      waterAmount: 300,
      waterTemp: 93,
      grindSize: 'Medium',
      brewTime: const Duration(minutes: 2),
      shortDescription: '',
      steps: [
        BrewStepModel(
          id: 'pour',
          order: 1,
          description: 'Pour',
          time: const Duration(minutes: 2),
        ),
      ],
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'interrupted private library survives restart and syncs a brew and its bag exactly once',
    () async {
      SharedPreferences.setMockInitialValues({});
      await AnalyticsService.initialize(await SharedPreferences.getInstance());
      addTearDown(AnalyticsService.resetForTesting);
      final dir = await Directory.systemTemp.createTemp('library-data');
      addTearDown(() => dir.delete(recursive: true));
      Session? current;
      var localActive = true;
      final requests = <http.Request>[];
      final cloudStats = <String, Map<String, dynamic>>{};
      final cloudBeans = {
        'bag': cloudBag('bag', 100, 1),
        'old': cloudBag('old', 0, 5),
      };
      final cloudPrefs = <String, Map<String, dynamic>>{};
      final scope = AccountDatabaseScope(
        userId: owner,
        partitionId: 'user:$owner',
        supabaseUrl: 'https://test.invalid',
        supabaseKey: 'key',
        currentSession: () => current,
        localPartitionIsActive: () => localActive,
        httpClient: MockClient((request) async {
          requests.add(request);
          final table = request.url.pathSegments.last;
          final (rows, pk) = switch (table) {
            'user_coffee_beans' => (cloudBeans, 'beans_uuid'),
            'user_stats' => (cloudStats, 'stat_uuid'),
            'user_recipe_preferences' => (cloudPrefs, 'recipe_id'),
            _ => throw StateError('Unexpected table $table'),
          };
          Object response = [];
          if (request.method == 'GET') {
            response = rows.values.toList();
          } else if (request.method == 'POST') {
            final items = (jsonDecode(request.body) as List)
                .cast<Map<String, dynamic>>();
            for (final item in items) {
              rows.putIfAbsent(item[pk] as String, () => item);
            }
            response = items;
          } else if (request.method == 'PATCH') {
            final item = jsonDecode(request.body) as Map<String, dynamic>;
            final id = item[pk] as String;
            final old = rows[id]!;
            expect(request.url.queryParameters['user_id'], 'eq.$owner');
            if (request.url.queryParameters['version_vector'] ==
                'eq.${old['version_vector']}') {
              rows[id] = item;
              response = [item];
            }
          }
          return http.Response(
            jsonEncode(response),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(scope.client.dispose);
      final file = File('${dir.path}/library.sqlite');
      AppDatabase open() =>
          AppDatabase(NativeDatabase(file), accountScope: scope);
      var db = open();
      addTearDown(() => db.close());
      var preferences = DatabaseProvider(db);
      var bags = CoffeeBeansProvider(db, preferences);
      var diary = UserStatProvider(db, bags);
      await addRecipe(db);
      expect(localRecipeOwner(db, null), owner);
      for (final id in ['bag', 'old']) {
        await db.coffeeBeansDao.insertCoffeeBeans(
          CoffeeBeansModel(
            beansUuid: id,
            roaster: 'Roaster',
            name: 'Bag',
            origin: 'Origin',
            packageWeightGrams: id == 'bag' ? 100 : 460,
            versionVector: vector(1),
          ),
        );
      }
      await db.userRecipePreferencesDao.updatePreferences(
        recipeId,
        isFavorite: true,
        coffeeChroniclerSliderPosition: 7,
      );
      await preferences.updateUserPreferenceInSupabase(
        recipeId,
        isFavorite: true,
      );
      const brew = BrewRecordingRequest(
        statUuid: 'brew',
        recipeId: recipeId,
        brewingMethodId: 'm',
        brewingMethodName: 'V60',
        coffeeAmount: 20,
        waterAmount: 300,
        sweetnessSliderPosition: 1,
        strengthSliderPosition: 1,
        grindSize: 'Medium',
        coffeeBeansUuid: 'bag',
        localeCode: 'en',
        languageCode: 'en',
        entrySource: 0,
      );
      Future<void> skipNudge({
        required AppDatabase database,
        required String beansUuid,
        required String locale,
      }) async => fail('Offline nudges must not use cloud credentials');
      final service = BrewRecordingService();
      await Future.wait([
        service.updateBeanWeight(
          request: brew,
          coffeeBeansProvider: bags,
          database: db,
          scheduleBeanReviewNudgeOnDepletion: skipNudge,
        ),
        service.recordLocalBrew(
          request: brew,
          userStatProvider: diary,
          database: db,
          scheduleBeanReviewNudge: skipNudge,
          scheduleRoasterContribNudge: skipNudge,
        ),
      ]);
      expect(requests, isEmpty);
      await db.close();
      db = open();
      preferences = DatabaseProvider(db);
      bags = CoffeeBeansProvider(db, preferences);
      diary = UserStatProvider(db, bags);
      expect((await db.select(db.userStats).getSingle()).recipeId, recipeId);
      expect(
        (await bags.fetchCoffeeBeansByUuid('bag'))!.packageWeightGrams,
        80,
      );
      expect((await db.select(db.recipes).getSingle()).vendorId, 'usr-$owner');
      current = session('other-user');
      localActive = false;
      expect(localRecipeOwner(db, 'other-user'), isNull);
      await bags.syncCoffeeBeans();
      await diary.syncUserStats();
      await preferences.reconcileUserPreferences();
      expect(requests, isEmpty);
      current = session(owner);
      localActive = true;
      await bags.syncCoffeeBeans();
      await diary.syncUserStats();
      await preferences.reconcileUserPreferences();
      expect(
        cloudStats.keys,
        contains('brew'),
        reason: requests.map((r) => '${r.method} ${r.url}').join(', '),
      );
      expect(cloudStats.values.single['coffee_beans_uuid'], 'bag');
      expect(cloudBeans['bag']!['package_weight_grams'], 80);
      expect((await bags.fetchCoffeeBeansByUuid('old'))!.packageWeightGrams, 0);
      expect(cloudPrefs[recipeId]!['coffee_chronicler_slider_position'], 7);
      expect(
        requests.every(
          (r) => r.headers['authorization'] == 'Bearer token-$owner',
        ),
        isTrue,
      );
      final firstWriteCount = requests.where((r) => r.method != 'GET').length;
      await bags.syncCoffeeBeans();
      await diary.syncUserStats();
      await preferences.reconcileUserPreferences();
      expect(requests.where((r) => r.method != 'GET').length, firstWriteCount);
      expect((await db.select(db.userStats).get()).length, 1);
      expect(
        (await bags.fetchCoffeeBeansByUuid('bag'))!.packageWeightGrams,
        80,
      );
      // Another device later updated this favorite and removed the override.
      // A previously queued local preference cannot put the older value back.
      current = null;
      await db.userRecipePreferencesDao.updatePreferences(
        recipeId,
        isFavorite: true,
        customGrindSize: 'fine',
      );
      await preferences.updateUserPreferenceInSupabase(
        recipeId,
        isFavorite: true,
      );
      final newer = DateTime.now().toUtc().add(const Duration(hours: 1));
      cloudPrefs[recipeId]!.addAll({
        'last_used': newer.toIso8601String().replaceFirst('Z', ''),
        'is_favorite': false,
        'custom_grind_size': null,
      });
      current = session(owner);
      await preferences.reconcileUserPreferences();
      final pref = await db.userRecipePreferencesDao.getPreferencesForRecipe(
        recipeId,
      );
      expect(pref!.isFavorite, isFalse);
      expect(pref.customGrindSize, isNull);
      expect(requests.where((r) => r.method != 'GET').length, firstWriteCount);
    },
  );

  test(
    'a device or cloud edit during bag reconciliation survives a stale response',
    () async {
      final user = session(owner);
      late CoffeeBeansProvider bags;
      late AppDatabase db;
      var remoteVersion = 1;
      var remoteWeight = 100.0;
      var simulateRace = true;
      var rejectedUpdate = false;
      var downloadRace = false;
      final scope = AccountDatabaseScope(
        userId: owner,
        partitionId: 'user:$owner',
        currentSession: () => user,
        supabaseUrl: 'https://test.invalid',
        supabaseKey: 'key',
        httpClient: MockClient((r) async {
          Object response = [];
          if (r.method == 'GET') {
            response = [cloudBag('bag', remoteWeight, remoteVersion)];
            if (downloadRace) {
              // A local write committed after the sync read its initial snapshot.
              await db
                  .update(db.coffeeBeans)
                  .write(
                    CoffeeBeansCompanion(
                      packageWeightGrams: const Value(40),
                      versionVector: Value(vector(5)),
                    ),
                  );
              downloadRace = false;
            }
            if (simulateRace) {
              // A second device consumed coffee after our cloud read.
              remoteVersion = 3;
              remoteWeight = 60;
              simulateRace = false;
            }
          } else if (r.method == 'PATCH') {
            if (r.url.queryParameters['version_vector'] !=
                'eq.${vector(remoteVersion)}') {
              rejectedUpdate = true;
            } else {
              final row = jsonDecode(r.body) as Map;
              remoteVersion = VersionVector.fromString(
                row['version_vector'],
              ).version;
              remoteWeight = (row['package_weight_grams'] as num).toDouble();
            }
          } else {
            throw StateError('Unexpected bag request ${r.method}');
          }
          return http.Response(
            jsonEncode(response),
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(scope.client.dispose);
      db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
      addTearDown(db.close);
      bags = CoffeeBeansProvider(db, DatabaseProvider(db));
      await db.coffeeBeansDao.insertCoffeeBeans(
        CoffeeBeansModel(
          beansUuid: 'bag',
          roaster: 'R',
          name: 'B',
          origin: 'O',
          packageWeightGrams: 80,
          versionVector: vector(2),
        ),
      );
      await bags.syncCoffeeBeans();
      expect(rejectedUpdate, isTrue);
      expect(remoteWeight, 60);
      downloadRace = true;
      await bags.syncCoffeeBeans();
      expect(
        (await bags.fetchCoffeeBeansByUuid('bag'))!.packageWeightGrams,
        40,
      );
      await bags.syncCoffeeBeans();
      expect(remoteWeight, 40);
    },
  );

  test(
    'paused recipe delete and undo sync privately and a remote tombstone preserves the diary',
    () async {
      SharedPreferences.setMockInitialValues({});
      Session? current;
      bool remoteDeleted = false;
      int patches = 0;
      final scope = AccountDatabaseScope(
        userId: owner,
        partitionId: 'user:$owner',
        currentSession: () => current,
        localPartitionIsActive: () =>
            current == null || current.user.id == owner,
        supabaseUrl: 'https://test.invalid',
        supabaseKey: 'key',
        httpClient: MockClient((r) async {
          final query = r.url.queryParameters;
          expect(query['vendor_id'], 'eq.usr-$owner');
          final status = {
            'id': recipeId,
            'is_deleted': remoteDeleted,
            'ispublic': false,
            'last_modified': '2020-01-01T00:00:00',
            'revision': 'observed',
          };
          Object response = [];
          if (r.method == 'PATCH') {
            final payload = jsonDecode(r.body) as Map;
            expect(query['revision'], 'eq.observed');
            remoteDeleted = payload['is_deleted'] as bool;
            expect(payload['ispublic'], isNot(true));
            patches++;
            response = [
              {'id': recipeId},
            ];
          } else if (query['id'] == 'eq.$recipeId') {
            response = [status];
          } else if (query['is_deleted'] == 'eq.true' && remoteDeleted) {
            response = [
              {'id': recipeId},
            ];
          }
          return http.Response(
            jsonEncode(response),
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(scope.client.dispose);
      final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
      addTearDown(db.close);
      await db.customStatement('PRAGMA foreign_keys=ON');
      await addRecipe(db);
      await db
          .into(db.userStats)
          .insert(
            UserStatsCompanion.insert(
              statUuid: 'brew',
              recipeId: recipeId,
              coffeeAmount: 20,
              waterAmount: 300,
              sweetnessSliderPosition: 1,
              strengthSliderPosition: 1,
              brewingMethodId: 'm',
              versionVector: vector(1),
            ),
          );
      final recipes = UserRecipeProvider(db);
      final sync = DatabaseProvider(db);
      await recipes.deleteUserRecipe(recipeId);
      expect(remoteDeleted, isFalse);
      current = session('other-user');
      await sync.syncUserRecipes('other-user');
      expect(patches, 0);
      current = session(owner);
      // Existing content is already synced; the queued delete must be replayed even
      // when this device has nothing to upload since its last sync watermark.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'lastUserRecipeSyncTimestamp.user:$owner',
        DateTime.now().toUtc().toIso8601String(),
      );
      await sync.syncUserRecipes(owner);
      expect(remoteDeleted, isTrue);
      expect((await db.select(db.userStats).getSingle()).recipeId, recipeId);
      current = null;
      await recipes.restoreUserRecipe(recipeId);
      current = session(owner);
      await sync.syncUserRecipes(owner);
      expect(remoteDeleted, isFalse);
      remoteDeleted = true;
      await sync.syncUserRecipes(owner);
      expect(patches, 2);
      expect((await db.select(db.recipes).getSingle()).isDeleted, isTrue);
      expect((await db.select(db.userStats).getSingle()).recipeId, recipeId);
      expect(
        (await db.select(db.recipeLocalizations).getSingle()).name,
        'My private recipe',
      );
    },
  );

  test(
    'legacy copy keeps higher bag revision and latest recipe favorite across retries',
    () async {
      final source = AppDatabase(NativeDatabase.memory());
      final target = AppDatabase(NativeDatabase.memory());
      addTearDown(source.close);
      addTearDown(target.close);
      Future<void> snapshot(
        AppDatabase db,
        int revision,
        double weight,
        bool favorite,
        DateTime used,
      ) async {
        await db
            .into(db.brewingMethods)
            .insert(
              BrewingMethodsCompanion.insert(
                brewingMethodId: 'm',
                brewingMethod: 'V60',
              ),
            );
        await db
            .into(db.recipes)
            .insert(
              RecipesCompanion.insert(
                id: 'stock',
                brewingMethodId: 'm',
                coffeeAmount: 20,
                waterAmount: 300,
                waterTemp: 93,
                brewTime: 120,
              ),
            );
        await db
            .into(db.userRecipePreferences)
            .insert(
              UserRecipePreferencesCompanion.insert(
                recipeId: 'stock',
                isFavorite: favorite,
                lastUsed: Value(used),
              ),
            );
        await db.coffeeBeansDao.insertCoffeeBeans(
          CoffeeBeansModel(
            beansUuid: 'bag',
            roaster: 'R',
            name: 'B',
            origin: 'O',
            packageWeightGrams: weight,
            versionVector: vector(revision),
          ),
        );
      }

      await snapshot(source, 3, 0, true, DateTime.utc(2026, 5));
      await snapshot(target, 1, 460, false, DateTime.utc(2026, 1));
      Future<void> copy() => copyAccountData(
        source: source,
        destination: target,
        sourceUserId: owner,
        destinationUserId: owner,
        includePrivateRows: true,
      );
      await copy();
      await copy();
      expect(
        (await target.select(target.coffeeBeans).getSingle())
            .packageWeightGrams,
        0,
      );
      expect(
        (await target.select(target.userRecipePreferences).getSingle())
            .isFavorite,
        isTrue,
      );
      await target
          .update(target.coffeeBeans)
          .write(
            CoffeeBeansCompanion(
              packageWeightGrams: const Value(50),
              versionVector: Value(vector(4)),
            ),
          );
      await target
          .update(target.userRecipePreferences)
          .write(
            UserRecipePreferencesCompanion(
              lastUsed: Value(DateTime.utc(2026, 6)),
              isFavorite: const Value(false),
            ),
          );
      await copy();
      expect(
        (await target.select(target.coffeeBeans).getSingle())
            .packageWeightGrams,
        50,
      );
      expect(
        (await target.select(target.userRecipePreferences).getSingle())
            .isFavorite,
        isFalse,
      );
    },
  );
}
