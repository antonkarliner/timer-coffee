import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/models/widget_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final newest = DateTime.utc(2026, 12, 12, 9);
  final older = DateTime.utc(2026, 12, 12, 8);

  DiaryEntry entry({
    required String statUuid,
    required String recipeId,
    String recipeName = 'Recipe',
    String brewingMethodId = 'v60',
    String methodName = 'Hario V60',
    DateTime? createdAt,
  }) => DiaryEntry(
    statUuid: statUuid,
    recipeId: recipeId,
    recipeName: recipeName,
    brewingMethodId: brewingMethodId,
    methodName: methodName,
    createdAt: createdAt ?? newest,
    coffeeAmount: 15,
    waterAmount: 250,
    isMarked: false,
  );

  /// The library the resolver stands for: recipe id → the recipe's own
  /// method id. An id left out is a deleted or missing recipe.
  WidgetSnapshotRecipeResolver resolver(Map<String, String> library) =>
      (recipeId) async => library[recipeId] == null
          ? null
          : WidgetSnapshotRecipe(methodId: library[recipeId]!, linkId: recipeId);

  test('every field, with names in the current language', () async {
    final snapshot = await buildWidgetSnapshot(
      entries: [
        entry(
          statUuid: 's1',
          recipeId: 'r1',
          recipeName: 'Hoffmann V60',
          methodName: 'Hario V60',
        ),
        entry(
          statUuid: 's2',
          recipeId: 'r-gone',
          recipeName: 'Kaffee-Rezept',
          createdAt: older,
        ),
      ],
      localeLanguageCode: 'de',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolver({
        // The recipe's own method differs from the brew's on purpose: the
        // recipe link must use the recipe's method.
        'r1': 'aeropress',
      }),
      methodNameFor: (methodId) =>
          methodId == 'aeropress' ? 'AeroPress' : 'Hario V60',
    );

    expect(snapshot.v, widgetSnapshotVersion);
    expect(snapshot.writtenAt, 1765000000);
    expect(snapshot.locale, 'de');
    expect(snapshot.recentBrewTimes, [
      newest.millisecondsSinceEpoch / 1000.0,
      older.millisecondsSinceEpoch / 1000.0,
    ]);
    final json = snapshot.toJson();
    expect(json['lastBrew'], {
      'at': newest.millisecondsSinceEpoch / 1000.0,
      'methodId': 'v60',
      'methodName': 'Hario V60',
      'recipeId': 'r1',
    });
    expect(json['lastRecipe'], {
      'methodId': 'aeropress',
      'methodName': 'AeroPress',
      'recipeId': 'r1',
      'recipeName': 'Hoffmann V60',
    });
  });

  test('lastBrew and lastRecipe are absent without a history', () async {
    final snapshot = await buildWidgetSnapshot(
      entries: const [],
      localeLanguageCode: 'en',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolver(const {}),
    );

    final json = snapshot.toJson();
    expect(json.containsKey('lastBrew'), isFalse);
    expect(json.containsKey('lastRecipe'), isFalse);
    expect(json['recentBrewTimes'], isEmpty);
    expect(json['locale'], 'en');
  });

  test('recipeId is left out when the newest recipe is deleted or missing',
      () async {
    final snapshot = await buildWidgetSnapshot(
      entries: [entry(statUuid: 's1', recipeId: 'r-gone')],
      localeLanguageCode: 'en',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolver(const {}),
    );

    final lastBrew = snapshot.toJson()['lastBrew']! as Map<String, Object?>;
    expect(lastBrew.containsKey('recipeId'), isFalse);
    expect(lastBrew['methodId'], 'v60');
    expect(snapshot.lastRecipe, isNull);
  });

  test('lastRecipe skips a brew whose recipe is gone', () async {
    final snapshot = await buildWidgetSnapshot(
      entries: [
        entry(statUuid: 's1', recipeId: 'r-gone'),
        entry(
          statUuid: 's2',
          recipeId: 'r2',
          recipeName: 'Still here',
          createdAt: older,
        ),
      ],
      localeLanguageCode: 'en',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolver({'r2': 'v60'}),
    );

    expect(snapshot.lastRecipe?.recipeId, 'r2');
    expect(snapshot.lastRecipe?.recipeName, 'Still here');
  });

  test('lastRecipe is absent when no brew has a recipe in the library',
      () async {
    final snapshot = await buildWidgetSnapshot(
      entries: [
        entry(statUuid: 's1', recipeId: 'r-gone-1'),
        entry(statUuid: 's2', recipeId: 'r-gone-2', createdAt: older),
      ],
      localeLanguageCode: 'en',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolver(const {}),
    );

    expect(snapshot.lastRecipe, isNull);
  });

  test('recentBrewTimes is capped at 64, newest first', () async {
    final entries = List.generate(
      70,
      (i) => entry(
        statUuid: 's$i',
        recipeId: 'r-gone',
        createdAt: newest.subtract(Duration(minutes: i)),
      ),
    );
    final snapshot = await buildWidgetSnapshot(
      entries: entries,
      localeLanguageCode: 'en',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolver(const {}),
    );

    final times = snapshot.recentBrewTimes;
    expect(times, hasLength(widgetSnapshotMaxRecentBrewTimes));
    expect(times.first, newest.millisecondsSinceEpoch / 1000.0);
    expect(
      times.last,
      newest
          .subtract(const Duration(minutes: 63))
          .millisecondsSinceEpoch /
          1000.0,
    );
    for (var i = 1; i < times.length; i++) {
      expect(times[i], lessThan(times[i - 1]), reason: 'index $i');
    }
  });

  test('a recipe is resolved once, however many brews used it', () async {
    final resolved = <String>{};
    Future<WidgetSnapshotRecipe?> resolve(String recipeId) async {
      resolved.add(recipeId);
      return recipeId == 'r1'
          ? WidgetSnapshotRecipe(methodId: 'v60', linkId: recipeId)
          : null;
    }

    // The walk starts at a brew whose recipe is gone, so both ids are
    // touched, and the second r1 brew does not resolve again.
    await buildWidgetSnapshot(
      entries: [
        entry(statUuid: 's3', recipeId: 'r-gone'),
        entry(statUuid: 's1', recipeId: 'r1', createdAt: older),
        entry(statUuid: 's2', recipeId: 'r1', createdAt: older),
      ],
      localeLanguageCode: 'en',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolve,
    );

    expect(resolved, {'r1', 'r-gone'}, reason: 'each recipe resolved once');
  });

  test('the walk stops at the first live recipe', () async {
    final resolved = <String>{};
    Future<WidgetSnapshotRecipe?> resolve(String recipeId) async {
      resolved.add(recipeId);
      return recipeId == 'r1'
          ? WidgetSnapshotRecipe(methodId: 'v60', linkId: recipeId)
          : null;
    }

    await buildWidgetSnapshot(
      entries: [
        entry(statUuid: 's1', recipeId: 'r1'),
        entry(statUuid: 's3', recipeId: 'r-gone', createdAt: older),
      ],
      localeLanguageCode: 'en',
      writtenAtEpochSeconds: 1765000000,
      resolveRecipe: resolve,
    );

    expect(resolved, {'r1'}, reason: 'the walk never reaches the older brew');
  });
}
