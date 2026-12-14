import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/models/user_stat_model.dart';
import 'package:coffee_timer/providers/bean_review_provider.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/theme_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/finish_screen.dart';
import 'package:coffee_timer/services/advanced_features_service.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/brew_recording_service.dart';
import 'package:coffee_timer/services/engagement_budget_service.dart';
import 'package:coffee_timer/services/finish_support_prompt.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:coffee_timer/services/moments_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/services/supporter_status_service.dart';
import 'package:coffee_timer/widgets/finish/finish_support_card.dart';
import 'package:coffee_timer/widgets/first_brew_celebration.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../helpers/test_database.dart';

UserStatsModel _brew(String id) => UserStatsModel(
  statUuid: id,
  recipeId: 'recipe-1',
  coffeeAmount: 15,
  waterAmount: 250,
  sweetnessSliderPosition: 1,
  strengthSliderPosition: 2,
  brewingMethodId: 'v60',
  createdAt: DateTime.now(),
  isMarked: false,
  versionVector: '{}',
  isDeleted: false,
);

class _NoWakelock extends Fake implements WakelockPlusLinuxPlugin {
  @override
  Future<bool> get enabled async => false;
}

// Save the real Finish UUID in Drift without a signed-in account.
class _LocalRecorder extends BrewRecordingService {
  @override
  Future<void> recordLocalBrew({
    required BrewRecordingRequest request,
    required UserStatProvider userStatProvider,
    required AppDatabase database,
    required BeanReviewNudgeCall scheduleBeanReviewNudge,
    required BeanReviewNudgeCall scheduleRoasterContribNudge,
  }) => database.userStatsDao.insertUserStat(_brew(request.statUuid));
}

Iterable<Map<String, dynamic>> _events(String name) => AnalyticsService
    .instance
    .bufferedEventsForTesting
    .where((e) => e['event_name'] == name);

void main() {
  late SharedPreferences prefs;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost:54321', anonKey: 'test');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'notif_perm_ab_shown': true,
      'onboarding_first_brew_done': true,
    });
    prefs = await SharedPreferences.getInstance();
    await AnalyticsService.initialize(prefs);
    LocalNotificationSchedulerService.testMode = true;
  });
  tearDown(() {
    AnalyticsService.resetForTesting();
    LocalNotificationSchedulerService.testMode = false;
  });

  Future<RootStackRouter> pumpFinish(
    WidgetTester tester, {
    int prior = 9,
  }) async {
    final db = openTestDatabase();
    addTearDown(db.close);
    await db
        .into(db.coffeeFacts)
        .insert(
          CoffeeFactsCompanion.insert(id: '1', fact: 'Test fact', locale: 'en'),
        );
    for (var i = 0; i < prior; i++) {
      await db.userStatsDao.insertUserStat(_brew('brew-$i'));
    }

    final original = wakelockPlusPlatformInstance;
    wakelockPlusPlatformInstance = _NoWakelock();
    addTearDown(() => wakelockPlusPlatformInstance = original);
    final databaseProvider = DatabaseProvider(db);
    final moments = MomentsService(prefs: prefs, database: db)
      ..debugForceInSyncOnNextBrew(0);
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: 'Finish',
          path: '/',
          builder: (_, _) => FinishScreen(
            brewingMethodName: 'V60',
            recipe: RecipeModel(
              id: 'recipe-1',
              name: 'Pour over',
              brewingMethodId: 'v60',
              coffeeAmount: 15,
              waterAmount: 250,
              grindSize: 'Medium',
              brewTime: const Duration(minutes: 3),
              shortDescription: '',
              steps: const [],
            ),
            coffeeAmount: 15,
            waterAmount: 250,
            sweetnessSliderPosition: 1,
            strengthSliderPosition: 2,
          ),
        ),
        AutoRoute(page: DonationRoute.page, path: '/donate'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider.value(value: db),
          Provider<BrewRecordingService>(create: (_) => _LocalRecorder()),
          ChangeNotifierProvider(create: (_) => moments),
          ChangeNotifierProvider(create: (_) => OnboardingService(prefs)),
          ChangeNotifierProvider(create: (_) => AdvancedFeaturesService()),
          ChangeNotifierProvider(create: (_) => BeanReviewProvider()),
          ChangeNotifierProvider(
            create: (_) => RecipeProvider(
              const Locale('en'),
              const [],
              db,
              databaseProvider,
            ),
          ),
          ChangeNotifierProvider(
            create: (_) => CoffeeBeansProvider(db, databaseProvider),
          ),
          ChangeNotifierProvider(
            create: (context) =>
                UserStatProvider(db, context.read<CoffeeBeansProvider>()),
          ),
        ],
        child: MaterialApp.router(
          theme: ThemeProvider(ThemeMode.light).lightTheme,
          routerConfig: router.config(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets(
    'one real Finish impression, separate donation attribution, both choices and no repeat on Back',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final router = await pumpFinish(tester);
        expect(find.text('10 brews together'), findsOneWidget);
        expect(find.text('Buy me a coffee'), findsNothing);
        expect(find.text('Home'), findsOneWidget);
        expect(find.textContaining('Test fact'), findsNothing);
        expect(_events('support_prompt_shown').single['properties'], {
          'trigger_id': 'milestone_10',
          'source_screen': 'finish',
        });
        expect(_events('engagement_ask_shown').single['properties'], {
          'ask_id': 'milestone_10',
          'surface': 'finish_slot',
        });

        await tester.ensureVisible(find.text('Donate once or monthly'));
        await tester.tap(find.text('Donate once or monthly'));
        await tester.pumpAndSettle();
        expect(find.text('Monthly support'), findsOneWidget);
        expect(find.text('One-time coffee'), findsOneWidget);
        for (final name in [
          'donation_entry_tapped',
          'donation_screen_viewed',
        ]) {
          expect(
            _events(name).single['properties']['entry_point'],
            'finish_milestone_10',
          );
        }
        expect(
          _events('support_prompt_tapped').single['properties']['trigger_id'],
          'milestone_10',
        );
        expect(_events('donation_completed'), isEmpty);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('10 brews together'), findsNothing);
        expect(find.text('Buy me a coffee'), findsNothing);
        expect(_events('support_prompt_shown'), hasLength(1));
        expect(_events('support_prompt_dismissed'), isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('first Finish never asks, even with nine existing diary rows', (
    tester,
  ) async {
    await prefs.setBool('onboarding_first_brew_done', false);
    await pumpFinish(tester);
    expect(find.byType(FirstBrewCelebration), findsOneWidget);
    expect(find.byType(FinishSupportCard), findsNothing);
    expect(find.text('Buy me a coffee'), findsNothing);
    expect(FinishSupportPrompt(prefs).alreadyShown, isFalse);
  });

  testWidgets('ordinary Finish retains its existing button', (tester) async {
    await pumpFinish(tester, prior: 8);
    expect(find.byType(FinishSupportCard), findsNothing);
    expect(find.text('Buy me a coffee'), findsOneWidget);
  });

  testWidgets('a recent ask cannot fall back to the ordinary donation button', (
    tester,
  ) async {
    await EngagementBudgetService(
      prefs: prefs,
    ).recordAsk(surface: EngagementSurface.homePopup, askId: 'earlier');
    await pumpFinish(tester);
    expect(find.byType(FinishSupportCard), findsNothing);
    expect(find.text('Buy me a coffee'), findsNothing);
    expect(_events('support_prompt_shown'), isEmpty);
    expect(
      _events('engagement_ask_suppressed').single['properties']['enforced'],
      isTrue,
    );
  });

  testWidgets('a known supporter sees neither ask', (tester) async {
    await SupporterStatusService(prefs: prefs).recordSupported();
    await pumpFinish(tester);
    expect(find.byType(FinishSupportCard), findsNothing);
    expect(find.text('Buy me a coffee'), findsNothing);
    expect(_events('support_prompt_shown'), isEmpty);
  });

  for (final already in [false, true]) {
    testWidgets(
      'dismiss (already supports: $already) hides both CTAs, leaves review for another brew',
      (tester) async {
        await prefs.setInt('advanced_in_app_review_install_date', 1);
        await prefs.setInt('review_prompt_brew_count', 9);
        await pumpFinish(tester);
        final button = already
            ? find.text('I already donate')
            : find.byTooltip('Dismiss');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 5));
        expect(find.text('10 brews together'), findsNothing);
        expect(find.text('Buy me a coffee'), findsNothing);
        expect(prefs.containsKey('advanced_in_app_remind_interval'), isFalse);
        expect(_events('native_review_requested'), isEmpty);
        expect(_events('support_prompt_dismissed').single['properties'], {
          'trigger_id': 'milestone_10',
          'source_screen': 'finish',
        });
        expect(_events('donation_entry_tapped'), isEmpty);
        expect(SupporterStatusService(prefs: prefs).hasSupported, isFalse);
        final later = DateTime.now().add(const Duration(days: 100));
        expect(
          FinishSupportPrompt(prefs, now: () => later).suppressed,
          already,
        );
      },
    );
  }

  testWidgets(
    'all locales fit at narrow width and large text with analytics off',
    (tester) async {
      await AnalyticsService.instance.setGeneralEnabled(false);
      tester.view.physicalSize = const Size(320, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final theme = ThemeProvider(ThemeMode.dark).darkTheme;
      expect(AppLocalizations.supportedLocales, hasLength(22));
      for (final locale in AppLocalizations.supportedLocales) {
        SharedPreferences.setMockInitialValues({});
        final store = await SharedPreferences.getInstance();
        final prompt = FinishSupportPrompt(store);
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(locale),
            theme: theme,
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
                child: SingleChildScrollView(
                  child: FinishSupportCard(
                    prompt: prompt,
                    budget: EngagementBudgetService(prefs: store),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(lookupAppLocalizations(locale).supportMilestoneGive),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: locale.toString());
        expect(prompt.alreadyShown, isTrue);
      }
      expect(_events('support_prompt_shown'), isEmpty);
      expect(_events('engagement_ask_shown'), isEmpty);
    },
  );
}
