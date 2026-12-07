import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/new_beans_screen.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'brew_flow_async_context_test.mocks.dart';

/// Regression coverage for audit finding S06-01.
///
/// `_saveCoffeeBeans` in [NewBeansScreen] used to hardcode `isFavorite:
/// false` and drop `reviewNudgeScheduledAt`, so every edit of a favorited
/// bean silently un-favorited it and cleared its scheduled review nudge.
/// The fix carries both fields from the bean loaded by `_loadBeanDetails`
/// into the saved model; new beans still start unfavorited. These tests pin
/// down the saved model itself (not the DB write), through the real save
/// button flow.
void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'hasShownPopup': true});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({'hasShownPopup': true});
  });

  /// Mounts [screen] as a pushed route so the save flow's
  /// `context.router.pop(resultUuid)` actually pops instead of throwing.
  Future<void> pumpScreen(
    WidgetTester tester, {
    required NewBeansScreen screen,
    required CoffeeBeansProvider coffeeBeansProvider,
    UserStatProvider? userStatProvider,
    OnboardingService? onboardingService,
  }) async {
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: 'Start',
          path: '/',
          builder: (_, _) => const Scaffold(),
        ),
        NamedRouteDef(
          name: 'BeanForm',
          path: '/bean-form',
          builder: (_, _) => screen,
        ),
      ],
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CoffeeBeansProvider>.value(
            value: coffeeBeansProvider,
          ),
          ChangeNotifierProvider<UserStatProvider>.value(
            value: userStatProvider ?? MockUserStatProvider(),
          ),
          if (onboardingService != null)
            ChangeNotifierProvider<OnboardingService>.value(
              value: onboardingService,
            ),
          ChangeNotifierProvider<DateTimeFormatService>(
            create: (_) => DateTimeFormatService(),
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

    // Force the narrow (single-column) layout so exactly one save bar is in
    // the tree (the screen switches at 800px), like the scan-review tests.
    tester.view.physicalSize = const Size(700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    router.pushPath('/bean-form');
    await tester.pumpAndSettle();
  }

  testWidgets('editing a favorited bean keeps isFavorite and '
      'reviewNudgeScheduledAt in the saved model', (tester) async {
    final nudgeAt = DateTime(2026, 3, 1, 9, 30);
    final stored = CoffeeBeansModel(
      beansUuid: 'bean-1',
      roaster: 'Fav Roaster',
      name: 'Fav Beans',
      origin: 'Ethiopia',
      isFavorite: true,
      reviewNudgeScheduledAt: nudgeAt,
      versionVector: '{}',
    );
    final savedModels = <CoffeeBeansModel>[];
    final coffeeBeansProvider = MockCoffeeBeansProvider();
    when(
      coffeeBeansProvider.fetchCoffeeBeansByUuid('bean-1'),
    ).thenAnswer((_) async => stored);
    when(
      coffeeBeansProvider.fetchAllDistinctGrindSizes(),
    ).thenAnswer((_) async => <String>[]);
    when(coffeeBeansProvider.updateCoffeeBeans(any)).thenAnswer((inv) async {
      savedModels.add(inv.positionalArguments[0] as CoffeeBeansModel);
    });
    final userStatProvider = MockUserStatProvider();
    when(
      userStatProvider.fetchAllDistinctGrindSizes(),
    ).thenAnswer((_) async => <String>[]);

    await pumpScreen(
      tester,
      screen: const NewBeansScreen(uuid: 'bean-1'),
      coffeeBeansProvider: coffeeBeansProvider,
      userStatProvider: userStatProvider,
    );

    // The loaded bean must actually be in the form before saving — this is
    // what populates the state that the fix carries into the save.
    expect(find.widgetWithText(TextFormField, 'Fav Roaster'), findsOneWidget);

    final l10n = AppLocalizations.of(
      tester.element(find.byType(NewBeansScreen)),
    )!;
    await tester.tap(find.text(l10n.save).last);
    await tester.pumpAndSettle();

    expect(savedModels, hasLength(1));
    expect(savedModels.single.beansUuid, 'bean-1');
    expect(savedModels.single.isFavorite, isTrue);
    expect(savedModels.single.reviewNudgeScheduledAt, isNotNull);
    expect(
      savedModels.single.reviewNudgeScheduledAt!.isAtSameMomentAs(nudgeAt),
      isTrue,
    );
    // The save path succeeded end to end (update + pop) — a failure here
    // would show the save-failed snackbar instead.
    expect(find.text(l10n.coffeeBeansSaveFailed), findsNothing);
  });

  testWidgets('saving a new bean still starts unfavorited', (tester) async {
    // The new-bean branch tracks the save and completes the onboarding
    // milestone, so both must be real here.
    await tester.runAsync(() async {
      await AnalyticsService.initialize(await SharedPreferences.getInstance());
    });
    addTearDown(AnalyticsService.resetForTesting);
    final onboardingService = OnboardingService(
      await SharedPreferences.getInstance(),
    );

    final savedModels = <CoffeeBeansModel>[];
    final coffeeBeansProvider = MockCoffeeBeansProvider();
    when(coffeeBeansProvider.addCoffeeBeans(any)).thenAnswer((inv) async {
      savedModels.add(inv.positionalArguments[0] as CoffeeBeansModel);
      return 'new-bean-uuid';
    });
    when(
      coffeeBeansProvider.fetchAllDistinctGrindSizes(),
    ).thenAnswer((_) async => <String>[]);
    final userStatProvider = MockUserStatProvider();
    when(
      userStatProvider.fetchAllDistinctGrindSizes(),
    ).thenAnswer((_) async => <String>[]);

    await pumpScreen(
      tester,
      screen: const NewBeansScreen(),
      coffeeBeansProvider: coffeeBeansProvider,
      userStatProvider: userStatProvider,
      onboardingService: onboardingService,
    );

    final l10n = AppLocalizations.of(
      tester.element(find.byType(NewBeansScreen)),
    )!;
    final requiredFields = find.byType(TextFormField);
    await tester.enterText(requiredFields.at(0), 'Test roaster');
    await tester.enterText(requiredFields.at(1), 'Test beans');
    await tester.enterText(requiredFields.at(2), 'Test origin');
    await tester.pump();

    await tester.tap(find.text(l10n.addCoffeeBeans).last);
    await tester.pumpAndSettle();

    expect(savedModels, hasLength(1));
    // The screen generates its own UUID before the call; the mock's return
    // value only feeds the router pop.
    expect(savedModels.single.beansUuid, isNotEmpty);
    expect(savedModels.single.isFavorite, isFalse);
    expect(savedModels.single.reviewNudgeScheduledAt, isNull);
    expect(find.text(l10n.coffeeBeansSaveFailed), findsNothing);
  });
}
