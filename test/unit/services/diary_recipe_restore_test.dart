import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'interrupted_library_data_test.dart'
    show owner, recipeId, session, vector;

Map<String, dynamic> _brew(
  String id, {
  String recipe = recipeId,
  String method = 'v60',
  int version = 1,
}) => {
  'user_id': owner,
  'stat_uuid': id,
  'recipe_id': recipe,
  'brewing_method_id': method,
  'coffee_amount': 20,
  'water_amount': 300,
  'sweetness_slider_position': 1,
  'strength_slider_position': 1,
  'created_at': '2026-10-11T00:00:00Z',
  'is_marked': false,
  'version_vector': vector(version),
  'is_deleted': false,
  'notes': 'initial',
};

Map<String, dynamic> _deletedParent(String id) => {
  'id': id,
  'vendor_id': 'usr-$owner',
  'brewing_method_id': 'v60',
  'coffee_amount': 20,
  'water_amount': 300,
  'water_temp': 94,
  'brew_time': 120,
  'is_deleted': true,
  'deleted_at': '2026-11-11T00:00:00Z',
  'ispublic': true, // A stale audience flag must not publish a tombstone.
  'needs_moderation_review': true,
  'user_recipe_localizations': [
    {
      'id': '$id-name',
      'recipe_id': id,
      'locale': 'en',
      'name': 'My V60',
      'grind_size': 'Medium',
      'short_description': '',
    },
  ],
  'user_steps': [
    {
      'id': '$id-pour',
      'recipe_id': id,
      'locale': 'en',
      'step_order': 1,
      'description': 'Pour',
      'time': '120',
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late DatabaseProvider recipes;
  late UserStatProvider diary;
  late Map<String, Map<String, dynamic>> cloud;
  late Completer<void> firstWrite;
  final parents = <Map<String, dynamic>>[];
  final lookups = <Map<String, String>>[];
  final writes = <Map<String, dynamic>>[];
  late String signedIn;
  late bool offlineRecipes;
  late bool attemptedLiveDownload;
  Future<void> Function()? onLookup;

  UserStatProvider openDiary() =>
      UserStatProvider(db, CoffeeBeansProvider(db, recipes));

  Future<void> addRecipe(String id, String method) async {
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: id,
            vendorId: id == recipeId
                ? const Value('usr-$owner')
                : const Value.absent(),
            brewingMethodId: method,
            coffeeAmount: 18,
            waterAmount: 260,
            waterTemp: 91,
            brewTime: 90,
          ),
        );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cloud = {'brew': _brew('brew')};
    firstWrite = Completer<void>();
    parents.clear();
    lookups.clear();
    writes.clear();
    signedIn = owner;
    offlineRecipes = false;
    attemptedLiveDownload = false;
    onLookup = null;
    final scope = AccountDatabaseScope(
      userId: owner,
      partitionId: 'user:$owner',
      currentSession: () => session(signedIn),
      supabaseUrl: 'https://test.invalid',
      supabaseKey: 'key',
      httpClient: MockClient((request) async {
        final table = request.url.pathSegments.last;
        final query = request.url.queryParameters;
        Object result = [];
        if (request.method != 'GET') {
          expect(request.method, 'PATCH');
          expect(query['user_id'], 'eq.$owner');
          expect(query['stat_uuid'], 'eq.brew');
          expect(query['version_vector'], 'eq.${vector(1)}');
          expect(query['is_deleted'], 'eq.false');
          final patch = jsonDecode(request.body) as Map<String, dynamic>;
          expect(patch.keys, unorderedEquals(['notes', 'version_vector']));
          final row = {...cloud['brew']!, ...patch};
          writes.add(row);
          // Lose the immediate edit so the next sync must upload it again.
          if (!firstWrite.isCompleted) {
            firstWrite.complete();
            throw http.ClientException('Edit offline');
          }
          cloud['brew'] = row;
          result = [row];
        } else if (table == 'user_stats') {
          final filter = query['stat_uuid'];
          result = [
            for (final entry in cloud.entries)
              if (filter == null || filter.contains('"${entry.key}"'))
                entry.value,
          ];
        } else if (table == 'user_recipes') {
          if (query['id'] != null) {
            lookups.add(query);
            await onLookup?.call();
            if (offlineRecipes) throw http.ClientException('Lookup offline');
            // Include unexpected rows too to exercise client-side validation.
            result = parents;
          } else if (query['is_deleted'] == 'eq.true') {
            result = [
              for (final row in parents) {'id': row['id']},
            ];
          } else {
            attemptedLiveDownload = true;
            if (offlineRecipes) throw http.ClientException('Recipes offline');
          }
        }
        return http.Response(
          jsonEncode(result),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    addTearDown(scope.client.dispose);
    db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
    addTearDown(db.close);
    await db
        .into(db.supportedLocales)
        .insert(
          SupportedLocalesCompanion.insert(locale: 'en', localeName: 'English'),
        );
    for (final method in ['espresso', 'v60']) {
      await db
          .into(db.brewingMethods)
          .insert(
            BrewingMethodsCompanion.insert(
              brewingMethodId: method,
              brewingMethod: method,
            ),
          );
    }
    recipes = DatabaseProvider(db);
    diary = openDiary();
  });

  test(
    'private download outage defers the brew until its exact recipe arrives',
    () async {
      await addRecipe('other-espresso', 'espresso');
      offlineRecipes = true;
      await recipes.syncUserRecipes(owner);
      expect(attemptedLiveDownload, isTrue);
      await diary.syncNewUserStats();
      expect(lookups, hasLength(1));
      expect(await db.select(db.userStats).get(), isEmpty);
      expect((await db.select(db.recipes).getSingle()).id, 'other-espresso');

      offlineRecipes = false;
      await diary.syncNewUserStats();
      expect(await db.select(db.userStats).get(), isEmpty);
      expect(writes, isEmpty);

      await addRecipe(recipeId, 'v60');
      diary = openDiary();
      await diary.syncNewUserStats();
      final restored = await db.select(db.userStats).getSingle();
      expect((restored.recipeId, restored.brewingMethodId), (recipeId, 'v60'));
      expect(restored.versionVector, vector(1));
      expect(restored.notes, 'initial');
      expect(writes, isEmpty);

      await diary.updateUserStat(statUuid: 'brew', notes: 'edited');
      await firstWrite.future.timeout(const Duration(seconds: 3));
      expect(writes, hasLength(1));
      await diary.syncNewUserStats();
      await diary.syncNewUserStats();
      expect(writes, hasLength(2));
      for (final row in writes) {
        expect(row['stat_uuid'], 'brew');
        expect(row['recipe_id'], recipeId);
        expect(row['brewing_method_id'], 'v60');
        expect(row['notes'], 'edited');
        expect(row['version_vector'], vector(2));
      }
      expect(cloud['brew']!['notes'], 'edited');
      expect((await db.select(db.userStats).getSingle()).recipeId, recipeId);
    },
  );

  test(
    'clean restore keeps active brews of deleted recipes without republishing',
    () async {
      const second = 'usr-$owner-second';
      parents.addAll([_deletedParent(recipeId), _deletedParent(second)]);
      cloud['again'] = _brew('again');
      cloud['second'] = _brew('second', recipe: second);
      cloud['deleted'] = _brew('deleted')..['is_deleted'] = true;

      await recipes.syncUserRecipes(owner);
      expect(await db.select(db.recipes).get(), isEmpty);
      await diary.syncNewUserStats();
      await diary.syncNewUserStats();
      final query = lookups.single;
      expect(query['vendor_id'], 'eq.usr-$owner');
      expect(query['is_deleted'], 'eq.true');
      expect(query['select'], contains('user_recipe_localizations(*)'));
      expect(query['select'], contains('user_steps(*)'));
      expect(query['id'], 'in.("$recipeId","$second")');
      final rows = await db.select(db.recipes).get();
      expect(rows, hasLength(2));
      for (final row in rows) {
        expect(row.vendorId, 'usr-$owner');
        expect(row.isDeleted, isTrue);
        expect(row.deletedAt?.toUtc(), DateTime.utc(2026, 11, 11));
        expect(row.isPublic, isFalse);
        expect(row.needsModerationReview, isFalse);
        expect(
          (await recipes.publishRecipeRevision(row.id, owner)).published,
          isFalse,
        );
      }
      expect(await db.recipesDao.getUserRecipes(), isEmpty);
      final entries = await db.userStatsDao.fetchDiaryEntries('en');
      expect(
        {for (final entry in entries) entry.statUuid: entry.recipeId},
        {'brew': recipeId, 'again': recipeId, 'second': second},
      );
      expect(
        entries.map((entry) => entry.brewingMethodId),
        everyElement('v60'),
      );
      expect(entries.map((entry) => entry.recipeName), everyElement('My V60'));
      expect(entries.map((entry) => entry.waterTemp), everyElement(94));
      final history = await db.recipesDao.getRecipeModelById(recipeId, 'en');
      expect(history!.steps.single.description, 'Pour');
      expect(history.steps.single.time.inSeconds, 120);
      expect(await db.select(db.userStats).get(), hasLength(3));
      expect(writes, isEmpty);
    },
  );

  test(
    'a remote deletion replaces an old fallback with its exact deleted parent',
    () async {
      await addRecipe('other-espresso', 'espresso');
      cloud['brew'] = _brew(
        'brew',
        recipe: 'other-espresso',
        method: 'espresso',
      );
      await diary.syncNewUserStats();
      expect(
        (await db.userStatsDao.fetchDiaryEntries('en')).single.recipeId,
        'other-espresso',
      );

      parents.add(_deletedParent(recipeId));
      cloud['brew'] = _brew('brew', version: 2)
        ..['is_deleted'] = true
        ..['deleted_at'] = '2026-11-12T00:00:00Z';
      await diary.syncNewUserStats();
      await diary.syncNewUserStats();
      final saved = await db.select(db.userStats).getSingle();
      expect((saved.recipeId, saved.brewingMethodId), (recipeId, 'v60'));
      expect(saved.isDeleted, isTrue);
      expect(saved.deletedAt?.toUtc(), DateTime.utc(2026, 11, 12));
      expect(await db.userStatsDao.fetchDiaryEntries('en'), isEmpty);
      expect(lookups, hasLength(1));
      expect(writes, isEmpty);
    },
  );

  test(
    'a valid peer syncs and a deferred brew deleted remotely stays absent',
    () async {
      await addRecipe('other-espresso', 'espresso');
      cloud['peer'] = _brew(
        'peer',
        recipe: 'other-espresso',
        method: 'espresso',
      );
      await diary.syncNewUserStats();
      expect((await db.select(db.userStats).getSingle()).statUuid, 'peer');

      cloud['brew']!['is_deleted'] = true;
      cloud['peer']!.addAll({'notes': 'changed', 'version_vector': vector(2)});
      await addRecipe(recipeId, 'v60');
      await diary.syncNewUserStats();
      final saved = await db.select(db.userStats).getSingle();
      expect(saved.statUuid, 'peer');
      expect(saved.notes, 'changed');
      expect(writes, isEmpty);
    },
  );

  test(
    'a malformed sibling cannot block the deleted recipe with a valid title and steps',
    () async {
      const badId = 'usr-$owner-bad';
      final bad = _deletedParent(badId);
      bad['user_steps'].single['locale'] = 'missing-locale';
      parents.addAll([bad, _deletedParent(recipeId)]);
      cloud['bad'] = _brew('bad', recipe: badId);
      await diary.syncNewUserStats();
      expect(lookups, hasLength(1));
      final entry = (await diary.fetchDiaryEntries('en')).single;
      expect(entry.recipeName, 'My V60');
      expect(entry.recipeId, recipeId);
      final recipe = await db.recipesDao.getRecipeModelById(recipeId, 'en');
      expect(recipe!.steps.single.time.inSeconds, 120);
      expect((await db.select(db.recipes).getSingle()).id, recipeId);
      expect(writes, isEmpty);
    },
  );

  test(
    'a blocked update leaves the existing row and its version retryable',
    () async {
      await addRecipe('other-espresso', 'espresso');
      cloud['brew'] = _brew(
        'brew',
        recipe: 'other-espresso',
        method: 'espresso',
      );
      await diary.batchDownloadUserStats();
      final before = await db.select(db.userStats).getSingle();
      cloud['brew'] = _brew('brew', version: 2)..['notes'] = 'updated';
      await diary.syncNewUserStats();
      expect(await db.select(db.userStats).getSingle(), before);

      await addRecipe(recipeId, 'v60');
      await diary.syncNewUserStats();
      final after = await db.select(db.userStats).getSingle();
      expect((after.recipeId, after.brewingMethodId), (recipeId, 'v60'));
      expect(after.notes, 'updated');
      expect(after.versionVector, vector(2));
      expect(writes, isEmpty);
    },
  );

  test(
    'retry after a parent lookup preserves an intervening local edit',
    () async {
      await addRecipe('other-espresso', 'espresso');
      cloud['brew'] = _brew(
        'brew',
        recipe: 'other-espresso',
        method: 'espresso',
      );
      await diary.syncNewUserStats();
      cloud['brew'] = _brew('brew', version: 2);
      parents.add(_deletedParent(recipeId));
      onLookup = () async {
        final local = (await db.userStatsDao.fetchStatByUuid('brew'))!;
        await db.userStatsDao.updateUserStat(
          local.copyWith(notes: 'newer edit', versionVector: vector(3)),
        );
      };
      await diary.syncNewUserStats();
      expect(await db.recipesDao.isRecipeTombstoned(recipeId), isTrue);
      final saved = await db.select(db.userStats).getSingle();
      expect(saved.notes, 'newer edit');
      expect(saved.versionVector, vector(3));
      expect(writes, isEmpty);
    },
  );

  test(
    'rejects foreign, live and unrequested parents and a late account switch',
    () async {
      const foreign = 'usr-owner-b-coffee';
      cloud['foreign'] = _brew('foreign', recipe: foreign);
      parents.addAll([
        _deletedParent(foreign)..['vendor_id'] = 'usr-owner-b',
        _deletedParent(recipeId)..['vendor_id'] = 'usr-owner-b',
        _deletedParent(recipeId)..['is_deleted'] = false,
        _deletedParent('usr-$owner-unrequested'),
      ]);
      await diary.syncNewUserStats();
      expect(lookups.single['id'], 'in.("$recipeId")');
      expect(await db.select(db.recipes).get(), isEmpty);
      expect(await db.select(db.userStats).get(), isEmpty);

      parents.add(_deletedParent(recipeId));
      onLookup = () async {
        signedIn = 'owner-b';
      };
      await diary.syncNewUserStats();
      expect(lookups, hasLength(2));
      expect(await db.select(db.recipes).get(), isEmpty);
      expect(await db.select(db.userStats).get(), isEmpty);
      expect(writes, isEmpty);
    },
  );

  test(
    'a late deleted-parent response cannot replace a live recipe or erase history',
    () async {
      parents.add(_deletedParent(recipeId));
      onLookup = () async {
        await addRecipe(recipeId, 'v60');
        await db
            .into(db.userStats)
            .insert(
              UserStatsCompanion.insert(
                statUuid: 'local',
                recipeId: recipeId,
                brewingMethodId: 'v60',
                coffeeAmount: 19,
                waterAmount: 270,
                sweetnessSliderPosition: 1,
                strengthSliderPosition: 1,
                versionVector: vector(1),
              ),
            );
      };
      await diary.syncNewUserStats();
      final row = await db.select(db.recipes).getSingle();
      expect(row.isDeleted, isFalse);
      expect(row.waterTemp, 91);
      expect(await db.select(db.recipeLocalizations).get(), isEmpty);
      expect(await db.select(db.steps).get(), isEmpty);
      final saved = await db.select(db.userStats).get();
      expect(
        saved.map((row) => row.statUuid),
        unorderedEquals(['brew', 'local']),
      );
      expect(writes, isEmpty);
    },
  );
}
