import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/edition.dart';
import 'package:coffee_timer/recap/print_face.dart';
import 'package:coffee_timer/recap/recap_screen.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget harness(AppDatabase db, Widget child, {String locale = 'en'}) =>
    MultiProvider(
      providers: [
        Provider.value(value: db),
        ChangeNotifierProvider(create: (_) => DateTimeFormatService()),
      ],
      child: MaterialApp(
        locale: Locale(locale),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );

void main() {
  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() async => db.close());
  testWidgets('No-history visit, toast, note, gift, album and awake Fig', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(harness(db, const RecapScreen()));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final button = find.text(label).first;
      expect(button, findsOneWidget);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await tap('Come inside');
    await tap('Next');
    await tap('Meet Fig.');
    await tap('Scratch Fig’s chin');
    await tap('To the window');
    await tap('Raise my cup');
    await tap('Leave the light on');
    expect(find.text('Look up.'), findsOneWidget);
    expect(find.textContaining('Skip'), findsNothing);
    await tap('A note from Anton');
    expect(find.text('Donate once or monthly'), findsOneWidget);
    await tap('Next');
    await tap('Next');
    await tap('Keep sealed');
    expect(find.text('Fig is keeping watch from the window.'), findsOneWidget);
    await tap('Open the pack');
    await tap('Open the pack');
    await tap('Turn over');
    await tap('Turn over');
    await tester.tap(find.byTooltip('Save PNG'));
    await tester.pumpAndSettle();
    expect(find.text('Include stats and date'), findsOneWidget);
    Navigator.pop(tester.element(find.text('Include stats and date')));
    await tester.pumpAndSettle();
    await tap('Next');
    expect(find.text('Sunkeeper'), findsWidgets);
    await tap('My album');
    await tap('See you in 2027.');
    expect(find.text('Fig is keeping watch from the window.'), findsOneWidget);
  });
  testWidgets('A repeated order offers the correct answer with two decoys', (
    tester,
  ) async {
    final cups = List.generate(
      47,
      (i) => Cup(DateTime(2026, 1, i + 1), 'v60', 'recipe', 15, 250),
    );
    final a = Album(db, Diary(cups, [], DateTime(2027)), {}, {}, {}, false);
    await tester.pumpWidget(
      harness(
        db,
        Scaffold(
          body: CafeStory(album: a, finish: () {}, close: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Come inside'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('47'));
    await tester.pumpAndSettle();
    expect(find.text('47 ×'), findsOneWidget);
  });
  testWidgets(
    'print surfaces fit every design and keep the rule and mark on private exports',
    (tester) async {
      for (final d in edition.values) {
        final a = Award(d.no, DateTime(2026, 12, 16), 'PRIVATE STATS');
        await tester.pumpWidget(
          harness(
            db,
            Scaffold(
              body: Center(
                child: SizedBox(
                  width: 280,
                  child: PrintFace(a, stats: false, seal: 'ABC'),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Timer.Coffee'), findsOneWidget);
        expect(find.text('How to earn it'), findsOneWidget);
        expect(find.text('PRIVATE STATS'), findsNothing);
        expect(tester.takeException(), isNull, reason: d.title);
      }
    },
  );
}
