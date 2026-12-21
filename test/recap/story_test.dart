import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/archive_pocket.dart';
import 'package:coffee_timer/recap/collection.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/edition.dart';
import 'package:coffee_timer/recap/pack.dart';
import 'package:coffee_timer/recap/print_face.dart';
import 'package:coffee_timer/recap/print_studio.dart';
import 'package:coffee_timer/recap/recap_screen.dart';
import 'package:coffee_timer/recap/scene_art.dart';
import 'package:coffee_timer/recap/story.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show NumberFormat;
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
    final prefs = await SharedPreferences.getInstance();
    await tester.runAsync(() => AnalyticsService.initialize(prefs));
    final analytics = AnalyticsService.instance;
    addTearDown(AnalyticsService.resetForTesting);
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

    expect(find.byTooltip('Turn sound on'), findsOneWidget);
    await tap('Come inside');
    await tap('Next');
    expect(find.text('You had company.'), findsNothing);
    expect(find.text('Meet Fig.'), findsNothing);
    await tap('Spin the globe');
    expect(find.textContaining('countries and regions'), findsOneWidget);
    expect(find.textContaining('litres'), findsNothing);
    expect(find.text('My globe'), findsNothing);
    await tap('Meet Fig.');
    expect(
      find.textContaining('He keeps your seat warm and writes the reviews.'),
      findsOneWidget,
    );
    await tap('Scratch Fig’s chin');
    expect(find.text('Six stars, actually.'), findsOneWidget);
    await tap('To the window');
    await tap('Raise my cup');
    await tap('Leave the light on');
    expect(find.text('Look up.'), findsOneWidget);
    expect(find.textContaining('Skip'), findsNothing);
    await tap('A note from Anton');
    expect(find.text('Donate once or monthly'), findsOneWidget);
    await tap('Next');
    await tap('Next');
    expect(find.byTooltip('Turn sound on'), findsOneWidget);
    await tap('Keep sealed');
    expect(find.text('Fig is keeping watch from the window.'), findsOneWidget);
    await tap('Open the pack');
    await tap('Open the pack');
    expect(find.byTooltip('Turn sound on'), findsOneWidget);
    await tap('Turn over');
    await tap('Turn over');
    for (final label in ['Pin', 'Unpin']) {
      await tester.tap(find.byTooltip(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Save PNG'));
    await tester.pumpAndSettle();
    expect(find.text('Include stats and date'), findsOneWidget);
    Navigator.pop(tester.element(find.text('Include stats and date')));
    await tester.pumpAndSettle();
    await tap('Next');
    expect(find.text('Starkeeper'), findsWidgets);
    await tap('My album');
    await tap('See you in 2027.');
    expect(find.text('Fig is keeping watch from the window.'), findsOneWidget);
    expect(
      analytics.bufferedEventsForTesting
          .where((e) => e['event_name'].startsWith('wild_brews_'))
          .map((e) => [e['event_name'], e['properties']]),
      [
        ['wild_brews_story', {'action': 'started'}],
        ['wild_brews_story', {'action': 'finished'}],
        ['wild_brews_pack', {'action': 'kept'}],
        ['wild_brews_pack', {'action': 'opened'}],
        ['wild_brews_card', {'action': 'flipped'}],
        ['wild_brews_card', {'action': 'flipped'}],
        ['wild_brews_card', {'action': 'pinned'}],
        ['wild_brews_card', {'action': 'unpinned'}],
        ['wild_brews_share', {'action': 'studio_opened', 'format': 'card'}],
        ['wild_brews_card', {'action': 'browsed'}],
        ['wild_brews_album', {'action': 'viewed'}],
      ],
    );
  });
  testWidgets(
    'returning supporters can visit both giving options and still take the gift',
    (t) async {
      t.view.physicalSize = const Size(375, 812);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final album = Album(db, Diary([], [], DateTime(2027)), {}, {}, {}, true);
      final router = RootStackRouter.build(
        routes: [
          NamedRouteDef(
            name: 'Cafe',
            path: '/',
            builder: (_, _) => Scaffold(
              body: CafeStory(album: album, finish: () {}, close: () {}),
            ),
          ),
          AutoRoute(page: DonationRoute.page, path: '/donate'),
        ],
      );
      addTearDown(router.dispose);
      await t.pumpWidget(
        MaterialApp.router(
          routerConfig: router.config(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      await t.pumpAndSettle();
      for (final step in [
        'Come inside',
        'Next',
        'Spin the globe',
        'Meet Fig.',
        'Scratch Fig’s chin',
        'To the window',
        'Raise my cup',
        'Leave the light on',
        'A note from Anton',
      ]) {
        final button = find.text(step).last;
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pumpAndSettle();
      }
      expect(
        find.textContaining('Thank you for supporting Timer.Coffee.'),
        findsOneWidget,
      );
      final give = find.text('Donate once or monthly');
      await t.ensureVisible(give);
      await t.tap(give);
      await t.pumpAndSettle();
      expect(router.currentUrl, '/donate?from=yearly_recap_2026');
      expect(find.text('Monthly support'), findsOneWidget);
      expect(find.text('One-time coffee'), findsOneWidget);
      await router.maybePop();
      await t.pumpAndSettle();
      final next = find.text('Next');
      await t.ensureVisible(next);
      await t.tap(next);
      await t.pumpAndSettle();
      expect(find.text('Wait. You forgot this.'), findsOneWidget);
    },
  );

  testWidgets('tear Grand Prix, tap Air Mail, reveal the postmark and reopen', (
    t,
  ) async {
    final a = Album(
      db,
      Diary(
        [
          Cup(DateTime(2024, 2, 29), 'v60', 'a', 15, 250),
          Cup(DateTime(2025, 10, 18), 'v60', 'b', 15, 250),
        ],
        [],
        DateTime(2027),
      ),
      {},
      {},
      {},
      false,
    );
    await a.collect();
    t.view.physicalSize = const Size(375, 812);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      harness(
        db,
        Scaffold(
          body: Collection(
            a,
            onEnd: () {},
            onPicks: () async {},
            onReserve: () {},
            onReplay: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String s) async {
      final f = find.text(s).last;
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }

    expect(find.text('2025'), findsNothing);
    expect(find.text('2024'), findsNothing);
    await tap('Look under the album');
    expect(find.text('Pull it out').hitTestable(), findsOneWidget);
    await tap('Pull it out');
    Navigator.pop(t.element(find.byType(Pack)));
    await t.pumpAndSettle();
    expect(a.openedArchives, isEmpty);
    await tap('Pull it out');
    expect(find.text('Air Mail  ·  2025'), findsOneWidget);
    expect(
      find.textContaining('You brewed with Timer.Coffee in 2025'),
      findsOneWidget,
    );
    await tap('Open the pack');
    await tap('Next');
    expect(find.text('The Postmaster'), findsWidgets);
    await tap('Turn over');
    expect(
      find.textContaining('Fig was in charge of the café mail'),
      findsOneWidget,
    );
    await tap('Special delivery');
    await tap('Reveal the postmark');
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('Brews × 1'),
      ),
      findsOneWidget,
    );
    await tap('Done');
    await tap('My album');
    expect(find.text('2025'), findsOneWidget);
    expect(find.text('2024'), findsNothing);
    await tap('There’s one more underneath');
    await tap('Pull it out');
    expect(find.text('Grand Prix  ·  2024'), findsOneWidget);
    await t.drag(
      find
          .descendant(of: find.byType(Pack), matching: find.byType(Image))
          .first,
      const Offset(135, 0),
    );
    await t.pumpAndSettle();
    expect(find.text('Podium'), findsWidgets);
    await tap('Next');
    expect(find.text('The Apprentice'), findsWidgets);
    await tap('Turn over');
    expect(find.textContaining('His first shift began'), findsOneWidget);
    await tap('My album');
    expect(find.text('Pull it out'), findsNothing);
    expect(find.text('2024'), findsOneWidget);
    expect((await Album.load(db, 'en')).openedArchives, {2024, 2025});
    await tap('2025');
    expect(find.byType(Pack), findsNothing);
  });
  testWidgets(
    'a lone 2024 pack can be found and X returns to its index before exiting',
    (t) async {
      final album = Album(
        db,
        Diary(
          [Cup(DateTime(2024, 5, 4), 'v60', 'recipe', 15, 250)],
          [],
          DateTime(2027),
        ),
        {},
        {},
        {},
        false,
      );
      await album.collect();
      var closed = false;
      await t.pumpWidget(
        harness(
          db,
          Scaffold(
            body: Collection(
              album,
              onEnd: () {},
              onPicks: () async {},
              onReserve: () {},
              onReplay: () {},
              onClose: () => closed = true,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('Look under the album'));
      await tap(find.text('Pull it out'));
      expect(find.text('Grand Prix  ·  2024'), findsOneWidget);
      await tap(find.text('Open the pack'));
      await tap(find.byTooltip('Close'));
      expect(closed, isFalse);
      expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '2024')).selected,
        isTrue,
      );
      expect(find.text('2025'), findsNothing);
      expect(find.text('Pull it out'), findsNothing);
      await tap(find.byType(PrintFace).last);
      await tap(find.byTooltip('Close'));
      expect(closed, isFalse);
      expect(find.byType(PrintFace), findsNWidgets(2));
      await tap(find.byTooltip('Close'));
      expect(closed, isTrue);
    },
  );
  testWidgets('The usual keeps units together and puts guesses first', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const recipe = 'Easy and Effective V60 by Lance Hedrick';
    final cups = List.generate(
      182,
      (i) => Cup(DateTime(2026, 1, i + 1), 'v60', 'recipe', 25, 425),
    );
    final a = Album(
      db,
      Diary(cups, [], DateTime(2027)),
      {'recipe': recipe},
      {},
      {},
      false,
    );
    await tester.pumpWidget(
      harness(
        db,
        Scaffold(
          body: CafeStory(album: a, finish: () {}, close: () {}),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    await tap(find.text('Come inside'));
    expect(find.text(recipe), findsOneWidget);
    expect(find.text('25\u00a0g\u00a0/\u00a0425\u00a0g'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    for (final count in ['91', '182', '242']) {
      expect(find.widgetWithText(ElevatedButton, count), findsOneWidget);
    }
    await tap(find.text('182'));
    expect(find.text('You brewed\n$recipe'), findsOneWidget);
    expect(find.text('182\u00a0times.'), findsOneWidget);
    expect(find.text('You got it!'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
    await tap(find.byIcon(Icons.chevron_left));
    await tap(find.text('91'));
    expect(find.text('You guessed 91.'), findsOneWidget);
    expect(find.text('182\u00a0times.'), findsOneWidget);
    await tap(find.byIcon(Icons.chevron_left));
    await tap(find.byIcon(Icons.chevron_right));
    expect(find.text('182\u00a0times.'), findsOneWidget);
    expect(find.text('You guessed 91.'), findsNothing);
    expect(find.text('You got it!'), findsNothing);
  });
  test(
    'Localized answers keep the recipe and count in the right places',
    () async {
      for (final locale in AppLocalizations.supportedLocales) {
        final l = await AppLocalizations.delegate.load(locale);
        for (final n in [1, 2, 5, 21, 101, 182]) {
          final answer = l.wbUsualResult('V60', n);
          final split = answer.lastIndexOf('\n');
          expect(split, greaterThan(0), reason: answer);
          expect(answer.substring(0, split), contains('V60'));
          final count = answer.substring(split + 1);
          expect(count, isNotEmpty);
          expect(answer, isNot(contains('{')));
          if (!(locale.languageCode == 'ar' && n <= 2) &&
              !(locale.languageCode == 'ro' && n == 1)) {
            final formatted = NumberFormat.decimalPattern(
              l.localeName,
            ).format(n);
            expect(count, contains(formatted), reason: locale.toString());
          }
        }
        expect(l.wbReach('2026', 116), isNot(contains('{')));
        expect(l.wbWater(68991), isNot(contains('{')));
      }
    },
  );
  testWidgets(
    'Only card and year previews offer a tap to copy the Instagram handle',
    (t) async {
      const handle = '@timercoffeeapp';
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final writes = <String>[];
      var fail = false;
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          if (fail) throw PlatformException(code: 'denied');
          writes.add(call.arguments['text'] as String);
        }
        return null;
      });
      final d = Diary([], [], DateTime(2027));
      await t.pumpWidget(harness(db, const Scaffold()));
      final ctx = t.element(find.byType(Scaffold));
      final l = AppLocalizations.of(ctx)!;
      for (final mode in ['card', 'year', 'invite']) {
        final card = mode == 'card';
        openStudio(
          ctx,
          d,
          card: card ? Award(8, DateTime(2026, 4, 9), '× 5') : null,
          invite: mode == 'invite',
        );
        await t.pumpAndSettle();
        final reminder = find.textContaining(handle);
        final frame = find
            .ancestor(
              of: find.byType(card ? PrintFace : SceneArt),
              matching: find.byType(RepaintBoundary),
            )
            .first;
        expect(find.descendant(of: frame, matching: reminder), findsNothing);
        if (mode == 'invite') {
          expect(reminder, findsNothing);
        } else {
          expect(
            find.text(
              card ? l.wbInstagramCard(handle) : l.wbInstagramYear(handle),
            ),
            findsOneWidget,
          );
          expect(writes, card ? isEmpty : equals([handle]));
          expect(find.text('Save PNG').hitTestable(), findsOneWidget);
          if (card) {
            fail = true;
            await t.tap(reminder);
            await t.pumpAndSettle();
            expect(find.text(l.wbInstagramCopyError), findsOneWidget);
            expect(writes, isEmpty);
            fail = false;
          }
          await t.tap(reminder);
          await t.pumpAndSettle();
          expect(find.byIcon(Icons.check_rounded), findsOneWidget);
          expect(find.text(l.wbInstagramCopyError), findsNothing);
        }
        Navigator.pop(ctx);
        await t.pumpAndSettle();
      }
      expect(writes, [handle, handle]);
    },
  );

  testWidgets(
    'Each star is a brew day or a bag, and the selected format matches the print',
    (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final shelf in [false, true]) {
        final d = Diary(
          [
            if (!shelf)
              for (int i = 0; i < 768; i++)
                Cup(DateTime(2026, 1, i % 348 + 1), 'v60', 'recipe', 25, 425),
          ],
          [
            for (int i = 0; i < 98; i++)
              (id: 'bag$i', at: DateTime(2026, 1, i + 1), roaster: 'Sample'),
          ],
          DateTime(2027),
        );
        await t.pumpWidget(harness(db, const Scaffold()));
        final context = t.element(find.byType(Scaffold));
        openStudio(context, d);
        await t.pumpAndSettle();
        expect(
          find.text(
            shelf
                ? 'One star for each bag you logged.'
                : 'One star for every day you brewed.',
          ),
          findsOneWidget,
        );
        expect(find.text('98'), findsOneWidget);
        expect(find.text('348'), shelf ? findsNothing : findsOneWidget);
        expect(find.text('768'), shelf ? findsNothing : findsOneWidget);
        expect(
          t.widget<SceneArt>(find.byType(SceneArt)).stars,
          hasLength(shelf ? 98 : 348),
        );
        for (final tall in [false, true, false]) {
          final label = find.text(tall ? '9 ∶ 16' : '4 ∶ 5');
          await t.tap(label);
          await t.pumpAndSettle();
          final selector = t.widget<SegmentedButton<bool>>(
            find.byType(SegmentedButton<bool>),
          );
          expect(selector.selected, {tall});
          final print = find
              .ancestor(
                of: find.byType(SceneArt),
                matching: find.byType(RepaintBoundary),
              )
              .first;
          expect(t.getSize(print), Size(360, tall ? 640 : 450));
          expect(find.text('Save PNG').hitTestable(), findsOneWidget);
        }
        Navigator.pop(context);
        await t.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'a back issue replays only the matching story and returns to the album',
    (t) async {
      final router = RootStackRouter.build(
        routes: [
          NamedRouteDef(
            name: 'Album',
            path: '/',
            builder: (_, _) => const Scaffold(
              body: Column(children: [ArchiveStory(2024), ArchiveStory(2025)]),
            ),
          ),
          for (final name in [
            YearlyStatsStoryRoute.name,
            YearlyStatsStory25Route.name,
          ])
            NamedRouteDef(
              name: name,
              path: '/$name',
              builder: (_, _) => Scaffold(body: Text(name)),
            ),
        ],
      );
      addTearDown(router.dispose);
      await t.pumpWidget(
        MaterialApp.router(
          routerConfig: router.config(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      await t.pumpAndSettle();
      for (final year in [2024, 2025]) {
        await t.tap(find.text('Replay the $year story'));
        await t.pumpAndSettle();
        expect(
          router.current.name,
          year == 2024
              ? YearlyStatsStoryRoute.name
              : YearlyStatsStory25Route.name,
        );
        router.pop();
        await t.pumpAndSettle();
        expect(router.current.name, 'Album');
      }
    },
  );

  testWidgets(
    'Split Shift keeps the condition on the front and five dates on the back',
    (t) async {
      final award = Award(
        8,
        DateTime(2026, 1, 5),
        '× 5',
        trail: [0, 1, 2, 3, 4],
      );
      int taps = 0;
      Future<void> render(bool back) async {
        await t.pumpWidget(
          harness(
            db,
            Scaffold(
              body: Center(
                child: PrintFace(award, back: back, onAbility: () => taps++),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await render(false);
      const rule = 'On 5 different days, brew twice at least 8 hours apart.';
      expect(find.text(rule), findsOneWidget);
      expect(find.textContaining('Earned on '), findsOneWidget);
      await render(true);
      expect(find.text(rule), findsNothing);
      final ctx = t.element(find.byType(PrintFace));
      expect(
        find.text(
          award.trail
              .map((i) => dateLabel(ctx, DateTime(2026, 1, i + 1)))
              .join('\n'),
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Double exposure'));
      expect(taps, 1);
    },
  );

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
        expect(find.text('How to earn it'), findsNothing);
        final rule = ruleFor(tester.element(find.byType(PrintFace)), d);
        expect(rule, isNotEmpty, reason: d.title);
        expect(find.text(rule), findsOneWidget);
        expect(find.textContaining('Earned on'), findsNothing);
        if (d.no == 13) expect(rule, 'Brew 5 times with Hario V60.');
        if (d.no == 25) expect(rule, 'Brew 20 times with the same recipe.');
        expect(find.text('PRIVATE STATS'), findsNothing);
        expect(tester.takeException(), isNull, reason: d.title);
      }
    },
  );
}
