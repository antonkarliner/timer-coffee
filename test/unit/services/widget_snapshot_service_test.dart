import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/models/brewing_method_model.dart';
import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/models/user_stat_model.dart';
import 'package:coffee_timer/services/widget_snapshot_service.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

/// Counts the diary reads, so the platform no-op can be tested in cost and
/// not only in effect.
class _CountingUserStatsDao extends UserStatsDao {
  int diaryQueries = 0;

  _CountingUserStatsDao(super.db);

  @override
  Future<List<DiaryEntry>> fetchDiaryEntries(String locale, {int? limit}) {
    diaryQueries++;
    return super.fetchDiaryEntries(locale, limit: limit);
  }
}

class _CountingDatabase extends AppDatabase {
  _CountingDatabase() : super(NativeDatabase.memory(), enableForeignKeyConstraints: false);

  late final _CountingUserStatsDao _dao = _CountingUserStatsDao(this);

  @override
  _CountingUserStatsDao get userStatsDao => _dao;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.coffee.timer/widgets');
  final writtenAt = DateTime.utc(2026, 12, 13, 8);
  final brewC = DateTime.utc(2026, 12, 12, 9); // newest
  final brewA = DateTime.utc(2026, 12, 12, 8);
  final brewB = DateTime.utc(2026, 12, 12, 7); // oldest

  late AppDatabase db;
  late List<MethodCall> calls;

  Future<void> brew(String uuid, String recipeId, DateTime at) async {
    await db.userStatsDao.insertUserStat(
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
  }) {
    registerHandler(onCall);
    return WidgetSnapshotService(
      database: db,
      localeLanguageCode: () => 'de',
      brewingMethods: [
        BrewingMethodModel(brewingMethodId: 'method-1', brewingMethod: 'V60'),
      ],
      clock: () => writtenAt,
    );
  }

  double epoch(DateTime at) => at.millisecondsSinceEpoch / 1000.0;

  test('writes the builder’s JSON for the current language', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final snapshots = service();

    await snapshots.refresh();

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
      brewingMethods: [
        BrewingMethodModel(brewingMethodId: 'method-1', brewingMethod: 'V60'),
      ],
      clock: () => writtenAt,
    );

    await snapshots.refresh();

    final payload =
        jsonDecode(calls.single.arguments as String) as Map<String, Object?>;
    final lastBrew = payload['lastBrew']! as Map<String, Object?>;
    expect(lastBrew.containsKey('recipeId'), isFalse);
    expect(payload.containsKey('lastRecipe'), isFalse);
    expect(lastBrew['methodName'], 'V60');
    expect(payload['recentBrewTimes'], hasLength(3));
  });

  test('is cleared on sign-out', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final snapshots = service();

    await snapshots.clearSnapshot();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'clearWidgetSnapshot');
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
      brewingMethods: [
        BrewingMethodModel(brewingMethodId: 'method-1', brewingMethod: 'V60'),
      ],
      clock: () => writtenAt,
    );

    await snapshots.refresh();
    await snapshots.clearSnapshot();

    expect(countingDb.userStatsDao.diaryQueries, 0,
        reason: 'the diary is not read');
    expect(calls, isEmpty, reason: 'the channel is not called');
    await countingDb.close();

    // On iOS without a native handler the MissingPluginException is caught:
    // never throws.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await snapshots.refresh();
    await snapshots.clearSnapshot();
    expect(calls, isEmpty);
  });

  test('a burst of ticks collapses into one write plus a trailing one',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final firstWriteEntered = Completer<void>();
    final releaseFirstWrite = Completer<void>();
    var saves = 0;
    final snapshots = service(
      onCall: (call) async {
        if (call.method != 'saveWidgetSnapshot') return;
        saves++;
        if (saves == 1) {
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

    for (var i = 0; i < 200 && saves < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(saves, 2, reason: 'three ticks: the write in flight and one trailing');

    for (var i = 0; i < 200 && saves < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(saves, 2, reason: 'and then the queue stays quiet');
  });

  test('a write overtaken by disposal publishes nothing more', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final firstWriteEntered = Completer<void>();
    final releaseFirstWrite = Completer<void>();
    var saves = 0;
    final snapshots = service(
      onCall: (call) async {
        if (call.method != 'saveWidgetSnapshot') return;
        saves++;
        if (saves == 1) {
          firstWriteEntered.complete();
          await releaseFirstWrite.future;
        }
      },
    );

    snapshots.scheduleRefresh();
    await firstWriteEntered.future;
    snapshots.dispose();
    releaseFirstWrite.complete();

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(saves, 1, reason: 'no trailing write after dispose');
  });
}
