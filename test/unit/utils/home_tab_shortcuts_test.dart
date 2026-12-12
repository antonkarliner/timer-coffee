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

  /// What `_handleShortcutLaunch` does with a path once onboarding is
  /// complete.
  Future<void> launch(String path) async {
    if (showHomeTabForShortcut(router, path)) return;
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
    showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();
    await openRecipe(tester);
    // What "Start brewing" does with a page above Home: Home is pushed over
    // it, and the new Home opens on its own first tab.
    unawaited(router.pushPath('/'));
    await tester.pumpAndSettle();
    expect(router.stackData.map((e) => e.name), [
      HomeRoute.name,
      RecipeDetailRoute.name,
      HomeRoute.name,
    ]);
    expect(visible(), BrewingMethodsRoute.name);

    final shown = showHomeTabForShortcut(router, '/beans');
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

    expect(showHomeTabForShortcut(router, '/beans'), isFalse);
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

    expect(showHomeTabForShortcut(router, '/beans'), isFalse);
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

  testWidgets('"My beans" switches Home to the Beans tab in place', (
    tester,
  ) async {
    await start(tester);
    final before = stack();

    final shown = showHomeTabForShortcut(router, '/beans');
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
    showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();

    final shown = showHomeTabForShortcut(router, '/');
    await tester.pumpAndSettle();

    expect(shown, isTrue);
    expect(router.stackData, hasLength(1));
    expect(visible(), BrewingMethodsRoute.name);
  });

  testWidgets('with a page above Home nothing is dismissed', (tester) async {
    await start(tester);
    showHomeTabForShortcut(router, '/beans');
    await tester.pumpAndSettle();
    await openRecipe(tester);
    final before = stack();

    for (final path in ['/', '/beans']) {
      expect(showHomeTabForShortcut(router, path), isFalse, reason: path);
      await tester.pumpAndSettle();
      expect(stack(), before, reason: path);
      expect(visible(), RecipeDetailRoute.name, reason: path);
    }
  });

  testWidgets('the shortcut paths are not Home tabs while onboarding is', (
    tester,
  ) async {
    await start(tester, onOnboarding: true);
    final before = stack();

    expect(showHomeTabForShortcut(router, '/'), isFalse);
    expect(showHomeTabForShortcut(router, '/beans'), isFalse);
    await tester.pumpAndSettle();

    expect(stack(), before);
    expect(visible(), OnboardingRoute.name);
  });

  testWidgets('any other route path is left to navigation', (tester) async {
    await start(tester);

    expect(showHomeTabForShortcut(router, '/recipes/v60/recipe-1'), isFalse);
    expect(showHomeTabForShortcut(router, '/hub'), isFalse);
  });
}
