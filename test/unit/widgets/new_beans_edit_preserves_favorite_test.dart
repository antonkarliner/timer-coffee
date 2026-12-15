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

import '../../helpers/test_database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'brew_flow_async_context_test.mocks.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'hasShownPopup': true});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
      // This form test has no native app-links listener for auth callbacks.
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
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

  test(
    'stale form data preserves the latest favorite, nudge and version',
    () async {
      final db = openTestDatabase();
      addTearDown(db.close);
      final provider = CoffeeBeansProvider(db, DatabaseProvider(db));
      final date = DateTime(2026, 3, 1);
      final bean = CoffeeBeansModel(
        beansUuid: 'one',
        name: 'Before',
        origin: 'Origin',
        roaster: 'Roaster',
        isFavorite: true,
        reviewNudgeScheduledAt: date,
        versionVector: '{"deviceId":"previous","version":4}',
      );
      await db.coffeeBeansDao.insertCoffeeBeans(bean);
      await provider.updateEditedCoffeeBeans(
        CoffeeBeansModel(
          beansUuid: bean.beansUuid,
          name: 'After',
          roaster: bean.roaster,
          origin: bean.origin,
          versionVector: '{}',
        ),
      );
      final saved = (await db.coffeeBeansDao.fetchCoffeeBeansByUuid(
        bean.beansUuid,
      ))!;
      expect(saved.name, 'After');
      expect(saved.isFavorite, isTrue);
      expect(saved.reviewNudgeScheduledAt, date);
      expect(saved.versionVectorObject.version, 5);
    },
  );

  for (final prefilled in [false, true]) {
    testWidgets(
      'saving a new bean starts unfavorited (prefilled: $prefilled)',
      (tester) async {
        // The new-bean branch tracks the save and completes the onboarding
        // milestone, so both must be real here.
        await tester.runAsync(() async {
          await AnalyticsService.initialize(
            await SharedPreferences.getInstance(),
          );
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
          screen: prefilled
              ? const NewBeansScreen(
                  initialRoaster: 'Test roaster',
                  initialName: 'Suggested beans',
                  initialOrigin: 'Kenya',
                )
              : const NewBeansScreen(),
          coffeeBeansProvider: coffeeBeansProvider,
          userStatProvider: userStatProvider,
          onboardingService: onboardingService,
        );

        final l10n = AppLocalizations.of(
          tester.element(find.byType(NewBeansScreen)),
        )!;
        final requiredFields = find.byType(TextFormField);
        expect(savedModels, isEmpty);
        if (prefilled) {
          expect(find.text('Suggested beans'), findsOneWidget);
        } else {
          await tester.enterText(requiredFields.at(0), 'Test roaster');
          await tester.enterText(requiredFields.at(2), 'Kenya');
        }
        await tester.enterText(requiredFields.at(1), 'Test beans');
        await tester.pump();

        await tester.tap(find.text(l10n.addCoffeeBeans).last);
        await tester.pumpAndSettle();

        expect(savedModels, hasLength(1));
        // The screen generates its own UUID before the call; the mock's return
        // value only feeds the router pop.
        expect(savedModels.single.beansUuid, isNotEmpty);
        expect(savedModels.single.roaster, 'Test roaster');
        expect(savedModels.single.name, 'Test beans');
        expect(savedModels.single.origin, 'Kenya');
        expect(savedModels.single.isFavorite, isFalse);
        expect(savedModels.single.reviewNudgeScheduledAt, isNull);
        expect(find.text(l10n.coffeeBeansSaveFailed), findsNothing);
      },
    );
  }
}
