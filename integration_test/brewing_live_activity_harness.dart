// Shared by the Live Activity integration tests (S03-02): a stand-in for the
// `live_activities` plugin that records what the app hands it, and the
// harness that mounts `BrewingProcessScreen` the way the widget tests do.
//
// These files run on an iOS runtime, not the macOS host: the screen only
// talks to the plugin when `Platform.isIOS` is true, and dart:io's Platform
// cannot be overridden on the host. The plugin channel is stubbed, so nothing
// is shown, synced or sent, and the fake Supabase instance has no user, so no
// backend push session is ever attempted.
import 'dart:async';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/brew_step_model.dart';
import 'package:coffee_timer/models/notification_mode.dart';
import 'package:coffee_timer/models/recipe_model.dart';
import 'package:coffee_timer/providers/bean_review_provider.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/screens/brewing_process_screen.dart';
import 'package:coffee_timer/screens/finish_screen.dart';
import 'package:coffee_timer/services/advanced_features_service.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/brew_recording_service.dart';
import 'package:coffee_timer/services/live_activity_service.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:coffee_timer/services/moments_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../test/helpers/test_database.dart';

const MethodChannel liveActivitiesChannel = MethodChannel('live_activities');

/// Leaves real time for every scenario in these files, and stops a hung one
/// from holding the simulator.
const Timeout scenarioTimeout = Timeout(Duration(seconds: 90));

int countEvent(String eventName) => AnalyticsService
    .instance
    .bufferedEventsForTesting
    .where((e) => e['event_name'] == eventName)
    .length;

/// Waits until [ready] holds. Returns whether it did before [timeout].
Future<bool> until(
  bool Function() ready, [
  Duration timeout = const Duration(seconds: 6),
]) async {
  final limit = DateTime.now().add(timeout);
  while (!ready()) {
    if (DateTime.now().isAfter(limit)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
  return true;
}

/// Lets async work the last step started land before the next assertion.
Future<void> settle([int milliseconds = 400]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

String _seconds(int ms) => '${(ms / 1000).toStringAsFixed(2)}s';

int _countAbandoned() => countEvent('brew_abandoned');

/// One call the app made to the plugin channel.
class PluginCall {
  PluginCall(this.method, this.arguments, this.atMs)
    : abandonsBefore = _countAbandoned();

  final String method;
  final Object? arguments;

  /// Milliseconds after its brewing screen began mounting.
  final int atMs;

  /// How many `brew_abandoned` events were buffered when the call arrived.
  /// dispose() tracks that event before it ends the activity, so an
  /// `endActivity` issued from inside dispose() carries a higher count than
  /// every call the same screen made before that.
  final int abandonsBefore;

  /// For `createActivity`, the activity id this stub replied with.
  String? createsId;

  Map<Object?, Object?> get _args => arguments as Map<Object?, Object?>;
  Map<Object?, Object?> get _data => _args['data'] as Map<Object?, Object?>;

  String get activityId => _args['activityId'] as String;
  bool get paused => _data['isPaused'] == 1;
  String get step => '${_data['currentStep']}/${_data['totalSteps']}';

  @override
  String toString() {
    final at = _seconds(atMs);
    return switch (method) {
      'createActivity' => 'createActivity($createsId)@$at',
      'updateActivity' =>
        'updateActivity($activityId step=$step paused=$paused)@$at',
      _ => 'endActivity($activityId, brew_abandoned seen=$abandonsBefore)@$at',
    };
  }
}

/// Records `createActivity`, `updateActivity` and `endActivity`. The service's
/// other calls (`init`, the support checks, `getPushToken`) are answered and
/// forgotten; `getPushToken` answers null unless gated, so the screen never
/// obtains a push token and never opens a backend session.
class PluginRecorder {
  final clock = Stopwatch();

  final calls = <PluginCall>[];

  /// Reply gates, keyed by the 1-based number of the call. A gated call
  /// replies only once its completer completes; a `createActivity` gate that
  /// completes with null creates no activity.
  final createGates = <int, Completer<String?>>{};
  final tokenGates = <int, Completer<String?>>{};

  /// Stalls the next `areActivitiesEnabled` reply, the last check the service
  /// makes before it asks for an activity.
  Completer<bool>? enabledGate;

  int _createsRequested = 0;
  int _tokensRequested = 0;

  int get _sinceMountMs => clock.elapsedMilliseconds;

  /// How many `getPushToken` calls the service has made.
  int get tokensRequested => _tokensRequested;

  List<PluginCall> get creates =>
      calls.where((c) => c.method == 'createActivity').toList();
  List<PluginCall> get updates =>
      calls.where((c) => c.method == 'updateActivity').toList();
  List<PluginCall> get ends =>
      calls.where((c) => c.method == 'endActivity').toList();
  List<String> get methods => calls.map((c) => c.method).toList();

  /// Every recorded call, in order, with seconds since mount.
  String describe() =>
      calls.isEmpty ? '(no create, update or end calls)' : calls.join(' > ');

  Future<Object?> handle(MethodCall call) async {
    PluginCall? record;
    switch (call.method) {
      case 'createActivity':
      case 'updateActivity':
      case 'endActivity':
        record = PluginCall(call.method, call.arguments, _sinceMountMs);
        calls.add(record);
    }
    switch (call.method) {
      case 'createActivity':
        final number = ++_createsRequested;
        final gate = createGates[number];
        if (gate == null) {
          record!.createsId = 'activity-$number';
          return record.createsId;
        }
        record!.createsId = await gate.future;
        return record.createsId;
      case 'getPushToken':
        return tokenGates[++_tokensRequested]?.future;
      case 'areActivitiesSupported':
        return true;
      case 'areActivitiesEnabled':
        final gate = enabledGate;
        enabledGate = null;
        return gate == null ? true : gate.future;
      default:
        return null;
    }
  }
}

RecipeModel _recipe(String name, int steps, int stepSeconds) => RecipeModel(
  id: 'recipe-$name',
  name: 'Brew $name',
  brewingMethodId: 'v60',
  coffeeAmount: 15,
  waterAmount: 250,
  waterTemp: 93,
  grindSize: '24 clicks',
  brewTime: Duration(seconds: steps * stepSeconds),
  shortDescription: 'Brew $name',
  steps: List.generate(
    steps,
    (i) => BrewStepModel(
      id: 'step-$i',
      order: i,
      description: 'Step ${i + 1}',
      time: Duration(seconds: stepSeconds),
    ),
  ),
);

Widget _screen(RecipeModel recipe) => BrewingProcessScreen(
  recipe: recipe,
  coffeeAmount: 15,
  waterAmount: 250,
  notificationMode: NotificationMode.none,
  sweetnessSliderPosition: 1,
  strengthSliderPosition: 1,
  brewingMethodName: 'V60',
);

bool finishScreenOnStage() =>
    find.byType(FinishScreen, skipOffstage: false).evaluate().isNotEmpty;

/// Mounts a brew [name] as the whole app and restarts the recorder's clock, so
/// every recorded time is seconds since this screen began mounting; its first
/// build is where the activity is requested. With [asRoute] the brew is pushed
/// over an empty home page instead, so it can be popped the way the back
/// gesture pops it.
Future<void> mountBrew(
  WidgetTester tester,
  PluginRecorder rec, {
  required String name,
  int steps = 1,
  int stepSeconds = 30,
  bool manualControl = false,
  bool asRoute = false,
}) async {
  final db = openTestDatabase();
  addTearDown(db.close);
  await db
      .into(db.coffeeFacts)
      .insert(
        CoffeeFactsCompanion.insert(
          id: 'fact-$name',
          fact: 'Coffee was discovered by goats.',
          locale: 'en',
        ),
      );

  final prefs = await SharedPreferences.getInstance();
  final recipeProvider = RecipeProvider(
    const Locale('en'),
    const <Locale>[],
    db,
    DatabaseProvider(db),
  );
  addTearDown(recipeProvider.dispose);
  final coffeeBeans = CoffeeBeansProvider(db, DatabaseProvider(db));
  addTearDown(coffeeBeans.dispose);
  final advanced = AdvancedFeaturesService();
  addTearDown(advanced.dispose);
  if (manualControl) await advanced.setManualStepControlEnabled(true);
  final onboarding = OnboardingService(prefs);
  addTearDown(onboarding.dispose);
  final moments = MomentsService(prefs: prefs, database: db);
  addTearDown(moments.dispose);
  final userStats = UserStatProvider(db, coffeeBeans);
  addTearDown(userStats.dispose);
  final beanReviews = BeanReviewProvider();
  addTearDown(beanReviews.dispose);

  final recipe = _recipe(name, steps, stepSeconds);
  final Widget home = asRoute
      ? const Scaffold(body: SizedBox.expand(key: Key('home')))
      : _screen(recipe);
  rec.clock
    ..reset()
    ..start();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<RecipeProvider>.value(value: recipeProvider),
        ChangeNotifierProvider<AdvancedFeaturesService>.value(value: advanced),
        Provider<AppDatabase>.value(value: db),
        ChangeNotifierProvider<UserStatProvider>.value(value: userStats),
        ChangeNotifierProvider<CoffeeBeansProvider>.value(value: coffeeBeans),
        ChangeNotifierProvider<OnboardingService>.value(value: onboarding),
        ChangeNotifierProvider<MomentsService>.value(value: moments),
        ChangeNotifierProvider<BeanReviewProvider>.value(value: beanReviews),
        Provider<BrewRecordingService>.value(value: BrewRecordingService()),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: home,
      ),
    ),
  );
  if (asRoute) {
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(builder: (_) => _screen(recipe)),
      ),
    );
  }
}

/// Replaces the whole app with an empty box. The brewing screen's dispose()
/// has run by the time this returns.
Future<void> leaveScreen(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());

/// Installs the plugin stub and starts the service the app's main() would.
Future<PluginRecorder> beginRecording(WidgetTester tester) async {
  final rec = PluginRecorder();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    liveActivitiesChannel,
    rec.handle,
  );
  await LiveActivityService.instance.initialize();
  return rec;
}

/// Unmounts whatever is on screen and leaves the singleton ready for the next
/// brew, with no current activity.
Future<void> endRecording(WidgetTester tester, PluginRecorder rec) async {
  await leaveScreen(tester);
  await settle();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    liveActivitiesChannel,
    null,
  );
  await LiveActivityService.instance.endBrewingActivity();
}

/// Waits for the brew's Live Activity to be created and for the push-token
/// request that follows, so what comes next is steady-state brewing.
Future<void> waitForActivity(WidgetTester tester, PluginRecorder rec) async {
  expect(
    await until(() => rec.creates.isNotEmpty),
    isTrue,
    reason: 'the Live Activity was never created: ${rec.describe()}',
  );
  await settle(500);
}

/// Prints the scenario's ordered plugin calls, with seconds since mount.
void recordScenario(String scenario, PluginRecorder rec) =>
    debugPrint('LA|$scenario|${rec.describe()}');

/// The bindings and fixtures every scenario in these files shares. Call it
/// first in main().
void useLiveActivityHarness() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // The integration binding's default policy (fadePointers) skips every frame
  // the app requests itself, so the screen would stay on its first frame
  // while real time and the brew timer kept running.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  setUpAll(() async {
    // Same fake instance as the widget tests: with no user, every Supabase
    // read resolves locally and nothing reaches the network.
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
    );
  });

  setUp(() async {
    // Without the pre-seed, a FinishScreen the test reaches goes on to touch
    // NotificationService, which the test binary never started.
    SharedPreferences.setMockInitialValues({'notif_perm_ab_shown': true});
    AnalyticsService.resetForTesting();
    await AnalyticsService.initialize(await SharedPreferences.getInstance());
    LocalNotificationSchedulerService.testMode = true;
  });

  tearDown(() {
    LocalNotificationSchedulerService.testMode = false;
    AnalyticsService.resetForTesting();
  });
}
