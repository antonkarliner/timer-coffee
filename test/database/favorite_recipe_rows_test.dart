import 'dart:async';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

class _DelayedSync extends DatabaseProvider {
  _DelayedSync(AppDatabase db) : super(db);

  final firstWrite = Completer<void>();
  final writes = <bool?>[];

  @override
  Future<void> updateUserPreferenceInSupabase(
    String recipeId, {
    bool? isFavorite,
    int? sweetnessSliderPosition,
    int? strengthSliderPosition,
    int? coffeeChroniclerSliderPosition,
    double? customCoffeeAmount,
    double? customWaterAmount,
    String? customGrindSize,
    double? customWaterTemp,
  }) async {
    writes.add(isFavorite);
    if (writes.length == 1) await firstWrite.future;
  }
}

void main() {
  test(
    'Undo is immediate locally and syncs after an in-flight removal',
    () async {
      SharedPreferences.setMockInitialValues({});
      final db = openTestDatabase();
      addTearDown(db.close);
      await db.recipesDao.insertOrUpdateRecipe(
        RecipesCompanion.insert(
          id: 'one',
          brewingMethodId: 'v60',
          coffeeAmount: 15,
          waterAmount: 250,
          waterTemp: 93,
          brewTime: 180,
        ),
      );
      await db.userRecipePreferencesDao.updatePreferences(
        'one',
        isFavorite: true,
      );
      final remote = _DelayedSync(db);
      final provider = RecipeProvider(const Locale('en'), const [], db, remote);
      addTearDown(provider.dispose);
      await provider.ensureDataReady();
      await provider.setFavorite('one', false);
      expect(provider.recipes.single.isFavorite, isFalse);
      await provider.setFavorite('one', true);
      expect(provider.recipes.single.isFavorite, isTrue);
      expect(
        (await db.userRecipePreferencesDao.getPreferencesForRecipe(
          'one',
        ))?.isFavorite,
        isTrue,
      );
      expect(remote.writes, [false]);
      remote.firstWrite.complete();
      await Future<void>.delayed(Duration.zero);
      expect(remote.writes, [false, true]);
    },
  );

  test(
    'favorite rows react to local changes and preserve names and ordering',
    () async {
      final db = openTestDatabase();
      addTearDown(db.close);
      for (final id in ['catalog', 'usr-mine', 'hidden']) {
        await db.recipesDao.insertOrUpdateRecipe(
          RecipesCompanion.insert(
            id: id,
            brewingMethodId: 'v60',
            coffeeAmount: 15,
            waterAmount: 250,
            waterTemp: 93,
            brewTime: 180,
          ),
        );
      }
      for (final (id, locale, name) in [
        ('catalog', 'en', 'Filter coffee'),
        ('catalog', 'pt', 'Café filtrado'),
        ('usr-mine', 'fr', 'Mon café'),
        ('usr-mine', 'pt', 'Meu café'),
      ]) {
        await db.recipeLocalizationsDao.insertOrUpdateLocalization(
          RecipeLocalizationsCompanion.insert(
            id: '$id-$locale',
            recipeId: id,
            locale: locale,
            name: name,
            grindSize: 'Medium',
            shortDescription: '',
          ),
        );
      }

      final rows = StreamIterator(db.recipesDao.watchFavoriteRecipeRows('pt'));
      addTearDown(rows.cancel);
      Future<List<String>> nextValues(
        String Function(({String id, String name, String brewingMethodId}) row)
        select,
      ) async {
        expect(await rows.moveNext(), isTrue);
        return rows.current.map(select).toList();
      }

      expect(await nextValues((row) => row.id), isEmpty);

      await db.userRecipePreferencesDao.updatePreferences(
        'usr-mine',
        isFavorite: true,
      );
      expect(await nextValues((row) => row.name), ['Mon café']);

      await db.userRecipePreferencesDao.updatePreferences(
        'catalog',
        isFavorite: true,
      );
      expect(await nextValues((row) => row.name), [
        'Mon café',
        'Café filtrado',
      ]);

      await db.userRecipePreferencesDao.updatePreferences(
        'usr-mine',
        isFavorite: false,
      );
      expect(await nextValues((row) => row.id), ['catalog']);

      await db.userRecipePreferencesDao.updatePreferences(
        'usr-mine',
        isFavorite: true,
      );
      expect(await nextValues((row) => row.id), ['usr-mine', 'catalog']);

      await db.recipesDao.softDeleteRecipe('usr-mine');
      expect(await nextValues((row) => row.id), ['catalog']);
    },
  );
}
