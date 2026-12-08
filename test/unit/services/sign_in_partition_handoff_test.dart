// Regression test for audit finding S01-01 (main at cd686b6e).
//
// Drives the production sign-in paths
//   AuthenticationService.signInWithEmail -> _signInWithEmail -> OTP dialog
//     -> _verifyOtp -> verifyOTP -> unawaited(_completeSignIn)
//   AuthenticationService.promptSignIn -> signInWithApple / signInWithGoogle
//     -> signInWithIdToken -> _completeSignIn
// against a real AccountDataStore, RecipeProvider and providers, with HTTP
// mocked. For Apple and Google only the native credential sheet is answered
// from the test, through the plugins' method channels; everything from the
// sign-in sheet to the session call is production code.
//
// The race is ordered, not timed. The migration call and the detached sync
// answer only when the test completes a completer, and the sync is held until
// the destination tree has mounted. The same script therefore reaches "the
// copy lands after the destination mounted" on cd686b6e, and "the destination
// waits for the copy" with the fix, on every run. No loop below waits for a
// duration: each ends only a wait for something that will not come.
//
// _AccountPartitionApp and CoffeeTimerApp in lib/main.dart are private, so the
// auth listener and the notice drain are replicated here line by line (cited),
// and _prepareAccountApp is condensed to openCurrent() plus the First Steps
// snapshot it takes.
//
// First Steps are not among the symptoms, although the audit's probe showed
// them at 0/7. main.dart reconciles their flags at every mount and their keys
// are not per account (OnboardingService), so the guest's own mount has
// already persisted them by the time of the sign-in. The probe skipped that
// reconcile for the guest tree. This harness does not, and pins that the
// flags are complete when the destination mounts.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/recipe_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/authentication_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/widgets/auth/provider_sign_in_button.dart';
import 'package:coffee_timer/widgets/fields/otp_code_field.dart';
import 'package:drift/drift.dart' show InsertMode, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = 'https://account.example';
const _anonId = '11111111-1111-4111-8111-111111111111';
const _accountId = '22222222-2222-4222-8222-222222222222';
const _migratedRecipe = 'usr-$_accountId-brew';

const _jsonHeaders = {'content-type': 'application/json'};

/// Channels with no implementation in a test: Supabase's deep-link observer,
/// and the two credential plugins.
const _appLinksChannel = MethodChannel('com.llfbandit.app_links/events');
const _appleChannel = MethodChannel(
  'com.aboutyou.dart_packages.sign_in_with_apple',
);
const _googleChannel = MethodChannel('plugins.flutter.io/google_sign_in');

String _sessionJson(String id, {bool anonymous = false}) => jsonEncode({
  'access_token': 'access-for-$id',
  'token_type': 'bearer',
  'refresh_token': 'refresh-for-$id',
  'expires_in': 3600,
  'user': {
    'id': id,
    'aud': 'authenticated',
    'app_metadata': {'provider': anonymous ? 'anonymous' : 'email'},
    'user_metadata': <String, dynamic>{},
    'is_anonymous': anonymous,
    'created_at': '2026-12-07T10:00:00Z',
  },
});

/// Same fixture as test/unit/services/account_data_isolation_test.dart: one
/// brew, one bag, one favorite private recipe.
Future<void> _populate(AppDatabase db, String owner) async {
  final recipe = 'usr-$owner-brew';
  await db.batch((batch) {
    const mode = InsertMode.insertOrIgnore;
    batch.insert(
      db.brewingMethods,
      BrewingMethodsCompanion.insert(
        brewingMethodId: 'method',
        brewingMethod: 'Pour over',
      ),
      mode: mode,
    );
    batch.insert(
      db.supportedLocales,
      SupportedLocalesCompanion.insert(locale: 'en', localeName: 'English'),
      mode: mode,
    );
    batch.insert(
      db.recipes,
      RecipesCompanion.insert(
        id: recipe,
        brewingMethodId: 'method',
        coffeeAmount: 15,
        waterAmount: 225,
        waterTemp: 94,
        brewTime: 180,
        vendorId: Value('usr-$owner'),
      ),
    );
    batch.insert(
      db.recipeLocalizations,
      RecipeLocalizationsCompanion.insert(
        id: 'locale-$owner',
        recipeId: recipe,
        locale: 'en',
        name: '$owner recipe',
        grindSize: 'medium',
        shortDescription: '',
      ),
    );
    batch.insert(
      db.coffeeBeans,
      CoffeeBeansCompanion.insert(
        beansUuid: 'bean-$owner',
        roaster: 'Roaster',
        name: '$owner beans',
        origin: 'Origin',
        versionVector: '',
      ),
    );
    batch.insert(
      db.userStats,
      UserStatsCompanion.insert(
        statUuid: 'stat-$owner',
        recipeId: recipe,
        coffeeAmount: 15,
        waterAmount: 225,
        sweetnessSliderPosition: 0,
        strengthSliderPosition: 0,
        brewingMethodId: 'method',
        notes: Value('$owner notes'),
        versionVector: '',
      ),
    );
    batch.insert(
      db.userRecipePreferences,
      UserRecipePreferencesCompanion.insert(recipeId: recipe, isFavorite: true),
    );
  });
}

enum _Method { email, apple, google }

class _Scenario {
  const _Scenario(
    this.method, {
    this.refusedMigration = false,
    this.keepsAccount = false,
    this.losesSession = false,
  });

  /// How the user signs in: email through the OTP dialog, Apple and Google
  /// through the native branch of promptSignIn.
  final _Method method;

  /// The migration service does not vouch for the guest.
  final bool refusedMigration;

  /// The session was lost and the same account signs back in: nothing swaps.
  final bool keepsAccount;

  /// The session is lost again while the post-sign-in sync still runs.
  final bool losesSession;

  /// Whether the guest library ends up in the account's tree.
  bool get migrated => !refusedMigration;
}

const _email = _Scenario(_Method.email);
const _emailRefused = _Scenario(_Method.email, refusedMigration: true);
const _sameAccount = _Scenario(_Method.email, keepsAccount: true);
const _sessionLostAgain = _Scenario(
  _Method.email,
  keepsAccount: true,
  losesSession: true,
);
const _apple = _Scenario(_Method.apple);
const _google = _Scenario(_Method.google);

/// Stands for the cloud as each account partition's client reaches it.
class _Cloud {
  _Cloud({required this.holdSync});

  /// Whether to withhold table requests until [syncRelease] completes.
  final bool holdSync;

  final migrationRequested = Completer<void>();
  final migrationReply = Completer<http.Response>();
  final syncRequested = Completer<void>();
  final syncRelease = Completer<void>();
  final requests = <http.Request>[];

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    if (request.url.path.endsWith('/update-id-after-signin')) {
      migrationRequested.complete();
      return migrationReply.future;
    }
    if (holdSync && request.url.path.startsWith('/rest/v1/')) {
      if (!syncRequested.isCompleted) syncRequested.complete();
      await syncRelease.future;
    }
    return http.Response('[]', 200, headers: _jsonHeaders, request: request);
  }
}

/// One frame and one turn of the event loop.
Future<void> _turn(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 50));
  await Future<void>.delayed(Duration.zero);
}

/// Pumps until [condition] holds. Returns whether it ever did.
Future<bool> _until(
  WidgetTester tester,
  bool Function() condition, {
  int turns = 400,
}) async {
  for (var i = 0; i < turns; i++) {
    if (condition()) return true;
    await _turn(tester);
  }
  return condition();
}

/// How many widgets show [text] once the first appears; 0 if none does.
Future<int> _shown(WidgetTester tester, String text) async {
  var count = 0;
  await _until(tester, () {
    count = find.text(text).evaluate().length;
    return count > 0;
  });
  return count;
}

Finder _treeOf(String? ownerId) => find.byKey(ValueKey('tree:$ownerId'));

int _eventsNamed(String name) => AnalyticsService
    .instance
    .bufferedEventsForTesting
    .where((event) => event['event_name'] == name)
    .length;

/// Replicates _AccountPartitionApp (lib/main.dart:445-544).
class _Host extends StatefulWidget {
  const _Host({super.key, required this.store, required this.prompt});

  final AccountDataStore store;

  /// Whether the tree's button opens the sign-in sheet (promptSignIn) rather
  /// than the email flow directly (signInWithEmail).
  final bool prompt;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String? _owner;
  int _generation = 0;
  bool _ready = false;
  AppDatabase? _database;
  DatabaseProvider? _databaseProvider;
  CoffeeBeansProvider? _beans;
  UserStatProvider? _stats;
  StreamSubscription<AuthState>? _authSubscription;

  /// The RecipeProvider each mounted tree created in its build.
  final recipesByOwner = <String?, RecipeProvider>{};

  /// First Steps flags as they were when each tree was returned.
  final firstStepsAtMount = <String?, ({bool firstBrewDone, int milestones})>{};

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_libraryChanged); // main.dart:483
    _prepare(); // main.dart:484
    _authSubscription = widget.store.auth.onAuthStateChange.listen((_) {
      // Only changing libraries resets the navigator. A lost token for the
      // currently mounted owner should leave a running brew intact.
      unawaited(widget.store.observeAuthState().catchError((Object error) {}));
      _libraryChanged();
    }, onError: (Object e) {}); // main.dart:485-502
  }

  // main.dart:462-478
  void _prepare() {
    _owner = widget.store.localOwnerId;
    final generation = ++_generation;
    _ready = false;
    unawaited(_mount(generation));
  }

  // main.dart:505-507
  void _libraryChanged() {
    if (mounted && _owner != widget.store.localOwnerId) setState(_prepare);
  }

  // main.dart:546-757, condensed to openCurrent() and the First Steps
  // snapshot taken before CoffeeTimerApp is returned.
  Future<void> _mount(int generation) async {
    bool isCurrent() =>
        mounted &&
        generation == _generation &&
        _owner == widget.store.localOwnerId;
    final database = await widget.store.openCurrent(); // main.dart:552
    if (!isCurrent()) return;
    final onboarding = OnboardingService(widget.store.prefs); // main.dart:637
    final snapshot = await OnboardingReconciliationSnapshot.fromPersistence(
      database: database,
      prefs: widget.store.prefs,
      isFirstLaunch: false,
      previousAppVersion: null,
    ); // main.dart:682-688
    if (!isCurrent()) return;
    await onboarding.reconcileState(snapshot); // main.dart:690
    if (!isCurrent()) return;
    firstStepsAtMount[database.accountScope?.userId] = (
      firstBrewDone: onboarding.firstBrewDone,
      milestones: onboarding.completedMilestoneCount,
    );
    _database = database;
    _databaseProvider = DatabaseProvider(database);
    _beans = CoffeeBeansProvider(database, _databaseProvider!);
    _stats = UserStatProvider(database, _beans!);
    _ready = true;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(_libraryChanged);
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final database = _database;
    final databaseProvider = _databaseProvider;
    final beans = _beans;
    final stats = _stats;
    if (!_ready ||
        database == null ||
        databaseProvider == null ||
        beans == null ||
        stats == null) {
      // main.dart:526-540. Its own type, so the element of the account tree
      // (and its ScaffoldMessenger and Navigator states) is replaced.
      return const _LoadingApp();
    }
    final owner = database.accountScope?.userId;
    return _AccountTree(
      // main.dart:738 keys CoffeeTimerApp by partition.
      key: ValueKey('tree:$owner'),
      store: widget.store,
      prompt: widget.prompt,
      database: database,
      databaseProvider: databaseProvider,
      beans: beans,
      stats: stats,
      onRecipesCreated: (recipes) => recipesByOwner[owner] = recipes,
    );
  }
}

class _LoadingApp extends StatelessWidget {
  const _LoadingApp();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(body: Center(child: CircularProgressIndicator())),
  );
}

/// One account's mounted tree. Stands for CoffeeTimerApp
/// (lib/main.dart:759-1451), reduced to the providers the sign-in captures.
class _AccountTree extends StatefulWidget {
  const _AccountTree({
    super.key,
    required this.store,
    required this.prompt,
    required this.database,
    required this.databaseProvider,
    required this.beans,
    required this.stats,
    required this.onRecipesCreated,
  });

  final AccountDataStore store;
  final bool prompt;
  final AppDatabase database;
  final DatabaseProvider databaseProvider;
  final CoffeeBeansProvider beans;
  final UserStatProvider stats;
  final void Function(RecipeProvider recipes) onRecipesCreated;

  @override
  State<_AccountTree> createState() => _AccountTreeState();
}

class _AccountTreeState extends State<_AccountTree> {
  // appRouter.navigatorKey (main.dart)
  final navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_showLibraryNotices); // main.dart initState
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _showLibraryNotices(framesLeft: 10),
    );
  }

  @override
  void dispose() {
    widget.store.removeListener(_showLibraryNotices); // main.dart dispose
    super.dispose();
  }

  // main.dart: _CoffeeTimerAppState._showLibraryNotices
  void _showLibraryNotices({int framesLeft = 0}) {
    if (!mounted) return;
    final context = navigatorKey.currentContext;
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
    for (final message in widget.store.drainLibraryNotices(owner)) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: MultiProvider(
          providers: [
            ChangeNotifierProvider<AccountDataStore>.value(value: widget.store),
            Provider<AppDatabase>.value(value: widget.database),
            // main.dart:1287-1294
            ChangeNotifierProvider<RecipeProvider>(
              create: (_) {
                final recipes = RecipeProvider(
                  const Locale('en'),
                  const [],
                  widget.database,
                  widget.databaseProvider,
                );
                widget.onRecipesCreated(recipes);
                return recipes;
              },
            ),
            Provider<DatabaseProvider>.value(value: widget.databaseProvider),
            ChangeNotifierProvider<CoffeeBeansProvider>.value(
              value: widget.beans,
            ),
            ChangeNotifierProvider<UserStatProvider>.value(value: widget.stats),
            ChangeNotifierProvider<OnboardingService>.value(
              value: OnboardingService(widget.store.prefs),
            ),
          ],
          child: Builder(
            // MaterialApp.router reads RecipeProvider in its build
            // (main.dart:1403-1406), which is what creates it.
            builder: (context) {
              context.watch<RecipeProvider>();
              return TextButton(
                key: const Key('startSignIn'),
                onPressed: () => unawaited(
                  widget.prompt
                      ? AuthenticationService.promptSignIn(
                          context,
                          bodyText: 'Keep your library.',
                          source: 'account',
                        )
                      : AuthenticationService.signInWithEmail(
                          context,
                          'person@example.com',
                        ),
                ),
                child: const Text('start sign-in'),
              );
            },
          ),
        ),
      ),
    );
  }
}

Future<void> _runScenario(
  WidgetTester tester,
  _Scenario scenario, {
  bool slowCopy = false,
  bool cancelOtherAttempt = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.runAsync(
    () => _run(
      tester,
      scenario,
      slowCopy: slowCopy,
      cancelOtherAttempt: cancelOtherAttempt,
    ),
  );
}

Future<void> _run(
  WidgetTester tester,
  _Scenario scenario, {
  bool slowCopy = false,
  bool cancelOtherAttempt = false,
}) async {
  final sameAccount = scenario.keepsAccount;
  final firstUserId = sameAccount ? _accountId : _anonId;
  final l10n = lookupAppLocalizations(const Locale('en'));
  final successText = switch (scenario.method) {
    _Method.email => l10n.signInSuccessfulEmail,
    _Method.apple => l10n.signInSuccessful,
    _Method.google => l10n.signInSuccessfulGoogle,
  };
  final cloud = _Cloud(holdSync: !sameAccount || scenario.losesSession);
  final exchangeStarted = Completer<void>();
  final resumeExchange = Completer<void>();
  final databases = <AppDatabase>[];
  final scopes = <AccountDatabaseScope>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SharedPreferences prefs;
  late AccountDataStore store;

  try {
    {
      messenger.setMockMethodCallHandler(
        _appLinksChannel,
        (call) async => null,
      );
      // The user approves the native credential sheet.
      messenger.setMockMethodCallHandler(_appleChannel, (call) async {
        if (call.method != 'performAuthorizationRequest') return null;
        if (cancelOtherAttempt) {
          throw PlatformException(code: 'authorization-error/canceled');
        }
        return {
          'type': 'appleid',
          'authorizationCode': 'apple-code',
          'identityToken': 'apple-id-token',
          'userIdentifier': 'apple-user',
        };
      });
      messenger.setMockMethodCallHandler(_googleChannel, (call) async {
        switch (call.method) {
          case 'signIn':
            return {
              'email': 'person@example.com',
              'id': 'google-user',
              'displayName': 'Person',
            };
          case 'getTokens':
            return {
              'accessToken': 'google-access-token',
              'idToken': 'google-id-token',
            };
          default:
            return null; // init
        }
      });

      prefs = await SharedPreferences.getInstance();
      await AnalyticsService.initialize(prefs);

      await Supabase.initialize(
        url: _url,
        anonKey: 'test-key',
        httpClient: MockClient((request) async {
          // verifyOTP for email; the id-token exchange for Apple and Google.
          if (request.url.path.endsWith('/verify') ||
              request.url.path.endsWith('/token')) {
            if (cancelOtherAttempt) {
              exchangeStarted.complete();
              await resumeExchange.future;
            }
            return http.Response(
              _sessionJson(_accountId),
              200,
              headers: _jsonHeaders,
            );
          }
          return http.Response('{}', 200, headers: _jsonHeaders);
        }),
        authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      );
      final auth = Supabase.instance.client.auth;
      await auth.recoverSession(
        _sessionJson(firstUserId, anonymous: !sameAccount),
      );

      store = AccountDataStore(
        auth: auth,
        prefs: prefs,
        supabaseUrl: _url,
        supabaseKey: 'test-key',
        legacyDatabaseFactory: () => AppDatabase(NativeDatabase.memory()),
        databaseFactory: (scope) {
          scopes.add(scope);
          final partition = AccountDatabaseScope(
            userId: scope.userId,
            partitionId: scope.partitionId,
            supabaseUrl: _url,
            supabaseKey: 'test-key',
            currentSession: () => auth.currentSession,
            localPartitionIsActive: () => scope.isLocalLibraryActive,
            httpClient: MockClient(cloud.handle),
          );
          scopes.add(partition);
          final db = AppDatabase(
            NativeDatabase.memory(),
            accountScope: partition,
          );
          databases.add(db);
          return db;
        },
      );

      await store.observeAuthState();
      final first = await store.openCurrent();
      await _populate(first, firstUserId);
      if (sameAccount) {
        // A session lost without the user's sign-out intent (plan 093): the
        // same library stays mounted and only asks for the sign-in.
        await auth.signOut();
        expect(await store.openCurrent(), same(first));
      }
    }

    final hostKey = GlobalKey<_HostState>();
    await tester.pumpWidget(
      _Host(
        key: hostKey,
        store: store,
        prompt: scenario.method != _Method.email,
      ),
    );
    expect(
      await _until(tester, () => _treeOf(firstUserId).evaluate().isNotEmpty),
      isTrue,
      reason: 'the first account tree mounts',
    );
    final host = hostKey.currentState!;
    final firstTreeElement = tester.element(_treeOf(firstUserId));
    final firstMessenger = ScaffoldMessenger.maybeOf(
      tester.element(find.byKey(const Key('startSignIn'))),
    );
    expect(firstMessenger?.mounted, isTrue);

    await tester.tap(find.byKey(const Key('startSignIn')));
    switch (scenario.method) {
      case _Method.email:
        expect(
          await _until(
            tester,
            () => find.byType(OtpCodeField).evaluate().isNotEmpty,
          ),
          isTrue,
          reason: 'the OTP dialog opens',
        );
        // The user types the code. OtpCodeField submits itself when complete.
        await tester.enterText(
          find.descendant(
            of: find.byType(OtpCodeField),
            matching: find.byType(TextField),
          ),
          '123456',
        );
      case _Method.apple:
      case _Method.google:
        // The user picks the provider in the sign-in sheet, once it has
        // slid in.
        final provider =
            (scenario.method == _Method.apple
                    ? find.byType(AppleSignInButton)
                    : find.byType(GoogleSignInButton))
                .hitTestable();
        expect(
          await _until(tester, () => provider.evaluate().isNotEmpty),
          isTrue,
          reason: 'the sign-in sheet offers the provider',
        );
        await tester.tap(provider);
    }

    if (cancelOtherAttempt) {
      expect(await _until(tester, () => exchangeStarted.isCompleted), isTrue);
      await tester.tap(find.byKey(const Key('startSignIn')));
      final apple = find.byType(AppleSignInButton).hitTestable();
      expect(await _until(tester, () => apple.evaluate().isNotEmpty), isTrue);
      await tester.tap(apple);
      expect(
        await _until(tester, () => _eventsNamed('sign_in_failed') > 0),
        isTrue,
      );
      resumeExchange.complete();
    }
    if (!sameAccount) {
      // The sign-in has reached update-id-after-signin and the SDK has
      // already emitted signedIn, so the swap began. Its answer is withheld:
      // the guest copy cannot have landed.
      expect(
        await _until(tester, () => cloud.migrationRequested.isCompleted),
        isTrue,
        reason: 'the migration call is sent',
      );
      // Let the destination mount on the library as it is now. With the fix
      // it cannot, so this runs its full length and changes nothing.
      await _until(
        tester,
        () => _treeOf(_accountId).evaluate().isNotEmpty,
        turns: 150,
      );
      for (var i = 0; i < 3; i++) {
        await _turn(tester);
      }
      if (slowCopy) {
        await Future<void>.delayed(const Duration(seconds: 9));
        expect(
          await _until(tester, () => _treeOf(_accountId).evaluate().isNotEmpty),
          isTrue,
        );
        expect(
          host.recipesByOwner[_accountId]!.recipes.any(
            (r) => r.id == _migratedRecipe,
          ),
          isFalse,
        );
      }
      cloud.migrationReply.complete(
        http.Response(
          jsonEncode(
            scenario.refusedMigration
                ? {'skipped': 'source_proof_required'}
                : {'oldUserDeleted': true},
          ),
          200,
          headers: _jsonHeaders,
        ),
      );
      // The detached sync now asks for the cloud. It is withheld until the
      // destination tree has mounted, so the sign-in's success message is
      // produced after that tree exists.
      expect(
        await _until(tester, () => cloud.syncRequested.isCompleted),
        isTrue,
        reason: 'the post-sign-in sync starts',
      );
      expect(
        await _until(tester, () => _treeOf(_accountId).evaluate().isNotEmpty),
        isTrue,
        reason: 'the destination tree mounts once the migration was answered',
      );
      for (var i = 0; i < 5; i++) {
        await _turn(tester);
      }
      expect(find.byType(SnackBar), findsNothing);
    }
    if (scenario.losesSession) {
      // The session disappears while the post-sign-in sync is still running.
      expect(
        await _until(tester, () => cloud.syncRequested.isCompleted),
        isTrue,
        reason: 'the post-sign-in sync starts',
      );
      await Supabase.instance.client.auth.signOut();
      expect(await _until(tester, () => store.needsSignIn), isTrue);
    }
    cloud.syncRelease.complete();

    final successMessages = await _shown(tester, successText);

    final destination = store.openAccount(_accountId);
    final rows = await destination.select(destination.recipes).get();
    final stats = await destination.select(destination.userStats).get();
    final beans = await destination.select(destination.coffeeBeans).get();
    // The guest partition must have refused the new session from the start.
    await expectLater(
      store
          .openAccount(_anonId)
          .accountScope!
          .client
          .from('user_stats')
          .select(),
      throwsA(isA<StateError>()),
    );
    for (final request in cloud.requests) {
      expect(
        request.headers['authorization'],
        'Bearer access-for-$_accountId',
        reason: '${request.method} ${request.url.path}',
      );
    }
    if (!sameAccount) {
      // What the migration service was asked, by the sign-in's own session.
      final migration = cloud.requests.singleWhere(
        (request) => request.url.path.endsWith('/update-id-after-signin'),
      );
      expect(jsonDecode(migration.body), {
        'oldUserId': _anonId,
        'newUserId': _accountId,
        'oldAccessToken': 'access-for-$_anonId',
      });
    }
    expect(_eventsNamed('sign_in_completed'), 1);

    // Everything below is what the mounted tree shows the user. A refused
    // migration is the one case where the guest library stays out.
    final migrated = scenario.migrated;
    final live = host.recipesByOwner[_accountId]!;
    final firstSteps = host.firstStepsAtMount[_accountId]!;
    final observed = {
      // Both false on cd686b6e: the list is loaded once, from the library as
      // it is at mount, and the message goes to a messenger that is gone.
      'the mounted RecipeProvider lists the guest recipe':
          live.recipes.any((recipe) => recipe.id == _migratedRecipe) ==
          migrated,
      if (scenario.losesSession)
        'no success message is shown for a session that is gone':
            successMessages == 0
      else
        'the success message is shown once': successMessages == 1,
      'the destination tree is the mounted one':
          identical(tester.element(_treeOf(_accountId)), firstTreeElement) ==
          sameAccount,
      'the tree the sign-in started on is gone':
          (firstMessenger?.mounted ?? true) == sameAccount,
      'the guest recipe is in the destination library':
          rows.any((row) => row.id == _migratedRecipe) == migrated,
      'brews kept in the destination library':
          stats.length == (migrated ? 1 : 0),
      'bags kept in the destination library':
          beans.length == (migrated ? 1 : 0),
      'sign_in_sync_failed is tracked':
          _eventsNamed('sign_in_sync_failed') ==
          (scenario.refusedMigration ? 1 : 0),
      if (migrated && !slowCopy)
        'First Steps as mounted: first brew, bag and favorite are done':
            firstSteps.firstBrewDone && firstSteps.milestones == 3,
    };
    expect(observed, {for (final key in observed.keys) key: true});
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    for (final db in databases) {
      await db.close();
    }
    for (final scope in scopes) {
      await scope.client.dispose();
    }
    await Supabase.instance.dispose();
    for (final channel in [_appLinksChannel, _appleChannel, _googleChannel]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    AnalyticsService.resetForTesting();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  // promptSignIn reaches signInWithIdToken for Apple on Apple platforms only;
  // elsewhere it starts the OAuth redirect, which no test can drive.
  final onApplePlatform = Platform.isIOS || Platform.isMacOS;
  const limit = Timeout(Duration(minutes: 3));

  group('an online anonymous guest signs in', () {
    testWidgets(
      'cancelling Apple preserves a pending Google exchange',
      (tester) => _runScenario(tester, _google, cancelOtherAttempt: true),
      skip: !onApplePlatform,
      timeout: limit,
    );
    testWidgets(
      'a guest copy finishing after mount refreshes the visible recipes',
      (tester) => _runScenario(tester, _email, slowCopy: true),
      timeout: limit,
    );
    testWidgets(
      'by email: the destination waits for the guest copy and shows the '
      'message once',
      (tester) => _runScenario(tester, _email),
      timeout: limit,
    );
    testWidgets(
      'by email, and the migration is refused: the destination is still '
      'released',
      (tester) => _runScenario(tester, _emailRefused),
      timeout: limit,
    );
    testWidgets(
      'with Apple: the destination waits for the guest copy and shows the '
      'message once',
      (tester) => _runScenario(tester, _apple),
      skip: !onApplePlatform,
      timeout: limit,
    );
    testWidgets(
      'with Google: the destination waits for the guest copy and shows the '
      'message once',
      (tester) => _runScenario(tester, _google),
      timeout: limit,
    );
  });

  testWidgets(
    'a sign-in that keeps the account rebuilds nothing and shows the message '
    'directly',
    (tester) => _runScenario(tester, _sameAccount),
    timeout: limit,
  );

  testWidgets(
    'a sign-in whose session is lost again before it finishes claims no '
    'success',
    (tester) => _runScenario(tester, _sessionLostAgain),
    timeout: limit,
  );
}
