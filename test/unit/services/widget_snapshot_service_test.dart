import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/models/user_stat_model.dart';
import 'package:coffee_timer/models/widget_snapshot.dart';
import 'package:coffee_timer/services/discovery_destinations.dart';
import 'package:coffee_timer/services/personal_recipe_discovery.dart';
import 'package:coffee_timer/services/system_discovery.dart';
import 'package:coffee_timer/services/widget_snapshot_service.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

/// Counts the diary reads, so the platform no-op can be tested in cost and
/// not only in effect — and holds reads open, so a clear can be shown to
/// overtake one.
class _CountingUserStatsDao extends UserStatsDao {
  int diaryQueries = 0;
  int? lastLimit;

  /// When set, every diary read waits on it before querying.
  Future<void>? readGate;

  _CountingUserStatsDao(super.db);

  @override
  Future<List<DiaryEntry>> fetchDiaryEntries(String locale, {int? limit}) async {
    diaryQueries++;
    lastLimit = limit;
    final gate = readGate;
    if (gate != null) await gate;
    return super.fetchDiaryEntries(locale, limit: limit);
  }
}

class _CountingDatabase extends AppDatabase {
  _CountingDatabase({super.accountScope})
    : super(NativeDatabase.memory(), enableForeignKeyConstraints: false);

  late final _CountingUserStatsDao _dao = _CountingUserStatsDao(this);

  @override
  _CountingUserStatsDao get userStatsDao => _dao;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  const channel = MethodChannel('com.coffee.timer/widgets');
  final writtenAt = DateTime.utc(2026, 12, 13, 8);
  final brewC = DateTime.utc(2026, 12, 12, 9); // newest
  final brewA = DateTime.utc(2026, 12, 12, 8);
  final brewB = DateTime.utc(2026, 12, 12, 7); // oldest

  late AppDatabase db;
  late List<MethodCall> calls;

  Future<void> brew(
    String uuid,
    String recipeId,
    DateTime at, {
    AppDatabase? database,
  }) async {
    await (database ?? db).userStatsDao.insertUserStat(
      UserStatsModel(
        statUuid: uuid,
        recipeId: recipeId,
        coffeeAmount: 15,
        waterAmount: 250,
        sweetnessSliderPosition: 1,
        strengthSliderPosition: 2,
        brewingMethodId: 'method-1',
        createdAt: at,
        isMarked: false,
        versionVector: VersionVector.initial('device-1').toString(),
        isDeleted: false,
      ),
    );
  }

  setUp(() async {
    db = openTestDatabase();
    calls = [];
    await db
        .into(db.brewingMethods)
        .insert(
          BrewingMethodsCompanion.insert(
            brewingMethodId: 'method-1',
            brewingMethod: 'V60',
          ),
        );
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: 'recipe-live',
            brewingMethodId: 'method-1',
            coffeeAmount: 15,
            waterAmount: 250,
            waterTemp: 93,
            brewTime: 180,
          ),
        );
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: 'recipe-deleted',
            brewingMethodId: 'method-1',
            coffeeAmount: 15,
            waterAmount: 250,
            waterTemp: 93,
            brewTime: 180,
            isDeleted: const Value(true),
          ),
        );
    await db
        .into(db.recipeLocalizations)
        .insert(
          RecipeLocalizationsCompanion.insert(
            id: 'recipe-live-de',
            recipeId: 'recipe-live',
            locale: 'de',
            name: 'Hario-V60-Rezept',
            grindSize: 'Mittel-fein',
            shortDescription: 'Ein Rezept',
          ),
        );
    await brew('stat-c', 'recipe-live', brewC);
    await brew('stat-a', 'recipe-deleted', brewA);
    await brew('stat-b', 'recipe-live', brewB);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    await db.close();
  });

  void registerHandler(Future<void> Function(MethodCall call)? onCall) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (onCall != null) await onCall(call);
          return true;
        });
  }

  WidgetSnapshotService service({
    Future<void> Function(MethodCall call)? onCall,
    AppDatabase? database,
  }) {
    registerHandler(onCall);
    final instance = WidgetSnapshotService(
      database: database ?? db,
      localeLanguageCode: () => 'de',
      clock: () => writtenAt,
    );
    addTearDown(instance.dispose);
    return instance;
  }

  /// Waits until [done] or a generous timeout, whichever comes first: the
  /// queue has no completion signal, so the tests watch its effects.
  Future<void> pumpUntil(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Waits a fixed stretch, past any reasonable queue work, for something
  /// that must not happen.
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));

  int saves() => calls.where((call) => call.method == 'saveWidgetSnapshot').length;

  double epoch(DateTime at) => at.millisecondsSinceEpoch / 1000.0;

  test('writes the builder’s JSON for the current language', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final snapshots = service();

    snapshots.scheduleRefresh();
    await pumpUntil(() => calls.isNotEmpty);

    expect(calls, hasLength(1));
    expect(calls.single.method, 'saveWidgetSnapshot');
    expect(jsonDecode(calls.single.arguments as String), {
      'v': 1,
      'writtenAt': epoch(writtenAt),
      'locale': 'de',
      'recentBrewTimes': [epoch(brewC), epoch(brewA), epoch(brewB)],
      'lastBrew': {
        'at': epoch(brewC),
        'methodId': 'method-1',
        'methodName': 'V60',
        'recipeId': 'recipe-live',
      },
      'lastRecipe': {
        'methodId': 'method-1',
        'methodName': 'V60',
        'recipeId': 'recipe-live',
        'recipeName': 'Hario-V60-Rezept',
      },
    });
  });

  for (final userId in [null, 'alice']) {
    final owner = userId ?? 'anonymous';
    test('signed-out $owner widgets keep owned recipes when search is off',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final library = _CountingDatabase(
        accountScope: AccountDatabaseScope(
          userId: userId,
          partitionId: userId ?? 'offline:1',
          supabaseUrl: 'https://example.invalid',
          supabaseKey: 'key',
          currentSession: () => null,
          localPartitionIsActive: () => true,
        ),
      );
      addTearDown(library.close);
      SharedPreferences.setMockInitialValues({'personalRecipeDiscovery': false});
      final discovery = PersonalRecipeDiscovery(
        await SharedPreferences.getInstance(),
        supported: true,
      );
      addTearDown(discovery.dispose);
      expect(discovery.ownerFor(library), isNull);

      await library.into(library.brewingMethods).insert(
        BrewingMethodsCompanion.insert(
          brewingMethodId: 'method-1',
          brewingMethod: 'V60',
        ),
      );

      Future<void> seed(String id, String vendor, String name) async {
        await library.into(library.recipes).insert(
          RecipesCompanion.insert(
            id: id,
            vendorId: Value(vendor),
            isImported: const Value(true),
            importId: const Value('source-secret'),
            brewingMethodId: 'method-1',
            coffeeAmount: 15,
            waterAmount: 250,
            waterTemp: 93,
            brewTime: 180,
          ),
        );
        await library.into(library.recipeLocalizations).insert(
          RecipeLocalizationsCompanion.insert(
            id: '$id-fr',
            recipeId: id,
            locale: 'fr',
            name: name,
            grindSize: 'Fine',
            shortDescription: 'notes-secret',
          ),
        );
      }

      final id = 'usr-$owner-saved';
      await seed(id, 'usr-$owner', 'Mon café');
      await seed('usr-other-copy', 'usr-other', 'Foreign name');
      await seed('usr-$owner-mismatch', 'usr-other', 'Mismatched name');
      await brew('a', id, brewB, database: library);
      await brew('b', 'usr-$owner-mismatch', brewA, database: library);
      await brew('c', 'usr-other-copy', brewC, database: library);

      final snapshots = service(database: library);
      snapshots.scheduleRefresh();
      await pumpUntil(() => saves() == 1);

      Map<String, dynamic> latest() =>
          jsonDecode(calls.last.arguments as String) as Map<String, dynamic>;
      final token = PersonalRecipeDiscovery.identifier(library, id);
      expect(latest()['recentBrewTimes'], hasLength(3));
      expect(latest()['lastBrew'], isNot(contains('recipeId')));
      expect(latest()['lastRecipe']['recipeId'], token);
      expect(latest()['lastRecipe']['recipeName'], 'Mon café');
      for (final private in ['usr-', 'secret', 'Foreign', 'Mismatched']) {
        expect(calls.last.arguments as String, isNot(contains(private)));
      }

      await brew('d', id, writtenAt, database: library);
      await pumpUntil(() => saves() == 2);
      expect(latest()['lastBrew']['recipeId'], token);
      expect(latest()['lastRecipe']['recipeId'], token);
      expect(calls.last.arguments as String, isNot(contains(id)));

      // A real snapshot tap still works, while the same token from the
      // disabled search index must no longer open anything.
      final destinations = DiscoveryDestinations(library, personal: discovery);
      final tap = await destinations.widgetRecipe(
        latest()['lastBrew']['recipeId'] as String,
      );
      expect(tap?.args?.recipeId, id);
      expect(tap?.args?.brewingMethodId, 'method-1');
      expect(await destinations.widgetRecipe(id), isNull);
      final stale = DiscoveryLaunch.parse({
        'source': 'app_intent',
        'action': 'recipe',
        'id': token,
      })!;
      expect(await destinations.resolve(stale, hiddenMethods: {}), isNull);
      await library.recipesDao.softDeleteRecipe(id);
      expect(await destinations.widgetRecipe(token), isNull);
    });
  }

  test('widgets and recent shortcuts break timestamp ties the same way', () async {
    await brew('stat-z', 'recipe-live', brewC);
    final diary = await db.userStatsDao.fetchDiaryEntries('de', limit: 1);
    final recent = await db.userStatsDao.fetchRecentStats(limit: 1);
    expect(diary.single.statUuid, 'stat-z');
    expect(recent.single.statUuid, 'stat-z');
  });

  test('the service asks the DAO for no more than the newest 64 rows', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final countingDb = _CountingDatabase();
    final snapshots = service(database: countingDb);

    snapshots.scheduleRefresh();
    await pumpUntil(() => calls.isNotEmpty);

    expect(countingDb.userStatsDao.diaryQueries, 1);
    expect(
      countingDb.userStatsDao.lastLimit,
      widgetSnapshotMaxRecentBrewTimes,
      reason: 'the limit is the service’s decision, not the caller’s',
    );
    await countingDb.close();
  });

  test('fetchDiaryEntries(limit:) bounds the query to the newest rows',
      () async {
    final entries = await db.userStatsDao.fetchDiaryEntries('de', limit: 2);
    expect(entries.map((entry) => entry.statUuid), ['stat-c', 'stat-a']);
    expect(
      (await db.userStatsDao.fetchDiaryEntries('de')).length,
      3,
      reason: 'the unbounded query keeps reading the whole diary',
    );
  });

  test('the newest brew keeps its recipeId only while the recipe is live',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    registerHandler(null);
    // Same brews, but every recipe tombstoned or gone: the last brew stays
    // (its time and method survive), while its recipeId and the last
    // recipe are left out.
    await db.recipesDao.softDeleteRecipe('recipe-live');

    final snapshots = WidgetSnapshotService(
      database: db,
      localeLanguageCode: () => 'de',
      clock: () => writtenAt,
    );

    snapshots.scheduleRefresh();
    await pumpUntil(() => calls.isNotEmpty);

    final payload =
        jsonDecode(calls.single.arguments as String) as Map<String, Object?>;
    final lastBrew = payload['lastBrew']! as Map<String, Object?>;
    expect(lastBrew.containsKey('recipeId'), isFalse);
    expect(payload.containsKey('lastRecipe'), isFalse);
    expect(lastBrew['methodName'], 'V60');
    expect(payload['recentBrewTimes'], hasLength(3));
  });

  test('nothing is written before a refresh is scheduled', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    service();

    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(calls, isEmpty, reason: 'constructing the service writes nothing');
  });

  test('a no-op off iOS: no query runs and no channel method is called',
      () async {
    // The channel's native side is iOS-only: off it a refresh must not even
    // read the database, let alone touch the channel.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final countingDb = _CountingDatabase();
    registerHandler(null);
    final snapshots = WidgetSnapshotService(
      database: countingDb,
      localeLanguageCode: () => 'de',
      clock: () => writtenAt,
    );

    snapshots.scheduleRefresh();
    await settle();

    expect(countingDb.userStatsDao.diaryQueries, 0,
        reason: 'the diary is not read');
    expect(calls, isEmpty, reason: 'the channel is not called');
    await countingDb.close();

    // On iOS without a native handler the MissingPluginException is caught:
    // never throws.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    snapshots.scheduleRefresh();
    await WidgetSnapshotService.clearPlatformSnapshot();
    await settle();
    expect(calls, isEmpty);
  });

  test('a burst of ticks collapses into one write plus a trailing one',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final firstWriteEntered = Completer<void>();
    final releaseFirstWrite = Completer<void>();
    var savesSeen = 0;
    final snapshots = service(
      onCall: (call) async {
        if (call.method != 'saveWidgetSnapshot') return;
        savesSeen++;
        if (savesSeen == 1) {
          firstWriteEntered.complete();
          // Hold the first write open so the ticks below land during it.
          await releaseFirstWrite.future;
        }
      },
    );

    snapshots.scheduleRefresh();
    await firstWriteEntered.future;
    snapshots.scheduleRefresh();
    snapshots.scheduleRefresh();
    releaseFirstWrite.complete();

    await pumpUntil(() => savesSeen >= 2);
    // The wait-until-idle part: a third save must not arrive once the
    // queue has had time to run everything it could have queued.
    await settle();
    expect(savesSeen, 2, reason: 'three ticks: the write in flight and one trailing');
    expect(saves(), 2);
  });

  test('a write overtaken by disposal publishes nothing more', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final firstWriteEntered = Completer<void>();
    final releaseFirstWrite = Completer<void>();
    var savesSeen = 0;
    final snapshots = service(
      onCall: (call) async {
        if (call.method != 'saveWidgetSnapshot') return;
        savesSeen++;
        if (savesSeen == 1) {
          firstWriteEntered.complete();
          await releaseFirstWrite.future;
        }
      },
    );

    snapshots.scheduleRefresh();
    await firstWriteEntered.future;
    snapshots.dispose();
    releaseFirstWrite.complete();

    await settle();
    expect(savesSeen, 1, reason: 'no trailing write after dispose');
  });

  test('the shell’s clear, then an old partition read finishing late, '
      'sends no save', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var partitionActive = true;
    final countingDb = _CountingDatabase(
      accountScope: AccountDatabaseScope(
        userId: 'user-1',
        partitionId: 'user-1',
        supabaseUrl: 'http://localhost:54321',
        supabaseKey: 'test-anon-key',
        currentSession: () => null,
        localPartitionIsActive: () => partitionActive,
      ),
    );
    await countingDb
        .into(countingDb.brewingMethods)
        .insert(
          BrewingMethodsCompanion.insert(
            brewingMethodId: 'method-1',
            brewingMethod: 'V60',
          ),
        );
    final readGate = Completer<void>();
    countingDb.userStatsDao.readGate = readGate.future;
    final snapshots = service(database: countingDb);

    snapshots.scheduleRefresh();
    await pumpUntil(() => countingDb.userStatsDao.diaryQueries == 1);

    // The sign-out: the shell clears the snapshot over the channel and the
    // partition stops being the active one, while the old account's read
    // is still in flight. What holds the guarantee is not the clear — it
    // is the `accountScope.isLocalLibraryActive` check right before the
    // save: the late read lands into nothing.
    await WidgetSnapshotService.clearPlatformSnapshot();
    partitionActive = false;
    readGate.complete();

    await settle();

    expect(
      calls.where((call) => call.method == 'clearWidgetSnapshot'),
      hasLength(1),
      reason: 'the clear went out while the read was in flight',
    );
    expect(
      calls.where((call) => call.method == 'saveWidgetSnapshot'),
      isEmpty,
      reason: 'the old account’s read must not save over the clear',
    );
    await countingDb.close();
  });

  test('clearPlatformSnapshot sends the clear on iOS and no-ops off iOS',
      () async {
    registerHandler(null);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await WidgetSnapshotService.clearPlatformSnapshot();
    expect(calls, isEmpty);

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await WidgetSnapshotService.clearPlatformSnapshot();
    expect(calls, hasLength(1));
    expect(calls.single.method, 'clearWidgetSnapshot');
  });

  test('a save is skipped when the partition is no longer the active one',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final scopedDb = AppDatabase(
      NativeDatabase.memory(),
      enableForeignKeyConstraints: false,
      accountScope: AccountDatabaseScope(
        userId: 'user-1',
        partitionId: 'user-1',
        supabaseUrl: 'http://localhost:54321',
        supabaseKey: 'test-anon-key',
        currentSession: () => null,
        // The partition switched away from mid-read.
        localPartitionIsActive: () => false,
      ),
    );
    await scopedDb
        .into(scopedDb.brewingMethods)
        .insert(
          BrewingMethodsCompanion.insert(
            brewingMethodId: 'method-1',
            brewingMethod: 'V60',
          ),
        );
    final snapshots = service(database: scopedDb);

    snapshots.scheduleRefresh();
    await settle();

    expect(calls, isEmpty,
        reason: 'the old partition’s snapshot never lands');
    await scopedDb.close();
  });

  test('a write to each snapshot table after a refresh triggers another',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final snapshots = service();

    snapshots.scheduleRefresh();
    await pumpUntil(() => calls.isNotEmpty);
    expect(saves(), 1);

    // A late recipe change — a catalog sync committing after start-up
    // writes recipe rows without notifying any provider.
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: 'recipe-new',
            brewingMethodId: 'method-1',
            coffeeAmount: 14,
            waterAmount: 240,
            waterTemp: 92,
            brewTime: 170,
          ),
        );
    await pumpUntil(() => saves() >= 2);
    expect(saves(), 2, reason: 'a recipes row alone triggers a refresh');

    await db
        .into(db.recipeLocalizations)
        .insert(
          RecipeLocalizationsCompanion.insert(
            id: 'recipe-new-en',
            recipeId: 'recipe-new',
            locale: 'de',
            name: 'Neues Rezept',
            grindSize: 'Fein',
            shortDescription: 'Beschreibung',
          ),
        );
    await pumpUntil(() => saves() >= 3);
    expect(saves(), 3, reason: 'so does a recipeLocalizations row');

    await brew('stat-new', 'recipe-live', brewC.add(const Duration(hours: 1)));
    await pumpUntil(() => saves() >= 4);
    expect(saves(), 4, reason: 'and a new brew in userStats');

    // The method catalog is re-upserted by every sync; a renamed method
    // must reach the widget on its own.
    await (db.update(db.brewingMethods)
          ..where((methods) => methods.brewingMethodId.equals('method-1')))
        .write(BrewingMethodsCompanion(brewingMethod: const Value('V60 II')));
    await pumpUntil(() => saves() >= 5);
    expect(saves(), 5, reason: 'so does a renamed brewing method');
  });

  test('disposing cancels the table subscription: late writes refresh '
      'nothing', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final snapshots = service();

    snapshots.scheduleRefresh();
    await pumpUntil(() => calls.isNotEmpty);
    expect(saves(), 1);

    snapshots.dispose();
    await brew('stat-after-dispose', 'recipe-live', brewC.add(const Duration(hours: 2)));
    await settle();

    expect(saves(), 1, reason: 'the subscription no longer ticks the queue');
  });
}
