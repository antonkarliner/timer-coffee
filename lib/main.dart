import 'package:coffee_timer/widgets/support_payment_dialog.dart';
import 'dart:async';
import 'dart:io';
import 'utils/notification_tap_links.dart';
import 'utils/home_tab_shortcuts.dart';
import 'utils/beans_explore_link.dart';
import 'package:coffee_timer/config/network_timeouts.dart';
import 'package:coffee_timer/config/supabase_endpoint_resolver.dart';
import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/device_library_removal.dart';
import 'package:coffee_timer/services/auth/project_session_storage.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album_sync.dart';
import 'package:coffee_timer/recap/fig_mailbox.dart';
import 'package:coffee_timer/recap/fig_reminders.dart';
import 'package:coffee_timer/env/env.dart';
import 'package:coffee_timer/widgets/base_buttons.dart';
import 'package:coffee_timer/models/supported_locale_model.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/purchase_manager.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform, SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show SystemChrome, SystemUiMode, SystemUiOverlay;
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'models/brewing_method_model.dart';
import './providers/recipe_provider.dart';
import './providers/theme_provider.dart';
import './providers/coffee_beans_provider.dart';
import './providers/user_recipe_provider.dart';
import 'package:auto_route/auto_route.dart';
import './app_router.dart';
import './app_router.gr.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import './providers/snow_provider.dart';
import 'widgets/global_snow_overlay.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:coffee_timer/services/connection_analytics_service.dart';
import 'package:coffee_timer/services/notification_ask_service.dart';
import 'package:coffee_timer/services/notification_service.dart';
import 'package:coffee_timer/services/notification_settings_service.dart';
import 'package:coffee_timer/services/exact_alarm_service.dart';
import 'package:coffee_timer/services/live_activity_service.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'firebase_options.dart';
import './providers/user_stat_provider.dart';
import './providers/beans_stats_provider.dart';
import 'package:coffee_timer/utils/app_deep_link.dart';
import 'package:coffee_timer/utils/app_logger.dart';
import 'package:coffee_timer/utils/date_digits.dart';
import 'package:coffee_timer/utils/log_config.dart';
import 'package:coffee_timer/utils/widget_link_handler.dart';
import 'package:coffee_timer/utils/widget_link_inbox.dart';
import 'package:coffee_timer/widgets/widget_link_observer.dart';
import 'package:coffee_timer/services/notification_migration_service.dart';
import 'package:coffee_timer/services/resolved_app_locale.dart';
import 'webhelper/web_helper.dart' as web;
import 'package:coffee_timer/services/widget_link_channel.dart';
import 'package:coffee_timer/services/widget_snapshot_service.dart';
import 'services/feature_flags/feature_flags_repository.dart';
import 'services/onboarding_service.dart';
import 'services/analytics_service.dart';
import 'services/ios_background_task_service.dart';
import 'services/authentication_service.dart';
import 'services/local_notification_scheduler_service.dart';
import 'services/date_time_format_service.dart';
import 'services/app_shortcuts_service.dart';
import 'services/discovery_destinations.dart';
import 'services/discovery_catalog.dart';
import 'services/personal_recipe_discovery.dart';
import 'services/recipe_publication.dart' show localRecipeOwner, ownsUserRecipe;
import 'services/system_discovery.dart';
import 'services/advanced_features_service.dart';
import 'services/collection_new_badge_service.dart';
import 'services/collections_preferences_service.dart';
import 'services/moments_service.dart';
import 'services/brew_recording_service.dart';
import 'services/haptics_service.dart';
import 'services/clients/bean_recommendation_client.dart';
import 'services/region_service.dart';
import 'controllers/stats_controller.dart';
import 'providers/roaster_profile_provider.dart';
import 'providers/bean_review_provider.dart';
import 'providers/roasters_provider.dart';
import 'providers/recommendation_provider.dart';
import 'providers/recipe_collection_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Custom log handler that intercepts and sanitizes all Supabase library logs
/// Prevents sensitive data exposure by ensuring all logs go through AppLogger
class SupabaseLogInterceptor {
  static bool _isInitialized = false;
  static bool _isLogging = false; // Prevent recursive logging

  static void initialize() {
    if (_isInitialized) return; // Prevent multiple initializations
    _isInitialized = true;

    // Override debugPrint to catch any direct console output from Supabase
    // This is a targeted approach that doesn't disrupt the logging system
    if (!LogConfig.isReleaseMode) {
      // In debug mode, we want to see sanitized logs
      debugPrint = (String? message, {int? wrapWidth}) {
        // Prevent recursive logging
        if (_isLogging) return;

        if (message != null && message.contains('supabase')) {
          _isLogging = true;
          try {
            final sanitized = AppLogger.sanitize(message);
            // Use direct print to avoid recursive call to AppLogger.debug
            print('[SUPABASE] $sanitized');
          } finally {
            _isLogging = false;
          }
          return; // Don't print the original message
        }
        // For non-Supabase messages, let them through normally
        if (message != null) {
          _isLogging = true;
          try {
            // Use direct print to avoid recursive call to AppLogger.debug
            print(message);
          } finally {
            _isLogging = false;
          }
        }
      };
    }
  }

  static void dispose() {
    _isInitialized = false;
    _isLogging = false;
  }
}

/// Plan 079: the AI recipe review was removed. Drop its stored toggle and
/// consent so a future feature can never inherit them. Removing a missing
/// key is a no-op, so this is safe to run on every launch.
Future<void> _removeRetiredAiReviewPrefs(SharedPreferences prefs) async {
  await prefs.remove('recipe_ai_review_enabled');
  await prefs.remove('recipe_ai_review_consent_accepted');
}

/// Coffee Journey "turn on brew updates" milestone (2026-11-15).
///
/// First a one-shot silent sync: users whose notifications are already fully
/// on (master toggle AND OS permission) get the milestone backfilled without
/// a `journey_milestone_completed` event — the same policy as
/// [OnboardingService.reconcileState]'s backfills — and devices whose OS
/// permission is denied get the milestone row hidden. Never blocks startup
/// and never touches `_journeyFullyDone`.
///
/// THEN a subscription for the app's lifetime: whenever the master toggle is
/// turned on anywhere (finish-screen dialog, brew-later sheet, Settings), the
/// milestone completes with its analytics event. The sync deliberately runs
/// BEFORE subscribing: `masterChanges` is a BehaviorSubject, which replays
/// its current value to every new listener, so without the ordering the
/// replay would fire a duplicate completion for users already on. With it,
/// the replay lands on an already-completed milestone whose guard makes it a
/// no-op.
Future<StreamSubscription<bool>?> _syncNotificationMilestone(
  OnboardingService onboardingService,
  bool Function() isCurrent,
) async {
  try {
    // All three calls are web-safe: isMasterEnabled reads prefs only, and the
    // permission services short-circuit to "granted" on web (where there is
    // no OS permission and the card never shows the milestone row).
    final notificationsOn =
        await NotificationSettingsService.instance.isMasterEnabled() &&
        await NotificationService
            .instance
            .permissions
            .hasNotificationPermission;
    final osDenied = await NotificationAskService(
      prefs: await SharedPreferences.getInstance(),
    ).isOsDenied();
    if (!isCurrent()) return null;
    await onboardingService.syncNotificationMilestone(
      notificationsOn: notificationsOn,
      osDenied: osDenied,
    );
  } catch (e) {
    AppLogger.error(
      'Failed to sync notifications journey milestone',
      errorObject: e,
    );
  }
  try {
    if (!isCurrent()) return null;
    return NotificationSettingsService.instance.masterChanges.listen((on) {
      if (on && isCurrent()) onboardingService.completeMilestoneNotifications();
    });
  } catch (e) {
    AppLogger.error(
      'Failed to listen for master notification toggle changes',
      errorObject: e,
    );
    return null;
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  FlutterNativeSplash.preserve(widgetsBinding: WidgetsBinding.instance);
  configureDateDigits();

  // iOS hands Flutter an opened URL only once the app has sent its first
  // frame, and gives up after three seconds (`FlutterEngine.mm`,
  // `sendDeepLinkToFramework:`). The splash holds that frame back until the
  // library is ready, so a widget tap that cold-starts the app on a slow
  // launch would reach nobody. Until that frame is away iOS keeps every
  // widget link it is opened with, and keeps the engine from delivering it
  // (`ios/Runner/SceneDelegate.swift`); this takes the kept link once the
  // frame is rasterized. One inbox for every root the startup builds, so a
  // link held here reaches the account app that attaches later.
  final widgetLinks = WidgetLinkInbox();
  if (!kIsWeb && Platform.isIOS) {
    unawaited(
      takeNativeWidgetLink(
        widgetLinks,
        firstFrameRasterized:
            WidgetsBinding.instance.waitUntilFirstFrameRasterized,
      ),
    );
  }
  await SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: [SystemUiOverlay.bottom, SystemUiOverlay.top],
  );

  // Initialize Supabase log interceptor FIRST
  SupabaseLogInterceptor.initialize();

  // Then initialize AppLogger
  LogConfig.initialize();

  // Initialize Firebase with timeout protection
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).timeout(
      NetworkTimeouts.handshake,
      onTimeout: () {
        AppLogger.warning('Firebase initialization timed out');
        throw TimeoutException(
          'Firebase initialization timed out',
          NetworkTimeouts.handshake,
        );
      },
    );
    AppLogger.debug('Firebase initialized successfully');
  } catch (e) {
    AppLogger.error('Failed to initialize Firebase', errorObject: e);
    // Continue app startup even if Firebase fails. Downstream FCM code guards its
    // FirebaseMessaging.instance calls, so the app degrades to no-push but stays usable.
    // This matters in regions where Google services are throttled/blocked.
  }

  if (!kIsWeb) {
    // Initialize timezone data for scheduling
    tz.initializeTimeZones();
    final notificationLocale = resolveSupportedNotificationLocale(
      WidgetsBinding.instance.platformDispatcher.locales,
    );
    final notificationLocalizations = lookupAppLocalizations(
      notificationLocale,
    );
    // Initialize NotificationService early to ensure proper setup with timeout protection
    // Use silent initialization to prevent iOS system dialogs on first startup
    try {
      await NotificationService.instance
          .initialize(
            silentInit: true,
            generalChannelName:
                notificationLocalizations.notificationChannelGeneralName,
            generalChannelDescription:
                notificationLocalizations.notificationChannelGeneralDescription,
          )
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () {
              AppLogger.warning('NotificationService initialization timed out');
              // Continue app startup even if notifications fail
            },
          );
      AppLogger.debug(
        'NotificationService initialized successfully (silent mode)',
      );
    } catch (e) {
      AppLogger.error(
        'Failed to initialize NotificationService',
        errorObject: e,
      );
      // Continue app startup even if notifications fail
    }

    // Initialize Live Activities (iOS only, no-op on other platforms)
    try {
      await LiveActivityService.instance.initialize();
    } catch (e) {
      AppLogger.error(
        'Failed to initialize LiveActivityService',
        errorObject: e,
      );
    }
  }

  // Initialize PurchaseManager (no-op on unsupported platforms)
  PurchaseManager();

  // Resolve which Supabase endpoint to use: the direct URL, or the reverse proxy
  // for regions where Supabase is blocked (cached, self-healing — see
  // SupabaseEndpointResolver). Falls back to direct if resolution itself fails.
  String supabaseUrl;
  try {
    supabaseUrl = await SupabaseEndpointResolver.resolve();
  } catch (e) {
    AppLogger.error('Supabase endpoint resolution failed', errorObject: e);
    supabaseUrl = SupabaseEndpointResolver.directUrl;
  }

  await _startWithSessionStorage(supabaseUrl, widgetLinks);
}

Future<void> _startWithSessionStorage(
  String supabaseUrl,
  WidgetLinkInbox widgetLinks,
) async {
  // Session storage is local. Finish restoring it before deciding whether this
  // installation needs a new guest. The SDK refreshes remote credentials lazily.
  late final SharedPreferences prefs;
  late final LocalStorage storage;
  try {
    prefs = await SharedPreferences.getInstance();
    // Session restoration consumes the sign-out marker. Retire pending
    // reminders first, even if the previous sign-out was interrupted.
    if (prefs.containsKey(ProjectSessionStorage.explicitSignOutKey)) {
      await LocalNotificationSchedulerService.instance.releaseInactiveLibrary(
        prefs,
        null,
      );
    }
    storage = await ProjectSessionStorage.prepare(
      directUrl: SupabaseEndpointResolver.directUrl,
      proxyUrl: SupabaseEndpointResolver.proxyUrl,
      prefs: prefs,
    );
  } catch (error) {
    // Never open a fallback credential namespace if the durable change failed.
    // Leave migration retryable and remove the splash so the user can recover.
    AppLogger.warning('Could not open session storage', errorObject: error);
    FlutterNativeSplash.remove();
    var retrying = false;
    runApp(
      WidgetLinkObserver(
        // Nothing attaches while this screen is up: there is no account
        // app to handle a link. The observer still consumes the Brew tab
        // link and links marked source=widget, so a widget tap on this
        // screen can not push a second copy of the retry screen underneath
        // the router's link handling; the link is held for the account app
        // that a successful retry prepares.
        inbox: widgetLinks,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => AppElevatedButton(
                  label: AppLocalizations.of(context)!.retry,
                  onPressed: () {
                    if (retrying) return;
                    retrying = true;
                    unawaited(
                      _startWithSessionStorage(supabaseUrl, widgetLinks),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }
  final initialization = Supabase.initialize(
    url: supabaseUrl,
    anonKey: Env.supaKey,
    authOptions: FlutterAuthClientOptions(localStorage: storage),
  );
  var authInitialized = false;
  try {
    // A web OAuth callback may still be exchanging a code on a slow network.
    // Keep the offline startup bound, but never race that exchange with a guest.
    await initialization.timeout(NetworkTimeouts.handshake);
    authInitialized = true;
  } on TimeoutException catch (error) {
    AppLogger.warning('Auth restoration still pending', errorObject: error);
  }

  final accountDataStore = AccountDataStore(
    auth: Supabase.instance.client.auth,
    prefs: prefs,
    supabaseUrl: supabaseUrl,
    supabaseKey: Env.supaKey,
  );

  await accountDataStore.observeAuthState();
  await accountDataStore.resumePendingLibraryRemovals();

  // Check if there is an existing session or logged-in user
  final session = Supabase.instance.client.auth.currentSession;
  if (authInitialized &&
      session == null &&
      accountDataStore.localOwnerId == null &&
      !accountDataStore.needsAccountSelection) {
    // No session found, proceed with anonymous sign-in.
    // Bounded with a timeout: on a fresh install with no network (e.g. airplane
    // mode), this network call would otherwise block startup indefinitely and
    // hang the splash screen. On failure/timeout we continue offline — remote
    // features degrade gracefully and the local DB is seeded from bundled assets.
    try {
      await accountDataStore.startAnonymousSession().timeout(
        NetworkTimeouts.handshake,
      );
    } catch (e) {
      AppLogger.error(
        'Anonymous sign-in failed or timed out; continuing offline',
        errorObject: e,
      );
      // Self-heal: a direct connection that fails here usually means the user is
      // now behind a network that blocks Supabase (e.g. travelled into Russia).
      // Pin the proxy so the next launch routes around the block. Supabase's
      // singleton init can't be redone in-process, so recovery lands next launch.
      if (supabaseUrl == SupabaseEndpointResolver.directUrl) {
        await SupabaseEndpointResolver.forceProxy();
      }
    }
  }

  final user = Supabase.instance.client.auth.currentUser;
  if (!kIsWeb && user != null) {
    // Note: NotificationService will be initialized lazily when first accessed
    // FCM will be handled when user explicitly enables notifications
    AppLogger.debug(
      'User authenticated, notifications will be setup when enabled',
    );
  }

  // Older clients saved URLs upon receipt, before a notification was tapped.
  await discardLegacyNotificationLaunch(prefs);

  // Remove preferences left over from the removed AI recipe review feature
  await _removeRetiredAiReviewPrefs(prefs);

  // Determine platform/build for feature flags
  final packageInfo = await PackageInfo.fromPlatform();
  final buildNumber = int.tryParse(packageInfo.buildNumber) ?? 0;
  final platform = kIsWeb
      ? 'web'
      : Platform.isIOS
      ? 'ios'
      : 'android';

  final featureFlagsRepository = FeatureFlagsRepository(
    remote: SupabaseFeatureFlagsDataSource(Supabase.instance.client),
    local: LocalFeatureFlagsStore(prefs),
    platform: platform,
    buildNumber: buildNumber,
    fetchTimeout: NetworkTimeouts.handshake,
  );
  final discovery = PersonalRecipeDiscovery.load(prefs);
  final refreshFlags = featureFlagsRepository.refresh();
  await AnalyticsService.initialize(
    prefs,
    featureFlags: featureFlagsRepository,
    ingestionBaseUrl: supabaseUrl,
  );
  unawaited(
    refreshFlags.then((_) => ConnectionAnalyticsService.reportConnectionType()),
  );

  runApp(
    ChangeNotifierProvider.value(
      value: await discovery,
      child: _AccountPartitionApp(
        store: accountDataStore,
        featureFlags: featureFlagsRepository,
        widgetLinks: widgetLinks,
      ),
    ),
  );
}

/// Recreate the router and providers together on an identity change. This also
/// drops navigation stacks and cached screen results from the previous account.
class _AccountPartitionApp extends StatefulWidget {
  const _AccountPartitionApp({
    required this.store,
    required this.featureFlags,
    required this.widgetLinks,
  });

  final AccountDataStore store;
  final FeatureFlagsRepository featureFlags;

  /// The inbox the startup's first root already catches links in.
  final WidgetLinkInbox widgetLinks;

  @override
  State<_AccountPartitionApp> createState() => _AccountPartitionAppState();
}

class _AccountPartitionAppState extends State<_AccountPartitionApp> {
  late String? _owner;
  late Future<CoffeeTimerApp?> _app;
  StreamSubscription<AuthState>? _authSubscription;
  int _generation = 0;
  bool _reportedOpen = false;

  void _prepare() {
    _owner = widget.store.localOwnerId;
    final generation = ++_generation;
    _app = _prepareAccountApp(
      widget.store,
      widget.featureFlags,
      widget.widgetLinks,
      () =>
          mounted &&
          generation == _generation &&
          _owner == widget.store.localOwnerId,
      () {
        if (_reportedOpen) return false;
        _reportedOpen = true;
        return true;
      },
    ).whenComplete(FlutterNativeSplash.remove);
  }

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_libraryChanged);
    _prepare();
    _authSubscription = widget.store.auth.onAuthStateChange.listen(
      (_) {
        // Only changing libraries resets the navigator. A lost token for the
        // currently mounted owner should leave a running brew intact.
        unawaited(
          widget.store.observeAuthState().catchError((Object error) {
            AppLogger.warning(
              'Could not persist the local library owner',
              errorObject: error,
            );
          }),
        );
        _libraryChanged();
      },
      onError: (Object e) {
        AppLogger.warning('Could not observe auth state', errorObject: e);
      },
    );
  }

  void _libraryChanged() {
    if (!mounted || _owner == widget.store.localOwnerId) return;
    unawaited(context.read<PersonalRecipeDiscovery>().clear());
    // The account that is leaving must not keep its snapshot up while the
    // next partition loads, and the old app state — with its snapshot
    // service — is going away. Clear straight over the channel before the
    // new partition is prepared; the new state's first write publishes the
    // new account's data, or an empty snapshot.
    unawaited(WidgetSnapshotService.clearPlatformSnapshot());
    // The launcher keeps its own copy of the last recipe's title and icon
    // while the incoming library loads. Clear it alongside the widget.
    unawaited(AppShortcutsService.clearIosMenu());
    // Synchronously, before the rebuild: the leaving owner's handler is
    // detached now — it stays attached until its state is disposed, and a
    // tap in that gap must not run on the leaving router — and a link
    // tapped while its library was still loading, which has no detach to
    // clear it, is dropped. A tap from now on is held for the incoming
    // owner; the leaving state's later detach finds nothing of its own.
    widget.widgetLinks.retire();
    // What iOS keeps for this launch goes with it: a tap kept for the leaving
    // owner is dropped, and the buffer stays open for a tap made from now on.
    if (!kIsWeb && Platform.isIOS) {
      unawaited(clearNativeWidgetLink());
    }
    setState(_prepare);
  }

  @override
  void dispose() {
    widget.store.removeListener(_libraryChanged);
    _authSubscription?.cancel();
    widget.featureFlags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WidgetLinkObserver(
    inbox: widget.widgetLinks,
    // The observer is the root, so it is part of whichever frame the app
    // sends first — the loading app's or the account app's — and is asked
    // before the router's own route-information provider, which would
    // otherwise hand a widget link to auto_route and let it pop whatever
    // is pageless on top. Flutter hands a cold-start link over right after
    // that first frame.
    child: FutureBuilder<CoffeeTimerApp?>(
      future: _app,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.done &&
            _owner == widget.store.localOwnerId &&
            snapshot.data != null) {
          return snapshot.data!;
        }
        return MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: snapshot.hasError
                  ? Builder(
                      builder: (context) => AppElevatedButton(
                        label: AppLocalizations.of(context)!.retry,
                        onPressed: () => setState(_prepare),
                      ),
                    )
                  : const CircularProgressIndicator(),
            ),
          ),
        );
      },
    ),
  );
}

Future<CoffeeTimerApp?> _prepareAccountApp(
  AccountDataStore store,
  FeatureFlagsRepository featureFlagsRepository,
  WidgetLinkInbox widgetLinks,
  bool Function() isCurrent,
  bool Function() reportAppOpen,
) async {
  final database = await store.openCurrent();
  if (!isCurrent()) return null;
  final prefs = store.prefs;
  final isFirstLaunch = prefs.getBool('firstLaunched') ?? true;
  final previousAppVersionAtLaunch = prefs.getString('previous_app_version');
  final supportedLocalesDao = SupportedLocalesDao(database);
  final brewingMethodsDao = BrewingMethodsDao(database);

  String themeModeString = prefs.getString('themeMode') ?? 'system';
  ThemeMode themeMode = ThemeMode.values.firstWhere(
    (e) => e.toString().split('.').last == themeModeString,
    orElse: () => ThemeMode.system,
  );
  final savedLocaleCode = ResolvedAppLocale.primaryCode(
    prefs.getString('locale'),
  );
  final systemLocale = Locale(
    ResolvedAppLocale.primaryCode(
          WidgetsBinding.instance.platformDispatcher.locale.languageCode,
        ) ??
        'en',
  );
  // Choose an initial locale BEFORE DB init so first-launch uses correct language.
  // Constrain to generated l10n locales to avoid empty/unsynced DB lists on first run.
  final List<Locale> genSupported = AppLocalizations.supportedLocales;
  Locale initialLocale = const Locale('en'); // default
  if (savedLocaleCode != null) {
    initialLocale = Locale(savedLocaleCode);
  } else if (genSupported.any(
    (l) => l.languageCode == systemLocale.languageCode,
  )) {
    initialLocale = systemLocale;
  }

  final DatabaseProvider databaseProvider = DatabaseProvider(database);
  final owner = database.accountScope?.userId;
  if (owner != null) {
    await store.adoptLegacyData(owner);
    await store.recoverLegacyRecipes(owner);
  }
  if (!isCurrent()) return null;
  await databaseProvider.initializeDatabase(
    isFirstLaunch: isFirstLaunch,
    locale: initialLocale.languageCode,
  );

  // Now that DB is initialized, fetch supported locales and brewing methods
  final List<SupportedLocaleModel> supportedLocalesModels =
      await supportedLocalesDao.getAllSupportedLocales();
  final List<BrewingMethodModel> brewingMethods = await brewingMethodsDao
      .getAllBrewingMethods();

  // Prefer DB locales if available; otherwise fall back to generated ones
  final List<Locale> dbLocales = supportedLocalesModels
      .map((l) => Locale(l.locale))
      .toList();
  final List<Locale> effectiveSupportedLocales = dbLocales.isNotEmpty
      ? dbLocales
      : AppLocalizations.supportedLocales;

  // Re-check initial locale against effectiveSupportedLocales; if not present, fallback to en
  if (!effectiveSupportedLocales.any(
    (l) => l.languageCode == initialLocale.languageCode,
  )) {
    initialLocale = const Locale('en');
  }
  if (!isCurrent()) return null;
  ResolvedAppLocale.languageCode.value = initialLocale.languageCode;
  if (!kIsWeb) {
    // NotificationService is initialized before Supabase, so its startup
    // token restore always failed; retry now that the client exists. This is
    // also what writes the resolved locale onto the token row (plan 076 §1).
    unawaited(NotificationService.instance.fcm.ensureActiveToken());
  }

  final appRouter = AppRouter();

  final coffeeBeansProvider = CoffeeBeansProvider(database, databaseProvider);
  final userStatProvider = UserStatProvider(database, coffeeBeansProvider);
  final beansStatsProvider = BeansStatsProvider(database);
  final onboardingService = OnboardingService(prefs);
  AppHaptics.instance.loadFromPrefs(prefs);
  final momentsService = MomentsService(prefs: prefs, database: database);
  // Warm the first-brew cache in the background; not awaited.
  unawaited(momentsService.earliestBrewAt());
  // Long-lived so its idempotency guard (plan 042, Item B, Phase B1) survives
  // across a brew's completion writes — and, from Phase B2 onward, across an
  // orphan-recovery pass at launch racing a later FinishScreen mount.
  final brewRecordingService = BrewRecordingService();

  final catalogRecipes = await database.recipesDao
      .fetchIdsAndLastModifiedDates();
  if (!isCurrent()) return null;
  final analyticsService = AnalyticsService.instance;
  analyticsService.setCatalogRecipeIds(catalogRecipes.keys);
  unawaited(AlbumSync.run(database));
  try {
    final history =
        Future.wait<void>([
              userStatProvider.syncNewUserStats(),
              coffeeBeansProvider.syncNewCoffeeBeans(),
            ])
            .then<void>((_) {})
            .catchError(
              (e) => AppLogger.error('History sync failed', errorObject: e),
            );
    database.accountScope?.initialHistorySync = history;
    await Future.wait([
      databaseProvider
          .reconcileUserPreferences()
          .timeout(NetworkTimeouts.smallSync)
          .catchError(
            (e) => AppLogger.error(
              'User preferences sync timed out',
              errorObject: e,
            ),
          ),
      history
          .timeout(NetworkTimeouts.handshake)
          .catchError(
            (e) => AppLogger.error('History sync timed out', errorObject: e),
          ),
    ]);
  } catch (e) {
    AppLogger.error('Error during parallel sync operations', errorObject: e);
    // Continue app startup even if sync fails
  }

  if (!isCurrent()) return null;
  final onboardingSnapshot =
      await OnboardingReconciliationSnapshot.fromPersistence(
        database: database,
        prefs: prefs,
        isFirstLaunch: isFirstLaunch,
        previousAppVersion: previousAppVersionAtLaunch,
      );
  if (!isCurrent()) return null;
  await onboardingService.reconcileState(onboardingSnapshot);
  if (!isCurrent()) return null;

  AppLogger.debug('Supported locales (effective): $effectiveSupportedLocales');
  AppLogger.debug('Initial locale chosen: $initialLocale');

  // Perform notification migration if needed
  try {
    await NotificationMigrationService.instance.performMigrationIfNeeded();
  } catch (e) {
    AppLogger.error('Error during notification migration', errorObject: e);
    // Continue app startup even if migration fails
  }

  if (!isCurrent()) return null;
  // Reschedule engagement notifications for the selected partition.
  unawaited(
    LocalNotificationSchedulerService.instance.rescheduleAll(
      database: database,
      onboarding: onboardingService,
      locale: initialLocale.languageCode,
    ),
  );

  // Track app open
  final exactAlarms = kIsWeb
      ? true
      : await ExactAlarmService.canScheduleExactAlarms();
  if (!isCurrent()) return null;
  if (reportAppOpen()) {
    analyticsService.track(
      'app_opened',
      properties: {
        'locale': initialLocale.languageCode,
        'is_first_launch': isFirstLaunch,
        'exact_alarms': exactAlarms,
        'pour_layout_enabled':
            prefs.getBool(AdvancedFeaturesService.kPourLayoutKey) ?? false,
        'layout_arm':
            prefs.getString(AdvancedFeaturesService.kLayoutArmKey) ?? 'none',
      },
    );
  }
  if (isFirstLaunch) {
    await prefs.setBool('firstLaunched', false);
  }

  return CoffeeTimerApp(
    key: ValueKey(database.accountScope?.partitionId),
    accountDataStore: store,
    database: database,
    databaseProvider: databaseProvider,
    supportedLocales: effectiveSupportedLocales,
    brewingMethods: brewingMethods,
    initialLocale: initialLocale,
    themeMode: themeMode,
    appRouter: appRouter,
    widgetLinkInbox: widgetLinks,
    coffeeBeansProvider: coffeeBeansProvider,
    userStatProvider: userStatProvider,
    beansStatsProvider: beansStatsProvider,
    featureFlagsRepository: featureFlagsRepository,
    onboardingService: onboardingService,
    analyticsService: analyticsService,
    momentsService: momentsService,
    brewRecordingService: brewRecordingService,
    prefs: prefs,
  );
}

class CoffeeTimerApp extends StatefulWidget {
  final AccountDataStore accountDataStore;
  final AppDatabase database;
  final DatabaseProvider databaseProvider;
  final List<Locale> supportedLocales;
  final List<BrewingMethodModel> brewingMethods;
  final Locale initialLocale;
  final ThemeMode themeMode;
  final AppRouter appRouter;
  final WidgetLinkInbox widgetLinkInbox;
  final CoffeeBeansProvider coffeeBeansProvider;
  final UserStatProvider userStatProvider;
  final BeansStatsProvider beansStatsProvider;
  final FeatureFlagsRepository featureFlagsRepository;
  final OnboardingService onboardingService;
  final AnalyticsService analyticsService;
  final MomentsService momentsService;
  final BrewRecordingService brewRecordingService;
  final SharedPreferences prefs;

  const CoffeeTimerApp({
    super.key,
    required this.accountDataStore,
    required this.database,
    required this.databaseProvider,
    required this.supportedLocales,
    required this.brewingMethods,
    required this.initialLocale,
    required this.themeMode,
    required this.appRouter,
    required this.widgetLinkInbox,
    required this.coffeeBeansProvider,
    required this.userStatProvider,
    required this.beansStatsProvider,
    required this.featureFlagsRepository,
    required this.onboardingService,
    required this.analyticsService,
    required this.momentsService,
    required this.brewRecordingService,
    required this.prefs,
  });

  @override
  State<CoffeeTimerApp> createState() => _CoffeeTimerAppState();
}

class _CoffeeTimerAppState extends State<CoffeeTimerApp>
    with WidgetsBindingObserver {
  late final FigMailbox _figMailbox;
  void _refreshMailLocale() => unawaited(_figMailbox.refresh(restore: true));
  StreamSubscription<String?>? _notificationTapSubscription;
  StreamSubscription<AuthState>? _authStateSubscription;
  StreamSubscription<bool>? _notificationMilestoneSubscription;
  AppShortcutsService? _appShortcuts;
  PersonalRecipeDiscovery? _shortcutPrivacy;
  SystemDiscovery? _discovery;
  DiscoveryCatalog? _catalog;
  RecipeProvider? _discoveryRecipes;

  /// The inbox's attachment this state was given when it attached its
  /// handler; [_widgetLinkIsCurrent] compares it with the inbox's current
  /// one.
  Object? _widgetLinkAttachment;

  /// Builds and writes the Home Screen widget snapshot (S08-16 phase 1).
  /// The database is ready before this state exists — `_prepareAccountApp`
  /// awaited it — so the first write can be scheduled at once. Null off
  /// iOS: the channel's native side is iOS-only, so nothing is wired there.
  WidgetSnapshotService? _widgetSnapshots;

  /// Counts shortcut refreshes: a run that was superseded, or whose state
  /// was disposed while it read the database, must not publish.
  int _appShortcutsRefreshGeneration = 0;

  /// Whether a refresh is already waiting for the next frame, so that a burst
  /// of notifications in one frame reads the database once.
  bool _appShortcutsRefreshScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.accountDataStore.addListener(_showLibraryNotices);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _showLibraryNotices(framesLeft: 10),
    );
    _figMailbox = FigMailbox(widget.database, widget.prefs);
    ResolvedAppLocale.languageCode.addListener(_refreshMailLocale);
    _setupNotificationTapHandler();
    // Widget links (S08-16) are consumed above the router by the
    // [WidgetLinkObserver] and land in the inbox; this state takes them
    // from it. Attach before the router is built, so a link the inbox
    // holds from a cold start has somewhere to go the moment the router
    // can navigate.
    widget.widgetLinkInbox.attach(_handleWidgetLink);
    _widgetLinkAttachment = widget.widgetLinkInbox.attachment;
    // Home-screen quick actions (S08-20). initialize must run before the
    // first frame: a cold-start launch action is delivered during it, and
    // the service queues it until the router is ready below.
    if (AppShortcutsService.isPlatformSupported) {
      _appShortcuts = AppShortcutsService(
        resolveLastRecipePath: () async => (await _lastRecipeShortcut())?.path,
      );
      unawaited(
        _appShortcuts!
            .initialize(_handleShortcutLaunch)
            .catchError(
              (Object e) => AppLogger.warning(
                'Failed to initialize home-screen shortcuts',
                errorObject: e,
              ),
            ),
      );
      widget.userStatProvider.addListener(_onAppShortcutsRefreshTick);
      ResolvedAppLocale.languageCode.addListener(_onAppShortcutsRefreshTick);
      widget.onboardingService.addListener(_onAppShortcutsRefreshTick);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        _shortcutPrivacy = context.read<PersonalRecipeDiscovery>()
          ..addListener(_onShortcutPrivacyChanged);
      }
    }
    // Not at this state's first frame: the router builds its first page
    // from an async deep-link builder, so it is still empty while this
    // mounts, and a queued cold-start launch delivered now would be lost
    // to that page. The widget inbox is flushed by the same signal.
    whenRouterHasNavigator(widget.appRouter, () {
      if (!mounted) return;
      if (_appShortcuts != null) {
        final navigator = widget.appRouter.navigatorKey.currentContext;
        if (navigator != null) {
          _discoveryRecipes = navigator.read<RecipeProvider>();
          _discoveryRecipes!.hiddenBrewingMethodIds.addListener(
            _onAppShortcutsRefreshTick,
          );
        }
        _catalog = DiscoveryCatalog(
          widget.database,
          SystemDiscovery.setCatalog,
          personal: context.read<PersonalRecipeDiscovery>(),
        );
        _discovery = SystemDiscovery(_handleDiscovery);
        unawaited(_discovery!.start());
        _appShortcuts!.routerReady();
      }
      widget.widgetLinkInbox.routerReady();
      _onAppShortcutsRefreshTick();
    }, stillWaiting: () => mounted);
    // The Home Screen widget snapshot (S08-16). Nothing here is wired off
    // iOS: the service is a no-op there, so the state also skips
    // constructing it, subscribing and scheduling. Brews, recipe changes
    // and syncs reach it through its own Drift table subscription; a
    // language change still comes through [ResolvedAppLocale].
    if (WidgetSnapshotService.isPlatformSupported) {
      _widgetSnapshots = WidgetSnapshotService(
        database: widget.database,
        localeLanguageCode: () =>
            ResolvedAppLocale.languageCode.value ??
            widget.initialLocale.languageCode,
      );
      ResolvedAppLocale.languageCode.addListener(_onWidgetSnapshotTick);
      _widgetSnapshots!.scheduleRefresh();
    }
    unawaited(
      _syncNotificationMilestone(
        widget.onboardingService,
        () =>
            mounted &&
            widget.database.accountScope?.userId ==
                widget.accountDataStore.currentUserId,
      ).then((subscription) {
        if (mounted) {
          _notificationMilestoneSubscription = subscription;
        } else {
          unawaited(subscription?.cancel());
        }
      }),
    );
    if (kIsWeb) {
      _setupPendingWebSignInResume();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // On iOS, hold background time until the send finishes so the app
      // is not suspended with events still in memory.
      unawaited(
        IosBackgroundTaskService.instance.runWithBackgroundTime(
          widget.analyticsService.flushNow,
        ),
      );
      // The launcher is what the user sees next, and nothing else republishes
      // for a recipe deleted, restored or renamed in the app. `paused` is the
      // last of the states of leaving, so this runs once per departure. No
      // frame follows it, so it does not go through the deferred tick.
      if (state == AppLifecycleState.paused) unawaited(_refreshAppShortcuts());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_figMailbox.refresh(restore: true));
      unawaited(AlbumSync.run(widget.database, refresh: true));
      // Returning to the foreground re-publishes the shortcuts so "Last
      // recipe" reflects anything that changed while the app was away.
      _onAppShortcutsRefreshTick();
      // The widget snapshot for the same reason: the language, or the
      // library through a sync, may have changed while the app was away.
      _onWidgetSnapshotTick();
      unawaited(
        LocalNotificationSchedulerService.instance
            .rescheduleMorningReminderOnResume(
              locale:
                  ResolvedAppLocale.languageCode.value ??
                  widget.initialLocale.languageCode,
            ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ResolvedAppLocale.languageCode.removeListener(_refreshMailLocale);
    _figMailbox.dispose();
    widget.accountDataStore.removeListener(_showLibraryNotices);
    widget.userStatProvider.removeListener(_onAppShortcutsRefreshTick);
    ResolvedAppLocale.languageCode.removeListener(_onAppShortcutsRefreshTick);
    widget.onboardingService.removeListener(_onAppShortcutsRefreshTick);
    _shortcutPrivacy?.removeListener(_onShortcutPrivacyChanged);
    _discoveryRecipes?.hiddenBrewingMethodIds.removeListener(
      _onAppShortcutsRefreshTick,
    );
    _catalog?.dispose();
    _discovery?.dispose();
    if (_widgetSnapshots != null) {
      ResolvedAppLocale.languageCode.removeListener(_onWidgetSnapshotTick);
      _widgetSnapshots!.dispose();
    }
    widget.widgetLinkInbox.detach(_handleWidgetLink);
    _notificationTapSubscription?.cancel();
    _authStateSubscription?.cancel();
    _notificationMilestoneSubscription?.cancel();
    super.dispose();
  }

  /// Shows the messages a sign-in left with the store while this account had
  /// no tree to show them on. Called when the tree mounts and whenever another
  /// message arrives. The router's navigator does not exist during the first
  /// frames, so the call from initState retries for a few.
  void _showLibraryNotices({int framesLeft = 0}) {
    if (!mounted) return;
    final context = widget.appRouter.navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      if (framesLeft == 0) return;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showLibraryNotices(framesLeft: framesLeft - 1),
      );
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final owner = widget.database.accountScope?.userId;
    if (messenger == null || owner == null) return;
    for (final message in widget.accountDataStore.drainLibraryNotices(owner)) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _setupPendingWebSignInResume() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resumePendingWebSignIn(finalCheck: true);
    });

    _authStateSubscription = Supabase.instance.client.auth.onAuthStateChange
        .listen((authState) {
          if (authState.event == AuthChangeEvent.signedIn) {
            _resumePendingWebSignIn(finalCheck: false);
          }
        });
  }

  void _resumePendingWebSignIn({
    required bool finalCheck,
    int framesLeft = 10,
  }) {
    if (!mounted) return;
    final context = widget.appRouter.navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      // The signedIn event is replayed before the navigator exists, so the
      // post-frame check is the one that must land: retry for a few frames.
      if (finalCheck && framesLeft > 0) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _resumePendingWebSignIn(
            finalCheck: true,
            framesLeft: framesLeft - 1,
          ),
        );
      }
      return;
    }
    unawaited(
      AuthenticationService.resumePendingWebSignIn(
        context,
        finalCheck: finalCheck,
      ),
    );
  }

  void _onShortcutPrivacyChanged() {
    if (!mounted || widget.database.accountScope?.isLocalLibraryActive == false) {
      return;
    }
    ++_appShortcutsRefreshGeneration;
    if (_shortcutPrivacy?.enabled == false) {
      unawaited(AppShortcutsService.clearIosMenu());
    }
    _onAppShortcutsRefreshTick();
  }

  /// Any brew history change moves "Last recipe", a locale change moves the
  /// titles, and onboarding completing publishes the shortcuts at all; every
  /// tick simply republishes the set, once per frame however many fired in
  /// it.
  void _onAppShortcutsRefreshTick() {
    if (_appShortcuts == null || _appShortcutsRefreshScheduled) return;
    _appShortcutsRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _appShortcutsRefreshScheduled = false;
      if (mounted) unawaited(_refreshAppShortcuts());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _handleDiscovery(DiscoveryLaunch launch) async {
    if (!mounted ||
        widget.database.accountScope?.isLocalLibraryActive == false) {
      return;
    }
    void record(String result) {
      widget.analyticsService.track(
        'discovery_launch',
        properties: {
          'source': launch.source,
          'action': launch.action.name,
          'result': result,
        },
      );
    }

    final router = widget.appRouter;
    if (!widget.onboardingService.onboardingComplete) {
      record('blocked');
      _handleShortcutLaunch('/');
      return;
    }
    final context = router.navigatorKey.currentContext;
    if (context == null || !context.mounted || router.hasPagelessTopRoute) {
      record('blocked');
      return;
    }
    final provider = context.read<RecipeProvider>();
    PageRouteInfo? destination;
    try {
      await provider.ensureDataReady();
      if (!mounted || !context.mounted) return;
      destination = await DiscoveryDestinations(
        widget.database,
        personal: context.read<PersonalRecipeDiscovery>(),
      ).resolve(launch, hiddenMethods: provider.hiddenBrewingMethodIds.value);
    } catch (_) {
      AppLogger.warning('System shortcut lookup failed');
    }
    if (!mounted ||
        !context.mounted ||
        router.hasPagelessTopRoute ||
        widget.database.accountScope?.isLocalLibraryActive == false) {
      return;
    }
    if (destination == null) {
      record('unavailable');
      final loc = AppLocalizations.of(context)!;
      final again = launch.action == DiscoveryAction.again;
      if (again) _handleShortcutLaunch('/');
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(again ? loc.discoveryNoBrew : loc.discoveryUnavailable),
        ),
      );
      return;
    }
    if (launch.action == DiscoveryAction.beans &&
        await showHomeTabForShortcut(
          router,
          '/beans',
          isCurrent: () => _canOpenShortcut,
        )) {
      if (mounted) record('handled');
      return;
    }
    if (!mounted ||
        !context.mounted ||
        widget.database.accountScope?.isLocalLibraryActive == false) {
      return;
    }
    if (router.hasPagelessTopRoute) {
      record('blocked');
      return;
    }
    unawaited(router.push(destination));
    record('handled');
  }

  bool get _canOpenShortcut =>
      mounted &&
      widget.database.accountScope?.isLocalLibraryActive != false &&
      !widget.appRouter.hasPagelessTopRoute;

  /// Any change the widget snapshot reflects — a language change here; the
  /// brew, recipe and sync changes through the service's Drift table
  /// subscription — queues one coalesced write of it.
  void _onWidgetSnapshotTick() {
    _widgetSnapshots?.scheduleRefresh();
  }

  /// Opens a tapped home-screen shortcut, following the notification
  /// deep-link machinery below. Legacy "Start brewing" and "My beans" are Home
  /// tabs: the pages above the topmost Home are closed the way the Back
  /// button closes them and its tab is switched to in place — pushing Home
  /// over Home would double the stack. A page that refuses to close ends
  /// the launch as Back would, its own unsaved-changes dialog up. Leave
  /// preparation, active brews and dialogs in place, even when returning
  /// to Home uncovers one of them.
  ///
  /// The shortcuts are hidden until onboarding is complete. Should one still
  /// be tapped (an entry left on the launcher by an older build), the tap
  /// only opens the app on onboarding: completing it is the user's step, not
  /// a side effect of a launcher tap, which is what the deep-link gate does
  /// for every page but `/`. The widgets' links run through the same gate
  /// from [_handleWidgetLink], once the inbox hands them over.
  void _handleShortcutLaunch(String routePath) {
    if (!_canOpenShortcut) return;
    if (showOnboardingForShortcutLikeLink(
      widget.onboardingService,
      widget.appRouter,
    )) {
      return;
    }
    if (routePath == '/brewdiary') {
      unawaited(_handleDiscovery(const DiscoveryLaunch.launcherDiary()));
      return;
    }
    if (routePath == AppShortcutsService.shortcutBrewAgain) {
      unawaited(_handleDiscovery(const DiscoveryLaunch.launcherBrewAgain()));
      return;
    }
    unawaited(_showShortcutHomeTabOrNavigate(routePath));
  }

  /// The onboarding-complete branch of [_handleShortcutLaunch]: return to
  /// the existing Home when [routePath] is one of its tabs, navigate to the
  /// path when returning is not possible. The launch handler is
  /// `void Function(String)`, so the await lives here.
  Future<void> _showShortcutHomeTabOrNavigate(String routePath) async {
    if (await showHomeTabForShortcut(
      widget.appRouter,
      routePath,
      isCurrent: () => _canOpenShortcut,
    )) {
      return;
    }
    if (!_canOpenShortcut) return;
    await _navigateToRoute(routePath, isCurrent: () => _canOpenShortcut);
  }

  /// A widget tile's tap (S08-16), handed over by the inbox once the router
  /// can navigate: `timercoffee://brew`, or a recipe link marked
  /// `source=widget` (a widget's link cannot be told from any other link
  /// with the same URL). The rules live in [handleWidgetAppDeepLink]; this
  /// wrapper binds them to this account's services and router, and gives
  /// it the navigation the shortcuts use.
  Future<void> _handleWidgetLink(Uri uri) => handleWidgetAppDeepLink(
    uri,
    onboarding: widget.onboardingService,
    router: widget.appRouter,
    isCurrent: _widgetLinkIsCurrent,
    resolveRecipe: DiscoveryDestinations(widget.database).widgetRecipe,
    navigateToRoute: (routePath, isCurrent) =>
        _navigateToRoute(routePath, isCurrent: isCurrent),
  );

  /// Whether this state is still the inbox's attachment: false once it is
  /// gone, the owner changed ([WidgetLinkInbox.retire]) or another state
  /// attached. A navigation that awaits — closing the pages above Home, the
  /// onboarding gate's decision — asks this before it goes on, so it cannot
  /// resume on a router that is being replaced, or on the next owner's.
  bool _widgetLinkIsCurrent() =>
      mounted && widget.widgetLinkInbox.attachment == _widgetLinkAttachment;

  /// Republishes the shortcuts with the current titles and last-recipe
  /// target. Needs the navigator's context for the locale, so it runs from
  /// the router's first page onward only. Until onboarding is complete the
  /// shortcuts stay hidden: an entry on the launcher would let a new user
  /// skip the setup, and it has nothing to open before it.
  Future<void> _refreshAppShortcuts() async {
    final shortcuts = _appShortcuts;
    if (shortcuts == null) return;
    final context = widget.appRouter.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    final generation = ++_appShortcutsRefreshGeneration;
    try {
      if (!widget.onboardingService.onboardingComplete) {
        _catalog?.suspend();
        unawaited(context.read<PersonalRecipeDiscovery>().clear());
        await shortcuts.clear();
        return;
      }
      // The locale RecipeProvider holds, not the one the widget tree shows:
      // after a language change the tree is rebuilt only once the recipes
      // have reloaded, and this republishes before that.
      final provider = context.read<RecipeProvider>();
      await provider.ensureDataReady();
      if (!mounted || generation != _appShortcutsRefreshGeneration) return;
      final locale = provider.currentLocale;
      _catalog?.configure(
        locale.languageCode,
        provider.hiddenBrewingMethodIds.value,
      );
      final loc = await AppLocalizations.delegate.load(locale);
      final android = defaultTargetPlatform == TargetPlatform.android;
      final lastRecipe = await _lastRecipeShortcut();
      final limit = await SystemDiscovery.shortcutLimit();
      final canRepeat =
          android &&
          await DiscoveryDestinations(widget.database).lastBrew() != null;
      // A newer refresh, or this state's disposal, makes this run obsolete:
      // it carries an older last recipe, or one read from the database of
      // the account that was just switched away from.
      if (generation != _appShortcutsRefreshGeneration ||
          !mounted ||
          widget.database.accountScope?.isLocalLibraryActive == false) {
        return;
      }
      await shortcuts.setShortcuts(
        lastRecipeTitle: loc.shortcutLastRecipe,
        myBeansTitle: loc.myBeans,
        diaryTitle: loc.brewdiary,
        limit: limit,
        brewAgainTitle: canRepeat ? loc.brewAgain : null,
        lastRecipe: lastRecipe?.details,
        showPersonalRecipes: _shortcutPrivacy?.supported == true &&
            _shortcutPrivacy?.enabled == true,
      );
    } catch (e) {
      AppLogger.warning('Failed to set home-screen shortcuts', errorObject: e);
    }
  }

  /// The most recent brew's recipe as a shortcut target: the deep-link path
  /// and the recipe name (the iOS subtitle). Null — dropping the shortcut —
  /// when there is no brew at all or the recipe is gone or tombstoned, the
  /// same two checks the coffee journey card makes for its last-brewed tile.
  Future<({String path, ShortcutRecipe details})?> _lastRecipeShortcut() async {
    try {
      final stats = await widget.database.userStatsDao.fetchRecentStats(
        limit: 1,
      );
      if (stats.isEmpty) return null;
      final stat = stats.first;
      if (await widget.database.recipesDao.isRecipeTombstoned(stat.recipeId)) {
        return null;
      }
      final recipe = await widget.database.recipesDao.getRecipeModelById(
        stat.recipeId,
        ResolvedAppLocale.languageCode.value ??
            widget.initialLocale.languageCode,
      );
      if (recipe == null) return null;
      if ((recipe.id.startsWith('usr-') ||
              recipe.vendorId?.startsWith('usr-') == true) &&
          !ownsUserRecipe(
            recipe.id,
            recipe.vendorId,
            localRecipeOwner(widget.database, null),
          )) {
        return null;
      }
      // The route needs the recipe's own method id, not the one of the brew.
      return (
        path: '/recipes/${recipe.brewingMethodId}/${recipe.id}',
        details: (
          methodId: recipe.brewingMethodId,
          name: recipe.name,
          isCatalog: SystemDiscovery.isCatalogRecipe(recipe),
        ),
      );
    } catch (e) {
      // The plugin calls this without awaiting it, and a shortcut is never
      // worth an unhandled error: no last recipe instead.
      AppLogger.warning(
        'Failed to resolve the last-recipe shortcut',
        errorObject: e,
      );
      return null;
    }
  }

  void _setupNotificationTapHandler() {
    _notificationTapSubscription = consumeNotificationTapLinks(
      NotificationService.instance.onNotificationTapped,
      (link) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_handleNotificationDeepLink(link));
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      },
    );
  }

  Future<void> _handleNotificationDeepLink(String deepLink) async {
    try {
      AppLogger.info('🔔 NOTIFICATION TAP: Starting deep link handling');
      AppLogger.debug('Raw deep_link: $deepLink');

      // NEW: Enhanced logging for link processing
      final uri = Uri.tryParse(deepLink);
      final externalUri = validatedExternalNotificationUri(deepLink);

      AppLogger.debug(
        'Link processing details - deepLink: $deepLink, isExternalUrl: ${externalUri != null}, uriScheme: ${uri?.scheme}, uriHost: ${uri?.host}',
      );

      // Prioritize external URLs - open in browser immediately
      if (externalUri != null) {
        AppLogger.info(
          '🌐 EXTERNAL URL: Detected external URL, launching browser: $deepLink',
        );
        AppLogger.info('🌐 EXTERNAL URL: Platform: $defaultTargetPlatform');
        await _launchExternalUrl(externalUri);
        return;
      }

      if (deepLink == FigAlerts.link) {
        await _figMailbox.refresh();
        if (mounted &&
            _figMailbox.letter != null &&
            widget.appRouter.current.name != RecapRoute.name) {
          await widget.appRouter.push(RecapRoute(album: true));
        }
        return;
      }

      // Handle internal routes (starting with /)
      if (deepLink.startsWith('/')) {
        final notificationType = _notificationTypeFromDeepLink(deepLink);

        // /beans/:uuid — pushNamed conflicts with the /beans tab child of
        // HomeRoute, so use a typed push instead.
        if (deepLink.startsWith('/beans/')) {
          final beansUri = Uri.tryParse(deepLink);
          final pathSegments = beansUri?.pathSegments ?? const <String>[];
          final uuid = pathSegments.length >= 2 ? pathSegments[1] : '';
          final focus = beansUri?.queryParameters['focus'];
          final trigger = beansUri?.queryParameters['t'];

          // The bean stays in local routing and attribution state.
          AnalyticsService.instance.track(
            'notification_tapped',
            properties: {
              'notification_type': notificationType,
              'trigger': ?trigger,
            },
          );

          // Stamp SharedPreferences keys so a review submitted within the next
          // 60 minutes can be attributed back to this nudge tap (with trigger).
          if (uuid.isNotEmpty && notificationType == 'bean_review_nudge') {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setInt(
              'notif_bean_review_tap_ms_$uuid',
              DateTime.now().millisecondsSinceEpoch,
            );
            if (trigger != null) {
              await prefs.setString(
                'notif_bean_review_tap_trigger_$uuid',
                trigger,
              );
            }
          }

          if (uuid.isNotEmpty) {
            AppLogger.info(
              '📱 BEAN DETAIL: Navigating to bean uuid=$uuid focus=$focus',
            );
            await _completeOnboardingForInternalRoute(
              Uri(path: '/beans/$uuid'),
              routeName: CoffeeBeansDetailRoute.name,
            );
            await widget.appRouter.push(
              CoffeeBeansDetailRoute(uuid: uuid, focusSection: focus),
            );
            return;
          }
        }

        // Track notification tap for analytics (non-bean paths)
        AnalyticsService.instance.track(
          'notification_tapped',
          properties: {'notification_type': notificationType},
        );

        // Parse query parameters for stats period deep linking
        String routePath = deepLink;
        if (deepLink.startsWith('/stats')) {
          final parsed = Uri.tryParse(deepLink);
          final period = parsed?.queryParameters['period'];
          if (period == 'thisWeek') {
            StatsController.pendingInitialPeriod = TimePeriod.thisWeek;
          }
          routePath = parsed?.path ?? deepLink;
        }

        AppLogger.info('📱 INTERNAL ROUTE: Navigating to: $routePath');
        await _navigateToRoute(routePath);
        return;
      }

      // Handle tracking-only notifications (notif: scheme, no navigation)
      if (uri?.scheme == 'notif') {
        AnalyticsService.instance.track(
          'notification_tapped',
          properties: {'notification_type': uri!.path},
        );
        AppLogger.debug('🔔 NOTIF SCHEME: Tracked tap for: ${uri.path}');
        return;
      }

      // Handle app deep links (timercoffee:// or app://)
      if (uri != null) {
        final scheme = uri.scheme.toLowerCase();
        if (scheme == 'timercoffee' || scheme == 'app') {
          final routePath = _routePathFromAppDeepLink(uri);
          if (routePath != null) {
            AppLogger.info('📱 APP DEEP LINK: Navigating to: $routePath');
            await _navigateToRoute(routePath);
            return;
          } else {
            AppLogger.warning(
              '📱 APP DEEP LINK: Could not extract route from: $deepLink',
            );
          }
        } else {
          AppLogger.debug('Unknown scheme: $scheme for deep_link: $deepLink');
        }
      }

      AppLogger.warning(
        '⚠️ UNSUPPORTED LINK: Ignoring unsupported deep_link: $deepLink',
      );
    } catch (e, stackTrace) {
      AppLogger.error(
        '❌ ERROR: Error handling notification deep_link: $deepLink',
        errorObject: e,
        stackTrace: stackTrace,
      );
    }
  }

  String _notificationTypeFromDeepLink(String deepLink) {
    if (deepLink == '/new_beans') return 'feature_discovery_beans';
    if (deepLink == '/pulse') return 'feature_discovery_pulse';
    if (deepLink.startsWith('/stats') &&
        Uri.tryParse(deepLink)?.queryParameters['period'] == 'thisWeek') {
      return 'weekly_summary';
    }
    if (deepLink == '/stats') return 'brew_milestone';
    if (deepLink.startsWith('/beans/')) {
      final params = Uri.tryParse(deepLink)?.queryParameters;
      if (params?['focus'] == 'review') return 'bean_review_nudge';
      if (params?['t'] == 'roaster_contribution') {
        return 'roaster_contribution_nudge';
      }
      return 'bean_freshness';
    }
    if (deepLink.startsWith('/recipes/')) {
      final params = Uri.tryParse(deepLink)?.queryParameters;
      if (params?['t'] == 'brew_later') return 'brew_later';
      if (params?['t'] == 'second_brew') return 'second_brew';
      return 'recipe_exploration';
    }
    return 'unknown';
  }

  Future<void> _launchExternalUrl(Uri uri) async {
    if (!mounted || validatedExternalNotificationUri(uri.toString()) == null) {
      return;
    }
    try {
      // Enhanced logging for URL launch process
      AppLogger.info('🚀 URL LAUNCH: Starting external URL launch process');
      AppLogger.info('🚀 URL LAUNCH: URI: $uri');
      AppLogger.info('🚀 URL LAUNCH: Platform: $defaultTargetPlatform');
      AppLogger.info(
        '🚀 URL LAUNCH: App state: ${WidgetsBinding.instance.lifecycleState}',
      );

      // Ensure the app is fully initialized before launching URL
      // This is critical for reliability when app is launched from terminated state
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          if (!mounted) return;
          AppLogger.info(
            '🚀 URL LAUNCH: App frame ready, proceeding with URL launch: $uri',
          );

          // Use platform-appropriate launch modes
          final launchModes = _getLaunchModesForPlatform();
          AppLogger.info(
            '🚀 URL LAUNCH: Available launch modes for platform: $launchModes',
          );

          // Track launch attempts for better debugging
          int attemptNumber = 0;
          final totalAttempts = launchModes.length + 1; // +1 for default mode

          for (final mode in launchModes) {
            attemptNumber++;
            try {
              AppLogger.info(
                '🚀 URL LAUNCH: Attempt $attemptNumber/$totalAttempts: mode=$mode, uri=$uri',
              );
              final launched = await launchUrl(uri, mode: mode);
              if (launched) {
                AppLogger.info(
                  '✅ URL LAUNCH SUCCESS: Launched $uri in mode: $mode (attempt $attemptNumber/$totalAttempts)',
                );
                return;
              } else {
                AppLogger.warning(
                  '⚠️ URL LAUNCH FAILED: Launch returned false in mode $mode: $uri (attempt $attemptNumber/$totalAttempts)',
                );
              }
            } catch (e, stackTrace) {
              AppLogger.warning(
                '❌ URL LAUNCH ERROR: Failed in $mode: $uri (attempt $attemptNumber/$totalAttempts)',
                errorObject: e,
                stackTrace: stackTrace,
              );
            }
          }

          // If all launch modes failed, try the default mode
          attemptNumber++;
          AppLogger.info(
            '🚀 URL LAUNCH: Final attempt $attemptNumber/$totalAttempts: trying default launch mode',
          );
          final defaultLaunched = await launchUrl(uri);
          if (!defaultLaunched) {
            AppLogger.error(
              '❌ URL LAUNCH FAILED: All $totalAttempts launch modes failed for: $uri',
            );
            // Show error to user or fallback to internal handling
            _showUrlLaunchError(uri);
          } else {
            AppLogger.info(
              '✅ URL LAUNCH SUCCESS: Launched with default mode: $uri',
            );
          }
        } catch (e, stackTrace) {
          AppLogger.error(
            '❌ URL LAUNCH ERROR: Error during delayed URL launch: $uri',
            errorObject: e,
            stackTrace: stackTrace,
          );
          _showUrlLaunchError(uri);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    } catch (e, stackTrace) {
      AppLogger.error(
        '❌ URL LAUNCH ERROR: Error scheduling external URL launch: $uri',
        errorObject: e,
        stackTrace: stackTrace,
      );
      _showUrlLaunchError(uri);
    }
  }

  List<LaunchMode> _getLaunchModesForPlatform() {
    if (kIsWeb) {
      return const [LaunchMode.platformDefault];
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      // Android: prefer external browser, fallback to in-app browser
      return const [
        LaunchMode.externalApplication,
        LaunchMode.externalNonBrowserApplication,
        LaunchMode.inAppBrowserView,
        LaunchMode.inAppWebView,
      ];
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      // iOS: prefer external browser, fallback to SFSafariViewController
      return const [
        LaunchMode.externalApplication,
        LaunchMode.inAppBrowserView,
      ];
    } else {
      // Desktop and other platforms
      return const [LaunchMode.externalApplication];
    }
  }

  void _showUrlLaunchError(Uri uri) {
    // This could show a snackbar or dialog to the user
    // indicating that the URL couldn't be opened
    AppLogger.warning(
      'Failed to launch URL: $uri - consider showing user feedback',
    );
  }

  /// Rewrites a host-form custom-scheme link (`timercoffee://taste-profile`)
  /// to its route path when that path is a real route; anything else —
  /// including the bare `timercoffee://` auth callback — is returned as is.
  Uri _resolveAppDeepLink(Uri uri) {
    final path = hostFormAppDeepLinkPath(uri);
    if (path == null || !isKnownAppRoute(widget.appRouter, path)) return uri;
    return Uri.parse(path);
  }

  String? _routePathFromAppDeepLink(Uri uri) {
    final String routePath;
    if (uri.host.isNotEmpty) {
      routePath = '/${uri.host}${uri.path}';
    } else {
      routePath = uri.path;
    }

    if (routePath.isEmpty || routePath == '/') return null;

    final normalized = routePath.startsWith('/') ? routePath : '/$routePath';
    return uri.hasQuery ? '$normalized?${uri.query}' : normalized;
  }

  /// [isCurrent], for a navigation begun on an attachment's behalf, is asked
  /// after the gate's await and before either push: an owner change can
  /// retire the attachment while the gate decides.
  Future<void> _navigateToRoute(
    String routePath, {
    bool Function()? isCurrent,
  }) async {
    bool leftBehind() => isCurrent != null && !isCurrent();
    try {
      final uri = Uri.tryParse(routePath);
      if (uri != null) {
        final routeStack = widget.appRouter.buildPageRoutesStack(
          routePath,
          includePrefixMatches: false,
        );
        final decision = await _completeOnboardingForInternalRoute(
          uri,
          routeName: routeStack?.lastOrNull?.flattened.last.routeName,
        );
        if (decision == OnboardingRouteGateDecision.showOnboarding) {
          if (leftBehind()) return;
          await widget.appRouter.push(const OnboardingRoute());
          return;
        }
      }

      if (leftBehind()) return;
      await widget.appRouter.pushPath(routePath);
    } catch (e) {
      AppLogger.warning('Failed to navigate to deep_link route: $routePath');
    }
  }

  Future<OnboardingRouteGateDecision> _completeOnboardingForInternalRoute(
    Uri uri, {
    required String? routeName,
  }) async {
    final decision = widget.onboardingService.routeGateDecisionForUri(
      uri,
      isValidInternalRoute: routeName != null,
    );

    if (decision == OnboardingRouteGateDecision.skipOnboarding) {
      AnalyticsService.instance.track(
        'onboarding_completed',
        properties: {
          'completion_type': 'deep_link_skipped',
          'screen_name': ?routeName,
        },
      );
      await widget.onboardingService.completeOnboarding();
    }

    return decision;
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AccountDataStore>.value(
          value: widget.accountDataStore,
        ),
        Provider<AppDatabase>.value(value: widget.database),
        ChangeNotifierProvider<FigMailbox>.value(value: _figMailbox),
        ChangeNotifierProvider<RecipeProvider>(
          create: (_) => RecipeProvider(
            widget.initialLocale,
            widget.supportedLocales,
            widget.database,
            widget.databaseProvider,
          ),
        ),
        ChangeNotifierProvider<ThemeProvider>(
          create: (_) => ThemeProvider(widget.themeMode),
        ),
        ChangeNotifierProvider<SnowEffectProvider>(
          create: (_) => SnowEffectProvider(),
        ),
        Provider<List<BrewingMethodModel>>(
          create: (_) => widget.brewingMethods,
        ),
        Provider<DatabaseProvider>.value(value: widget.databaseProvider),
        ChangeNotifierProvider(create: (_) => BeansExploreLink()),
        ChangeNotifierProvider<CoffeeBeansProvider>.value(
          value: widget.coffeeBeansProvider,
        ),
        ChangeNotifierProvider<UserStatProvider>.value(
          value: widget.userStatProvider,
        ),
        ChangeNotifierProvider<BeansStatsProvider>.value(
          value: widget.beansStatsProvider,
        ),
        ChangeNotifierProvider<UserRecipeProvider>(
          create: (_) => UserRecipeProvider(widget.database),
        ),
        Provider<NotificationService>.value(
          value: NotificationService.instance,
        ),
        Provider<FeatureFlagsRepository>.value(
          value: widget.featureFlagsRepository,
        ),
        ChangeNotifierProvider<OnboardingService>.value(
          value: widget.onboardingService,
        ),
        ChangeNotifierProvider<AnalyticsService>.value(
          value: widget.analyticsService,
        ),
        ChangeNotifierProvider<MomentsService>.value(
          value: widget.momentsService,
        ),
        Provider<BrewRecordingService>.value(
          value: widget.brewRecordingService,
        ),
        ChangeNotifierProvider<DateTimeFormatService>(
          create: (_) => DateTimeFormatService()..init(),
        ),
        ChangeNotifierProvider<AdvancedFeaturesService>(
          create: (_) => AdvancedFeaturesService()..init(),
          // Not lazy: BrewingProcessScreen reads `pourLayoutEnabled` once, in
          // initState, because the layout must not swap mid-brew. Under the
          // default lazy construction the screen's own `read` was what built
          // the service, so `init()` had not loaded SharedPreferences yet and
          // the toggle always read false on a cold start — enable it, kill
          // the app, start a brew, and you got the classic layout. Building
          // it with the provider tree instead leaves only a microtask between
          // construction and the loaded value, many frames before any brew.
          // (`manualStepControlEnabled` never showed this because it is
          // watched in build and self-heals when init notifies.)
          lazy: false,
        ),
        ChangeNotifierProvider<CollectionsPreferencesService>(
          create: (_) => CollectionsPreferencesService()..init(),
        ),
        ChangeNotifierProvider<CollectionNewBadgeService>(
          create: (_) => CollectionNewBadgeService()..init(),
        ),
        ChangeNotifierProvider<RoasterProfileProvider>(
          create: (_) => RoasterProfileProvider(),
        ),
        ChangeNotifierProvider<BeanReviewProvider>(
          create: (_) => BeanReviewProvider(),
        ),
        ChangeNotifierProvider<RoastersProvider>(
          create: (_) => RoastersProvider(),
        ),
        ChangeNotifierProvider<RecipeCollectionProvider>(
          create: (ctx) => RecipeCollectionProvider(
            widget.database,
            ctx.read<CollectionNewBadgeService>(),
          ),
        ),
        // Explore loads picks on first visit. Settings can load just the preference.
        ChangeNotifierProvider<RecommendationProvider>(
          create: (_) {
            final regionService = RegionService(Supabase.instance.client);
            final scope = widget.database.accountScope!;
            return RecommendationProvider(
              client: SupabaseBeanRecommendationClient(scope.client),
              currentUserId: () => scope.currentUser?.id,
              countryCodeLookup: (localeCode) =>
                  regionService.getCountryCode(localeCode: localeCode),
              prefs: widget.prefs,
            );
          },
        ),
        StreamProvider<Map<String, bool>>(
          create: (_) => widget.featureFlagsRepository.stream,
          initialData: widget.featureFlagsRepository.currentFlags,
        ),
      ],
      child: Consumer2<ThemeProvider, SnowEffectProvider>(
        builder: (context, themeProvider, snowProvider, child) {
          return MaterialApp.router(
            locale: Provider.of<RecipeProvider>(
              context,
              listen: true,
            ).currentLocale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: widget.supportedLocales,
            routerConfig: widget.appRouter.config(
              navigatorObservers: () => [AnalyticsRouteObserver()],
              // Platform links (cold and warm) pass through here first:
              // `timercoffee://taste-profile` keeps the page in the host,
              // which the matcher ignores, so it would land on Home.
              deepLinkTransformer: (uri) =>
                  SynchronousFuture(_resolveAppDeepLink(uri)),
              deepLinkBuilder: (deepLink) async {
                // The Brew tab link (from any source) and links marked
                // source=widget never reach this builder: the observer
                // above both apps consumes them before the router mounts
                // and hands them to the inbox. Everything else — launcher
                // shortcuts, notification taps, links from other apps and
                // the web — keeps today's path.
                final decision = await _completeOnboardingForInternalRoute(
                  // The builder still sees the platform's original URI.
                  _resolveAppDeepLink(deepLink.uri),
                  routeName: deepLink.matches.lastOrNull?.flattened.last.name,
                );

                if (decision == OnboardingRouteGateDecision.showOnboarding) {
                  return DeepLink([const OnboardingRoute()]);
                }

                return deepLink;
              },
            ),
            builder: (context, router) => Stack(
              children: [
                SupportPaymentPresenter(
                  navigatorKey: widget.appRouter.navigatorKey,
                  child: router!,
                ),
                GlobalSnowOverlay(isSnowing: snowProvider.isSnowing),
              ],
            ),
            debugShowCheckedModeBanner: false,
            onGenerateTitle: (context) {
              if (kIsWeb) {
                final loc = AppLocalizations.of(context)!;
                web.setPageLanguage(loc.localeName, loc.webDescription);
              }
              return 'Timer.Coffee';
            },
            theme: themeProvider.lightTheme,
            darkTheme: themeProvider.darkTheme,
            themeMode: themeProvider.themeMode,
          );
        },
      ),
    );
  }
}
