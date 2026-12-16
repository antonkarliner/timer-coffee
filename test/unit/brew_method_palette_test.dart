import 'dart:math' as math;

import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:coffee_timer/visual/color_schemes.dart';
import 'package:coffee_timer/utils/brew_method_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Repeats the checks of the design pass's
/// `output/design/share-cards-2/tools/palette.py` against the Dart table
/// (NOTES.md, A.10: "A unit test that reruns the checks in tools/palette.py
/// … against the Dart table"), and pins the rule-b arithmetic of A.11.
///
/// The hue-gap check to the three taste accents is not repeated: it needs the
/// full sRGB→OKLab conversion in Dart, which is not a few lines, and the hues
/// it checks are fixed constants of the generated table.
double _linear(double v) =>
    v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _linear(c.r) + 0.7152 * _linear(c.g) + 0.0722 * _linear(c.b);

/// WCAG 2.x contrast ratio, what `colour.py`'s `contrast` computes.
double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('colour table', () {
    test('the fourteen base colours in the order of A.1', () {
      expect(weekMethodBaseColours.keys.toList(), weekMethodColourOrder);
      expect(weekMethodColourOrder, hasLength(14));
    });

    test('every coloured tint keeps the ink numeral at 4.5:1 or better', () {
      for (final entry in weekMethodBaseColours.entries) {
        for (var total = 1; total <= 4; total++) {
          final tint = weekCellTint(entry.key, total);
          expect(
            _contrast(Colors.black, tint),
            greaterThanOrEqualTo(4.5),
            reason: '${entry.key} at $total brews',
          );
        }
      }
    });

    test('the neutral keeps ink at 1-3 brews and paper takes over at 4+', () {
      for (var total = 1; total <= 3; total++) {
        final tint = weekCellTint('', total);
        expect(
          _contrast(Colors.black, tint),
          greaterThanOrEqualTo(4.5),
          reason: 'neutral at $total brews',
        );
      }
      final tint4 = weekCellTint('', 4);
      expect(
        _contrast(Colors.black, tint4),
        lessThan(4.5),
        reason: 'the switch to paper must still be needed',
      );
      expect(
        _contrast(AppShareColors.paper, tint4),
        greaterThanOrEqualTo(4.5),
        reason: 'the neutral 4+ numeral is paper',
      );
    });

    test('every id of the long tail maps to the colour A.0 names', () {
      for (final entry in weekTailMethodColours.entries) {
        // Said first, so a mistyped target cannot pass as null against null.
        expect(
          weekMethodBaseColours[entry.value],
          isNotNull,
          reason: '${entry.key} borrows a colour the table has',
        );
        expect(
          weekMethodColourOrder,
          contains(entry.value),
          reason: '${entry.key} borrows a method of the table',
        );
        expect(
          weekMethodBaseColour(entry.key),
          weekMethodBaseColours[entry.value],
          reason: '${entry.key} borrows ${entry.value}',
        );
        expect(
          weekMethodColourRank(entry.key),
          weekMethodColourRank(entry.value),
          reason: '${entry.key} ties at the position of ${entry.value}',
        );
      }
    });

    test('a method the table does not know resolves to no colour', () {
      expect(weekMethodBaseColour(''), isNull);
      expect(weekMethodBaseColour('custom-method'), isNull);
      // It ranks after every known method, so a tie never puts it first.
      expect(
        weekMethodColourRank('custom-method'),
        weekMethodColourOrder.length,
      );
      expect(weekMethodColourRank(''), weekMethodColourOrder.length);
    });
  });

  group('cell tints', () {
    test('a stripe takes the fill step of the day total, divided or not', () {
      // Coloured stripes follow the day's total at every count.
      for (final id in ['v60', 'kalita']) {
        for (var total = 1; total <= 5; total++) {
          expect(
            weekCellTint(id, total, dividedCell: true),
            weekCellTint(id, total),
            reason: '$id at $total brews',
          );
        }
      }
      // The neutral follows it too, up to the divided-day cap of point 8.
      for (var total = 1; total <= 3; total++) {
        expect(
          weekCellTint('', total, dividedCell: true),
          weekCellTint('', total),
          reason: 'neutral at $total brews',
        );
      }
    });

    test('the neutral stripe on a divided day of 4+ is capped at 50%', () {
      expect(weekCellTint('', 4, dividedCell: true), weekCellTint('', 3));
      expect(weekCellTint('', 5, dividedCell: true), weekCellTint('', 3));
      // An undivided neutral cell keeps its own fourth step.
      expect(weekCellTint('', 4), isNot(weekCellTint('', 3)));
    });

    test('the fill steps are A.2’s, and the tint darkens with the count', () {
      expect(weekColouredFillSteps, [0.36, 0.55, 0.75, 0.95]);
      expect(weekNeutralFillSteps, [0.22, 0.36, 0.50, 0.68]);
      double? previous;
      for (var n = 1; n <= 4; n++) {
        final luminance = weekCellTint('v60', n).computeLuminance();
        if (previous != null) {
          expect(luminance, lessThan(previous), reason: 'v60 at $n brews');
        }
        previous = luminance;
      }
    });
  });

  group('layoutWeekDayCell (rule b, A.11)', () {
    test('one method in the day: no stripes, the cell as it was', () {
      final layout = layoutWeekDayCell(
        dayTotal: 3,
        dayMethods: const [('v60', 3)],
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      expect(layout.dividedCell, isFalse);
      expect(layout.stripes, isEmpty);
      expect(layout.numeralColor, Colors.black);
    });

    test('the lead is from the left; a day tie goes to the week lead', () {
      // A 2 + 2 day; the week belongs to Switch, so Switch leads.
      final layout = layoutWeekDayCell(
        dayTotal: 4,
        dayMethods: const [('v60', 2), ('switch', 2)],
        isWeekTop: (id) => id == 'switch',
        cellWidth: 41,
      );
      expect(layout.stripes.map((s) => s.methodId), ['switch', 'v60']);
    });

    test('a day tie with no week lead goes to the one higher in the table', () {
      final layout = layoutWeekDayCell(
        dayTotal: 4,
        dayMethods: const [('kalita', 2), ('v60', 2)],
        isWeekTop: (id) => id == 'aeropress',
        cellWidth: 41,
      );
      expect(layout.stripes.map((s) => s.methodId), ['v60', 'kalita']);
    });

    test('the rest follow in descending brews, ties in the table order', () {
      final layout = layoutWeekDayCell(
        dayTotal: 5,
        dayMethods: const [('kalita', 1), ('origami', 3), ('chemex', 1)],
        isWeekTop: (id) => id == 'origami',
        cellWidth: 60,
      );
      expect(
        layout.stripes.map((s) => s.methodId),
        ['origami', 'chemex', 'kalita'],
      );
    });

    test('widths are the method share of the cell', () {
      final layout = layoutWeekDayCell(
        dayTotal: 3,
        dayMethods: const [('v60', 2), ('switch', 1)],
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      expect(layout.stripes[0].width, closeTo(41 * 2 / 3, 1e-9));
      expect(layout.stripes[1].width, closeTo(41 * 1 / 3, 1e-9));
      expect(layout.stripesWidth, closeTo(41, 1e-9));
    });

    test('three single brews draw thirds', () {
      final layout = layoutWeekDayCell(
        dayTotal: 3,
        dayMethods: const [('v60', 1), ('switch', 1), ('aeropress', 1)],
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      for (final stripe in layout.stripes) {
        expect(stripe.width, closeTo(41 / 3, 1e-9));
      }
      expect(layout.stripesWidth, closeTo(41, 1e-9));
    });

    test(
      'a clamped stripe takes 4 pt and the others give back in proportion '
      '(15 + 1 is 37 + 4 in a 41 pt cell)',
      () {
        final layout = layoutWeekDayCell(
          dayTotal: 16,
          dayMethods: const [('v60', 15), ('switch', 1)],
          isWeekTop: (id) => id == 'v60',
          cellWidth: 41,
        );
        expect(layout.stripes[0].width, closeTo(37, 1e-9));
        expect(layout.stripes[1].width, closeTo(AppSpacing.xs, 1e-9));
        expect(layout.stripesWidth, closeTo(41, 1e-9));
      },
    );

    test('every divided cell keeps the ink numeral', () {
      // The neutral stripe would turn the numeral paper if the cell were
      // undivided; divided, the numeral stays ink (A.11, points 6 and 8).
      final layout = layoutWeekDayCell(
        dayTotal: 4,
        dayMethods: const [('v60', 2), ('switch', 2)],
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      expect(layout.numeralColor, Colors.black);
    });

    test('an undivided neutral cell of 4+ keeps its paper numeral', () {
      final layout = layoutWeekDayCell(
        dayTotal: 4,
        dayMethods: const [('custom-press', 4)],
        isWeekTop: (id) => id == 'custom-press',
        cellWidth: 41,
      );
      expect(layout.dividedCell, isFalse);
      expect(layout.numeralColor, AppShareColors.paper);
    });

    test('a method the table does not know draws the neutral grey', () {
      final layout = layoutWeekDayCell(
        dayTotal: 2,
        dayMethods: const [('v60', 1), ('mystery-method', 1)],
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      // v60 leads the day tie: it is the week's most used method.
      expect(
        layout.stripes.map((s) => s.methodId),
        ['v60', 'mystery-method'],
      );
      expect(layout.stripes[0].width, closeTo(41 / 2, 1e-9));
      expect(layout.stripes[1].width, closeTo(41 / 2, 1e-9));
    });

    test('three tied leaders: the week lead first, the rest in table order', () {
      // Only the lead's tie reads the week. Ordering the others by weekly
      // brews would let a method with no lead of its day take a stripe.
      final layout = layoutWeekDayCell(
        dayTotal: 3,
        dayMethods: const [('switch', 1), ('aeropress', 1), ('v60', 1)],
        isWeekTop: (id) => id == 'aeropress',
        cellWidth: 41,
      );
      expect(
        layout.stripes.map((s) => s.methodId),
        ['aeropress', 'v60', 'switch'],
      );
    });

    test('two unknown methods of a tied day keep the order first brewed', () {
      // No table rank tells them apart; List.sort is not stable.
      final layout = layoutWeekDayCell(
        dayTotal: 2,
        dayMethods: const [('mystery-b', 1), ('mystery-a', 1)],
        isWeekTop: (_) => false,
        cellWidth: 41,
      );
      expect(
        layout.stripes.map((s) => s.methodId),
        ['mystery-b', 'mystery-a'],
      );
    });

    test('two ids of one name: the tie goes to the one the caller names', () {
      // The table ranks v60 first and a custom id last; the caller names only
      // the custom id the week's top. The rule reads the name, so the caller's
      // answer wins over the table's order.
      final layout = layoutWeekDayCell(
        dayTotal: 4,
        dayMethods: const [('v60', 2), ('custom-v60', 2)],
        isWeekTop: (id) => id == 'custom-v60',
        cellWidth: 41,
      );
      expect(layout.stripes.map((s) => s.methodId), ['custom-v60', 'v60']);
    });

    test('two top ids of one name: the first among the tied leaders wins', () {
      // Both ids are the week's top — the row counts by name, and both carry
      // it — so the day's first takes the left stripe, not the table's order.
      final layout = layoutWeekDayCell(
        dayTotal: 4,
        dayMethods: const [('custom-v60', 2), ('v60', 2)],
        isWeekTop: (id) => id == 'custom-v60' || id == 'v60',
        cellWidth: 41,
      );
      expect(layout.stripes.map((s) => s.methodId), ['custom-v60', 'v60']);
    });

    test('a day of four methods is divided: every stripe keeps the minimum', () {
      // Ten stripes of 4 pt fit the 41 pt cell, so rule b divides a
      // four-method day.
      final layout = layoutWeekDayCell(
        dayTotal: 7,
        dayMethods: const [
          ('v60', 4),
          ('switch', 1),
          ('aeropress', 1),
          ('chemex', 1),
        ],
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      expect(layout.dividedCell, isTrue);
      expect(layout.stripes, hasLength(4));
      for (final stripe in layout.stripes) {
        expect(stripe.width, greaterThanOrEqualTo(AppSpacing.xs));
      }
      expect(layout.stripesWidth, closeTo(41, 1e-9));
      expect(layout.leadMethodId, 'v60');
    });

    test('a day of ten methods is divided: ten stripes of 4.1 pt', () {
      // The boundary that stays divided: ten 4 pt stripes take 40 pt, inside
      // the 41 pt cell.
      final dayMethods = [
        ('v60', 1),
        for (final id in [
          'switch',
          'aeropress',
          'origami',
          'chemex',
          'frenchpress',
          'kalita',
          'espresso',
          'clever',
          'oreabrewer',
        ])
          (id, 1),
      ];
      final layout = layoutWeekDayCell(
        dayTotal: 10,
        dayMethods: dayMethods,
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      expect(layout.dividedCell, isTrue);
      expect(layout.stripes, hasLength(10));
      for (final stripe in layout.stripes) {
        expect(stripe.width, closeTo(41 / 10, 1e-9));
        expect(stripe.width, greaterThanOrEqualTo(AppSpacing.xs));
      }
      expect(layout.stripesWidth, closeTo(41, 1e-9));
    });

    test('a day of eleven methods is not divided: the lead colour', () {
      // Eleven stripes of 4 pt would take 44 pt, more than the 41 pt cell.
      final dayMethods = [
        ('v60', 2),
        for (final id in [
          'switch',
          'aeropress',
          'origami',
          'chemex',
          'frenchpress',
          'kalita',
          'espresso',
          'clever',
          'oreabrewer',
          'mokapot',
        ])
          (id, 1),
      ];
      final layout = layoutWeekDayCell(
        dayTotal: 12,
        dayMethods: dayMethods,
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      expect(layout.dividedCell, isFalse);
      expect(layout.stripes, isEmpty);
      expect(layout.leadMethodId, 'v60');
      expect(layout.numeralColor, Colors.black);
    });

    test('an undivided cell names the method whose colour it paints', () {
      expect(
        layoutWeekDayCell(
          dayTotal: 2,
          dayMethods: const [('chemex', 2)],
          isWeekTop: (_) => false,
          cellWidth: 41,
        ).leadMethodId,
        'chemex',
      );
      // A day too mixed to divide — eleven methods cannot all keep the
      // minimum — led by a method the table does not know: the neutral cell,
      // and its paper numeral at 4+ (A.0, point 3).
      final neutralLed = layoutWeekDayCell(
        dayTotal: 16,
        dayMethods: const [
          ('custom-press', 6),
          ('v60', 1),
          ('switch', 1),
          ('aeropress', 1),
          ('origami', 1),
          ('chemex', 1),
          ('frenchpress', 1),
          ('kalita', 1),
          ('espresso', 1),
          ('clever', 1),
          ('mokapot', 1),
        ],
        isWeekTop: (id) => id == 'v60',
        cellWidth: 41,
      );
      expect(neutralLed.dividedCell, isFalse);
      expect(neutralLed.leadMethodId, 'custom-press');
      expect(neutralLed.numeralColor, AppShareColors.paper);
    });
  });

  group('weekLegend', () {
    test('absent for a week of at most one method', () {
      expect(
        weekLegend(const {}),
        const WeekLegend(methodIds: [], overflowCount: 0),
      );
      expect(
        weekLegend(const {'v60': 9}),
        const WeekLegend(methodIds: [], overflowCount: 0),
      );
    });

    test('one painted method is listed when the week brewed more', () {
      // A day rule b cannot divide keeps every method but its lead off the
      // strip. The week still has several, and the "Most used method" row
      // can name one of those (A.8: the legend is from two methods in the
      // week), so the painted one needs its entry.
      expect(
        weekLegend(const {'v60': 2}, methodsInWeek: 4).methodIds,
        ['v60'],
      );
      expect(
        weekLegend(const {'v60': 2}, methodsInWeek: 1).methodIds,
        isEmpty,
      );
      expect(
        weekLegend(const {'v60': 0}, methodsInWeek: 4).methodIds,
        isEmpty,
      );
    });

    test('a method without a brew gets no entry', () {
      expect(
        weekLegend(const {'v60': 3, 'kalita': 0}),
        const WeekLegend(methodIds: [], overflowCount: 0),
      );
      expect(
        weekLegend(const {'v60': 3, 'switch': 2, 'kalita': 0}).methodIds,
        ['v60', 'switch'],
      );
    });

    test('two methods of one rank keep the order they were first brewed in', () {
      // wilfa borrows v60's colour, so both rank first; List.sort is not
      // stable.
      expect(
        weekLegend(const {'wilfa': 2, 'v60': 2}).methodIds,
        ['wilfa', 'v60'],
      );
      expect(
        weekLegend(const {'v60': 2, 'wilfa': 2}).methodIds,
        ['v60', 'wilfa'],
      );
    });

    test('ordered by brews in the week, ties in the table order', () {
      final legend = weekLegend(const {
        'kalita': 2,
        'v60': 4,
        'switch': 2,
        'aeropress': 1,
      });
      expect(legend.methodIds, ['v60', 'switch', 'kalita', 'aeropress']);
      expect(legend.overflowCount, 0);
    });

    test('four methods all get an entry, five leave a count of two', () {
      final four = weekLegend(const {
        'v60': 4,
        'switch': 3,
        'aeropress': 2,
        'origami': 1,
      });
      expect(four.methodIds, hasLength(4));
      expect(four.overflowCount, 0);

      final five = weekLegend(const {
        'v60': 4,
        'switch': 3,
        'aeropress': 2,
        'origami': 1,
        'chemex': 1,
      });
      expect(five.methodIds, ['v60', 'switch', 'aeropress']);
      expect(five.overflowCount, 2);
    });
  });
}
