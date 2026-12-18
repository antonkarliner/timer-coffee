import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/utils/home_tab_shortcuts.dart';
import 'package:coffee_timer/utils/widget_link_handler.dart';
import 'package:coffee_timer/utils/widget_link_inbox.dart';
import 'package:coffee_timer/widgets/widget_link_observer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The router harness from `widget_app_deep_link_test.dart`: onboarding,
/// Home with its three tabs, and a page above it, over blank pages, so the
/// real screens and their providers stay out of the test. Route names are
/// the app's.
class _TestRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(path: '/onboarding', page: _page(OnboardingRoute.name)),
    AutoRoute(
      path: '/',
      page: PageInfo(HomeRoute.name, builder: (data) => const _HomeShell()),
      children: [
        AutoRoute(path: '', page: _page(BrewingMethodsRoute.name)),
        AutoRoute(path: 'beans', page: _page(CoffeeBeansRoute.name)),
        AutoRoute(path: 'hub', page: _page(HubHomeRoute.name)),
      ],
    ),
    AutoRoute(
      path: '/recipes/:brewingMethodId/:recipeId',
      page: _page(RecipeDetailRoute.name),
    ),
  ];
}

PageInfo _page(String name) =>
    PageInfo(name, builder: (data) => Scaffold(body: Text(name)));

class _HomeShell extends StatelessWidget {
  const _HomeShell();

  @override
  Widget build(BuildContext context) => AutoTabsRouter.tabBar(
    routes: const [BrewingMethodsRoute(), CoffeeBeansRoute(), HubHomeRoute()],
    builder: (context, child, tabController) => Scaffold(body: child),
  );
}

/// The app's shape, as `main.dart` builds it: the [WidgetLinkObserver] as
/// the root of what the account partition returns, the loading app while
/// the account is being prepared, and then the account app.
class _Harness extends StatefulWidget {
  const _Harness({
    super.key,
    required this.inbox,
    required this.router,
    required this.onboarding,
    required this.prepare,
    this.onRouterDeepLink,
  });

  final WidgetLinkInbox inbox;
  final _TestRouter router;
  final OnboardingService onboarding;
  final Future<void> prepare;
  final void Function(Uri uri)? onRouterDeepLink;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  bool _accountMounted = true;

  /// What a partition switch does to the account app: it goes away, and
  /// comes back under a new state.
  void unmountAccount() => setState(() => _accountMounted = false);

  void remountAccount() => setState(() => _accountMounted = true);

  @override
  Widget build(BuildContext context) => WidgetLinkObserver(
    inbox: widget.inbox,
    child: FutureBuilder<void>(
      future: widget.prepare,
      builder: (context, snapshot) {
        final prepared =
            snapshot.connectionState == ConnectionState.done &&
            _accountMounted;
        if (prepared) {
          return _AccountApp(
            inbox: widget.inbox,
            router: widget.router,
            onboarding: widget.onboarding,
            onRouterDeepLink: widget.onRouterDeepLink,
          );
        }
        return const MaterialApp(
          home: Scaffold(body: Center(child: Text('loading'))),
        );
      },
    ),
  );
}

/// The account app. Its state wires the handler the way
/// `_CoffeeTimerAppState` does: attach in `initState`, before the router is
/// built; signal router-ready from `whenRouterHasNavigator`; detach in
/// `dispose`.
class _AccountApp extends StatefulWidget {
  const _AccountApp({
    required this.inbox,
    required this.router,
    required this.onboarding,
    this.onRouterDeepLink,
  });

  final WidgetLinkInbox inbox;
  final _TestRouter router;
  final OnboardingService onboarding;
  final void Function(Uri uri)? onRouterDeepLink;

  @override
  State<_AccountApp> createState() => _AccountAppState();
}

class _AccountAppState extends State<_AccountApp> {
  /// The attachment this state was given, as the account state keeps it.
  late final Object _attachment;

  @override
  void initState() {
    super.initState();
    widget.inbox.attach(_handleLink);
    _attachment = widget.inbox.attachment!;
    whenRouterHasNavigator(widget.router, () {
      if (!mounted) return;
      widget.inbox.routerReady();
    });
  }

  bool _isCurrent() =>
      mounted && widget.inbox.attachment == _attachment;

  Future<void> _handleLink(Uri uri) => handleWidgetAppDeepLink(
    uri,
    onboarding: widget.onboarding,
    router: widget.router,
    isCurrent: _isCurrent,
    resolveRecipe: (id) async => RecipeDetailRoute(
      brewingMethodId: 'v60',
      recipeId: id,
    ),
    navigateToRoute: (routePath, _) => widget.router.pushPath(routePath),
  );

  @override
  void dispose() {
    widget.inbox.detach(_handleLink);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    routerConfig: widget.router.config(
      navigatorObservers: () => [widget.inbox.observeRoutes()],
      deepLinkBuilder: (deepLink) async {
        widget.onRouterDeepLink?.call(deepLink.uri);
        return deepLink;
      },
    ),
  );
}

Uri _recipeLink(String recipeId) =>
    Uri.parse('timercoffee://recipes/v60/$recipeId?source=widget');

void main() {
  late _TestRouter router;
  late OnboardingService onboarding;
  late WidgetLinkInbox inbox;

  String visible() {
    for (final name in [
      OnboardingRoute.name,
      BrewingMethodsRoute.name,
      CoffeeBeansRoute.name,
      HubHomeRoute.name,
      RecipeDetailRoute.name,
      'brewing screen',
    ]) {
      if (find.text(name).evaluate().isNotEmpty) return name;
    }
    return 'nothing';
  }

  Future<void> start(
    WidgetTester tester, {
    required bool onboardingComplete,
    void Function(Uri uri)? onRouterDeepLink,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (onboardingComplete) 'onboarding_complete': true,
    });
    onboarding = OnboardingService(await SharedPreferences.getInstance());
    router = _TestRouter();
    inbox = WidgetLinkInbox();
    await tester.pumpWidget(
      _Harness(
        inbox: inbox,
        router: router,
        onboarding: onboarding,
        prepare: Future<void>.value(),
        onRouterDeepLink: onRouterDeepLink,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openRecipe(WidgetTester tester, [String recipeId = 'r1']) async {
    unawaited(router.pushPath('/recipes/v60/$recipeId'));
    await tester.pumpAndSettle();
  }

  /// What the preparation or brewing screen is in the app: a pageless route
  /// pushed with `Navigator.push` from the page above Home, which the
  /// router's stack does not list.
  Future<void> openPagelessScreen(WidgetTester tester, String name) async {
    final page = tester.element(find.text(RecipeDetailRoute.name).last);
    unawaited(
      Navigator.of(page).push<void>(
        MaterialPageRoute(builder: (_) => Scaffold(body: Text(name))),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Delivers a link the way the platform does: a `pushRouteInformation`
  /// message over `SystemChannels.navigation`, which the binding turns into
  /// `WidgetsBindingObserver.didPushRouteInformation`, asked in
  /// registration order. This Flutter version has no public test entry for
  /// it, so the message is dispatched over the channel itself — the same
  /// path the engine's `sendDeepLinkToFramework:` takes on iOS.
  Future<void> deliver(WidgetTester tester, Uri uri) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(
          MethodCall('pushRouteInformation', {
            'location': uri.toString(),
            'state': null,
          }),
        ),
        (_) {},
      );

  /// Ends the short drop window a handled link leaves open, so a further
  /// delivery is handled rather than dropped — and no timer is left
  /// pending when the test ends.
  Future<void> endOfWindow(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 350));

  testWidgets('widget resolves an opaque link against the live recipe method',
      (tester) async {
    await start(tester, onboardingComplete: true);
    final token = 'p_${'a' * 64}';
    await handleWidgetAppDeepLink(
      _recipeLink(token),
      onboarding: onboarding,
      router: router,
      isCurrent: () => true,
      resolveRecipe: (id) async {
        expect(id, token);
        return RecipeDetailRoute(brewingMethodId: 'chemex', recipeId: 'local');
      },
      navigateToRoute: (_, _) async => fail('do not route the raw token'),
    );
    await tester.pumpAndSettle();
    expect(router.current.name, RecipeDetailRoute.name);
    expect(router.current.params.getString('recipeId'), 'local');
    expect(router.current.params.getString('brewingMethodId'), 'chemex');
  });

  testWidgets('a deleted recipe falls back to Brew and a retired tap stops',
      (tester) async {
    await start(tester, onboardingComplete: true);
    await openRecipe(tester);
    Future<void> tap(bool current) => handleWidgetAppDeepLink(
      _recipeLink('105'),
      onboarding: onboarding,
      router: router,
      isCurrent: () => current,
      resolveRecipe: (_) async => null,
      navigateToRoute: (_, _) async => fail('Brew is available in place'),
    );
    await tap(false);
    await tester.pumpAndSettle();
    expect(visible(), RecipeDetailRoute.name);
    final handling = tap(true);
    await tester.pumpAndSettle();
    await handling;
    expect(visible(), BrewingMethodsRoute.name);
  });

  testWidgets('a widget link never reaches the router; a non-widget link '
      'does', (tester) async {
    final received = <Uri>[];
    await start(
      tester,
      onboardingComplete: true,
      onRouterDeepLink: received.add,
    );
    // The router reports its initial route once, at mount; only what
    // arrives afterwards is evidence of a delivery.
    received.clear();

    await deliver(tester, Uri.parse('timercoffee://brew'));
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(received, isEmpty, reason: 'the observer consumed it above the '
        'router: the Brew tab link ended with the app state');
    expect(
      router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex,
      0,
      reason: 'the Brew tab is the one the link asked for',
    );

    await deliver(tester, _recipeLink('recipe-1'));
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(received, isEmpty, reason: 'so are marked recipe links');
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
    ], reason: 'handled by the app state, not by the router');

    await deliver(tester, Uri.parse('timercoffee:///settings'));
    await tester.pumpAndSettle();
    expect(received, hasLength(1),
        reason: 'the root-form link keeps today’s behaviour: the router '
            'gets it');
  });

  testWidgets('regular and widget links preserve a covered brew on Back', (
    tester,
  ) async {
    final received = <Uri>[];
    await start(
      tester,
      onboardingComplete: true,
      onRouterDeepLink: received.add,
    );
    received.clear();
    await openRecipe(tester, '107');
    await openPagelessScreen(tester, 'brewing screen');
    final brew = tester.element(find.text('brewing screen'));
    final regular = Uri.parse('timercoffee://recipes/v60/105');
    await deliver(tester, regular);
    await deliver(tester, regular);
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(router.current.params.getString('recipeId'), '105');
    expect(router.stackData, hasLength(3), reason: 'one push for a double tap');

    // The timer is now covered, so checking only the top route would fail.
    await deliver(tester, _recipeLink('106'));
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(router.current.params.getString('recipeId'), '106');
    await deliver(
      tester,
      Uri.parse('https://app.timer.coffee/recipes/chemex/201'),
    );
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(router.current.params.getString('brewingMethodId'), 'chemex');
    expect(router.current.params.getString('recipeId'), '201');
    expect(received, isEmpty);
    expect(router.stackData, hasLength(5));

    for (var i = 0; i < 3; i++) {
      await router.navigatorKey.currentState!.maybePop();
      await tester.pumpAndSettle();
    }
    expect(tester.element(find.text('brewing screen')), same(brew));
    expect(router.stackData, hasLength(2));
    await router.navigatorKey.currentState!.maybePop();
    await tester.pumpAndSettle();
    expect(inbox.hasPagelessRoute, isFalse);
    expect(router.current.params.getString('recipeId'), '107');
  });

  testWidgets('1. a pageless brew screen over the stack survives the Brew '
      'link, and is there on Back', (tester) async {
    await start(tester, onboardingComplete: true);
    await openRecipe(tester);
    await openPagelessScreen(tester, 'brewing screen');
    expect(visible(), 'brewing screen');

    await deliver(tester, Uri.parse('timercoffee://brew'));
    await tester.pumpAndSettle();

    // Nothing below was popped: the pageless screen is still in the
    // navigator, under the pages the launch pushed. With a pageless route
    // on top, "Start brewing" cannot switch the tab in place, so the
    // launch falls back to navigating to `/` — a second Home above the
    // stack, which leaves the brew on Back. (The brief's test list says
    // "no second Home is pushed" for this case; its own handler spec says
    // the Brew link runs exactly the "Start brewing" shortcut, whose
    // documented fallback for a pageless top is a second Home. This pins
    // the spec'd mechanism and its fallback.)
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      HomeRoute.name,
    ]);
    expect(
      find.text('brewing screen', skipOffstage: false),
      findsOneWidget,
      reason: 'the brew was not dismissed',
    );

    // Back from the pushed Home uncovers the brew.
    unawaited(router.navigatorKey.currentState!.maybePop());
    await tester.pumpAndSettle();
    expect(visible(), 'brewing screen');
    await endOfWindow(tester);
  });

  testWidgets('1b. a dialog on top is not dismissed either', (tester) async {
    await start(tester, onboardingComplete: true);
    final page = tester.element(find.text(BrewingMethodsRoute.name));
    unawaited(
      showDialog<void>(
        context: page,
        builder: (_) => const AlertDialog(title: Text('a dialog')),
      ),
    );
    await tester.pumpAndSettle();

    await deliver(tester, Uri.parse('timercoffee://brew'));
    await tester.pumpAndSettle();

    expect(
      find.text('a dialog', skipOffstage: false),
      findsOneWidget,
      reason: 'the dialog stays in the navigator',
    );
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      HomeRoute.name,
    ], reason: 'the fallback Home, over the dialog');
    await endOfWindow(tester);
  });

  testWidgets('2. a marked recipe link is pushed on top; the pages below '
      'stay as they were', (tester) async {
    await start(tester, onboardingComplete: true);
    await openRecipe(tester, 'recipe-1');

    await deliver(tester, _recipeLink('recipe-2'));
    await tester.pumpAndSettle();

    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      RecipeDetailRoute.name,
    ], reason: 'a push never unwinds the stack');
    expect(visible(), RecipeDetailRoute.name);
    await endOfWindow(tester);
  });

  testWidgets('3. a cold-start tap is held above the loading app and '
      'navigates once, when the router mounts', (tester) async {
    SharedPreferences.setMockInitialValues({'onboarding_complete': true});
    onboarding = OnboardingService(await SharedPreferences.getInstance());
    router = _TestRouter();
    inbox = WidgetLinkInbox();
    final prepare = Completer<void>();
    await tester.pumpWidget(
      _Harness(
        inbox: inbox,
        router: router,
        onboarding: onboarding,
        prepare: prepare.future,
      ),
    );
    await tester.pump();
    expect(find.text('loading'), findsOneWidget);

    await deliver(tester, Uri.parse('timercoffee://brew'));
    await tester.pump();
    expect(find.text('loading'), findsOneWidget,
        reason: 'nothing was pushed onto the loading app');
    expect(router.stackData, isEmpty, reason: 'the router does not exist yet');

    prepare.complete();
    await tester.pumpAndSettle();

    expect(router.stackData.map((e) => e.name), [HomeRoute.name],
        reason: 'one Home, mounted once — no second push');
    expect(
      router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex,
      0,
      reason: 'the Brew tab is the one the link asked for',
    );
    await endOfWindow(tester);
  });

  testWidgets('3b. a cold-start recipe tap opens the recipe exactly once',
      (tester) async {
    SharedPreferences.setMockInitialValues({'onboarding_complete': true});
    onboarding = OnboardingService(await SharedPreferences.getInstance());
    router = _TestRouter();
    inbox = WidgetLinkInbox();
    final prepare = Completer<void>();
    await tester.pumpWidget(
      _Harness(
        inbox: inbox,
        router: router,
        onboarding: onboarding,
        prepare: prepare.future,
      ),
    );
    await tester.pump();

    await deliver(tester, _recipeLink('recipe-1'));
    prepare.complete();
    await tester.pumpAndSettle();

    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
    ], reason: 'pushed once — not once per delivery');
    await endOfWindow(tester);
  });

  testWidgets('4. with onboarding incomplete, links open onboarding and '
      'navigate nowhere', (tester) async {
    await start(tester, onboardingComplete: false);

    await deliver(tester, Uri.parse('timercoffee://brew'));
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      OnboardingRoute.name,
    ]);
    expect(onboarding.onboardingComplete, isFalse);

    // Onboarding is already on top: the second tap pushes nothing, opens
    // nothing, completes nothing.
    await deliver(tester, _recipeLink('recipe-1'));
    await tester.pumpAndSettle();
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      OnboardingRoute.name,
    ]);
    expect(onboarding.onboardingComplete, isFalse);
    expect(visible(), OnboardingRoute.name);
    await endOfWindow(tester);
  });

  testWidgets('5. a second link while the first is still handled is dropped',
      (tester) async {
    await start(tester, onboardingComplete: true);

    // Both deliveries land in the same turn, while the first handler is
    // still navigating: a push of the recipe page is in flight.
    await deliver(tester, _recipeLink('recipe-1'));
    await deliver(tester, _recipeLink('recipe-1'));
    await tester.pumpAndSettle();

    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
    ], reason: 'the second tap pushed nothing');
    await endOfWindow(tester);
  });

  testWidgets('5b. a tap works while the recipe page a previous tap pushed '
      'is still open', (tester) async {
    await start(tester, onboardingComplete: true);
    await deliver(tester, _recipeLink('recipe-1'));
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
    ], reason: 'the recipe page is open');

    // The handler does not stay busy for the pushed page's life: a Brew
    // tap now must be handled, not dropped.
    await deliver(tester, Uri.parse('timercoffee://brew'));
    await tester.pumpAndSettle();

    expect(router.stackData.map((e) => e.name), [HomeRoute.name],
        reason: 'the recipe page was closed the way Back closes it');
    expect(
      router.innerRouterOf<TabsRouter>(HomeRoute.name)!.activeIndex,
      0,
      reason: 'and the Brew tab was switched in place: the link was handled',
    );
  });

  testWidgets('5c. after the Brew fallback pushed a Home over a pageless '
      'screen, a further link is handled', (tester) async {
    await start(tester, onboardingComplete: true);
    await openRecipe(tester);
    await openPagelessScreen(tester, 'brewing screen');

    await deliver(tester, Uri.parse('timercoffee://brew'));
    await tester.pumpAndSettle();
    await endOfWindow(tester);
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      HomeRoute.name,
    ], reason: 'the fallback Home, over the pageless screen');

    await deliver(tester, _recipeLink('recipe-2'));
    await tester.pumpAndSettle();
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      HomeRoute.name,
      RecipeDetailRoute.name,
    ], reason: 'the further tap pushed the recipe on top: not dropped');
    await endOfWindow(tester);
  });

  testWidgets('6. a link that is not a widget link still reaches the router',
      (tester) async {
    final received = <Uri>[];
    await start(
      tester,
      onboardingComplete: true,
      onRouterDeepLink: received.add,
    );
    // The router reports its initial route once, at mount.
    received.clear();

    await deliver(tester, Uri.parse('timercoffee://taste-profile'));
    await tester.pumpAndSettle();
    expect(received, [Uri.parse('timercoffee://taste-profile')]);
    expect(router.stackData.map((e) => e.name), [HomeRoute.name],
        reason: 'the test router has no such page; it lands as before');

    await deliver(
      tester,
      Uri.parse('https://app.timer.coffee/recipes/v60/recipe-1'),
    );
    await tester.pumpAndSettle();
    expect(received, hasLength(2));
    expect(visible(), RecipeDetailRoute.name,
        reason: 'the router matched the universal link as it always has');
  });

  testWidgets('7. a link delivered after a detach is held, and delivered '
      'once by the next attach', (tester) async {
    final key = GlobalKey<_HarnessState>();
    SharedPreferences.setMockInitialValues({'onboarding_complete': true});
    onboarding = OnboardingService(await SharedPreferences.getInstance());
    router = _TestRouter();
    inbox = WidgetLinkInbox();
    await tester.pumpWidget(
      _Harness(
        key: key,
        inbox: inbox,
        router: router,
        onboarding: onboarding,
        prepare: Future<void>.value(),
      ),
    );
    await tester.pumpAndSettle();

    // The partition switch: the account app goes away — its dispose
    // detaches — and comes back under a new state.
    key.currentState!.unmountAccount();
    await tester.pumpAndSettle();

    await deliver(tester, _recipeLink('recipe-1'));
    await tester.pumpAndSettle();
    expect(find.text('loading'), findsOneWidget);
    expect(
      find.text(RecipeDetailRoute.name, skipOffstage: false),
      findsNothing,
      reason: 'held: nobody can handle it yet',
    );

    key.currentState!.remountAccount();
    await tester.pumpAndSettle();

    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
    ], reason: 'delivered once, by the new handler');
    await endOfWindow(tester);
  });

}
