import 'dart:convert';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/models/user_stat_model.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final publishedAt = DateTime.utc(2026, 12, 1);
  late List<String> catalogIds;
  late int? catalogCount;
  late List<String?> changedRecipeFilters;
  late List<String> writeRequests;
  late AppDatabase db;
  late DatabaseProvider provider;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((request) async {
      if (request.method != 'GET') {
        writeRequests.add('${request.method} ${request.url.path}');
      }
      final headers = {'content-type': 'application/json'};
      Object body = [];
      if (request.url.path == '/rest/v1/recipes') {
        final query = request.url.queryParameters;
        if (query['select'] == 'id') {
          if (catalogCount != null) {
            headers['content-range'] = catalogIds.isEmpty
                ? '*/$catalogCount'
                : '0-${catalogIds.length - 1}/$catalogCount';
          }
          body = catalogIds.map((id) => {'id': id}).toList();
        } else {
          changedRecipeFilters.add(query['last_modified']);
        }
      }
      return http.Response(
        jsonEncode(body),
        200,
        headers: headers,
        request: request,
      );
    });
    await Supabase.initialize(
      url: 'https://catalog.test.invalid',
      anonKey: 'test-key',
      httpClient: client,
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  setUp(() async {
    catalogIds = ['catalog-active'];
    catalogCount = 1;
    changedRecipeFilters = [];
    writeRequests = [];
    db = AppDatabase(NativeDatabase.memory());
    provider = DatabaseProvider(db);
    await db
        .into(db.brewingMethods)
        .insert(
          BrewingMethodsCompanion.insert(
            brewingMethodId: 'v60',
            brewingMethod: 'V60',
          ),
        );
    await db
        .into(db.supportedLocales)
        .insert(
          SupportedLocalesCompanion.insert(locale: 'en', localeName: 'English'),
        );
    for (final id in ['catalog-retired', 'catalog-active', 'usr-test-recipe']) {
      await db
          .into(db.recipes)
          .insert(
            RecipesCompanion.insert(
              id: id,
              brewingMethodId: 'v60',
              coffeeAmount: 15,
              waterAmount: 250,
              waterTemp: 93,
              brewTime: 180,
              lastModified: Value(
                id.startsWith('usr-')
                    ? DateTime.utc(2026, 12, 12)
                    : publishedAt,
              ),
            ),
          );
    }
    await db
        .into(db.recipeLocalizations)
        .insert(
          RecipeLocalizationsCompanion.insert(
            id: 'catalog-retired-en',
            recipeId: 'catalog-retired',
            locale: 'en',
            name: 'Archived V60',
            grindSize: 'Medium-fine',
            shortDescription: 'Retired recipe description',
          ),
        );
    await db
        .into(db.steps)
        .insert(
          StepsCompanion.insert(
            id: 'catalog-retired-1-en',
            recipeId: 'catalog-retired',
            locale: 'en',
            stepOrder: 1,
            description: 'Bloom the coffee',
            time: '30',
          ),
        );
    await db.userRecipePreferencesDao.updatePreferences(
      'catalog-retired',
      isFavorite: true,
      customCoffeeAmount: 17,
    );
    await db.userStatsDao.insertUserStat(
      UserStatsModel(
        statUuid: 'catalog-brew',
        recipeId: 'catalog-retired',
        coffeeAmount: 17,
        waterAmount: 250,
        sweetnessSliderPosition: 1,
        strengthSliderPosition: 2,
        brewingMethodId: 'v60',
        createdAt: publishedAt,
        isMarked: false,
        isDeleted: false,
        versionVector: VersionVector.initial('stat-device').toString(),
      ),
    );
  });

  tearDown(() async => db.close());

  Future<Recipe> retiredRecipe() => (db.select(
    db.recipes,
  )..where((row) => row.id.equals('catalog-retired'))).getSingle();

  test(
    'retirement preserves history and Favorites return on relisting',
    () async {
      final originalBrew = await db.select(db.userStats).getSingle();
      final originalPrefs = await db
          .select(db.userRecipePreferences)
          .getSingle();

      final favorites = db.recipesDao.watchFavoriteRecipeRows('en');
      expect((await favorites.first).single.name, 'Archived V60');
      await provider.initializeDatabase(isFirstLaunch: false);
      expect(await favorites.first, isEmpty);

      final retired = await retiredRecipe();
      expect(retired.isDeleted, isTrue);
      expect(retired.deletedAt, isNotNull);
      expect(retired.lastModified?.toUtc(), publishedAt);
      expect(await db.select(db.userStats).getSingle(), originalBrew);
      expect(
        await db.select(db.userRecipePreferences).getSingle(),
        originalPrefs,
      );
      final archived = await db.recipesDao.getRecipeModelById(
        'catalog-retired',
        'en',
      );
      expect(archived?.name, 'Archived V60');
      expect(archived?.steps, hasLength(1));
      expect(archived?.waterTemp, 93);
      expect(
        (await db.recipesDao.getAllRecipes('en')).map((recipe) => recipe.id),
        unorderedEquals(['catalog-active', 'usr-test-recipe']),
      );
      expect(
        (await db.recipesDao.fetchRecipesForBrewingMethod(
          'v60',
          'en',
        )).map((recipe) => recipe.id),
        isNot(contains('catalog-retired')),
      );
      expect(
        await db.userRecipePreferencesDao.getFavoritePreferences(),
        isEmpty,
      );

      await provider.initializeDatabase(isFirstLaunch: false);
      expect((await retiredRecipe()).deletedAt, retired.deletedAt);

      catalogIds.add('catalog-retired');
      catalogCount = 2;
      await provider.initializeDatabase(isFirstLaunch: false);

      expect((await favorites.first).single.name, 'Archived V60');
      final restored = await retiredRecipe();
      expect(restored.isDeleted, isFalse);
      expect(restored.deletedAt, isNull);
      expect(restored.lastModified?.toUtc(), publishedAt);
      expect(await db.select(db.userStats).getSingle(), originalBrew);
      expect(await db.userRecipePreferencesDao.getFavoritePreferences(), [
        originalPrefs,
      ]);
      expect(
        changedRecipeFilters,
        List.filled(3, 'gt.${publishedAt.toIso8601String()}'),
      );
      expect(writeRequests, isEmpty);
    },
  );

  test(
    'an empty remote catalog cannot retire locally cached recipes',
    () async {
      catalogIds.clear();
      catalogCount = 0;
      await provider.initializeDatabase(isFirstLaunch: true);

      expect((await retiredRecipe()).isDeleted, isFalse);
      expect(changedRecipeFilters, [null]);
      expect(writeRequests, isEmpty);
    },
  );

  test(
    'a truncated membership snapshot cannot retire omitted recipes',
    () async {
      catalogCount = 2;
      await provider.initializeDatabase(isFirstLaunch: false);

      expect((await retiredRecipe()).isDeleted, isFalse);
      expect(writeRequests, isEmpty);
    },
  );

  test('membership without an exact count cannot retire recipes', () async {
    catalogCount = null;
    await provider.initializeDatabase(isFirstLaunch: false);

    expect((await retiredRecipe()).isDeleted, isFalse);
    expect(writeRequests, isEmpty);
  });
}
