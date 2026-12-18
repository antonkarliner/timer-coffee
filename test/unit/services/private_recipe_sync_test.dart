import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'interrupted_library_data_test.dart'
    show addRecipe, owner, recipeId, session, vector;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final oldSync = DateTime.utc(2025, 1, 2);
  final edited = DateTime.utc(2025, 1, 3);
  late AppDatabase db;
  late DatabaseProvider sync;
  late Map<String, dynamic> remote;
  late List<Map<String, dynamic>> downloads;
  late Recipe original;
  late List<Step> oldSteps;
  late List<RecipeLocalization> oldNames;
  late UserStat brew;
  Future<void> Function()? onDownload;
  Future<void> Function()? onDeletions;
  final requests = <http.Request>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'lastUserRecipeSyncTimestamp.user:$owner': oldSync.toIso8601String(),
    });
    onDownload = null;
    onDeletions = null;
    requests.clear();
    remote = {
      'id': recipeId,
      'vendor_id': 'usr-$owner',
      'is_deleted': false,
      'ispublic': false,
      'last_modified': edited.toIso8601String(),
      'revision': 'r2',
      'brewing_method_id': 'm',
      'coffee_amount': 19,
      'water_amount': 275,
      'water_temp': 93,
      'brew_time': 90,
      'user_recipe_localizations': [
        {
          'id': 'new-name',
          'recipe_id': recipeId,
          'locale': 'en',
          'name': 'New title',
          'grind_size': 'Coarse',
          'short_description': '',
        },
      ],
      'user_steps': [
        {
          'id': 'new-step',
          'recipe_id': recipeId,
          'step_order': 1,
          'description': 'New only step',
          'time': '90',
          'locale': 'en',
        },
      ],
    };
    downloads = [remote];
    final scope = AccountDatabaseScope(
      userId: owner,
      partitionId: 'user:$owner',
      currentSession: () => session(owner),
      supabaseUrl: 'https://test.invalid',
      supabaseKey: 'key',
      httpClient: MockClient((request) async {
        requests.add(request);
        final query = request.url.queryParameters;
        final download = query['is_deleted'] == 'eq.false';
        final deletions =
            query['is_deleted'] == 'eq.true' && onDeletions != null;
        if (deletions) await onDeletions!();
        final full = query['select']!.contains('user_steps');
        if (full) await onDownload?.call();
        final cutoff = query['last_modified']?.substring(3);
        final rows = [
          if (deletions) {'id': recipeId},
          if (download)
            for (final row in downloads)
              if (cutoff == null ||
                  DateTime.parse(
                    row['last_modified'],
                  ).isAfter(DateTime.parse(cutoff)))
                if (full)
                  row
                else
                  {
                    for (final key in query['select']!.split(','))
                      key: row[key],
                  },
        ];
        return http.Response(
          jsonEncode(rows),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    addTearDown(scope.client.dispose);
    db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
    addTearDown(db.close);
    await db.customStatement('PRAGMA foreign_keys=ON');
    await addRecipe(db);
    await db.stepsDao.deleteStepsForRecipe(recipeId);
    await db.recipesDao.updateRecipe(
      recipeId,
      RecipesCompanion(lastModified: Value(DateTime.utc(2025))),
    );
    for (final order in [1, 2]) {
      await db
          .into(db.steps)
          .insert(
            StepsCompanion.insert(
              id: 'old-$order',
              recipeId: recipeId,
              stepOrder: order,
              description: 'Old $order',
              time: '60',
              locale: 'en',
            ),
          );
    }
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
    original = await db.select(db.recipes).getSingle();
    oldSteps = await db.stepsDao.getStepsForRecipe(recipeId);
    oldNames = await db.recipeLocalizationsDao.getLocalizationsForRecipe(
      recipeId,
    );
    brew = await db.select(db.userStats).getSingle();
    sync = DatabaseProvider(db);
  });

  Future<void> expectPreserved(Recipe parent) async {
    final row = await (db.select(
      db.recipes,
    )..where((r) => r.id.equals(recipeId))).getSingle();
    expect(row, parent);
    expect(await db.stepsDao.getStepsForRecipe(recipeId), oldSteps);
    expect(
      await db.recipeLocalizationsDao.getLocalizationsForRecipe(recipeId),
      oldNames,
    );
    expect(await db.select(db.userStats).getSingle(), brew);
  }

  test(
    'two 60s steps become one 90s step and one title across two syncs',
    () async {
      expect(oldSteps.map((step) => step.time), ['60', '60']);
      for (var pass = 0; pass < 2; pass++) {
        await sync.syncUserRecipes(owner);
        final parent = await db.select(db.recipes).getSingle();
        expect(parent.lastModified?.toUtc(), edited);
        expect(parent.brewTime, 90);
        final name = await db.select(db.recipeLocalizations).getSingle();
        expect(
          (name.id, name.name, name.locale),
          ('new-name', 'New title', 'en'),
        );
        final steps = await db.stepsDao.getLocalizedBrewStepsForRecipe(
          recipeId,
          'en',
        );
        expect(
          steps.map((s) => (s.id, s.order, s.description, s.time.inSeconds)),
          [('new-step', 1, 'New only step', parent.brewTime)],
        );
        expect(await db.select(db.userStats).getSingle(), brew);
        expect(
          (await sync.getLastRecipeSyncTimestamp())?.isAfter(oldSync),
          isTrue,
        );
      }
    },
  );

  const childFields = ['user_recipe_localizations', 'user_steps'];
  const freshId = 'usr-$owner-fresh';
  Map<String, dynamic> freshCopy() => {
    ...remote,
    'id': freshId,
    for (final key in childFields)
      key: [
        for (final item in remote[key] as List)
          {...item as Map, 'recipe_id': freshId, 'id': 'fresh-${item['id']}'},
      ],
  };

  test(
    'late offline saves arrive despite an advanced device clock, with no repeat content download',
    () async {
      downloads.clear();
      await sync.syncUserRecipes(owner);
      final previous = (await sync.getLastRecipeSyncTimestamp())!;
      final offline = previous.subtract(const Duration(hours: 3));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'lastUserRecipeSyncTimestamp.user:$owner',
        previous.add(const Duration(days: 1)).toIso8601String(),
      );
      // Older senders can include microseconds. Drift retains whole seconds.
      final saved = DateTime.fromMillisecondsSinceEpoch(
        offline.millisecondsSinceEpoch ~/ 1000 * 1000,
        isUtc: true,
      );
      remote['last_modified'] = saved
          .add(const Duration(microseconds: 400))
          .toIso8601String();
      downloads.addAll([remote, freshCopy()]);
      await sync.syncUserRecipes(owner);
      await sync.syncUserRecipes(owner);
      final rows = await db.select(db.recipes).get();
      expect(rows.map((r) => r.id), unorderedEquals([recipeId, freshId]));
      expect(rows.map((r) => r.lastModified?.toUtc()), everyElement(saved));
      expect(await db.select(db.steps).get(), hasLength(2));
      final full = requests.where(
        (r) => r.url.queryParameters['select']?.contains('user_steps') == true,
      );
      expect(full, hasLength(1));
      expect(full.single.url.queryParameters['id'], startsWith('in.'));
    },
  );

  for (final field in childFields) {
    test('missing $field preserves the revision for retry', () async {
      final children = remote.remove(field);
      await sync.syncUserRecipes(owner);
      await expectPreserved(original);
      expect(await sync.getLastRecipeSyncTimestamp(), oldSync);
      remote[field] = children;
      await sync.syncUserRecipes(owner);
      expect((await db.select(db.recipes).getSingle()).brewTime, 90);
    });

    for (final kind in ['empty', 'duplicate']) {
      test(
        'legacy $kind $field restores verbatim only for a missing recipe',
        () async {
          final child = (remote[field] as List).single as Map;
          remote[field] = [
            if (kind == 'duplicate') ...[
              child,
              {
                ...child,
                'id': 'conflict',
                if (field == 'user_steps')
                  'description': 'Other step'
                else
                  'name': 'Other name',
              },
            ],
          ];
          downloads.add(freshCopy());
          await db
              .update(db.recipes)
              .replace(original.copyWith(isPublic: true));

          await sync.syncUserRecipes(owner);
          await expectPreserved(original);
          expect(
            (await sync.getLastRecipeSyncTimestamp())?.isAfter(oldSync),
            isTrue,
          );
          final steps = await db.stepsDao.getStepsForRecipe(freshId);
          final names = await db.recipeLocalizationsDao
              .getLocalizationsForRecipe(freshId);
          expect(
            steps.map((s) => s.description),
            unorderedEquals([
              for (final s in remote['user_steps']) s['description'],
            ]),
          );
          expect(
            names.map((n) => n.name),
            unorderedEquals([
              for (final n in remote['user_recipe_localizations']) n['name'],
            ]),
          );
          // A subsequent diary restore can reference even an empty legacy recipe.
          await db
              .into(db.userStats)
              .insert(
                brew.copyWith(statUuid: 'restored-brew', recipeId: freshId),
              );
        },
      );
    }
  }

  test('a step for another recipe cannot replace local content', () async {
    remote['user_steps'].single['recipe_id'] = 'another-recipe';
    await sync.syncUserRecipes(owner);
    await expectPreserved(original);
    expect(await sync.getLastRecipeSyncTimestamp(), oldSync);
  });

  test(
    'a step ID collision rolls back the parent, title and deleted steps',
    () async {
      final other = original.copyWith(
        id: 'catalog',
        vendorId: const Value(null),
      );
      await db.into(db.recipes).insert(other);
      final collision = oldSteps.first.copyWith(
        id: 'new-step',
        recipeId: other.id,
      );
      await db.into(db.steps).insert(collision);
      downloads.add(freshCopy());
      await sync.syncUserRecipes(owner);
      await expectPreserved(original);
      expect(await db.stepsDao.getStepsForRecipe(other.id), [collision]);
      expect((await db.stepsDao.getStepsForRecipe(freshId)).single.time, '90');
      expect(await sync.getLastRecipeSyncTimestamp(), oldSync);
    },
  );

  test(
    'a local deletion while downloading keeps the tombstone and diary',
    () async {
      onDownload = () => db.recipesDao.softDeleteRecipe(recipeId);
      await sync.syncUserRecipes(owner);
      final deleted = await db.select(db.recipes).getSingle();
      expect(deleted.isDeleted, isTrue);
      expect(deleted.deletedAt, isNotNull);
      await expectPreserved(
        original.copyWith(isDeleted: true, deletedAt: Value(deleted.deletedAt)),
      );
    },
  );

  test('a completed Undo wins against an in-flight deleted list', () async {
    downloads.clear();
    await db.recipesDao.softDeleteRecipe(recipeId);
    onDeletions = () => db.recipesDao.restoreRecipe(recipeId);
    await sync.syncUserRecipes(owner);
    await expectPreserved(original);
  });

  test('a newer local edit made while downloading wins', () async {
    final local = original.copyWith(
      lastModified: Value(DateTime(2025, 2)),
      brewTime: 125,
    );
    onDownload = () async {
      await db.update(db.recipes).replace(local);
    };
    await sync.syncUserRecipes(owner);
    await expectPreserved(local);
  });

  test('pending moderation keeps the local draft during withdrawal', () async {
    final draft = original.copyWith(
      needsModerationReview: true,
      isPublic: true,
    );
    await db.update(db.recipes).replace(draft);
    await sync.syncUserRecipes(owner);
    await expectPreserved(draft.copyWith(isPublic: false));
  });

  test('a mismatched remote owner cannot overwrite the recipe', () async {
    remote['vendor_id'] = 'usr-another';
    await sync.syncUserRecipes(owner);
    await expectPreserved(original);
  });
}
