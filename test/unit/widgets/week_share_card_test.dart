import 'dart:math' as math;

import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/utils/brew_method_palette.dart';
import 'package:coffee_timer/utils/diary_digest.dart';
import 'package:coffee_timer/visual/color_schemes.dart';
import 'package:coffee_timer/widgets/brew_diary/week_share_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

/// WCAG 2.x contrast ratio, what the design pass's `colour.py` computes —
/// the same arithmetic `brew_method_palette_test.dart` reruns.
double _linear(double v) =>
    v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _linear(c.r) + 0.7152 * _linear(c.g) + 0.0722 * _linear(c.b);

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// The week share card built straight from a digest and a locale, without the
/// preview sheet (that flow is covered by the brew-diary tests).
void main() {
  // Week of Jul 13, 2026: Mon 2 Switch, Tue 1 V60, Thu 1 Switch, Fri 1 V60,
  // Sat 1 Switch, Sun 3 (2 Switch + 1 V60 — a divided day under rule b).
  const brewsPerDay = [2, 1, 0, 1, 1, 1, 3];
  final methodsPerDay = List<List<(String, int)>>.generate(7, (index) => switch (index) {
    0 => const [('switch', 2)],
    1 => const [('v60', 1)],
    3 => const [('switch', 1)],
    4 => const [('v60', 1)],
    5 => const [('switch', 1)],
    6 => const [('switch', 2), ('v60', 1)],
    _ => const [],
  });
  const brewsPerMethod = {'switch': 6, 'v60': 3};
  const methodNamesById = {'switch': 'Hario Switch', 'v60': 'V60'};

  DiaryWeekDigest fullDigest({
    ({String label, double rating})? bestCup = (
      label: 'Kiamugumo AB',
      rating: 4.5,
    ),
    String dialInBean = 'Kiamugumo AB',
    Map<String, int> weekBrewsPerMethod = brewsPerMethod,
    Map<String, String> namesById = methodNamesById,
  }) => DiaryWeekDigest(
    weekStart: DateTime(2026, 7, 13),
    brewCount: 9,
    topMethodName: 'Hario Switch',
    brewsPerDay: brewsPerDay,
    methodsPerDay: methodsPerDay,
    brewsPerMethod: weekBrewsPerMethod,
    methodNamesById: namesById,
    bestCup: bestCup,
    dialIn: DiaryDialInFact(beanName: dialInBean, methodName: 'Hario Switch'),
  );

  /// A long bean name, as roasters write them: more than the best cup's
  /// three lines hold.
  const longBean =
      'Ethiopia Guji Hambela Wamena Buku Natural Anaerobic Lot 7 Washed '
      'Station Special Preparation';

  /// A digest with fields set by hand, for the absence and overflow cases.
  /// The week's methods are all brewed on the Monday, so the strip paints
  /// each of them and the legend, which lists what the strip paints, can.
  DiaryWeekDigest handDigest({
    String? topMethodName,
    Map<String, int> brewsPerMethod = const {},
    Map<String, String> methodNamesById = const {},
    ({String label, double rating})? bestCup,
  }) {
    final monday = [
      for (final entry in brewsPerMethod.entries) (entry.key, entry.value),
    ];
    return DiaryWeekDigest(
      weekStart: DateTime(2026, 7, 13),
      brewCount: brewsPerMethod.values.fold(0, (a, b) => a + b),
      topMethodName: topMethodName,
      brewsPerDay: [monday.fold(0, (sum, m) => sum + m.$2), 0, 0, 0, 0, 0, 0],
      methodsPerDay: [monday, [], [], [], [], [], []],
      brewsPerMethod: brewsPerMethod,
      methodNamesById: methodNamesById,
      bestCup: bestCup,
      dialIn: null,
    );
  }

  Widget cardApp(
    DiaryWeekDigest digest, {
    Locale locale = const Locale('en'),
    TextDirection? direction,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<DateTimeFormatService>(
          create: (_) => DateTimeFormatService(),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        // English strings laid out right to left: what an RTL reader sees,
        // minus the translated words.
        builder: direction == null
            ? null
            : (context, child) => Directionality(
                textDirection: direction,
                child: child!,
              ),
        home: Scaffold(
          body: Center(child: WeekShareCard(digest: digest)),
        ),
      ),
    );
  }

  Finder dayCells() => find.byWidgetPredicate(
    (w) => w is SizedBox && w.width == 41.0 && w.height == 40.0,
  );

  testWidgets('shows the title, the count, seven cells and the legend', (
    tester,
  ) async {
    await tester.pumpWidget(cardApp(fullDigest()));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Week of Jul 13, 2026'), findsOneWidget);
    expect(find.text('9 brews'), findsOneWidget);
    expect(dayCells(), findsExactly(7));
    // The divided Sunday (2 Switch + 1 V60) puts both methods on the strip,
    // so the legend names both; "Hario Switch" is also the top-method row's
    // value.
    expect(find.text('Hario Switch'), findsExactly(2));
    expect(find.text('V60'), findsOneWidget);
    // The divided day draws its total once, in ink.
    expect(find.text('3'), findsOneWidget);
    // Best cup and most used method are on the card; dial-in as a sentence.
    expect(find.text('Best cup'), findsOneWidget);
    // The name and its rating are two items of the row, not one string.
    expect(find.text('Kiamugumo AB'), findsOneWidget);
    expect(find.text('★ 4.5'), findsOneWidget);
    expect(find.text('Most used method'), findsOneWidget);
    expect(
      find.textContaining('Dialed in Kiamugumo AB on Hario Switch'),
      findsOneWidget,
    );
    // No overflow count on a two-method week.
    expect(find.textContaining('more method'), findsNothing);
  });

  testWidgets('a row is absent when its fact is', (tester) async {
    final digest = handDigest(
      brewsPerMethod: const {'v60': 4, 'switch': 3},
      methodNamesById: const {'v60': 'V60', 'switch': 'Hario Switch'},
    );
    await tester.pumpWidget(cardApp(digest));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Week of'), findsOneWidget);
    expect(find.text('7 brews'), findsOneWidget);
    expect(find.text('Best cup'), findsNothing);
    expect(find.text('Most used method'), findsNothing);
    expect(find.textContaining('Dialed in'), findsNothing);
    // A two-method week still gets a legend even without the top-method row.
    expect(find.text('V60'), findsOneWidget);
    expect(find.text('Hario Switch'), findsOneWidget);
    expect(dayCells(), findsExactly(7));
  });

  testWidgets(
    'a five-method week shows the first three and a count of two',
    (tester) async {
      final digest = handDigest(
        brewsPerMethod: const {
          'v60': 4,
          'switch': 3,
          'aeropress': 2,
          'origami': 1,
          'chemex': 1,
        },
        methodNamesById: const {
          'v60': 'V60',
          'switch': 'Hario Switch',
          'aeropress': 'AeroPress',
          'origami': 'Origami Dripper',
          'chemex': 'Chemex',
        },
      );
      await tester.pumpWidget(cardApp(digest));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('V60'), findsOneWidget);
      expect(find.text('Hario Switch'), findsOneWidget);
      expect(find.text('AeroPress'), findsOneWidget);
      expect(find.text('Origami Dripper'), findsNothing);
      expect(find.text('Chemex'), findsNothing);
      expect(find.text('2 more methods'), findsOneWidget);
    },
  );

  testWidgets('the day tie reads the week’s top method by name', (tester) async {
    // One day of 2 V60 + 2 Switch; the week's top name is Switch (both ids
    // here carry one name each). V60 outranks Switch in the colour table, so
    // a card that forgot the name rule, or passed a constant, paints V60 on
    // the left stripe and fails this test.
    const tieBrewsPerDay = [4, 0, 0, 0, 0, 0, 0];
    final tieMethodsPerDay = List<List<(String, int)>>.generate(
      7,
      (index) => index == 0 ? const [('v60', 2), ('switch', 2)] : const [],
    );
    final digest = DiaryWeekDigest(
      weekStart: DateTime(2026, 7, 13),
      brewCount: 4,
      topMethodName: 'Switch',
      bestCup: null,
      dialIn: null,
      brewsPerDay: tieBrewsPerDay,
      methodsPerDay: tieMethodsPerDay,
      brewsPerMethod: const {'v60': 2, 'switch': 2},
      methodNamesById: const {'v60': 'V60', 'switch': 'Switch'},
    );
    await tester.pumpWidget(cardApp(digest));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final stripes = find.descendant(
      of: dayCells().first,
      matching: find.byType(ColoredBox),
    );
    expect(stripes, findsExactly(2));
    expect(
      tester.widget<ColoredBox>(stripes.first).color,
      weekCellTint('switch', 4, dividedCell: true),
    );
  });

  testWidgets('the legend lists only the methods the strip paints', (
    tester,
  ) async {
    // Monday: 2 V60, one colour. Tuesday and Wednesday are divided days, so
    // their stripes (Switch, V60, AeroPress, Origami) are painted too.
    // Saturday: eleven methods, one each — more stripes than the 41 pt cell
    // can divide, drawn in the lead's colour alone (French Press, the
    // table's first among them). The ten followers of that day have no
    // colour anywhere on the strip, so no legend entry (A.11, rule 4); the
    // five painted methods fill the three entries and the overflow count.
    const brewsPerDay = [2, 3, 3, 0, 0, 11, 0];
    final methodsPerDay = List<List<(String, int)>>.generate(
      7,
      (index) => switch (index) {
        0 => const [('v60', 2)],
        1 => const [('switch', 2), ('v60', 1)],
        2 => const [('aeropress', 2), ('origami', 1)],
        5 => const [
          ('frenchpress', 1),
          ('kalita', 1),
          ('espresso', 1),
          ('clever', 1),
          ('oreabrewer', 1),
          ('mokapot', 1),
          ('aprilbrewer', 1),
          ('melitacone', 1),
          ('batchbrew', 1),
          ('custom-press', 1),
          ('custom-dripper', 1),
        ],
        _ => const [],
      },
    );
    final digest = DiaryWeekDigest(
      weekStart: DateTime(2026, 7, 13),
      brewCount: 19,
      topMethodName: null,
      bestCup: null,
      dialIn: null,
      brewsPerDay: brewsPerDay,
      methodsPerDay: methodsPerDay,
      brewsPerMethod: const {
        'v60': 3,
        'switch': 2,
        'aeropress': 2,
        'origami': 1,
        'frenchpress': 1,
        'kalita': 1,
        'espresso': 1,
        'clever': 1,
        'oreabrewer': 1,
        'mokapot': 1,
        'aprilbrewer': 1,
        'melitacone': 1,
        'batchbrew': 1,
        'custom-press': 1,
        'custom-dripper': 1,
      },
      methodNamesById: const {
        'v60': 'V60',
        'switch': 'Switch',
        'aeropress': 'AeroPress',
        'origami': 'Origami Dripper',
        'frenchpress': 'French Press',
        'kalita': 'Kalita',
        'espresso': 'Espresso',
        'clever': 'Clever Dripper',
        'oreabrewer': 'Orea Brewer',
        'mokapot': 'Moka Pot',
        'aprilbrewer': 'April Brewer',
        'melitacone': 'Melita Cone',
        'batchbrew': 'Batch Brew',
        'custom-press': 'Custom Press',
        'custom-dripper': 'Custom Dripper',
      },
    );
    await tester.pumpWidget(cardApp(digest));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The three entries all have a colour on the strip: V60 and Switch hold
    // stripes (Tuesday), AeroPress leads Wednesday.
    expect(find.text('V60'), findsOneWidget);
    expect(find.text('Switch'), findsOneWidget);
    expect(find.text('AeroPress'), findsOneWidget);
    expect(find.text('2 more methods'), findsOneWidget);
    // Origami Dripper is painted but capped into the count; the followers of
    // the eleven-method day have no colour anywhere and no entry.
    expect(find.text('Origami Dripper'), findsNothing);
    expect(find.text('French Press'), findsNothing);
    expect(find.text('Kalita'), findsNothing);
    expect(find.text('Espresso'), findsNothing);
    expect(find.text('Batch Brew'), findsNothing);
  });

  testWidgets('a lone painted method is listed in a week of several', (
    tester,
  ) async {
    // Monday: eleven methods, 2 V60 among them and three ids named Kalita.
    // The day is more than the cell can divide, so the strip paints V60's
    // colour alone; the row names Kalita, whose three brews by name win the
    // week. Without the entry nothing would say which colour is V60, so the
    // legend starts from the week's methods (A.8), not the painted ones.
    final digest = handDigest(
      topMethodName: 'Kalita',
      brewsPerMethod: const {
        'v60': 2,
        'kalita-a': 1,
        'kalita-b': 1,
        'kalita-c': 1,
        'espresso': 1,
        'clever': 1,
        'aeropress': 1,
        'origami': 1,
        'chemex': 1,
        'frenchpress': 1,
        'mokapot': 1,
      },
      methodNamesById: const {
        'v60': 'V60',
        'kalita-a': 'Kalita',
        'kalita-b': 'Kalita',
        'kalita-c': 'Kalita',
        'espresso': 'Espresso',
        'clever': 'Clever Dripper',
        'aeropress': 'AeroPress',
        'origami': 'Origami Dripper',
        'chemex': 'Chemex',
        'frenchpress': 'French Press',
        'mokapot': 'Moka Pot',
      },
    );
    await tester.pumpWidget(cardApp(digest));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Kalita'), findsOneWidget);
    expect(find.text('V60'), findsOneWidget);
    expect(find.text('Espresso'), findsNothing);
  });

  testWidgets('a divided day paints stripes as tall as the cell', (
    tester,
  ) async {
    await tester.pumpWidget(cardApp(fullDigest()));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // Sunday, the divided day (2 Switch + 1 V60), is the last 41 x 40 cell in
    // tree order. Its stripes fill the cell edge to edge: 40 pt tall each,
    // their widths summing to the cell's 41.
    final stripes = find.descendant(
      of: dayCells().last,
      matching: find.byType(ColoredBox),
    );
    expect(stripes, findsExactly(2));
    var totalWidth = 0.0;
    for (final element in stripes.evaluate()) {
      final box = element.renderObject! as RenderBox;
      expect(box.size.height, 40.0);
      totalWidth += box.size.width;
    }
    expect(totalWidth, 41.0);
  });

  testWidgets('the divided day’s stripes are at the day total’s step', (
    tester,
  ) async {
    await tester.pumpWidget(cardApp(fullDigest()));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // Sunday, 2 Switch + 1 V60: every stripe is at the fill step of the
    // day's total, 3 brews (A.11, point 5) — not at the stripe's own count,
    // which would paint the two stripes at two different steps.
    final stripes = find.descendant(
      of: dayCells().last,
      matching: find.byType(ColoredBox),
    );
    expect(stripes, findsExactly(2));
    expect(
      tester.widget<ColoredBox>(stripes.first).color,
      weekCellTint('switch', 3, dividedCell: true),
    );
    expect(
      tester.widget<ColoredBox>(stripes.first).color,
      isNot(weekCellTint('switch', 2, dividedCell: true)),
    );
    expect(
      tester.widget<ColoredBox>(stripes.last).color,
      weekCellTint('v60', 3, dividedCell: true),
    );
    expect(
      tester.widget<ColoredBox>(stripes.last).color,
      isNot(weekCellTint('v60', 1, dividedCell: true)),
    );
    // The numeral of a divided cell is ink (A.11, point 6).
    final numeral = tester.widget<Text>(find.text('3'));
    expect(numeral.style?.color, Colors.black);
  });

  testWidgets('the legend swatch is the 4+ fill with the numeral’s colour', (
    tester,
  ) async {
    final digest = handDigest(
      brewsPerMethod: const {'mystery-method': 4, 'v60': 2},
      methodNamesById: const {'mystery-method': 'Mystery', 'v60': 'V60'},
    );
    await tester.pumpWidget(cardApp(digest));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The legend's two entries, most brewed first: the unknown method, then
    // V60.
    final glyphs = find.descendant(
      of: find.byType(Wrap),
      matching: find.byType(Icon),
    );
    expect(glyphs, findsExactly(2));
    final unknownIcon = tester.widget<Icon>(glyphs.first);
    final colouredIcon = tester.widget<Icon>(glyphs.last);
    // The swatch is the one ColoredBox inside the glyph's entry Stack: its
    // sibling under the Positioned.fill.
    final unknownSwatch = tester.widget<ColoredBox>(
      find.descendant(
        of: find.ancestor(of: glyphs.first, matching: find.byType(Stack)).first,
        matching: find.byType(ColoredBox),
      ),
    );
    final colouredSwatch = tester.widget<ColoredBox>(
      find.descendant(
        of: find.ancestor(of: glyphs.last, matching: find.byType(Stack)).first,
        matching: find.byType(ColoredBox),
      ),
    );
    // The unknown method keeps the neutral's darkest step, and its glyph is
    // the numeral colour there: paper (A.8, A.11 point 3) — ink on that step
    // would give 2.5:1.
    expect(unknownSwatch.color, weekCellTint('', 4));
    expect(unknownIcon.color, AppShareColors.paper);
    // A coloured method's swatch is its 95 % step and its glyph ink.
    expect(colouredSwatch.color, weekCellTint('v60', 4));
    expect(colouredIcon.color, Colors.black);
    // Both glyphs read on their swatch.
    expect(
      _contrast(unknownIcon.color!, unknownSwatch.color),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrast(colouredIcon.color!, colouredSwatch.color),
      greaterThanOrEqualTo(4.5),
    );
  });

  testWidgets('the spacing and the numeral follow the mock', (tester) async {
    await tester.pumpWidget(cardApp(fullDigest()));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The title's top: the card's 24 pt padding, then the top block's own
    // 8 pt (`.blk{padding:8px 0}`) — 8 pt below the padding.
    final card = tester.getRect(find.byType(WeekShareCard));
    final title = tester.getRect(find.textContaining('Week of Jul 13, 2026'));
    expect(title.top - card.top, 32.0);
    // The legend's first row is 12 pt below the strip
    // (`.legend{margin-top:12px}`); the strip's row shares the first cell's
    // extent, and the legend's swatch shares the legend row's.
    final stripBottom = tester.getRect(dayCells().first).bottom;
    final legendSwatch = find
        .byWidgetPredicate(
          (w) => w is SizedBox && w.width == 20.0 && w.height == 20.0,
        )
        .first;
    expect(tester.getRect(legendSwatch).top - stripBottom, 12.0);
    // The divided day's numeral is the badge style: weight 500, no override.
    final numeral = tester.widget<Text>(find.text('3'));
    expect(numeral.style?.fontWeight, FontWeight.w500);
  });

  testWidgets('the handle reads left to right under an Arabic locale', (
    tester,
  ) async {
    await tester.pumpWidget(cardApp(fullDigest(), locale: const Locale('ar')));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final handle = tester.widget<Text>(find.text('@timercoffeeapp'));
    expect(handle.textDirection, TextDirection.ltr);
    // The strip still draws all seven cells under the RTL layout.
    expect(dayCells(), findsExactly(7));
  });

  testWidgets('a long best-cup name keeps its rating on the first line', (
    tester,
  ) async {
    await tester.pumpWidget(
      cardApp(fullDigest(bestCup: (label: longBean, rating: 4.5))),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    final name = tester.getRect(find.text(longBean));
    final rating = tester.getRect(find.text('★ 4.5'));
    // The name wraps to its three lines (a line is 1.2 of 16 pt, each
    // rounded to whole pixels); the rating stays beside its first line,
    // never wrapped or pushed out.
    expect(name.height, greaterThan(16 * 1.2));
    expect(name.height, closeTo(3 * 16 * 1.2, 1));
    expect(rating.top, name.top);
    expect(rating.left, greaterThanOrEqualTo(name.right));
  });

  testWidgets(
    'four legend items take two lines; a long name is cut inside its half',
    (tester) async {
      const longName =
          'Hario Switch Hario Switch Hario Switch Hario Switch Hario Switch';
      final digest = handDigest(
        brewsPerMethod: const {
          'v60': 4,
          'switch': 3,
          'aeropress': 2,
          'origami': 1,
          'chemex': 1,
        },
        methodNamesById: const {
          'v60': 'V60',
          'switch': longName,
          'aeropress': 'AeroPress',
        },
      );
      await tester.pumpWidget(cardApp(digest));
      await tester.pump();

      expect(tester.takeException(), isNull);
      final legend = find.descendant(
        of: find.byType(WeekShareCard),
        matching: find.byType(Wrap),
      );
      // Three entries and the count: two lines of 20 pt with 4 pt between
      // them (`.legend{gap:4px 12px}`), never four.
      expect(tester.getSize(legend), const Size(312, 44));
      final card = tester.getRect(find.byType(WeekShareCard));
      final name = find.text(longName);
      // Cut by the line limit, inside the card's content.
      expect(
        tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
        isTrue,
      );
      expect(tester.getRect(name).right, lessThanOrEqualTo(card.right - 24));
    },
  );

  testWidgets('a full card keeps every fact and its brand line', (tester) async {
    // All a card can hold at once: three lines in the best cup, two in the
    // dial-in, two in the legend. In the test font that still fits the
    // design's 450 pt.
    final digest = fullDigest(
      bestCup: (label: longBean, rating: 4.5),
      dialInBean: longBean,
      weekBrewsPerMethod: const {
        'v60': 4,
        'switch': 3,
        'aeropress': 2,
        'origami': 1,
        'chemex': 1,
      },
      namesById: const {
        'v60': 'V60',
        'switch': 'Hario Switch',
        'aeropress': 'AeroPress',
      },
    );
    await tester.pumpWidget(cardApp(digest));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(WeekShareCard));
    expect(card.size, const Size(360, 450));
    expect(tester.getRect(find.text('@timercoffeeapp')).bottom,
        lessThanOrEqualTo(card.bottom - 24));
    expect(find.text('★ 4.5'), findsOneWidget);
    expect(find.textContaining('Dialed in'), findsOneWidget);
  });

  testWidgets(
    'right to left mirrors the card; the lead stripe stays on the left',
    (tester) async {
      await tester.pumpWidget(
        cardApp(fullDigest(), direction: TextDirection.rtl),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      List<Rect> rects(Finder finder) => [
        for (final element in finder.evaluate())
          tester.getRect(find.byElementPredicate((e) => e == element)),
      ];
      // The week runs from the right: Monday's cell is the right-most.
      final cells = rects(dayCells());
      expect(cells.first.left, greaterThan(cells.last.left));
      // In the divided Sunday (2 Switch + 1 V60) the lead keeps the left
      // (A.11, point 3): the wider stripe, two thirds of the cell.
      final stripes = rects(
        find.descendant(
          of: dayCells().last,
          matching: find.byType(ColoredBox),
        ),
      );
      expect(stripes.first.width, closeTo(41 * 2 / 3, 1e-6));
      expect(stripes.first.left, lessThan(stripes.last.left));
      // A fact row: the label at the start, on the right, 16 pt from the
      // value — the gap sits between them, not at the card's outer edge.
      final label = tester.getRect(find.text('Best cup'));
      final value = tester.getRect(find.text('Kiamugumo AB'));
      expect(label.left - value.right, greaterThanOrEqualTo(16));
      // The weekday labels mirror with the cells: Monday's is the rightmost.
      final mondayLabel = rects(find.text('Mon')).single;
      final sundayLabel = rects(find.text('Sun')).single;
      expect(mondayLabel.left, greaterThan(sundayLabel.left));
      // The legend mirrors too: its first entry, the most used method's, is
      // on the right.
      final swatches = rects(
        find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 20.0 && w.height == 20.0,
        ),
      );
      expect(swatches, hasLength(2));
      expect(swatches.first.left, greaterThan(swatches.last.left));
    },
  );

  testWidgets(
    'the first weekday label is Monday’s, centred over the first cell',
    (tester) async {
      await tester.pumpWidget(cardApp(fullDigest()));
      await tester.pump();

      expect(tester.takeException(), isNull);
      // The labels are formatted from 2024's New Year week: Jan 1 is a
      // Monday, so the first label names Monday.
      final monday = DateFormat.E('en').format(DateTime(2024, 1, 1));
      expect(find.text(monday), findsOneWidget);
      expect(
        tester.getRect(find.text(monday)).center.dx,
        closeTo(tester.getRect(dayCells().first).center.dx, 0.01),
      );
    },
  );

  testWidgets('a three-digit count fits its 41 pt cell in ar, fa and de', (
    tester,
  ) async {
    final digest = handDigest(
      brewsPerMethod: const {'v60': 123},
      methodNamesById: const {'v60': 'V60'},
    );
    for (final locale in const [Locale('ar'), Locale('fa'), Locale('de')]) {
      await tester.pumpWidget(cardApp(digest, locale: locale));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$locale');
      final numeral = find.descendant(
        of: dayCells().first,
        matching: find.text(
          NumberFormat.decimalPattern(locale.toString()).format(123),
        ),
      );
      expect(numeral, findsOneWidget, reason: '$locale');
      // One line of the badge style is 12 pt: the numeral neither wraps to
      // a second line nor overflows the cell.
      final paragraph = tester.renderObject<RenderParagraph>(numeral);
      expect(paragraph.size.height, closeTo(12.0, 0.5), reason: '$locale');
    }
  });

  testWidgets('the card’s title overrides the theme’s letter spacing and line height', (
    tester,
  ) async {
    await tester.pumpWidget(cardApp(fullDigest()));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The mock sets letter-spacing 0 and line-height normal, about 1.2; the
    // theme's body text has 0.25 and 1.43, so the card's style must carry
    // both overrides. Only the height is asserted elsewhere.
    final title = tester.widget<Text>(
      find.textContaining('Week of Jul 13, 2026'),
    );
    expect(title.style?.letterSpacing, 0);
    expect(title.style?.height, 1.2);
  });

  testWidgets('the card’s height is a minimum, not a fixed height', (
    tester,
  ) async {
    await tester.pumpWidget(cardApp(fullDigest()));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The container just under the card carries the height rule: minHeight
    // 450 and no finite maxHeight. A fixed 450 would clip a grown card's
    // content below the shared image's edge, so it cannot come back
    // unnoticed.
    final container = find
        .descendant(of: find.byType(WeekShareCard), matching: find.byType(Container))
        .first;
    final constraints = tester.widget<Container>(container).constraints;
    expect(constraints?.minHeight, 450);
    expect(constraints?.maxHeight, double.infinity);
  });

  testWidgets('the counts and the rating follow the locale', (tester) async {
    await tester.pumpWidget(
      cardApp(fullDigest(), locale: const Locale('de')),
    );
    await tester.pump();
    // The month strip's rating format: a comma in German.
    expect(find.text('★ 4,5'), findsOneWidget);

    await tester.pumpWidget(
      cardApp(fullDigest(), locale: const Locale('fa')),
    );
    await tester.pump();
    // Monday's two brews in Persian digits, as the week's count above is.
    expect(
      find.text(NumberFormat.decimalPattern('fa').format(2)),
      findsOneWidget,
    );
    expect(find.text('2'), findsNothing);
  });
}
