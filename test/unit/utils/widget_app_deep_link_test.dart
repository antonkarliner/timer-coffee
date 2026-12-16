import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/utils/app_deep_link.dart';
import 'package:coffee_timer/utils/home_tab_shortcuts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The router harness from `home_tab_shortcuts_test.dart`: onboarding, Home
/// with its three tabs, and a page above it, over blank pages, so the real
/// screens and their providers stay out of the test. Route names are the
/// app's.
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

Uri _recipeLink({bool marked = false}) => Uri.parse(
  'timercoffee://recipes/v60/recipe-1${marked ? '?source=widget' : ''}',
);

void main() {
  group('link shapes', () {
    test('timercoffee://brew maps to the root path, dropping its query', () {
      expect(hostFormAppDeepLinkPath(Uri.parse('timercoffee://brew')), '/');
      expect(
        hostFormAppDeepLinkPath(Uri.parse('timercoffee://brew?source=widget')),
        '/',
      );
      expect(hostFormAppDeepLinkPath(Uri.parse('app://brew')), '/');
      // The host comparison is case-insensitive on both sides.
      expect(hostFormAppDeepLinkPath(Uri.parse('timercoffee://BREW')), '/');
      expect(isBrewTabAppDeepLink(Uri.parse('timercoffee://BREW')), isTrue);
    });

    test('the root form and other schemes are untouched', () {
      expect(
        hostFormAppDeepLinkPath(Uri.parse('timercoffee:///brew')),
        isNull,
        reason: 'the root form of the brew link keeps today’s behaviour',
      );
      expect(
        hostFormAppDeepLinkPath(Uri.parse('https://app.timer.coffee/brew')),
        isNull,
      );
    });

    test('the root path counts as a known route', () {
      final router = AppRouter();
      expect(isKnownAppRoute(router, '/'), isTrue);
      expect(
        isKnownAppRoute(router, '/nowhere'),
        isFalse,
        reason: 'only the root is claimed; the fall-through stays unknown',
      );
    });

    test('the brew and widget link predicates', () {
      expect(isBrewTabAppDeepLink(Uri.parse('timercoffee://brew')), isTrue);
      expect(isBrewTabAppDeepLink(Uri.parse('app://brew')), isTrue);
      expect(isBrewTabAppDeepLink(Uri.parse('timercoffee:///brew')), isFalse);
      expect(
        isBrewTabAppDeepLink(Uri.parse('timercoffee://recipes/v60/1')),
        isFalse,
      );
      expect(isBrewTabAppDeepLink(Uri.parse('/')), isFalse);

      expect(isWidgetSourceAppDeepLink(_recipeLink(marked: true)), isTrue);
      expect(isWidgetSourceAppDeepLink(_recipeLink()), isFalse);
      expect(
        isWidgetSourceAppDeepLink(Uri.parse('timercoffee://brew?source=widget')),
        isTrue,
      );
      expect(
        isWidgetSourceAppDeepLink(Uri.parse('https://x.test/y?source=widget')),
        isFalse,
      );
    });
  });

  group('the onboarding gate for widget links', () {
    late _TestRouter router;
    late OnboardingService onboarding;

    /// What a widget link does in the deep-link builder before navigation:
    /// the predicates decide whether the gate applies, and today's gate
    /// decision stands behind it for links the marker does not stop.
    Future<bool> handleLink(WidgetTester tester, Uri uri) async {
      final gated = isBrewTabAppDeepLink(uri) || isWidgetSourceAppDeepLink(uri);
      if (!gated) return false;
      return showOnboardingForShortcutLikeLink(onboarding, router);
    }

    String visible() {
      for (final name in [
        OnboardingRoute.name,
        BrewingMethodsRoute.name,
        RecipeDetailRoute.name,
      ]) {
        if (find.text(name).evaluate().isNotEmpty) return name;
      }
      return 'nothing';
    }

    Future<void> start(
      WidgetTester tester, {
      required bool onboardingComplete,
    }) async {
      SharedPreferences.setMockInitialValues({
        if (onboardingComplete) 'onboarding_complete': true,
      });
      onboarding = OnboardingService(await SharedPreferences.getInstance());
      router = _TestRouter();
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: router.config()),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a marked recipe link pushes onboarding and completes nothing',
        (tester) async {
      await start(tester, onboardingComplete: false);
      expect(
        await handleLink(tester, _recipeLink(marked: true)),
        isTrue,
        reason: 'the gate handled the link',
      );
      await tester.pumpAndSettle();

      expect(visible(), OnboardingRoute.name);
      expect(onboarding.onboardingComplete, isFalse);
      // Onboarding is pushed over what is there; the recipe never opened.
      expect(router.stackData.map((e) => e.name), [
        HomeRoute.name,
        OnboardingRoute.name,
      ]);
    });

    testWidgets('the same link without the marker keeps today’s behaviour',
        (tester) async {
      await start(tester, onboardingComplete: false);
      expect(
        await handleLink(tester, _recipeLink()),
        isFalse,
        reason: 'unmarked links are not gated',
      );
      // Today's behaviour, anchored where it lives: the link to a real page
      // silently completes onboarding (deep_link_skipped).
      expect(
        onboarding.routeGateDecisionForUri(
          Uri(path: '/recipes/v60/recipe-1'),
          isValidInternalRoute: true,
        ),
        OnboardingRouteGateDecision.skipOnboarding,
      );
    });

    testWidgets('timercoffee://brew shows onboarding', (tester) async {
      await start(tester, onboardingComplete: false);
      final uri = Uri.parse('timercoffee://brew');
      expect(isBrewTabAppDeepLink(uri), isTrue);
      expect(await handleLink(tester, uri), isTrue);
      await tester.pumpAndSettle();

      expect(visible(), OnboardingRoute.name);
      expect(onboarding.onboardingComplete, isFalse);
    });

    testWidgets('onboarding already on top is not pushed again', (tester) async {
      await start(tester, onboardingComplete: false);
      expect(
        await handleLink(tester, Uri.parse('timercoffee://brew')),
        isTrue,
      );
      expect(
        await handleLink(tester, Uri.parse('timercoffee://brew')),
        isTrue,
        reason: 'the link still ends at the gate',
      );
      await tester.pumpAndSettle();
      expect(router.stackData.map((e) => e.name), [
        HomeRoute.name,
        OnboardingRoute.name,
      ], reason: 'the second tap pushed nothing');
    });

    testWidgets('with onboarding complete the gate lets the link through',
        (tester) async {
      await start(tester, onboardingComplete: true);
      expect(
        await handleLink(tester, _recipeLink(marked: true)),
        isFalse,
      );
      expect(onboarding.onboardingComplete, isTrue);
    });
  });

  group('the brew tab link switches Home in place', () {
    late _TestRouter router;

    String visible() {
      for (final name in [
        BrewingMethodsRoute.name,
        CoffeeBeansRoute.name,
        HubHomeRoute.name,
        RecipeDetailRoute.name,
      ]) {
        if (find.text(name).evaluate().isNotEmpty) return name;
      }
      return 'nothing';
    }

    Future<void> start(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({'onboarding_complete': true});
      router = _TestRouter();
      await tester.pumpWidget(
        MaterialApp.router(routerConfig: router.config()),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a page above Home is closed as Back closes it, and the Brew '
        'tab shows', (tester) async {
      await start(tester);
      unawaited(router.pushPath('/recipes/v60/recipe-1'));
      await tester.pumpAndSettle();
      expect(visible(), RecipeDetailRoute.name);

      // The exact call the deep-link builder makes for timercoffee://brew.
      final brewPath = hostFormAppDeepLinkPath(Uri.parse('timercoffee://brew'))!;
      expect(await showHomeTabForShortcut(router, brewPath), isTrue);
      await tester.pumpAndSettle();

      expect(visible(), BrewingMethodsRoute.name);
      expect(router.stackData.map((e) => e.name), [HomeRoute.name]);
    });

    testWidgets('from another tab the Brew tab shows in place', (tester) async {
      await start(tester);
      final beansTab = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
      beansTab.setActiveIndex(1);
      await tester.pumpAndSettle();
      expect(visible(), CoffeeBeansRoute.name);

      final brewPath = hostFormAppDeepLinkPath(Uri.parse('timercoffee://brew'))!;
      expect(await showHomeTabForShortcut(router, brewPath), isTrue);
      await tester.pumpAndSettle();

      expect(visible(), BrewingMethodsRoute.name);
      expect(router.stackData.map((e) => e.name), [HomeRoute.name]);
    });
  });
}
