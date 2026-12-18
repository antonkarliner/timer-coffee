import 'dart:async';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/diary_entry.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/manual_brew_entry_screen.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/utils/diary_digest.dart';
import 'package:coffee_timer/widgets/brew_diary/diary_field_editors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/diary_test_store.dart';
import 'brew_flow_async_context_test.mocks.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
    );
  });

  testWidgets(
    'manual save validates both amounts and charges the submitted bag exactly once',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final stats = await openTestDiary(
        DiaryEntry(
          statUuid: 'previous',
          recipeId: 'recipe-1',
          recipeName: 'Test recipe',
          brewingMethodId: 'v60',
          methodName: 'V60',
          createdAt: DateTime.now().toUtc(),
          coffeeAmount: 15,
          waterAmount: 250,
          isMarked: false,
          coffeeBeansUuid: 'bag',
          beanName: 'Lot 7',
          roaster: '',
        ),
      );
      final db = stats.db;
      final recipes = MockRecipeProvider();
      final database = MockDatabaseProvider();
      when(database.fetchCachedRoasterLogoUrls('')).thenAnswer((_) async => {});
      when(recipes.fetchRecipesForBrewingMethod('v60')).thenAnswer(
        (_) async => [
          RecipeModel(
            id: 'recipe-1',
            name: 'Test recipe',
            brewingMethodId: 'v60',
            coffeeAmount: 15,
            waterAmount: 250,
            grindSize: 'Medium',
            brewTime: const Duration(minutes: 3),
            shortDescription: '',
            steps: const [],
          ),
        ],
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            Provider<DatabaseProvider>.value(value: database),
            ChangeNotifierProvider<RecipeProvider>.value(value: recipes),
            ChangeNotifierProvider<UserStatProvider>.value(value: stats),
            ChangeNotifierProvider<CoffeeBeansProvider>.value(
              value: stats.coffeeBeansProvider,
            ),
            ChangeNotifierProvider<DateTimeFormatService>(
              create: (_) => DateTimeFormatService(),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const Scaffold(),
          ),
        ),
      );
      final home = tester.element(find.byType(Scaffold));
      final loc = AppLocalizations.of(home)!;
      final result = Navigator.of(home).push<bool>(
        MaterialPageRoute(builder: (_) => const ManualBrewEntryScreen()),
      );
      await tester.pumpAndSettle();
      for (final (label, option) in [
        (loc.selectBrewingMethod, 'V60'),
        (loc.selectRecipe, 'Test recipe'),
        (loc.selectBeans, 'Lot 7'),
      ]) {
        await tester.tap(
          find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, option));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(loc.next));
      await tester.pumpAndSettle();
      expect(find.text('Lot 7'), findsOneWidget);

      Future<double?> weight() async =>
          (await db.select(db.coffeeBeans).getSingle()).packageWeightGrams;
      final amounts = find.byType(DiaryAmountField);
      final save = find.text(loc.save);
      for (final (dose, water) in [
        ('0', '250'),
        ('15', '0'),
        ('-15', '250'),
        ('15', 'NaN'),
        ('15 g', '250'),
      ]) {
        await tester.enterText(amounts.first, dose);
        await tester.enterText(amounts.last, water);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text(loc.numericFieldInvalidNumberError), findsOneWidget);
      }
      expect((await stats.fetchRecentStats()).single.statUuid, 'previous');
      expect(buildWeekDigest(await stats.fetchDiaryEntries('en')), isNull);
      expect(await weight(), 85);

      await tester.enterText(amounts.first, ' ١٥٫٥ ');
      await tester.enterText(amounts.last, '۲۵۰,۵');
      await db.customStatement('''
      CREATE TRIGGER reject_deduction BEFORE UPDATE ON coffee_beans
      BEGIN SELECT RAISE(FAIL, 'bag write failed'); END;
    ''');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text(loc.brewEntrySaveFailed), findsOneWidget);
      expect((await stats.fetchRecentStats()).single.statUuid, 'previous');
      expect(await weight(), 85);
      await db.customStatement('DROP TRIGGER reject_deduction');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Hold the writer so the selection changes while Save is in flight.
      final release = Completer<void>();
      final lock = db.transaction(() => release.future);
      await tester.pump();
      try {
        await tester.tap(save);
        await tester.pump();
        await tester.tap(find.byIcon(Icons.close).first);
        await tester.pump();
        expect(find.text('Lot 7'), findsNothing);
      } finally {
        release.complete();
        await lock;
      }
      await tester.pumpAndSettle();
      expect(find.byType(ManualBrewEntryScreen), findsNothing);
      expect(await result, isTrue);
      final saved = (await stats.fetchRecentStats()).singleWhere(
        (s) => s.statUuid != 'previous',
      );
      expect(saved.entrySource, 1);
      expect(saved.coffeeBeansUuid, 'bag');
      expect(saved.coffeeAmount, 15.5);
      expect(saved.waterAmount, 250.5);
      expect(await weight(), 69.5);
      expect(
        buildWeekDigest(await stats.fetchDiaryEntries('en'))?.brewCount,
        2,
      );
    },
  );
}
