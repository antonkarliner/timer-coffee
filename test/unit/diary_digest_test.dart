import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/utils/diary_digest.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DiaryEntry entry({
    required String id,
    required DateTime createdAt,
    String methodName = 'V60',
    String? brewingMethodId,
    String? coffeeBeansUuid = 'bag-ethiopia',
    String? beanName = 'Ethiopia',
    String recipeName = 'Recipe',
    double? rating,
    int? tasteBalance,
  }) {
    return DiaryEntry(
      statUuid: id,
      recipeId: 'recipe-$id',
      recipeName: recipeName,
      brewingMethodId: brewingMethodId ?? methodName.toLowerCase(),
      methodName: methodName,
      createdAt: createdAt,
      coffeeAmount: 15,
      waterAmount: 250,
      rating: rating,
      tasteBalance: tasteBalance,
      isMarked: false,
      coffeeBeansUuid: coffeeBeansUuid,
      beanName: beanName,
    );
  }

  group('buildWeekDigest', () {
    test('returns null for fewer than two brews', () {
      expect(buildWeekDigest([]), isNull);
      expect(
        buildWeekDigest([
          entry(id: 'one', createdAt: DateTime.utc(2026, 7, 13, 8)),
        ]),
        isNull,
      );
    });

    test('breaks top-method count ties by the most recent brew', () {
      final digest = buildWeekDigest([
        entry(
          id: 'v60-old',
          createdAt: DateTime.utc(2026, 7, 13, 8),
          methodName: 'V60',
        ),
        entry(
          id: 'aero-old',
          createdAt: DateTime.utc(2026, 7, 14, 8),
          methodName: 'AeroPress',
        ),
        entry(
          id: 'v60-new',
          createdAt: DateTime.utc(2026, 7, 15, 8),
          methodName: 'V60',
        ),
        entry(
          id: 'aero-newest',
          createdAt: DateTime.utc(2026, 7, 16, 8),
          methodName: 'AeroPress',
        ),
      ]);

      expect(digest?.topMethodName, 'AeroPress');
      expect(digest?.weekStart, DateTime(2026, 7, 13));
    });

    test('breaks best-cup rating ties by the newest brew', () {
      final digest = buildWeekDigest([
        entry(
          id: 'older',
          createdAt: DateTime.utc(2026, 7, 13, 8),
          beanName: 'Older bean',
          rating: 4.5,
        ),
        entry(
          id: 'newer',
          createdAt: DateTime.utc(2026, 7, 14, 8),
          beanName: null,
          recipeName: 'Newer recipe',
          rating: 4.5,
        ),
      ]);

      expect(digest?.bestCup, (label: 'Newer recipe', rating: 4.5));
    });

    test(
      'reports a clear dial-in improvement for the same bean and method',
      () {
        final digest = buildWeekDigest([
          entry(
            id: 'sour',
            createdAt: DateTime.utc(2026, 7, 13, 8),
            tasteBalance: -1,
            rating: 3,
          ),
          entry(
            id: 'balanced',
            createdAt: DateTime.utc(2026, 7, 14, 8),
            tasteBalance: 0,
            rating: 4,
          ),
        ]);

        expect(digest?.dialIn?.beanName, 'Ethiopia');
        expect(digest?.dialIn?.methodName, 'V60');
      },
    );

    test('uses the newest labels for one UUID and method series', () {
      final digest = buildWeekDigest([
        entry(
          id: 'older',
          createdAt: DateTime.utc(2026, 7, 13, 8),
          beanName: 'Old label',
          methodName: 'Old V60 label',
          brewingMethodId: 'v60',
          tasteBalance: -1,
          rating: 3,
        ),
        entry(
          id: 'newer',
          createdAt: DateTime.utc(2026, 7, 14, 8),
          beanName: 'New label',
          methodName: 'V60',
          brewingMethodId: 'v60',
          tasteBalance: 0,
          rating: 4,
        ),
      ]);

      expect(digest?.dialIn?.beanName, 'New label');
      expect(digest?.dialIn?.methodName, 'V60');
    });

    test('does not merge same-named bags with different UUIDs', () {
      final digest = buildWeekDigest([
        entry(
          id: 'first-bag',
          createdAt: DateTime.utc(2026, 7, 13, 8),
          coffeeBeansUuid: 'bag-one',
          beanName: 'Kayon',
          tasteBalance: -1,
          rating: 3,
        ),
        entry(
          id: 'second-bag',
          createdAt: DateTime.utc(2026, 7, 14, 8),
          coffeeBeansUuid: 'bag-two',
          beanName: 'Kayon',
          tasteBalance: 0,
          rating: 4,
        ),
      ]);

      expect(digest?.dialIn, isNull);
    });

    test('does not merge one bag across different method IDs', () {
      final digest = buildWeekDigest([
        entry(
          id: 'first-method',
          createdAt: DateTime.utc(2026, 7, 13, 8),
          brewingMethodId: 'v60-one',
          tasteBalance: -1,
          rating: 3,
        ),
        entry(
          id: 'second-method',
          createdAt: DateTime.utc(2026, 7, 14, 8),
          brewingMethodId: 'v60-two',
          tasteBalance: 0,
          rating: 4,
        ),
      ]);

      expect(digest?.dialIn, isNull);
    });

    test('omits dial-in when no prior improvement is clearly present', () {
      final digest = buildWeekDigest([
        entry(
          id: 'first',
          createdAt: DateTime.utc(2026, 7, 13, 8),
          rating: 4.5,
        ),
        entry(
          id: 'second',
          createdAt: DateTime.utc(2026, 7, 14, 8),
          rating: 4.5,
        ),
      ]);

      expect(digest?.dialIn, isNull);
    });

    test('does not create dial-in facts for unlinked legacy entries', () {
      final older = entry(
        id: 'legacy-one',
        createdAt: DateTime.utc(2026, 7, 13, 8),
        coffeeBeansUuid: null,
        beanName: 'Kayon',
        tasteBalance: -1,
        rating: 3,
      );
      final newer = entry(
        id: 'legacy-two',
        createdAt: DateTime.utc(2026, 7, 14, 8),
        coffeeBeansUuid: null,
        beanName: 'Kayon',
        tasteBalance: 0,
        rating: 4,
      );

      expect(buildWeekDigest([older, newer])?.dialIn, isNull);
    });
  });

  group('buildWeekDigest per-day and per-method counts', () {
    // Local dates, so the Monday-to-Sunday indexing is timezone-independent.
    final monday = DateTime(2026, 7, 13, 8);
    final sunday = DateTime(2026, 7, 19, 9);

    test('counts a week into Monday-to-Sunday day cells', () {
      final digest = buildWeekDigest([
        entry(id: 'mon', createdAt: monday, methodName: 'V60'),
        entry(id: 'sun-1', createdAt: sunday, methodName: 'Hario Switch'),
        entry(id: 'sun-2', createdAt: sunday.add(const Duration(hours: 5)),
            methodName: 'Hario Switch'),
      ]);

      expect(digest?.brewCount, 3);
      expect(digest?.brewsPerDay, [1, 0, 0, 0, 0, 0, 2]);
      // The Sunday brew and the next Monday's are in different cells: the
      // week breaks after Sunday.
      expect(
        diaryWeekStart(monday),
        diaryWeekStart(sunday),
        reason: 'both fixtures belong to the same week',
      );
      expect(diaryWeekStart(sunday.add(const Duration(days: 1))),
          isNot(diaryWeekStart(sunday)));
    });

    test('a week starts on Monday at local midnight, by calendar date', () {
      // Counted in days of the calendar, not in 24-hour stretches. Where the
      // clocks change in the night, 24 hours back from a midnight after the
      // change is 23:00 the day before, and the week splits in two: Jerusalem
      // on Saturday 28 March 2026, whose week then starts on the Sunday
      // before. Reproducible only in such a zone; elsewhere this pins the
      // arithmetic across a month and a year.
      final cases = [
        (DateTime(2026, 3, 28, 12), DateTime(2026, 3, 23)),
        (DateTime(2026, 3, 29, 12), DateTime(2026, 3, 23)),
        (DateTime(2026, 3, 30, 23), DateTime(2026, 3, 30)),
        (DateTime(2026, 3, 9, 9), DateTime(2026, 3, 9)),
        // Back into another month, and into another year.
        (DateTime(2026, 7, 1, 8), DateTime(2026, 6, 29)),
        (DateTime(2026, 1, 1, 8), DateTime(2025, 12, 29)),
      ];
      for (final (date, monday) in cases) {
        final start = diaryWeekStart(date);
        expect(start, monday, reason: '$date');
        expect(start.weekday, DateTime.monday);
        expect((start.hour, start.minute), (0, 0), reason: '$date');
      }
    });

    test('summarizes one week: the oldest brew’s', () {
      final digest = buildWeekDigest([
        entry(
          id: 'jul-6',
          createdAt: DateTime(2026, 7, 6, 8),
          methodName: 'V60',
          tasteBalance: -1,
          rating: 3,
        ),
        entry(
          id: 'jul-7',
          createdAt: DateTime(2026, 7, 7, 8),
          methodName: 'V60',
          tasteBalance: 0,
          rating: 4,
        ),
        entry(
          id: 'jul-13',
          createdAt: DateTime(2026, 7, 13, 8),
          methodName: 'AeroPress',
          tasteBalance: -1,
          rating: 2,
        ),
        entry(
          id: 'jul-14',
          createdAt: DateTime(2026, 7, 14, 8),
          methodName: 'AeroPress',
          tasteBalance: 0,
          rating: 5,
        ),
      ]);

      expect(digest?.weekStart, DateTime(2026, 7, 6));
      expect(digest?.brewCount, 2);
      expect(digest?.brewsPerDay, [1, 1, 0, 0, 0, 0, 0]);
      expect(digest?.topMethodName, 'V60');
      // The best cup and the dial-in fact come from the kept week too. The
      // newer week's two brews repeat the kept week's day pattern, so only
      // these two catch a digest that reached into it: it would name the
      // AeroPress (its 5) and its dial-in.
      expect(digest?.bestCup, (label: 'Ethiopia', rating: 4.0));
      expect(digest?.dialIn?.beanName, 'Ethiopia');
      expect(digest?.dialIn?.methodName, 'V60');
    });

    test('one method id with two names: the newest brew’s label wins', () {
      final digest = buildWeekDigest([
        entry(
          id: 'old-label',
          createdAt: monday,
          methodName: 'Hario Switch',
          brewingMethodId: 'switch',
        ),
        entry(
          id: 'new-label',
          createdAt: sunday,
          methodName: 'Switch',
          brewingMethodId: 'switch',
        ),
      ]);

      // The week is walked oldest first, so the newest label overwrites the
      // oldest's.
      expect(digest?.methodNamesById['switch'], 'Switch');
      // One id is one method: the brews are counted by id, whatever label
      // each brew carries.
      expect(digest?.brewsPerMethod, {'switch': 2});
    });

    test('returns null when the oldest week holds a single brew', () {
      expect(
        buildWeekDigest([
          entry(id: 'jul-6', createdAt: DateTime(2026, 7, 6, 8)),
          entry(id: 'jul-13', createdAt: DateTime(2026, 7, 13, 8)),
        ]),
        isNull,
      );
    });

    test('the name count spans the ids that share a name', () {
      // Three brews of v60 and three of a custom id, all named "V60", beat
      // the four named "Switch": the week's top method is counted by name,
      // across the two ids that carry it, and the names keep every id.
      final digest = buildWeekDigest([
        entry(
          id: 'v60-a',
          createdAt: DateTime(2026, 7, 13, 8),
          methodName: 'V60',
          brewingMethodId: 'v60',
        ),
        entry(
          id: 'v60-b',
          createdAt: DateTime(2026, 7, 14, 8),
          methodName: 'V60',
          brewingMethodId: 'v60',
        ),
        entry(
          id: 'v60-c',
          createdAt: DateTime(2026, 7, 15, 8),
          methodName: 'V60',
          brewingMethodId: 'v60',
        ),
        entry(
          id: 'custom-a',
          createdAt: DateTime(2026, 7, 13, 9),
          methodName: 'V60',
          brewingMethodId: 'my-v60',
        ),
        entry(
          id: 'custom-b',
          createdAt: DateTime(2026, 7, 14, 9),
          methodName: 'V60',
          brewingMethodId: 'my-v60',
        ),
        entry(
          id: 'custom-c',
          createdAt: DateTime(2026, 7, 15, 9),
          methodName: 'V60',
          brewingMethodId: 'my-v60',
        ),
        entry(
          id: 'switch-a',
          createdAt: DateTime(2026, 7, 16, 8),
          methodName: 'Switch',
          brewingMethodId: 'switch',
        ),
        entry(
          id: 'switch-b',
          createdAt: DateTime(2026, 7, 17, 8),
          methodName: 'Switch',
          brewingMethodId: 'switch',
        ),
        entry(
          id: 'switch-c',
          createdAt: DateTime(2026, 7, 18, 8),
          methodName: 'Switch',
          brewingMethodId: 'switch',
        ),
        entry(
          id: 'switch-d',
          createdAt: DateTime(2026, 7, 19, 8),
          methodName: 'Switch',
          brewingMethodId: 'switch',
        ),
      ]);

      expect(digest?.topMethodName, 'V60');
      expect(digest?.methodNamesById, {
        'v60': 'V60',
        'my-v60': 'V60',
        'switch': 'Switch',
      });
    });

    test('lists per-day brews per method id in first-seen order', () {
      final digest = buildWeekDigest([
        entry(
          id: 'wed',
          createdAt: DateTime(2026, 7, 15, 8),
          methodName: 'V60',
          brewingMethodId: ' v60 ',
        ),
        entry(
          id: 'thu',
          createdAt: DateTime(2026, 7, 16, 8),
          methodName: 'Hario Switch',
          brewingMethodId: 'switch',
        ),
        entry(
          id: 'fri',
          createdAt: DateTime(2026, 7, 17, 8),
          methodName: 'V60',
          brewingMethodId: ' v60 ',
        ),
      ]);

      expect(digest?.methodsPerDay[0], isEmpty);
      expect(digest?.methodsPerDay[2], hasLength(1));
      expect(digest?.methodsPerDay[2].first, ('v60', 1));
      expect(digest?.methodsPerDay[3].first, ('switch', 1));
      expect(digest?.methodsPerDay[4].first, ('v60', 1));
      expect(digest?.brewsPerMethod, {'v60': 2, 'switch': 1});
      // Keyed by the trimmed brewing method id, never by name.
      expect(digest?.topMethodName, 'V60');
      expect(digest?.methodNamesById, {'v60': 'V60', 'switch': 'Hario Switch'});
    });

    test('a brew with an empty method id is a method the table does not know', () {
      final digest = buildWeekDigest([
        entry(
          id: 'named',
          createdAt: monday,
          methodName: 'V60',
          brewingMethodId: 'v60',
        ),
        entry(
          id: 'unnamed',
          createdAt: sunday,
          methodName: 'Cold Brew',
          brewingMethodId: '  ',
        ),
      ]);

      expect(digest?.brewsPerMethod, {'v60': 1, '': 1});
      expect(digest?.methodNamesById[''], 'Cold Brew');
      // The tie goes to the most recent brew: the week's top name is the
      // newest brew's.
      expect(digest?.topMethodName, 'Cold Brew');
      // The weekday cells still count the brew.
      expect(digest?.brewsPerDay, [1, 0, 0, 0, 0, 0, 1]);
    });
  });

  test('normalizes linked bag identity without a name fallback', () {
    final linked = entry(
      id: 'linked',
      createdAt: DateTime.utc(2026, 7, 13, 8),
      coffeeBeansUuid: '  bag-id  ',
    );
    final unlinked = entry(
      id: 'unlinked',
      createdAt: DateTime.utc(2026, 7, 13, 8),
      coffeeBeansUuid: ' ',
      beanName: 'Kayon',
    );

    expect(linked.normalizedBagIdentity, 'bag-id');
    expect(unlinked.normalizedBagIdentity, isNull);
  });

  test(
    'onThisDay matches month and day, excludes current year, newest first',
    () {
      final matches = onThisDay([
        entry(id: 'current', createdAt: DateTime(2026, 7, 13, 8)),
        entry(id: 'wrong-day', createdAt: DateTime(2025, 7, 12, 8)),
        entry(id: 'older', createdAt: DateTime(2023, 7, 13, 8)),
        entry(id: 'newer', createdAt: DateTime(2025, 7, 13, 8)),
        entry(id: 'future', createdAt: DateTime(2027, 7, 13, 8)),
      ], DateTime(2026, 7, 13));

      expect(matches.map((entry) => entry.statUuid), ['newer', 'older']);
    },
  );
}
