import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/brew_step_model.dart';
import 'package:coffee_timer/models/brewing_method_model.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/theme_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/advanced_features_service.dart';
import 'package:coffee_timer/services/collections_preferences_service.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/services/moments_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/services/settings_analytics.dart';
import 'package:coffee_timer/theme/design_tokens.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/test_database.dart';
import '../widgets/recipe_detail_grind_autocomplete_test.mocks.dart'
    show MockCoffeeBeansProvider;
import '../widgets/settings_section_forwarding_test.mocks.dart';

/// Plan 074 phase 13: the "Show or hide methods" row at the end of the
/// Brew Coffee method list must be the last row, and tapping it must emit
/// exactly one `settings_shortcut_tapped{source: brew_method_list,
/// target: home_screen}` and push the Settings Home screen page.
void main() {
  late MockRecipeProvider recipeProvider;
  final methods = [
    BrewingMethodModel(brewingMethodId: 'v60', brewingMethod: 'V60'),
    BrewingMethodModel(brewingMethodId: 'chemex', brewingMethod: 'Chemex'),
  ];

  RecipeModel recipeFor(String methodId) => RecipeModel(
    id: 'recipe-$methodId',
    name: 'Recipe',
    brewingMethodId: methodId,
    coffeeAmount: 15,
    waterAmount: 250,
    grindSize: 'medium',
    brewTime: const Duration(minutes: 3),
    shortDescription: '',
    steps: [
      BrewStepModel(
        id: 'step-1',
        order: 1,
        description: 'Bloom',
        time: const Duration(seconds: 45),
      ),
    ],
  );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AnalyticsService.resetForTesting();
    await AnalyticsService.initialize(await SharedPreferences.getInstance());
    recipeProvider = MockRecipeProvider();
    final db = openTestDatabase();
    addTearDown(db.close);
    when(recipeProvider.db).thenReturn(db);
    when(recipeProvider.recipes).thenReturn(const []);
    when(recipeProvider.currentLocale).thenReturn(const Locale('en'));
    when(recipeProvider.getLocaleName('en')).thenAnswer((_) async => 'English');
    // Both methods explicitly shown by the user, so they pass the
    // visibility filter (the default is hidden-when-no-recipes).
    when(
      recipeProvider.shownBrewingMethodIds,
    ).thenReturn(ValueNotifier<Set<String>>({'v60', 'chemex'}));
    when(
      recipeProvider.hiddenBrewingMethodIds,
    ).thenReturn(ValueNotifier<Set<String>>({}));
  });

  tearDown(() {
    AnalyticsService.resetForTesting();
  });

  Future<void> seedBrew(AppDatabase db) async {
    final recipe = recipeFor('v60');
    // Saving a different recipe as a favorite also updates lastUsed.
    final favorite = recipeFor('chemex').copyWith(
      name: 'Favorite',
      isFavorite: true,
      lastUsed: DateTime(2026, 8, 3),
    );
    when(recipeProvider.recipes).thenReturn([recipe, favorite]);
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: recipe.id,
            brewingMethodId: recipe.brewingMethodId,
            coffeeAmount: recipe.coffeeAmount,
            waterAmount: recipe.waterAmount,
            waterTemp: 93,
            brewTime: recipe.brewTime.inSeconds,
          ),
        );
    for (final deleted in [false, true]) {
      await db
          .into(db.userStats)
          .insert(
            UserStatsCompanion.insert(
              statUuid: deleted ? 'deleted' : 'active',
              recipeId: recipe.id,
              brewingMethodId: recipe.brewingMethodId,
              createdAt: Value(DateTime(2026, 8, deleted ? 2 : 1)),
              coffeeAmount: deleted ? 24 : 18,
              waterAmount: 300,
              sweetnessSliderPosition: 1,
              strengthSliderPosition: 2,
              grindSize: const Value('25 clicks'),
              waterTemp: const Value(95.0),
              coffeeBeansUuid: const Value('beans-1'),
              versionVector: '{"deviceId":"test","version":1}',
              isDeleted: Value(deleted),
            ),
          );
    }
  }

  Future<_TestRouter> pumpApp(
    WidgetTester tester, {
    ThemeMode mode = ThemeMode.light,
    bool withBrew = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final db = recipeProvider.db;
    if (withBrew) await seedBrew(db);
    final theme = ThemeProvider(mode);
    addTearDown(theme.dispose);
    final onboarding = OnboardingService(prefs);
    addTearDown(onboarding.dispose);
    final moments = MomentsService(prefs: prefs, database: db)
      // Keep the Coffee Day banner out of the harness regardless of the
      // calendar date the suite runs on.
      ..testNowOverride = DateTime(2026, 9, 30);
    addTearDown(moments.dispose);

    final router = _TestRouter();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RecipeProvider>.value(value: recipeProvider),
          ChangeNotifierProvider<UserStatProvider>(
            create: (_) => UserStatProvider(db, MockCoffeeBeansProvider()),
          ),
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          Provider<List<BrewingMethodModel>>.value(value: methods),
          ChangeNotifierProvider<DateTimeFormatService>(
            create: (_) => DateTimeFormatService(),
          ),
          ChangeNotifierProvider<CollectionsPreferencesService>(
            create: (_) => CollectionsPreferencesService(),
          ),
          ChangeNotifierProvider<AdvancedFeaturesService>(
            create: (_) => AdvancedFeaturesService(),
          ),
          ChangeNotifierProvider<OnboardingService>.value(value: onboarding),
          ChangeNotifierProvider<MomentsService>.value(value: moments),
        ],
        child: MaterialApp.router(
          theme: theme.lightTheme,
          darkTheme: theme.darkTheme,
          themeMode: mode,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          // BrewingMethodsScreen is a tab page: in the app a Scaffold shell
          // sits above it. Provide one here so its ListTiles find a Material.
          // Use a distinct colour so the shell cannot match the header fill.
          builder: (context, child) =>
              Scaffold(backgroundColor: Colors.black, body: child),
          routerConfig: router.config(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets(
    'deleting the last brew refreshes the shortcut without a recipe reload',
    (tester) async {
      await pumpApp(tester, withBrew: true);
      final context = tester.element(find.text('Brew again'));
      await context.read<UserStatProvider>().deleteUserStat('active');
      await tester.pumpAndSettle();
      expect(find.text('Brew again'), findsNothing);
      expect(find.text('Last recipe'), findsOneWidget);
      expect(find.text('Favorite'), findsOneWidget);
    },
  );

  testWidgets('a saved favorite is available before the recipe models reload', (
    tester,
  ) async {
    final recipe = recipeFor('v60');
    when(recipeProvider.recipes).thenReturn([recipe]);
    await recipeProvider.db.userRecipePreferencesDao.updatePreferences(
      recipe.id,
      isFavorite: true,
    );
    await pumpApp(tester);
    expect(find.text('Last recipe'), findsOneWidget);
    expect(find.bySemanticsIdentifier('lastRecipe_recipe-v60'), findsOneWidget);
  });

  testWidgets('a legacy numeric recipe belonging to another owner is skipped', (
    tester,
  ) async {
    when(recipeProvider.recipes).thenReturn([
      recipeFor('chemex').copyWith(
        id: '123',
        vendorId: 'usr-other',
        lastUsed: DateTime(2026, 8, 3),
      ),
    ]);
    await recipeProvider.db.userRecipePreferencesDao.updatePreferences(
      '123',
      isFavorite: true,
    );
    await pumpApp(tester);
    expect(find.text('Last recipe'), findsNothing);
    expect(find.text('Brew again'), findsNothing);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Brew again uses the inverted surface in ${mode.name}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = await pumpApp(tester, mode: mode, withBrew: true);
      final action = find.bySemanticsIdentifier('lastRecipe_recipe-v60');
      final surface = find.descendant(
        of: action,
        matching: find.byType(Material),
      );
      final name = find.text('Recipe');
      final caption = find.text('Brew again');
      expect(tester.getSize(surface).height, 72);
      expect(
        tester.widget<Material>(surface).color,
        mode == ThemeMode.light ? Colors.black : Colors.white,
      );
      expect(
        tester.getBottomLeft(caption).dy,
        lessThanOrEqualTo(tester.getTopLeft(name).dy),
      );
      final title = tester.widget<Text>(name).style!;
      expect(
        title.color,
        Theme.of(tester.element(action)).colorScheme.onPrimary,
      );
      expect(title.fontSize, AppTextStyles.title.fontSize);
      expect(title.fontWeight, AppTextStyles.title.fontWeight);
      expect(
        find.descendant(of: action, matching: find.byIcon(Icons.arrow_forward)),
        findsOneWidget,
      );

      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(router.current.name, RecipeDetailRoute.name);
      expect(router.current.argsAs<RecipeDetailRouteArgs>(), _brewArgs);
    });
  }

  testWidgets('the pinned shortcut reopens the same logged cup', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 240));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final router = await pumpApp(tester, withBrew: true);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.text('Brew again').hitTestable(), findsNothing);
    await tester.tap(
      find.bySemanticsIdentifier('lastRecipeCompact_recipe-v60'),
    );
    await tester.pumpAndSettle();
    expect(router.current.argsAs<RecipeDetailRouteArgs>(), _brewArgs);
  });

  testWidgets('a preference alone shows Last recipe and wraps at large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const name = 'James Hoffmann V60 for two cups';
    when(recipeProvider.recipes).thenReturn([
      recipeFor('v60').copyWith(name: name, lastUsed: DateTime(2026, 8, 1)),
    ]);
    final router = await pumpApp(tester);
    final action = find.bySemanticsIdentifier('lastRecipe_recipe-v60');
    expect(find.text('Last recipe'), findsOneWidget);
    expect(find.text('Brew again'), findsNothing);
    expect(tester.getSize(action).height, greaterThan(72));
    expect(
      tester.getBottomLeft(find.text(name)).dy,
      lessThanOrEqualTo(tester.getBottomLeft(action).dy),
    );
    expect(
      tester.getBottomLeft(action).dy,
      lessThan(
        tester.getTopLeft(find.bySemanticsIdentifier('brewingMethod_v60')).dy,
      ),
    );
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(
      router.current.argsAs<RecipeDetailRouteArgs>(),
      const RecipeDetailRouteArgs(
        brewingMethodId: 'v60',
        recipeId: 'recipe-v60',
      ),
    );
  });

  testWidgets('the favorite recipes row has an unobstructed ink surface', (
    tester,
  ) async {
    await pumpApp(tester);

    final tile = find.descendant(
      of: find.bySemanticsIdentifier('favoriteRecipes'),
      matching: find.byType(ListTile),
    );
    expect(tile, findsOneWidget);

    final tileElement = tester.element(tile);
    Material? nearestMaterial;
    final opaqueBoxes = <ColoredBox>[];
    tileElement.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is Material) {
        nearestMaterial = widget;
        return false;
      }
      if (widget is ColoredBox && widget.color.a == 1.0) {
        opaqueBoxes.add(widget);
      }
      return true;
    });

    expect(opaqueBoxes, isEmpty, reason: 'An opaque box hides the tile ink.');
    expect(
      nearestMaterial?.color,
      Theme.of(tileElement).scaffoldBackgroundColor,
    );
  });

  testWidgets('the show-or-hide row is the last row of the method list', (
    tester,
  ) async {
    when(recipeProvider.recipes).thenReturn([recipeFor('v60')]);
    await pumpApp(tester);

    expect(find.text('Brew again'), findsNothing);
    expect(find.text('Last recipe'), findsNothing);
    final showHideRow = find.bySemanticsIdentifier('brewMethodsShowOrHideRow');
    expect(showHideRow, findsOneWidget);
    expect(find.text('Show or hide methods'), findsOneWidget);

    // Below BOTH method rows — nothing was inserted between them, and the
    // trailing row comes after the last method.
    final rowTop = tester.getTopLeft(showHideRow).dy;
    expect(
      rowTop,
      greaterThan(
        tester.getTopLeft(find.bySemanticsIdentifier('brewingMethod_v60')).dy,
      ),
    );
    expect(
      rowTop,
      greaterThan(
        tester
            .getTopLeft(find.bySemanticsIdentifier('brewingMethod_chemex'))
            .dy,
      ),
    );
  });

  testWidgets('tapping it pushes the Home screen page and reports once', (
    tester,
  ) async {
    when(recipeProvider.recipes).thenReturn([recipeFor('v60')]);
    final router = await pumpApp(tester);
    final eventsBefore =
        AnalyticsService.instance.bufferedEventsForTesting.length;

    await tester.tap(find.bySemanticsIdentifier('brewMethodsShowOrHideRow'));
    await tester.pumpAndSettle();

    expect(router.stack.last.name, 'SettingsHomeTabRoute');

    final newEvents = AnalyticsService.instance.bufferedEventsForTesting
        .sublist(eventsBefore);
    expect(newEvents, hasLength(1), reason: 'exactly one analytics event');
    expect(newEvents.single['event_name'], 'settings_shortcut_tapped');
    expect(newEvents.single['properties'], {
      'source': ShortcutSource.brewMethodList.wireName,
      'target': SettingsTarget.homeScreen.wireName,
    });
  });

  testWidgets('the row is absent until recipes load', (tester) async {
    await pumpApp(tester);

    expect(
      find.bySemanticsIdentifier('brewMethodsShowOrHideRow'),
      findsNothing,
    );

    when(recipeProvider.recipes).thenReturn([recipeFor('v60')]);
    await pumpApp(tester);

    expect(
      find.bySemanticsIdentifier('brewMethodsShowOrHideRow'),
      findsOneWidget,
    );
  });

  testWidgets('the row remains when every method is hidden', (tester) async {
    when(recipeProvider.recipes).thenReturn([recipeFor('v60')]);
    when(
      recipeProvider.shownBrewingMethodIds,
    ).thenReturn(ValueNotifier<Set<String>>({}));
    when(
      recipeProvider.hiddenBrewingMethodIds,
    ).thenReturn(ValueNotifier<Set<String>>({'v60', 'chemex'}));

    await pumpApp(tester);

    expect(find.bySemanticsIdentifier('brewingMethod_v60'), findsNothing);
    expect(find.bySemanticsIdentifier('brewingMethod_chemex'), findsNothing);
    expect(
      find.bySemanticsIdentifier('brewMethodsShowOrHideRow'),
      findsOneWidget,
    );
  });

  testWidgets('the row title has no explicit colour', (tester) async {
    when(recipeProvider.recipes).thenReturn([recipeFor('v60')]);
    await pumpApp(tester);

    final title = tester.widget<Text>(find.text('Show or hide methods'));
    expect(title.style?.color, isNull);
  });
}

const _brewArgs = RecipeDetailRouteArgs(
  brewingMethodId: 'v60',
  recipeId: 'recipe-v60',
  prefillCoffeeAmount: 18,
  prefillWaterAmount: 300,
  prefillGrindSize: '25 clicks',
  prefillWaterTemp: 95,
  prefillCoffeeBeansUuid: 'beans-1',
);

/// Minimal router: the method list under test plus the shortcut's target
/// page (pattern from settings_section_forwarding_test.dart).
class _TestRouter extends RootStackRouter {
  @override
  RouteType get defaultRouteType => const RouteType.material();

  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: BrewingMethodsRoute.page, path: '/'),
    AutoRoute(page: SettingsHomeTabRoute.page, path: '/settings/home'),
    AutoRoute(
      page: PageInfo(RecipeDetailRoute.name, builder: (_) => const SizedBox()),
      path: '/recipes/:brewingMethodId/:recipeId',
    ),
  ];
}
