import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/utils/diary_digest.dart';
import 'package:coffee_timer/widgets/brew_diary/week_share_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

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

  DiaryWeekDigest fullDigest() => DiaryWeekDigest(
    weekStart: DateTime(2026, 7, 13),
    brewCount: 9,
    topMethodName: 'Hario Switch',
    brewsPerDay: brewsPerDay,
    methodsPerDay: methodsPerDay,
    brewsPerMethod: brewsPerMethod,
    methodNamesById: methodNamesById,
    bestCup: (label: 'Kiamugumo AB', rating: 4.5),
    dialIn: const DiaryDialInFact(
      beanName: 'Kiamugumo AB',
      methodName: 'Hario Switch',
    ),
  );

  /// A digest with fields set by hand, for the absence and overflow cases.
  DiaryWeekDigest handDigest({
    String? topMethodName,
    Map<String, int> brewsPerMethod = const {},
    Map<String, String> methodNamesById = const {},
    ({String label, double rating})? bestCup,
  }) {
    return DiaryWeekDigest(
      weekStart: DateTime(2026, 7, 13),
      brewCount: brewsPerMethod.values.fold(0, (a, b) => a + b),
      topMethodName: topMethodName,
      brewsPerDay: const [0, 0, 0, 0, 0, 0, 0],
      methodsPerDay: List.generate(7, (_) => const []),
      brewsPerMethod: brewsPerMethod,
      methodNamesById: methodNamesById,
      bestCup: bestCup,
      dialIn: null,
    );
  }

  Widget cardApp(
    DiaryWeekDigest digest, {
    Locale locale = const Locale('en'),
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
    expect(find.text('Kiamugumo AB ★ 4.5'), findsOneWidget);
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
}
