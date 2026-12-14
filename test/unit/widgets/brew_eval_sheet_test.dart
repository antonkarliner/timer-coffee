import 'dart:async';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/user_stat_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/finish_screen.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:coffee_timer/widgets/finish/brew_eval_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/test_database.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
    );
  });

  const statUuid = 'eval-stat-1';

  Future<AppDatabase> seedDatabase() async {
    final db = openTestDatabase();
    await db.userStatsDao.insertUserStat(
      UserStatsModel(
        statUuid: statUuid,
        recipeId: 'recipe-1',
        coffeeAmount: 15,
        waterAmount: 250,
        sweetnessSliderPosition: 1,
        strengthSliderPosition: 1,
        brewingMethodId: 'v60',
        createdAt: DateTime.utc(2026, 7, 30),
        rating: 3.5,
        isMarked: false,
        entrySource: 0,
        versionVector: VersionVector.initial('eval-device').toString(),
        isDeleted: false,
      ),
    );
    return db;
  }

  Future<UserStatsModel> readStat(AppDatabase db) async =>
      (await db.userStatsDao.fetchStatByUuid(statUuid))!;

  Future<void> pumpSheet(
    WidgetTester tester, {
    required AppDatabase db,
    required UserStatProvider userStatProvider,
    double? initialRating = 3.5,
    int? initialTasteBalance,
    String? initialNotes,
    List<String> initialTags = const [],
    List<Map<String, Object?>>? trackedEvents,
    ValueChanged<double>? onRatingChanged,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<UserStatProvider>.value(
            value: userStatProvider,
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: BrewEvalSheet(
              statUuid: statUuid,
              entrySource: 'timer',
              initialRating: initialRating,
              initialTasteBalance: initialTasteBalance,
              initialNotes: initialNotes,
              initialTags: initialTags,
              onRatingChanged: onRatingChanged,
              tagSuggestionsFuture: Future.value(const ['kettle']),
              trackEvent: trackedEvents == null
                  ? null
                  : (event, properties) => trackedEvents.add({
                      'event': event,
                      ...properties,
                    }),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  UserStatProvider buildProvider(AppDatabase db) =>
      UserStatProvider(db, CoffeeBeansProvider(db, DatabaseProvider(db)));

  Future<({AppDatabase db, BrewEvalWrites writes, void Function(double) open})>
  pumpModal(WidgetTester tester) async {
    final db = await seedDatabase();
    final stats = buildProvider(db);
    addTearDown(() async {
      stats.dispose();
      await db.close();
    });
    final writes = BrewEvalWrites();
    await tester.pumpWidget(
      ChangeNotifierProvider<UserStatProvider>.value(
        value: stats,
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(),
        ),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    void open(double rating) {
      writes.enqueue(
        () => writeFinishScreenStarRating(
          userStatProvider: stats,
          statUuid: statUuid,
          rating: rating,
          entrySource: 'timer',
        ),
      );
      unawaited(
        showBrewEvalSheet(
          context,
          statUuid: statUuid,
          entrySource: 'timer',
          writes: writes,
          initialRating: rating,
        ),
      );
    }

    open(3.5);
    await tester.pumpAndSettle();
    return (db: db, writes: writes, open: open);
  }

  final notes = find.byKey(const Key('evalSheetNotesInput'));

  testWidgets('closing immediately persists all edits and a new star tap '
      'reopens the same evaluation, including clears', (tester) async {
    final modal = await pumpModal(tester);
    await tester.tap(find.text('Sour'));
    await tester.enterText(
      find.byKey(const Key('focusedTagsInput')),
      'citrus,',
    );
    await tester.enterText(notes, 'Bright');
    await tester.enterText(notes, 'Bright and sweet');
    await tester.tap(find.widgetWithIcon(IconButton, Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(BrewEvalSheet), findsNothing);
    final saved = await readStat(modal.db);
    expect(saved.notes, 'Bright and sweet');
    expect(saved.tasteBalance, -1);
    expect(saved.tags, 'citrus');

    modal.open(4.5);
    await tester.pumpAndSettle();
    expect(tester.widget<RatingBar>(find.byType(RatingBar)).initialRating, 4.5);
    expect(find.text('Bright and sweet'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Sour'))
          .selected,
      isTrue,
    );
    final tag = tester.widget<Chip>(find.widgetWithText(Chip, 'citrus'));
    tag.onDeleted!();
    await tester.enterText(notes, '');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final cleared = await readStat(modal.db);
    expect(cleared.rating, 4.5);
    expect(cleared.tasteBalance, -1);
    expect(cleared.notes, '');
    expect(cleared.tags, isNull);
    modal.open(5);
    await tester.pumpAndSettle();
    expect(find.text('Bright and sweet'), findsNothing);
    expect(find.byType(Chip), findsNothing);
  });

  testWidgets('swiping down before debounce expires saves notes', (
    tester,
  ) async {
    final modal = await pumpModal(tester);
    await tester.enterText(notes, 'Quick swipe');
    final handle =
        tester.getRect(find.byType(BottomSheet)).topCenter +
        const Offset(0, 20);
    await tester.flingFrom(handle, const Offset(0, 420), 2600);
    await tester.pumpAndSettle();
    expect(find.byType(BrewEvalSheet), findsNothing);
    expect((await readStat(modal.db)).notes, 'Quick swipe');
  });

  testWidgets('closing under slow writes then immediately rating again waits '
      'for every field and opens only the last requested sheet', (
    tester,
  ) async {
    final modal = await pumpModal(tester);
    final blocked = Completer<void>();
    modal.writes.enqueue(() => blocked.future);
    tester.widget<RatingBar>(find.byType(RatingBar)).onRatingUpdate(2);
    await tester.tap(find.text('Bitter'));
    await tester.enterText(notes, 'Before');
    await tester.pump(const Duration(milliseconds: 650));
    await tester.enterText(notes, 'After');
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(BrewEvalSheet), findsNothing);
    modal.open(4);
    modal.open(5);
    await tester.pumpAndSettle();
    expect(find.byType(BrewEvalSheet), findsNothing);
    expect((await readStat(modal.db)).notes, isNull);
    blocked.complete();
    await tester.pumpAndSettle();
    expect(find.text('After'), findsOneWidget);
    final saved = await readStat(modal.db);
    expect(saved.notes, 'After');
    expect(saved.tasteBalance, 1);
    expect(saved.rating, 5);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(BrewEvalSheet), findsNothing);
  });

  testWidgets('removing the sheet flushes exactly one pending notes event '
      'even after disposal', (tester) async {
    final db = await seedDatabase();
    final stats = buildProvider(db);
    addTearDown(() async {
      stats.dispose();
      await db.close();
    });
    final tracked = <Map<String, Object?>>[];
    await pumpSheet(
      tester,
      db: db,
      userStatProvider: stats,
      trackedEvents: tracked,
    );
    await tester.enterText(notes, 'Partial');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(notes, 'Final');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect((await readStat(db)).notes, 'Final');
    expect(tracked.single['field'], 'notes');
    expect(tracked.single['source'], 'finish_eval_sheet');
  });

  testWidgets('a failed write does not block the next edit or reopen', (
    tester,
  ) async {
    final modal = await pumpModal(tester);
    modal.writes.enqueue(() async => throw StateError('failed write'));
    await tester.enterText(notes, 'Next note');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    modal.open(4);
    await tester.pumpAndSettle();
    expect(find.text('Next note'), findsOneWidget);
    final row = await readStat(modal.db);
    expect(row.notes, 'Next note');
    expect(row.rating, 4);
  });

  testWidgets('renders pre-seeded rating', (tester) async {
    final db = await seedDatabase();
    final stats = buildProvider(db);
    addTearDown(() async {
      stats.dispose();
      await db.close();
    });

    await pumpSheet(tester, db: db, userStatProvider: stats);

    final ratingBar = tester.widget<RatingBar>(
      find.descendant(
        of: find.byKey(const Key('evalSheetRatingBar')),
        matching: find.byType(RatingBar),
      ),
    );
    expect(ratingBar.initialRating, 3.5);
  });

  testWidgets(
    'in-sheet rating edits are reported back via onRatingChanged so the '
    'finish screen star row does not strand the originally tapped value',
    (tester) async {
      final db = await seedDatabase();
      final stats = buildProvider(db);
      addTearDown(() async {
        stats.dispose();
        await db.close();
      });

      final reported = <double>[];
      await pumpSheet(
        tester,
        db: db,
        userStatProvider: stats,
        initialRating: 3.5,
        onRatingChanged: reported.add,
      );

      final bar = find.descendant(
        of: find.byKey(const Key('evalSheetRatingBar')),
        matching: find.byType(RatingBar),
      );
      // Tap the 5th star: a rating edit made inside the sheet, not on the
      // finish screen's own row.
      await tester.tapAt(tester.getCenter(bar).translate(
            tester.getSize(bar).width / 2 - 8,
            0,
          ));
      await tester.pumpAndSettle();

      expect(
        reported,
        isNotEmpty,
        reason: 'the sheet must push in-sheet rating edits back to its opener',
      );
      expect(reported.last, isNot(3.5));
    },
  );

  testWidgets(
    'rating change calls updateDiaryRating and emits diary_entry_edited '
    'with source finish_eval_sheet',
    (tester) async {
      final db = await seedDatabase();
      final stats = buildProvider(db);
      addTearDown(() async {
        stats.dispose();
        await db.close();
      });
      final tracked = <Map<String, Object?>>[];

      await pumpSheet(
        tester,
        db: db,
        userStatProvider: stats,
        trackedEvents: tracked,
      );

      final ratingBar = tester.widget<RatingBar>(
        find.descendant(
          of: find.byKey(const Key('evalSheetRatingBar')),
          matching: find.byType(RatingBar),
        ),
      );
      ratingBar.onRatingUpdate(5);
      await tester.pumpAndSettle();

      expect((await readStat(db)).rating, 5);
      expect(tracked, [
        {
          'event': 'diary_entry_edited',
          'field': 'rating',
          'entry_source': 'timer',
          'source': 'finish_eval_sheet',
        },
      ]);
    },
  );

  testWidgets(
    'taste change calls updateDiaryTasteBalance and emits the taste event',
    (tester) async {
      final db = await seedDatabase();
      final stats = buildProvider(db);
      addTearDown(() async {
        stats.dispose();
        await db.close();
      });
      final tracked = <Map<String, Object?>>[];

      await pumpSheet(
        tester,
        db: db,
        userStatProvider: stats,
        trackedEvents: tracked,
      );

      await tester.tap(find.text('Sour'));
      await tester.pumpAndSettle();

      expect((await readStat(db)).tasteBalance, -1);
      expect(
        tracked.where((e) => e['field'] == 'taste').single,
        {
          'event': 'diary_entry_edited',
          'field': 'taste',
          'entry_source': 'timer',
          'source': 'finish_eval_sheet',
        },
      );
    },
  );

  testWidgets(
    'notes change debounces then calls updateDiaryNotes and emits the '
    'notes event',
    (tester) async {
      final db = await seedDatabase();
      final stats = buildProvider(db);
      addTearDown(() async {
        stats.dispose();
        await db.close();
      });
      final tracked = <Map<String, Object?>>[];

      await pumpSheet(
        tester,
        db: db,
        userStatProvider: stats,
        trackedEvents: tracked,
      );

      await tester.enterText(
        find.byKey(const Key('evalSheetNotesInput')),
        'Bright and juicy',
      );
      // Before the debounce fires, nothing should be written yet.
      await tester.pump(const Duration(milliseconds: 200));
      expect(tracked.where((e) => e['field'] == 'notes'), isEmpty);

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      // Dismissing after a normal debounce must not write or track twice.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect((await readStat(db)).notes, 'Bright and juicy');
      expect(
        tracked.where((e) => e['field'] == 'notes').single,
        {
          'event': 'diary_entry_edited',
          'field': 'notes',
          'entry_source': 'timer',
          'source': 'finish_eval_sheet',
        },
      );
    },
  );

  testWidgets(
    'tag change calls updateDiaryTags and emits the tags event',
    (tester) async {
      final db = await seedDatabase();
      final stats = buildProvider(db);
      addTearDown(() async {
        stats.dispose();
        await db.close();
      });
      final tracked = <Map<String, Object?>>[];

      await pumpSheet(
        tester,
        db: db,
        userStatProvider: stats,
        trackedEvents: tracked,
      );

      final quickPick = find.widgetWithText(ActionChip, 'kettle');
      expect(quickPick, findsOneWidget);
      await tester.tap(quickPick);
      await tester.pumpAndSettle();

      expect((await readStat(db)).tags, 'kettle');
      expect(
        tracked.where((e) => e['field'] == 'tags').single,
        {
          'event': 'diary_entry_edited',
          'field': 'tags',
          'entry_source': 'timer',
          'source': 'finish_eval_sheet',
        },
      );
    },
  );

  testWidgets(
    'dismissing the sheet does not lose the already-saved rating',
    (tester) async {
      final db = await seedDatabase();
      final stats = buildProvider(db);
      addTearDown(() async {
        stats.dispose();
        await db.close();
      });
      final tracked = <Map<String, Object?>>[];

      // Presented as a real modal route (not embedded directly in the test
      // Scaffold) so the close button's `Navigator.pop()` has an actual
      // route to dismiss, matching real usage via `showBrewEvalSheet`.
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<UserStatProvider>.value(value: stats),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      builder: (_) => BrewEvalSheet(
                        statUuid: statUuid,
                        entrySource: 'timer',
                        initialRating: 3.5,
                        tagSuggestionsFuture: Future.value(const []),
                        trackEvent: (event, properties) => tracked.add({
                          'event': event,
                          ...properties,
                        }),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final ratingBar = tester.widget<RatingBar>(
        find.descendant(
          of: find.byKey(const Key('evalSheetRatingBar')),
          matching: find.byType(RatingBar),
        ),
      );
      ratingBar.onRatingUpdate(2);
      await tester.pumpAndSettle();
      expect((await readStat(db)).rating, 2);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.byType(BrewEvalSheet), findsNothing);
      expect((await readStat(db)).rating, 2);
    },
  );
}
