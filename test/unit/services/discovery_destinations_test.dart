import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/services/discovery_destinations.dart';
import 'package:coffee_timer/services/system_discovery.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late DiscoveryDestinations destinations;

  setUp(() {
    db = openTestDatabase();
    destinations = DiscoveryDestinations(db);
  });
  tearDown(() => db.close());

  Future<void> seed(
    String id, {
    String vendor = 'timercoffee',
    bool imported = false,
  }) async {
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: id,
            brewingMethodId: 'v60',
            vendorId: Value(vendor),
            coffeeAmount: 15,
            waterAmount: 250,
            waterTemp: 95,
            isImported: Value(imported),
            brewTime: 180,
          ),
        );
  }

  Future<void> brew(String id, int day, {bool deleted = false}) async {
    await db
        .into(db.userStats)
        .insert(
          UserStatsCompanion.insert(
            statUuid: 'stat$day',
            recipeId: id,
            brewingMethodId: 'oldMethod',
            coffeeAmount: 17.5,
            waterAmount: 260,
            waterTemp: const Value(92),
            coffeeBeansUuid: const Value('previous-bag'),
            grindSize: const Value('5 clicks'),
            sweetnessSliderPosition: 1,
            strengthSliderPosition: 2,
            isDeleted: Value(deleted),
            versionVector: '{}',
            createdAt: Value(DateTime(2026, 1, day)),
          ),
        );
  }

  DiscoveryLaunch launch(String action, [String? id]) => DiscoveryLaunch.parse({
    'action': action,
    'source': 'app_intent',
    'id': ?id,
  })!;

  test('section intents target the right screen and nested tab', () async {
    final diary = await destinations.resolve(
      launch('diary'),
      hiddenMethods: {},
    );
    final beans = await destinations.resolve(
      launch('beans'),
      hiddenMethods: {},
    );
    final favorites = await destinations.resolve(
      launch('favorites'),
      hiddenMethods: {},
    );
    expect(diary, isA<BrewDiaryRoute>());
    expect(beans!.initialChildren!.single, isA<CoffeeBeansRoute>());
    expect(favorites, isA<FavoriteRecipesRoute>());
  });

  test(
    'validates current recipe availability, method, deletion and restoration',
    () async {
      final open = launch('recipe', '105');
      final method = launch('method', 'v60');
      await seed('105');
      final route =
          await destinations.resolve(open, hiddenMethods: {})
              as RecipeDetailRoute;
      expect(route.args!.recipeId, '105');
      expect(route.args!.brewingMethodId, 'v60');
      expect(route.args!.prefillCoffeeAmount, isNull);
      expect(
        await destinations.resolve(method, hiddenMethods: {}),
        isA<RecipeListRoute>(),
      );
      for (final action in [open, method]) {
        expect(
          await destinations.resolve(action, hiddenMethods: {'v60'}),
          isNull,
        );
      }
      await db.recipesDao.softDeleteRecipe('105');
      expect(await destinations.resolve(open, hiddenMethods: {}), isNull);
      expect(await destinations.resolve(method, hiddenMethods: {}), isNull);
      await db.recipesDao.restoreRecipe('105');
      expect(
        await destinations.resolve(open, hiddenMethods: {}),
        isA<RecipeDetailRoute>(),
      );
    },
  );

  test(
    'stale and personal items never fall through to a shared recipe preview',
    () async {
      await seed('105', vendor: 'usr-owner');
      await seed('106', imported: true);
      for (final id in ['105', '106', '111']) {
        expect(
          await destinations.resolve(launch('recipe', id), hiddenMethods: {}),
          isNull,
        );
      }
      expect(
        await destinations.resolve(launch('method', 'v60'), hiddenMethods: {}),
        isNull,
      );
    },
  );

  test(
    'brew again finds the latest live recipe and reviews recorded amounts locally',
    () async {
      expect(await destinations.lastBrew(), isNull);
      await seed('105');
      await seed('101');
      await seed('usr-someone-abc', vendor: 'usr-someone');
      await brew('105', 1);
      await brew('101', 2);
      await db.recipesDao.softDeleteRecipe('101');
      await brew('105', 3, deleted: true);
      await brew('missing', 4);
      await brew('usr-someone-abc', 5);
      await seed('107', vendor: 'usr-someone');
      await brew('107', 6);
      expect(await destinations.widgetRecipe('107'), isNull);
      expect((await destinations.widgetRecipe('105'))?.args?.recipeId, '105');
      expect(await destinations.widgetRecipe('101'), isNull);
      final route =
          await destinations.resolve(launch('again'), hiddenMethods: {})
              as RecipeDetailRoute;
      expect(route.args!.recipeId, '105');
      expect(route.args!.brewingMethodId, 'v60');
      expect(route.args!.prefillCoffeeAmount, 17.5);
      expect(route.args!.prefillWaterAmount, 260);
      expect(route.args!.prefillGrindSize, '5 clicks');
      expect(route.args!.prefillWaterTemp, 92);
      expect(route.args!.prefillCoffeeBeansUuid, 'previous-bag');
      await db.recipesDao.softDeleteRecipe('105');
      expect(await destinations.lastBrew(), isNull);
    },
  );
  test(
    'open with dose scales the catalog ratio without changing preferences',
    () async {
      await seed('105');
      await db.userRecipePreferencesDao.updatePreferences(
        '105',
        customCoffeeAmount: 14,
        customWaterAmount: 280,
      );
      for (final (dose, water) in [(15, 250.0), (18, 300.0), (17.5, 291.7)]) {
        final request = DiscoveryLaunch.parse({
          'action': 'recipe',
          'source': 'app_intent',
          'id': '105',
          'coffee': dose,
        })!;
        final route =
            await destinations.resolve(request, hiddenMethods: {})
                as RecipeDetailRoute;
        expect(route.args!.discoverySource, 'app_intent');
        expect(route.args!.prefillCoffeeAmount, dose);
        expect(route.args!.prefillWaterAmount, water);
      }
      final prefs = await db.userRecipePreferencesDao.getPreferencesForRecipe(
        '105',
      );
      expect(prefs!.customWaterAmount, 280);
      expect(prefs.customCoffeeAmount, 14);
    },
  );

  test('Brew Again preserves historical 4:6 settings and source', () async {
    await seed('106');
    await brew('106', 1);
    final route =
        await destinations.resolve(
              const DiscoveryLaunch.launcherBrewAgain(),
              hiddenMethods: {},
            )
            as RecipeDetailRoute;
    expect(route.args!.prefillSweetnessSliderPosition, 1);
    expect(route.args!.prefillStrengthSliderPosition, 2);
    expect(route.args!.discoverySource, 'launcher');
  });

  test('invalid doses never reach the brew flow', () {
    for (final invalid in [
      0,
      -5,
      double.nan,
      double.infinity,
      1001,
      '12',
      false,
    ]) {
      expect(
        DiscoveryLaunch.parse({
          'action': 'recipe',
          'source': 'app_intent',
          'id': '105',
          'coffee': invalid,
        }),
        isNull,
      );
    }
  });
}
