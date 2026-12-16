import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/utils/home_tab_shortcuts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A router with the shape that matters here — onboarding, Home with its
/// three tabs, and a page above it — over blank pages, so the real screens
/// and their providers stay out of the test. Route names are the app's.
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
    // A page that refuses to close, as one with unsaved changes does.
    AutoRoute(
      path: '/locked',
      page: PageInfo(
        'LockedRoute',
        builder: (data) => const _LockedPage(),
      ),
    ),
    // A page whose closing is the moment its caller is swapped out.
    AutoRoute(
      path: '/leaving',
      page: PageInfo(
        'LeavingRoute',
        builder: (data) => const _LeavingPage(),
      ),
    ),
  ];
}

PageInfo _page(String name) =>
    PageInfo(name, builder: (data) => Scaffold(body: Text(name)));

/// Like the app's forms: a page that refuses to close and opens a dialog
/// from `onPopInvokedWithResult` when the pop did not happen.
class _LockedPage extends StatefulWidget {
  const _LockedPage();

  @override
  State<_LockedPage> createState() => _LockedPageState();
}

/// Whether the caller that asked for [_LeavingPage] to be closed is still
/// the one in charge; the page's pop is where it stops being so.
var _callerCurrent = true;

/// Like an account's page at the moment its owner changes: closing it is
/// the last thing done for the caller that asked.
class _LeavingPage extends StatelessWidget {
  const _LeavingPage();

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _callerCurrent = false;
    },
    child: const Scaffold(body: Text('LeavingRoute')),
  );
}

class _LockedPageState extends State<_LockedPage> {
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('unsaved')),
        ),
      );
    },
    child: const Scaffold(body: Text('LockedRoute')),
  );
}

class _HomeShell extends StatelessWidget {
  const _HomeShell();

  @override
  Widget build(BuildContext context) => AutoTabsRouter.tabBar(
    routes: const [BrewingMethodsRoute(), CoffeeBeansRoute(), HubHomeRoute()],
    builder: (context, child, tabController) => Scaffold(body: child),
  );
}

/// The app's cold start, as `main.dart` has it: the router is mounted inside
/// a frame with an async deep-link builder, and the app state asks for the
/// queued launch once the router can navigate.
class _ColdStartApp extends StatefulWidget {
  const _ColdStartApp({required this.router, required this.onReady});

  final _TestRouter router;
  final void Function() onReady;

  @override
  State<_ColdStartApp> createState() => _ColdStartAppState();
}

class _ColdStartAppState extends State<_ColdStartApp> {
  @override
  void initState() {
    super.initState();
    whenRouterHasNavigator(widget.router, widget.onReady);
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    routerConfig: widget.router.config(
      deepLinkBuilder: (deepLink) async => deepLink,
    ),
  );
}

void main() {
  late _TestRouter router;

  /// The route names on the stack, each with the tab that is showing.
  String stack() => router.stackData
      .map((e) {
        final tab = router.innerRouterOf<TabsRouter>(e.name)?.activeIndex;
        return tab == null ? e.name : '${e.name}(tab $tab)';
      })
      .join(' > ');

  String visible() {
    for (final name in [
      OnboardingRoute.name,
      BrewingMethodsRoute.name,
      CoffeeBeansRoute.name,
      HubHomeRoute.name,
      RecipeDetailRoute.name,
      'LockedRoute',
    ]) {
      if (find.text(name).evaluate().isNotEmpty) return name;
    }
    return 'nothing';
  }

  Future<void> start(WidgetTester tester, {bool onOnboarding = false}) async {
    router = _TestRouter();
    // As on a fresh install: the onboarding gate replaces the initial route.
    RouterConfig<Object> config() => onOnboarding
        ? router.config(
            deepLinkBuilder: (deepLink) =>
                DeepLink([const OnboardingRoute()]),
          )
        : router.config();
    await tester.pumpWidget(MaterialApp.router(routerConfig: config()));
    await tester.pumpAndSettle();
  }

  Future<void> openRecipe(WidgetTester tester) async {
    unawaited(router.pushPath('/recipes/v60/recipe-1'));
    await tester.pumpAndSettle();
  }

  /// What the preparation screen is over a recipe: a pageless route pushed
  /// with `Navigator.push` from the page above Home, which the router's
  /// stack does not list. [from] is the screen to push it from — a route
  /// covered by an opaque pageless screen is offstage, so the finder must
  /// name the screen that is on top.
  Future<void> openPagelessScreen(
    WidgetTester tester,
    String name, {
    String from = RecipeDetailRoute.name,
  }) async {
    final page = tester.element(find.text(from).last);
    unawaited(
      Navigator.of(page).push<void>(
        MaterialPageRoute(builder: (_) => Scaffold(body: Text(name))),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// What `_handleShortcutLaunch` does with a path once onboarding is
  /// complete.
  Future<void> launch(String path) async {
    if (await showHomeTabForShortcut(router, path)) return;
    // `_navigateToRoute` awaits the onboarding gate before it pushes.
    await Future<void>.value();
    await router.pushPath(path);
  }

  /// Boots the way the app does, delivering a queued [path] the way the app
  /// state does, and reports whether the router could navigate when it was
  /// delivered and how many times that happened.
  Future<({bool couldNavigate, int readyCalls})> coldStart(
    WidgetTester tester,
    String path,
  ) async {
    router = _TestRouter();
    final loaded = Completer<void>();
    var couldNavigate = false;
    var readyCalls = 0;
    await tester.pumpWidget(
      FutureBuilder<void>(
        future: loaded.future,
        builder: (context, snapshot) =>
            snapshot.connectionState == ConnectionState.done
            ? _ColdStartApp(
                router: router,
                onReady: () {
                  readyCalls++;
                  couldNavigate = router.navigatorKey.currentState != null;
                  unawaited(launch(path));
                },
              )
            : const MaterialApp(
                home: Scaffold(body: CircularProgressIndicator()),
              ),
      ),
    );
    await tester.pump();
    loaded.complete();
    await tester.pumpAndSettle();
    return (couldNavigate: couldNavigate, readyCalls: readyCalls);
  }

  testWidgets('a cold start via "My beans" lands on the Beans tab, once', (
    tester,
  ) async {
    final boot = await coldStart(tester, '/beans');

    expect(boot.couldNavigate, isTrue, reason: 'the launch waits for the router');
    expect(boot.readyCalls, 1, reason: 'the queue is flushed once');
    // A second Home page must not be pushed: back has to leave the app.
    expect(router.stackData, hasLength(1));
    expect(visible(), CoffeeBeansRoute.name);
  });

  testWidgets('a cold start via "Start brewing" keeps a single Home', (
    tester,
  ) async {
    final boot = await coldStart(tester, '/');

    expect(boot.couldNavigate, isTrue);
    expect(boot.readyCalls, 1);
    expect(router.stackData, hasLength(1));
    expect(visible(), BrewingMethodsRoute.name);
  });

  testWidgets('a cold start via "Last recipe" opens the recipe over Home', (
    tester,
  ) async {
    final boot = await coldStart(tester, '/recipes/v60/recipe-1');

    expect(boot.couldNavigate, isTrue);
    expect(boot.readyCalls, 1);
    expect(stack(), 'HomeRoute(tab 0) > RecipeDetailRoute');
    expect(visible(), RecipeDetailRoute.name);
  });

  testWidgets('a Home page a shortcut pushed over a page is switched in place', (
    tester,
  ) async {
    await start(tester);
    await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();
    await openRecipe(tester);
    // A Home over an ordinary page — what the handler pushed before this
    // change, and no longer does. The stack is kept anyway, to pin that
    // only pages above a pushed Home are closed: nothing below it is.
    unawaited(router.pushPath('/'));
    await tester.pumpAndSettle();
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      HomeRoute.name,
    ]);
    expect(visible(), BrewingMethodsRoute.name);

    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    expect(shown, isTrue);
    // The Home on top switched, and no third Home was pushed.
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      HomeRoute.name,
    ]);
    expect(visible(), CoffeeBeansRoute.name);
  });

  testWidgets('a pageless route over Home is not switched underneath', (
    tester,
  ) async {
    await start(tester);
    // e.g. Pulse, which the Hub tab opens with Navigator.push: a route the
    // router's stack does not list.
    final tab = tester.element(find.text(BrewingMethodsRoute.name));
    unawaited(
      Navigator.of(tab).push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('pulse'))),
      ),
    );
    await tester.pumpAndSettle();

    expect(await showHomeTabForShortcut(router, '/beans'), isFalse);
    await tester.pumpAndSettle();

    expect(stack(), 'HomeRoute(tab 0)');
    expect(find.text('pulse'), findsOneWidget);
  });

  testWidgets('a dialog over Home is not switched underneath', (tester) async {
    await start(tester);
    // A dialog opened from the app's navigator, not from inside a tab.
    final navigator = router.navigatorKey.currentContext!;
    unawaited(
      showDialog<void>(
        context: navigator,
        builder: (_) => const AlertDialog(title: Text('dialog')),
      ),
    );
    await tester.pumpAndSettle();

    expect(await showHomeTabForShortcut(router, '/beans'), isFalse);
    await tester.pumpAndSettle();

    expect(stack(), 'HomeRoute(tab 0)');
    expect(find.text('dialog'), findsOneWidget);
  });

  testWidgets('whenRouterHasNavigator runs at once when the router is up', (
    tester,
  ) async {
    await start(tester);
    var ran = 0;

    whenRouterHasNavigator(router, () => ran++);

    expect(ran, 1);
  });

  testWidgets('whenRouterHasNavigator gives up waiting after 30 frames', (
    tester,
  ) async {
    final bare = _TestRouter();
    var ran = 0;
    whenRouterHasNavigator(bare, () => ran++);

    // No widget has mounted the router, so every frame finds no navigator.
    for (var frame = 1; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(ran, 0, reason: 'still waiting after frame $frame');
    }
    await tester.pump(const Duration(milliseconds: 16));

    expect(ran, 1, reason: 'the launch is delivered rather than never');
  });

  testWidgets('a slow first navigator delivers a queued launch once', (
    tester,
  ) async {
    final bare = _TestRouter();
    var ran = 0;
    whenRouterHasNavigator(bare, () => ran++, stillWaiting: () => true);
    for (var i = 0; i < 32; i++) {
      await tester.pump();
    }
    expect(ran, 0);
    await tester.pumpWidget(MaterialApp.router(routerConfig: bare.config()));
    await tester.pumpAndSettle();
    expect(ran, 1);
  });

  testWidgets('native actions wait past 30 frames and stop on disposal', (
    tester,
  ) async {
    final bare = _TestRouter();
    var alive = true;
    var ran = 0;
    whenRouterHasNavigator(bare, () => ran++, stillWaiting: () => alive);
    for (var i = 0; i < 32; i++) {
      await tester.pump();
    }
    expect(ran, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    alive = false;
    await tester.pumpWidget(MaterialApp.router(routerConfig: bare.config()));
    await tester.pumpAndSettle();
    expect(ran, 0);
  });

  testWidgets('"My beans" switches Home to the Beans tab in place', (
    tester,
  ) async {
    await start(tester);
    final before = stack();

    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    expect(shown, isTrue);
    // A second Home page must not be pushed: back has to leave the app.
    expect(router.stackData, hasLength(1));
    expect(stack(), isNot(before));
    expect(visible(), CoffeeBeansRoute.name);
  });

  testWidgets('"Start brewing" switches Home back to the Brew tab', (
    tester,
  ) async {
    await start(tester);
    await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    final shown = await showHomeTabForShortcut(router, '/');
    await tester.pumpAndSettle();

    expect(shown, isTrue);
    expect(router.stackData, hasLength(1));
    expect(visible(), BrewingMethodsRoute.name);
  });

  testWidgets('a page above Home is closed the way Back does and the tab is switched', (
    tester,
  ) async {
    await start(tester);
    await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();
    await openRecipe(tester);
    final before = stack();

    // "/beans" closes the recipe and returns to the Beans tab, "/" closes it
    // and returns to the Brew tab. One Home remains; back leaves the app.
    for (final (path, tabName) in [
      ('/beans', CoffeeBeansRoute.name),
      ('/', BrewingMethodsRoute.name),
    ]) {
      final shown = await showHomeTabForShortcut(router, path);
      await tester.pumpAndSettle();
      expect(shown, isTrue, reason: '$before > $path');
      expect(router.stackData, hasLength(1), reason: path);
      expect(visible(), tabName, reason: path);
      if (path == '/') break;
      await openRecipe(tester);
    }
  });

  testWidgets('two pages above Home are both closed', (tester) async {
    await start(tester);
    await openRecipe(tester);
    await openRecipe(tester);
    expect(router.stackData, hasLength(3));

    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    expect(shown, isTrue);
    expect(router.stackData, hasLength(1));
    expect(visible(), CoffeeBeansRoute.name);
  });

  testWidgets('a page that refuses to close ends the launch like Back', (
    tester,
  ) async {
    await start(tester);
    await openRecipe(tester);
    unawaited(router.pushPath('/locked'));
    await tester.pumpAndSettle();
    final before = stack();
    expect(before, 'HomeRoute(tab 0) > RecipeDetailRoute > LockedRoute');

    // Asked for the other tab: a refusal must not switch Home to it.
    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    // The tap ends as Back would: nothing is closed, Home stays on the tab
    // it was on, and nothing is opened over the page — a Home pushed now
    // would hide the dialog it raised.
    expect(shown, isTrue);
    expect(stack(), before);
    expect(visible(), 'LockedRoute');
    expect(find.text('unsaved'), findsOneWidget);
  });

  testWidgets('a caller that lapses as the page above Home closes gets no '
      'tab switch', (tester) async {
    await start(tester);
    unawaited(router.pushPath('/leaving'));
    await tester.pumpAndSettle();
    expect(stack(), 'HomeRoute(tab 0) > LeavingRoute');
    _callerCurrent = true;

    final shown = await showHomeTabForShortcut(
      router,
      '/beans',
      isCurrent: () => _callerCurrent,
    );
    await tester.pumpAndSettle();

    // The pop that had started is not undone, and it is all that happens:
    // the launch ends, as a refusal ends it, and Home keeps its tab.
    expect(shown, isTrue);
    expect(router.stackData, hasLength(1));
    expect(visible(), BrewingMethodsRoute.name);
  });

  testWidgets('a caller that lapses under a page stops the closing there', (
    tester,
  ) async {
    await start(tester);
    // A page, the one whose closing ends the caller's right to navigate,
    // then another page.
    unawaited(router.pushPath('/recipes/v60/recipe-1'));
    await tester.pumpAndSettle();
    unawaited(router.pushPath('/leaving'));
    await tester.pumpAndSettle();
    unawaited(router.pushPath('/recipes/v60/recipe-2'));
    await tester.pumpAndSettle();
    expect(
      stack(),
      'HomeRoute(tab 0) > RecipeDetailRoute > LeavingRoute > RecipeDetailRoute',
    );
    _callerCurrent = true;

    final shown = await showHomeTabForShortcut(
      router,
      '/beans',
      isCurrent: () => _callerCurrent,
    );
    await tester.pumpAndSettle();

    // The page on top was closed; the one under it ends the caller as it
    // closes, and the page below that stays. Nothing is switched.
    expect(shown, isTrue);
    expect(stack(), 'HomeRoute(tab 0) > RecipeDetailRoute');
    expect(visible(), RecipeDetailRoute.name);
  });

  testWidgets('a caller that already lapsed switches nothing', (tester) async {
    await start(tester);
    _callerCurrent = false;

    final shown = await showHomeTabForShortcut(
      router,
      '/beans',
      isCurrent: () => _callerCurrent,
    );
    await tester.pumpAndSettle();

    expect(shown, isTrue);
    expect(stack(), 'HomeRoute(tab 0)');
    expect(visible(), BrewingMethodsRoute.name);
  });

  testWidgets('the page under the closed one refuses and ends the launch', (
    tester,
  ) async {
    await start(tester);
    unawaited(router.pushPath('/locked'));
    await tester.pumpAndSettle();
    await openRecipe(tester);

    // Asked for the other tab: a refusal must not switch Home to it.
    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    // The recipe above is closed, the locked page below refuses, and the
    // launch ends there with its dialog up, Home still on the Brew tab.
    expect(shown, isTrue);
    expect(stack(), 'HomeRoute(tab 0) > LockedRoute');
    expect(visible(), 'LockedRoute');
    expect(find.text('unsaved'), findsOneWidget);
  });

  testWidgets('a dialog over a page above Home returns false and nothing is dismissed', (
    tester,
  ) async {
    await start(tester);
    await openRecipe(tester);
    final navigator = router.navigatorKey.currentContext!;
    unawaited(
      showDialog<void>(
        context: navigator,
        builder: (_) => const AlertDialog(title: Text('dialog')),
      ),
    );
    await tester.pumpAndSettle();
    final before = stack();

    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    expect(shown, isFalse);
    expect(stack(), before);
    expect(visible(), RecipeDetailRoute.name);
    expect(find.text('dialog'), findsOneWidget);
  });

  testWidgets('the brewing screen over a page returns false and is not dismissed', (
    tester,
  ) async {
    await start(tester);
    await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();
    await openRecipe(tester);
    await openPagelessScreen(tester, 'brewing');
    final before = stack();

    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    expect(shown, isFalse);
    expect(stack(), before);
    expect(find.text('brewing'), findsOneWidget);
    expect(router.hasPagelessTopRoute, isTrue);
  });

  testWidgets('Pulse under a recipe page it opened is not switched underneath', (
    tester,
  ) async {
    await start(tester);
    // As Pulse opens itself: a pageless screen pushed from the Home tab,
    // which then opens a recipe page with the router. The stack lists
    // [Home, recipe] — Pulse sits between them, where no loop turn looks.
    final tab = tester.element(find.text(BrewingMethodsRoute.name));
    unawaited(
      Navigator.of(tab).push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('pulse'))),
      ),
    );
    await tester.pumpAndSettle();
    await openRecipe(tester);
    expect(stack(), 'HomeRoute(tab 0) > RecipeDetailRoute');

    // The way `_handleShortcutLaunch` runs the fallback: without awaiting
    // it — `pushPath` does not complete until the route it pushed is
    // popped, and the launch handler is void.
    unawaited(launch('/beans'));
    await tester.pumpAndSettle();

    // The recipe page is closed, but that pop uncovered Pulse, so the
    // launch falls back to navigating: a second Home lands above Pulse,
    // on the Beans tab.
    expect(stack(), 'HomeRoute(tab 1) > HomeRoute(tab 1)');
    expect(visible(), CoffeeBeansRoute.name);
    expect(find.text('pulse'), findsNothing);

    // Back from that second Home returns to Pulse.
    await router.navigatorKey.currentState!.maybePop();
    await tester.pumpAndSettle();
    expect(stack(), 'HomeRoute(tab 0)');
    expect(find.text('pulse'), findsOneWidget);
  });

  testWidgets('"Last recipe" over a brew closes the recipe page only', (
    tester,
  ) async {
    await start(tester);
    await openRecipe(tester);
    // A brew in progress: preparation, then the brewing screen, both
    // pageless on the root navigator.
    await openPagelessScreen(tester, 'preparation');
    await openPagelessScreen(tester, 'brewing', from: 'preparation');
    // "Last recipe" tapped mid-brew pushes a recipe page above the brew.
    await openRecipe(tester);
    final before = stack();
    expect(before, 'HomeRoute(tab 0) > RecipeDetailRoute > RecipeDetailRoute');

    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    // The recipe page above the brew is closed, the brew itself is not:
    // the shortcut falls back to navigating, which opens a Home above it.
    expect(shown, isFalse);
    expect(stack(), 'HomeRoute(tab 0) > RecipeDetailRoute');
    expect(find.text('brewing'), findsOneWidget);
    expect(router.hasPagelessTopRoute, isTrue);
  });

  testWidgets('a navigation in flight ends the launch in a fallback', (
    tester,
  ) async {
    await start(tester);
    await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();
    await openRecipe(tester);
    unawaited(router.pushPath('/'));
    await tester.pumpAndSettle();
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      HomeRoute.name,
    ]);

    // A push in the same turn, before the Navigator has built the page it
    // asked for: the loop counted the router's pages but the pop below
    // hits the Navigator's actual top route — here the topmost Home, which
    // this launch did not mean to close.
    unawaited(router.pushPath('/recipes/v60/recipe-1'));
    // The router learns of the push on a microtask, the Navigator on the
    // next frame; the launch runs in between.
    await Future<void>.value();
    final shown = await showHomeTabForShortcut(router, '/');
    await tester.pumpAndSettle();

    expect(shown, isFalse);
    // No exception, and the stack ends with the recipe page just pushed.
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      RecipeDetailRoute.name,
    ]);
    expect(visible(), RecipeDetailRoute.name);
  });

  testWidgets('a page still being built above Home ends the launch in a fallback', (
    tester,
  ) async {
    await start(tester);
    unawaited(router.pushPath('/recipes/v60/recipe-1'));
    // The router learns of the push on a microtask, the Navigator on the
    // next frame; the launch runs in between, with nothing built above Home.
    await Future<void>.value();

    final shown = await showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    // Nothing refused, so this is not Back's end: the tab is not claimed as
    // showing, and the caller opens a Home above.
    expect(shown, isFalse);
    expect(stack(), 'HomeRoute(tab 0) > RecipeDetailRoute');
    expect(visible(), RecipeDetailRoute.name);
  });

  // Onboarding pushed over Home by `_handleShortcutLaunch` never reaches the
  // function: the handler returns while onboarding is incomplete. What is
  // pinned here is the stack a fresh install has.
  testWidgets('while only onboarding is on the stack the Home tabs are not switched', (
    tester,
  ) async {
    await start(tester, onOnboarding: true);
    final before = stack();

    expect(await showHomeTabForShortcut(router, '/'), isFalse);
    expect(await showHomeTabForShortcut(router, '/beans'), isFalse);
    await tester.pumpAndSettle();

    expect(stack(), before);
    expect(visible(), OnboardingRoute.name);
  });

  testWidgets('any other route path is left to navigation', (tester) async {
    await start(tester);

    expect(await showHomeTabForShortcut(router, '/recipes/v60/recipe-1'), isFalse);
    expect(await showHomeTabForShortcut(router, '/hub'), isFalse);
  });
}
