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
