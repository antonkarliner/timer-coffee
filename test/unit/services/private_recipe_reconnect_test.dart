import 'dart:convert';
import 'dart:io';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_recipe_provider.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'interrupted_library_data_test.dart'
    show addRecipe, owner, recipeId, session;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late bool signedIn;
  late Map<String, dynamic> preference;
  final cloud = <Map<String, dynamic>>[];
  final patches = <Map<String, dynamic>>[];
  var failPatch = false;
  var rejectSave = false;
  var saves = 0;
  var deleted = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('private-recipe-sync');
    addTearDown(() => dir.delete(recursive: true));
    signedIn = true;
    failPatch = false;
    rejectSave = false;
    saves = 0;
    deleted = false;
    cloud.clear();
    patches.clear();
    preference = {
      'recipe_id': recipeId,
      'user_id': owner,
      'is_favorite': true,
      'last_used': DateTime.utc(2024).toIso8601String(),
      'custom_coffee_amount': 25,
      'custom_water_amount': 375,
      'custom_grind_size': 'Fine',
    };
  });

  Object serve(http.Request request) {
    final q = request.url.queryParameters;
    switch (request.url.pathSegments.last) {
      case 'save_recipe_revision':
        saves++;
        if (rejectSave) return false;
        final snapshot = jsonDecode(request.body)['p_snapshot'];
        cloud.add({
          ...snapshot['recipe'] as Map<String, dynamic>,
          'vendor_id': 'usr-$owner',
          'is_deleted': false,
          'ispublic': false,
          'revision': 'saved',
          'user_recipe_localizations': [
            for (final l in snapshot['localizations'])
              {...l as Map, 'recipe_id': recipeId},
          ],
          'user_steps': [
            for (final s in snapshot['steps'])
              {...s as Map, 'recipe_id': recipeId},
          ],
        });
        return true;
      case 'user_recipes':
        if (q['is_deleted'] == 'eq.true') {
          return [
            if (deleted) {'id': recipeId},
          ];
        }
        final cutoff = q['last_modified']?.substring(3);
        return [
          for (final row in cloud)
            if (cutoff == null ||
                DateTime.parse(
                  row['last_modified'],
                ).isAfter(DateTime.parse(cutoff)))
              row,
        ];
      case 'user_recipe_preferences':
        if (request.method == 'PATCH') {
          patches.add(jsonDecode(request.body));
          if (failPatch ||
              q['recipe_id'] != 'eq.$recipeId' ||
              q['user_id'] != 'eq.$owner' ||
              q['last_used'] != 'eq.${preference['last_used']}') {
            return [];
          }
          preference.addAll(patches.last);
        }
        return [preference];
      default:
        throw StateError('Unexpected request');
    }
  }

  Future<void> device(
    String name,
    Future<void> Function(AppDatabase) run,
  ) async {
    final scope = AccountDatabaseScope(
      userId: owner,
      partitionId: 'user:$owner-$name',
      currentSession: () => signedIn ? session(owner) : null,
      localPartitionIsActive: () => true,
      supabaseUrl: 'https://test.invalid',
      supabaseKey: 'key',
      httpClient: MockClient(
        (r) async => http.Response(
          jsonEncode(serve(r)),
          200,
          request: r,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    addTearDown(scope.client.dispose);
    final db = AppDatabase(
      NativeDatabase(File('${dir.path}/$name.sqlite')),
      accountScope: scope,
    );
    try {
      await db.customStatement('PRAGMA foreign_keys=ON');
      await run(db);
    } finally {
      await db.close();
    }
  }

  Future<void> editOffline(AppDatabase db) async {
    await addRecipe(db);
    await DatabaseProvider(db).reconcileUserPreferences();
    final recipe = (await db.recipesDao.getRecipeModelById(recipeId, 'en'))!;
    expect(recipe.customCoffeeAmount, 25);
    signedIn = false;
    await UserRecipeProvider(
      db,
    ).updateUserRecipe(recipe.copyWith(coffeeAmount: 16, waterAmount: 220));
    signedIn = true;
  }

  Future<void> expectEdited(AppDatabase db) async {
    final recipe = (await db.recipesDao.getRecipeModelById(recipeId, 'en'))!;
    expect((recipe.coffeeAmount, recipe.waterAmount), (16, 220));
    expect(recipe.customCoffeeAmount, isNull);
    expect(recipe.customWaterAmount, isNull);
    expect(recipe.customGrindSize, 'Fine');
    expect(recipe.isFavorite, isTrue);
  }

  for (final modified in [DateTime.utc(2020), null]) {
    test(
      'recovered private recipe ($modified) retries and syncs once across devices',
      () async {
        await device('A', (db) async {
          final sync = DatabaseProvider(db);
          await sync.syncUserRecipes(owner);
          expect(await sync.getLastRecipeSyncTimestamp(), isNotNull);
          await addRecipe(db);
          await db.recipesDao.updateRecipe(
            recipeId,
            RecipesCompanion(lastModified: Value(modified)),
          );
          rejectSave = true;
          await sync.syncUserRecipes(owner);
          expect(saves, 1);
          expect(cloud, isEmpty);
        });
        rejectSave = false;
        await device('A', (db) async {
          final sync = DatabaseProvider(db);
          await sync.syncUserRecipes(owner);
          await sync.syncUserRecipes(owner);
          expect(saves, 2);
          expect(cloud.single['last_modified'], modified?.toIso8601String());
          expect(cloud.single['ispublic'], false);
        });
        await device('B', (db) async {
          await addRecipe(db);
          await db.recipesDao.deleteRecipe(recipeId);
          await DatabaseProvider(db).syncUserRecipes(owner);
          expect((await db.select(db.recipes).getSingle()).id, recipeId);
          expect((await db.select(db.steps).getSingle()).description, 'Pour');
          expect(
            (await db.select(db.recipeLocalizations).getSingle()).name,
            'My private recipe',
          );
        });
      },
    );
  }

  test('a cloud deletion wins over an older recovered recipe', () async {
    await device('A', (db) async {
      final sync = DatabaseProvider(db);
      await sync.syncUserRecipes(owner);
      await addRecipe(db);
      await db.recipesDao.updateRecipe(
        recipeId,
        RecipesCompanion(lastModified: Value(DateTime.utc(2020))),
      );
      deleted = true;
      await sync.syncUserRecipes(owner);
      expect(saves, 0);
      expect((await db.select(db.recipes).getSingle()).isDeleted, isTrue);
    });
  });

  test(
    'a three-hour late private upload restores after B already synced',
    () async {
      final offline = DateTime.now().toUtc().subtract(const Duration(hours: 3));
      await device('B', (db) async {
        await addRecipe(db);
        await db.recipesDao.deleteRecipe(recipeId);
        await DatabaseProvider(db).syncUserRecipes(owner);
      });
      await device('A', (db) async {
        await addRecipe(db);
        await db.recipesDao.updateRecipe(
          recipeId,
          RecipesCompanion(lastModified: Value(offline)),
        );
        await DatabaseProvider(db).syncUserRecipes(owner);
        expect(
          DateTime.parse(
                cloud.single['last_modified'],
              ).millisecondsSinceEpoch ~/
              1000,
          offline.millisecondsSinceEpoch ~/ 1000,
        );
      });
      await device('B', (db) async {
        final sync = DatabaseProvider(db);
        expect(
          (await sync.getLastRecipeSyncTimestamp())!.isAfter(offline),
          isTrue,
        );
        await sync.syncUserRecipes(owner);
        await sync.syncUserRecipes(owner);
        expect((await db.select(db.recipes).getSingle()).id, recipeId);
        expect((await db.select(db.steps).getSingle()).time, '120');
        expect(await db.select(db.recipeLocalizations).get(), hasLength(1));
      });
      expect(cloud, hasLength(1));
    },
  );

  test(
    'an offline amount reset survives restart and a failed conditional write on reconnect',
    () async {
      await device('A', editOffline);
      failPatch = true;
      await device('A', (db) async {
        await DatabaseProvider(db).reconcileUserPreferences();
        await expectEdited(db);
        expect(preference['custom_coffee_amount'], 25);
      });
      failPatch = false;
      rejectSave = false;
      saves = 0;
      deleted = false;
      await device('A', (db) async {
        final sync = DatabaseProvider(db);
        await sync.syncUserRecipes(owner);
        await sync.reconcileUserPreferences();
        await sync.reconcileUserPreferences();
        await expectEdited(db);
      });
      expect(patches, hasLength(2));
      expect(
        patches.last.keys,
        unorderedEquals([
          'custom_coffee_amount',
          'custom_water_amount',
          'last_used',
        ]),
      );
      expect(preference['custom_coffee_amount'], isNull);
      expect(preference['custom_water_amount'], isNull);
      await device('B', (db) async {
        await addRecipe(db);
        await db.recipesDao.deleteRecipe(recipeId);
        final sync = DatabaseProvider(db);
        await sync.syncUserRecipes(owner);
        await sync.reconcileUserPreferences();
      });
      await device('B', expectEdited);
    },
  );

  test(
    'an unseen old override is cleared without replacing the cloud favorite',
    () async {
      await device('A', (db) async {
        signedIn = false;
        await addRecipe(db);
        final recipe = (await db.recipesDao.getRecipeModelById(
          recipeId,
          'en',
        ))!;
        await UserRecipeProvider(
          db,
        ).updateUserRecipe(recipe.copyWith(coffeeAmount: 16, waterAmount: 220));
        expect(await db.select(db.userRecipePreferences).get(), isEmpty);
        signedIn = true;
      });
      await device('A', (db) async {
        await DatabaseProvider(db).reconcileUserPreferences();
        await expectEdited(db);
      });
      expect(patches.single, isNot(contains('is_favorite')));
      expect(preference['is_favorite'], isTrue);
    },
  );

  test('an intentional newer override wins over the offline reset', () async {
    await device('A', editOffline);
    preference.addAll({
      'last_used': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 5))
          .toIso8601String(),
      'custom_coffee_amount': 17,
      'custom_water_amount': 255,
    });
    await device('A', (db) async {
      await DatabaseProvider(db).reconcileUserPreferences();
      final p = await db.select(db.userRecipePreferences).getSingle();
      expect((p.customCoffeeAmount, p.customWaterAmount), (17, 255));
    });
    expect(patches, isEmpty);
  });
}
