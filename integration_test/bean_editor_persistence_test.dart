import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import '../test/helpers/test_database.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/new_beans_screen.dart';
import 'package:coffee_timer/services/date_time_format_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../test/unit/widgets/brew_flow_async_context_test.mocks.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'hasShownPopup': true});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
      httpClient: MockClient(
        (r) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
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

  for (final concurrent in [false, true]) {
    testWidgets(
      'editing a favorited bean (concurrent=$concurrent) keeps isFavorite and '
      'reviewNudgeScheduledAt in the saved model',
      (tester) async {
        final nudgeAt = DateTime(2026, 3, 1, 9, 30);
        final stored = CoffeeBeansModel(
          beansUuid: 'bean-1',
          roaster: 'Fav Roaster',
          name: 'Fav Beans',
          origin: 'Ethiopia',
          isFavorite: true,
          reviewNudgeScheduledAt: nudgeAt,
          versionVector: '{"deviceId":"fixture","version":1}',
        );
        final db = openTestDatabase();
        addTearDown(db.close);
        await db.coffeeBeansDao.insertCoffeeBeans(stored);
        final coffeeBeansProvider = CoffeeBeansProvider(
          db,
          DatabaseProvider(db),
        );
        final userStatProvider = UserStatProvider(db, coffeeBeansProvider);
        await pumpScreen(
          tester,
          screen: const NewBeansScreen(uuid: 'bean-1'),
          coffeeBeansProvider: coffeeBeansProvider,
          userStatProvider: userStatProvider,
        );

        // The loaded bean must actually be in the form before saving — this is
        // what populates the state that the fix carries into the save.
        for (
          var i = 0;
          i < 80 &&
              find
                  .widgetWithText(TextFormField, 'Fav Roaster')
                  .evaluate()
                  .isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          find.widgetWithText(TextFormField, 'Fav Roaster'),
          findsOneWidget,
        );

        final l10n = AppLocalizations.of(
          tester.element(find.byType(NewBeansScreen)),
        )!;
        if (concurrent) {
          await coffeeBeansProvider.updateCoffeeBeans(
            stored.copyWith(
              isFavorite: false,
              reviewNudgeScheduledAt: nudgeAt.add(const Duration(days: 1)),
            ),
          );
        }
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Fav Beans'),
          'Changed on iPhone',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(l10n.save).last);
        await tester.tap(find.text(l10n.save).last);
        await tester.pumpAndSettle();

        for (
          var i = 0;
          i < 80 && find.byType(NewBeansScreen).evaluate().isNotEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        final row = await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-1');
        expect(row!.name, 'Changed on iPhone');
        expect(
          [row.isFavorite, row.reviewNudgeScheduledAt],
          [
            !concurrent,
            concurrent ? nudgeAt.add(const Duration(days: 1)) : nudgeAt,
          ],
        );
      },
    );
  }
}
