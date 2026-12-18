import 'dart:async';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/brew_step_model.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/roaster_profile_provider.dart';
import 'package:coffee_timer/providers/user_recipe_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/brewing_process_screen.dart';
import 'package:coffee_timer/screens/preparation_screen.dart';
import 'package:coffee_timer/screens/recipe_creation_screen.dart';
import 'package:coffee_timer/screens/recipe_detail_screen.dart';
import 'package:coffee_timer/widgets/recipe_detail/recipe_content_builder.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'brew_flow_async_context_test.mocks.dart';

void main() {
  const channel = MethodChannel('com.coffee.timer/system_discovery');
  final recipe = RecipeModel(
    id: '105',
    name: 'One Cup',
    brewingMethodId: 'v60',
    vendorId: 'timercoffee',
    coffeeAmount: 15,
    waterAmount: 250,
    grindSize: 'Fine',
    waterTemp: 93,
    brewTime: const Duration(minutes: 3),
    shortDescription: '',
    steps: const [],
  );
  late MockRecipeProvider recipes;
  late MockCoffeeBeansProvider beans;
  late MockDatabaseProvider database;
  late AppDatabase db;
  late bool active;
  late ValueNotifier<Set<String>> hidden;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    active = true;
    final scope = AccountDatabaseScope(
      userId: null,
      partitionId: 'guest',
      supabaseUrl: 'http://localhost:54321',
      supabaseKey: 'test',
      currentSession: () => null,
      localPartitionIsActive: () => active,
    );
    addTearDown(scope.client.dispose);
    db = AppDatabase(
      NativeDatabase.memory(),
      accountScope: scope,
      enableForeignKeyConstraints: false,
    );
    addTearDown(db.close);
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: recipe.id,
            brewingMethodId: recipe.brewingMethodId,
            vendorId: Value(recipe.vendorId),
            coffeeAmount: recipe.coffeeAmount,
            waterAmount: recipe.waterAmount,
            waterTemp: recipe.waterTemp!,
            brewTime: recipe.brewTime.inSeconds,
          ),
        );
    recipes = MockRecipeProvider();
    beans = MockCoffeeBeansProvider();
    database = MockDatabaseProvider();
    hidden = ValueNotifier(<String>{});
    when(recipes.hiddenBrewingMethodIds).thenReturn(hidden);
    when(recipes.getRecipeById(recipe.id)).thenAnswer((_) async => recipe);
    when(recipes.fetchBrewingMethodName('v60')).thenAnswer((_) async => 'V60');
  });

  Future<void> openRecipe(
    WidgetTester tester, {
    bool review = false,
    String? sourceUuid,
    String? id,
    bool waitForContent = true,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<RecipeProvider>.value(value: recipes),
          ChangeNotifierProvider(create: (_) => UserRecipeProvider(db)),
          ChangeNotifierProvider<CoffeeBeansProvider>.value(value: beans),
          ChangeNotifierProvider<UserStatProvider>.value(
            value: MockUserStatProvider(),
          ),
          ChangeNotifierProvider<RoasterProfileProvider>(
            create: (_) => RoasterProfileProvider(),
          ),
          Provider<DatabaseProvider>.value(value: database),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RecipeDetailScreen(
            recipeId: id ?? recipe.id,
            brewingMethodId: recipe.brewingMethodId,
            discoverySource: review ? 'app_intent' : null,
            prefillCoffeeBeansUuid: sourceUuid,
            prefillCoffeeAmount: review ? 18.5 : null,
            prefillWaterAmount: review ? 290 : null,
            prefillGrindSize: review ? '24 clicks' : null,
            prefillWaterTemp: review ? 91.5 : null,
            prefillSweetnessSliderPosition: id == '106' ? 2 : null,
            prefillStrengthSliderPosition: id == '106' ? 0 : null,
          ),
        ),
      ),
    );
    if (!waitForContent) return;
    await tester.pumpAndSettle();
    // Allow the bean logo fallback timer to finish.
    await tester.pump(const Duration(seconds: 4));
    expect(find.text(recipe.name), findsOneWidget);
  }

  // Drift retires a cancelled query on the next event-loop turn. Pump it
  // while the widget test clock is still active, before database teardown.
  Future<void> closeRecipe(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets('only a supported, visible recipe can request a shortcut', (
    tester,
  ) async {
    final requests = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      requests.add(call);
      return true;
    });
    hidden.value = {'v60'};
    await openRecipe(tester);
    final button = find.text('Pin recipe to Home screen');
    expect(button, findsNothing);
    hidden.value = {};
    await tester.pump();
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(requests.map((call) => call.method), ['canPin', 'pinRecipe']);
    expect(requests.last.arguments, {'id': recipe.id, 'name': recipe.name});
    expect(find.byType(SnackBar), findsNothing);
    await closeRecipe(tester);
  });

  testWidgets('a launcher that rejects a pin request shows an error', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'canPin',
    );
    await openRecipe(tester);
    final button = find.text('Pin recipe to Home screen');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      find.text('Couldn’t add this recipe to your Home screen.'),
      findsOneWidget,
    );
    await closeRecipe(tester);
  });

  testWidgets('unsupported launchers have no pin action', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => false,
    );
    await openRecipe(tester);
    expect(find.text('Pin recipe to Home screen'), findsNothing);
  });

  testWidgets(
    'a deleted recipe remains readable without a pin action until restored',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => true,
      );
      await db.recipesDao.softDeleteRecipe(recipe.id);
      await openRecipe(tester);
      final button = find.text('Pin recipe to Home screen');
      expect(button, findsNothing);
      await db.recipesDao.restoreRecipe(recipe.id);
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      await db.recipesDao.softDeleteRecipe(recipe.id);
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      await closeRecipe(tester);
    },
  );

  testWidgets(
    'dismissing a pending recipe load leaves its controller disposed',
    (tester) async {
      final pending = Completer<RecipeModel?>();
      var reads = 0;
      when(
        recipes.getRecipeById(recipe.id),
      ).thenAnswer((_) => ++reads == 1 ? Future.value(recipe) : pending.future);
      await openRecipe(tester, waitForContent: false);
      await tester.pump();
      expect(reads, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      pending.complete(recipe);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  for (final imported in [false, true]) {
    testWidgets(
      'a preparation-only recipe offers repair before layout choice (imported: $imported)',
      (tester) async {
        final oldRecipe = recipe.copyWith(
          id: 'usr-anonymous-123',
          vendorId: 'usr-anonymous',
          isImported: imported,
          steps: [
            BrewStepModel(
              id: 'prep',
              order: 1,
              description: 'Rinse the filter',
              time: Duration.zero,
            ),
          ],
        );
        when(
          recipes.getRecipeById(oldRecipe.id),
        ).thenAnswer((_) async => oldRecipe);
        await openRecipe(tester, id: oldRecipe.id);
        await tester.tap(find.byIcon(Icons.arrow_forward));
        await tester.pumpAndSettle();
        // No layout experiment providers in this harness. Start must stop before
        // even looking them up, and Edit must open the original, unscaled recipe.
        await tester.tap(find.byIcon(Icons.play_arrow));
        await tester.pumpAndSettle();
        expect(
          find.text('At least one step must last 1 second or more.'),
          findsOneWidget,
        );
        expect(find.byType(BrewingProcessScreen), findsNothing);
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();
        if (imported) {
          await tester.tap(find.text('Create Copy & Edit'));
          await tester.pumpAndSettle();
          expect(await db.select(db.steps).get(), isEmpty);
        }
        final editor = tester.widget<RecipeCreationScreen>(
          find.byType(RecipeCreationScreen),
        );
        expect(editor.recipe, same(oldRecipe));
        expect(find.byType(PreparationScreen), findsNothing);
        await closeRecipe(tester);
      },
    );
  }

  group('Brew Again review', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'selectedBeanUuid': 'remembered',
      });
      prefs = await SharedPreferences.getInstance();
      final bag = CoffeeBeansModel(
        beansUuid: 'source',
        roaster: 'Test',
        name: 'Source bag',
        origin: 'Colombia',
        grindSize: '32 clicks',
        versionVector: '{}',
      );
      when(beans.fetchCoffeeBeansByUuid('source')).thenAnswer((_) async => bag);
      when(
        database.fetchCachedRoasterLogoUrls(bag.roaster),
      ).thenAnswer((_) async => {});
    });

    testWidgets('Next uses the displayed bag after another recipe clears it', (
      tester,
    ) async {
      await prefs.setString('selectedBeanUuid', 'source');
      await openRecipe(tester);
      expect(find.text('Source bag'), findsOneWidget);
      await prefs.remove('selectedBeanUuid');
      await tester.tap(find.byIcon(Icons.arrow_forward));
      await tester.pumpAndSettle();
      final preparation = tester.widget<PreparationScreen>(
        find.byType(PreparationScreen),
      );
      expect(preparation.coffeeBeansUuid, 'source');
      expect(prefs.containsKey('selectedBeanUuid'), isFalse);
      await closeRecipe(tester);
    });

    testWidgets(
      '106 replays the historical sweetness and strength into preparation',
      (tester) async {
        when(
          recipes.getRecipeById('106'),
        ).thenAnswer((_) async => recipe.copyWith(id: '106'));
        await openRecipe(tester, review: true, id: '106');
        expect(
          tester.widgetList<Slider>(find.byType(Slider)).map((s) => s.value),
          [2.0, 0.0],
        );
        await tester.tap(find.byIcon(Icons.arrow_forward));
        await tester.pumpAndSettle();
        final brew = tester
            .widget<PreparationScreen>(find.byType(PreparationScreen))
            .recipe;
        expect(brew.sweetnessSliderPosition, 2);
        expect(brew.strengthSliderPosition, 0);
        await closeRecipe(tester);
      },
    );

    testWidgets(
      'a library switch during Next cannot replace the remembered bag',
      (tester) async {
        when(
          recipes.saveCustomAmounts(
            any,
            any,
            any,
            customGrindSize: anyNamed('customGrindSize'),
            customWaterTemp: anyNamed('customWaterTemp'),
          ),
        ).thenAnswer((_) async {
          active = false;
        });
        await openRecipe(tester, review: true, sourceUuid: 'source');
        await tester.tap(find.byIcon(Icons.arrow_forward));
        await tester.pumpAndSettle();
        expect(active, isFalse);
        expect(prefs.getString('selectedBeanUuid'), 'remembered');
        expect(find.byType(PreparationScreen), findsNothing);
        await closeRecipe(tester);
      },
    );

    testWidgets(
      'review uses the recorded values and cancelling changes nothing',
      (tester) async {
        await openRecipe(tester, review: true, sourceUuid: 'source');
        expect(find.text('Source bag'), findsOneWidget);
        final controller = tester
            .widget<RecipeContentBuilder>(find.byType(RecipeContentBuilder))
            .controller;
        expect(controller.currentCoffeeAmount, 18.5);
        expect(controller.currentWaterAmount, 290);
        expect(controller.initialRatio, closeTo(290 / 18.5, 0.00001));
        expect(controller.grindSizeController.text, '24 clicks');
        expect(controller.effectiveWaterTemperature, 91.5);
        expect(prefs.getString('selectedBeanUuid'), 'remembered');
        await closeRecipe(tester);
        expect(prefs.getString('selectedBeanUuid'), 'remembered');
        verifyNever(
          recipes.saveCustomAmounts(
            any,
            any,
            any,
            customGrindSize: anyNamed('customGrindSize'),
            customWaterTemp: anyNamed('customWaterTemp'),
          ),
        );
        verifyNever(recipes.clearCustomGrindSize(any));
      },
    );

    testWidgets(
      'Next commits the reviewed bag and opens preparation with the recorded values',
      (tester) async {
        await openRecipe(tester, review: true, sourceUuid: 'source');
        await tester.tap(find.byIcon(Icons.arrow_forward));
        await tester.pumpAndSettle();
        expect(prefs.getString('selectedBeanUuid'), 'source');
        final preparation = tester.widget<PreparationScreen>(
          find.byType(PreparationScreen),
        );
        expect(preparation.discoverySource, 'app_intent');
        expect(preparation.coffeeBeansUuid, 'source');
        final brew = preparation.recipe;
        expect(brew.coffeeAmount, 18.5);
        expect(brew.waterAmount, 290);
        expect(brew.grindSize, '24 clicks');
        expect(brew.waterTemp, 91.5);
        await closeRecipe(tester);
      },
    );

    testWidgets(
      'a deleted source never substitutes or overwrites the remembered bag on open',
      (tester) async {
        await openRecipe(tester, review: true, sourceUuid: 'deleted');
        verifyNever(beans.fetchCoffeeBeansByUuid('remembered'));
        expect(prefs.getString('selectedBeanUuid'), 'remembered');
        expect(find.byIcon(Icons.close_rounded), findsNothing);
        await closeRecipe(tester);
      },
    );

    testWidgets('without a linked bag a stale preference survives review', (
      tester,
    ) async {
      await openRecipe(tester, review: true);
      verify(beans.fetchCoffeeBeansByUuid('remembered')).called(1);
      expect(prefs.getString('selectedBeanUuid'), 'remembered');
      await closeRecipe(tester);
    });

    testWidgets('explicitly clearing the bag still takes effect immediately', (
      tester,
    ) async {
      await openRecipe(tester, review: true, sourceUuid: 'source');
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      expect(prefs.containsKey('selectedBeanUuid'), isFalse);
      expect(find.text('Source bag'), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_forward));
      await tester.pumpAndSettle();
      final preparation = tester.widget<PreparationScreen>(
        find.byType(PreparationScreen),
      );
      expect(preparation.coffeeBeansUuid, isNull);
      await closeRecipe(tester);
    });
  });
}
