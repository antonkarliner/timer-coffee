import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/user_recipe_provider.dart';
import 'package:coffee_timer/screens/recipe_creation_screen.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:coffee_timer/widgets/recipe_creation/recipe_steps_form.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late AppDatabase db;
  const originalId = 'usr-anonymous-123';
  final save = find.widgetWithText(AppElevatedButton, 'Save Recipe');
  final error = find.text('At least one step must last 1 second or more.');

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AnalyticsService.initialize(await SharedPreferences.getInstance());
    addTearDown(AnalyticsService.resetForTesting);
    final scope = AccountDatabaseScope(
      userId: null,
      partitionId: 'offline',
      supabaseUrl: 'https://test.invalid',
      supabaseKey: 'test-key',
      currentSession: () => null,
    );
    addTearDown(scope.client.dispose);
    db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
    addTearDown(db.close);
    await db
        .into(db.brewingMethods)
        .insert(
          BrewingMethodsCompanion.insert(
            brewingMethodId: 'v60',
            brewingMethod: 'V60',
          ),
        );
    await db
        .into(db.supportedLocales)
        .insert(
          SupportedLocalesCompanion.insert(locale: 'en', localeName: 'English'),
        );
  });

  Future<void> openEditor(WidgetTester tester, {RecipeModel? recipe}) async {
    tester.view.physicalSize = const Size(720, 1350);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = .55;
    addTearDown(() => tester.platformDispatcher.textScaleFactorTestValue = 1);
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: 'Start',
          path: '/',
          builder: (_, _) => const Scaffold(),
        ),
        NamedRouteDef(
          name: 'Editor',
          path: '/editor',
          builder: (_, _) => RecipeCreationScreen(
            recipe: recipe,
            brewingMethodId: 'v60',
            popWithResultOnSave: true,
          ),
        ),
      ],
    );
    final database = DatabaseProvider(db);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          Provider<DatabaseProvider>.value(value: database),
          ChangeNotifierProvider(create: (_) => UserRecipeProvider(db)),
          ChangeNotifierProvider(
            create: (_) =>
                RecipeProvider(const Locale('en'), const [], db, database),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router.config(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.pushPath('/editor');
    await tester.pumpAndSettle();
    if (recipe == null) {
      await tester.enterText(find.byType(EditableText).first, 'My recipe');
      await tester.pumpAndSettle();
    }
    final next = find.text('Continue to Recipe Steps');
    await tester.ensureVisible(next);
    await tester.pumpAndSettle();
    await tester.tap(next);
    await tester.pumpAndSettle();
  }

  Future<void> addTimedStep(WidgetTester tester) async {
    await tester.tap(find.text('Add Step'));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(StepCard).last,
      matching: find.byType(EditableText),
    );
    await tester.enterText(fields.first, 'Pour slowly');
    await tester.pumpAndSettle();
    expect(tester.widget<AppElevatedButton>(save).onPressed, isNotNull);
    await tester.enterText(fields.last, '0');
    await tester.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(tester.widget<AppElevatedButton>(save).onPressed, isNull);
    await tester.enterText(fields.last, '15');
    await tester.pumpAndSettle();
    expect(error, findsNothing);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(RecipeCreationScreen), findsNothing);
  }

  testWidgets('removing the only timed step blocks Save until repaired', (
    tester,
  ) async {
    await openEditor(tester);
    await tester.tap(find.byIcon(Icons.delete));
    await tester.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(tester.widget<AppElevatedButton>(save).onPressed, isNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(await db.select(db.recipes).get(), isEmpty);
    await addTimedStep(tester);
    final saved = (await db.recipesDao.getAllRecipes('en')).single;
    expect(saved.steps.map((step) => step.time.inSeconds), [0, 15]);
  });

  for (final imported in [false, true]) {
    testWidgets('repair a legacy recipe (imported: $imported)', (tester) async {
      // Old rows bypass today's write validation.
      await db
          .into(db.recipes)
          .insert(
            RecipesCompanion.insert(
              id: originalId,
              brewingMethodId: 'v60',
              coffeeAmount: 15,
              waterAmount: 250,
              waterTemp: 93,
              brewTime: 180,
              vendorId: const Value('usr-anonymous'),
              isImported: Value(imported),
              importId: Value(imported ? 'usr-source-1' : null),
              originalAuthorId: Value(imported ? 'author' : null),
            ),
          );
      await db
          .into(db.recipeLocalizations)
          .insert(
            RecipeLocalizationsCompanion.insert(
              id: 'name',
              recipeId: originalId,
              locale: 'en',
              name: 'Old recipe',
              grindSize: 'Fine',
              shortDescription: '',
            ),
          );
      await db
          .into(db.steps)
          .insert(
            StepsCompanion.insert(
              id: 'prep',
              recipeId: originalId,
              stepOrder: 1,
              description: 'Prepare',
              time: '0',
              locale: 'en',
            ),
          );
      final old = (await db.recipesDao.getRecipeModelById(originalId, 'en'))!;
      await openEditor(tester, recipe: old);
      expect(tester.widget<AppElevatedButton>(save).onPressed, isNull);
      expect(error, findsOneWidget);
      await addTimedStep(tester);
      final all = await db.recipesDao.getAllRecipes('en');
      final repaired = all.singleWhere((r) => !r.isImported);
      expect(repaired.steps.map((step) => step.time.inSeconds), [0, 15]);
      if (imported) {
        expect(repaired.id, isNot(originalId));
        expect(repaired.isPublic, isFalse);
        expect(repaired.importId, old.importId);
        expect(repaired.originalAuthorId, old.originalAuthorId);
        expect(
          all.singleWhere((r) => r.id == originalId).steps.single.time,
          Duration.zero,
        );
      } else {
        expect(repaired.id, originalId);
      }
    });
  }
}
