import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:flutter/widgets.dart';

/// The Home tab that a home-screen shortcut's route path stands for.
String? _homeTabRouteName(String routePath) => switch (routePath) {
  '/' => BrewingMethodsRoute.name,
  '/beans' => CoffeeBeansRoute.name,
  _ => null,
};

/// How many frames [whenRouterHasNavigator] waits for the router's first
/// page before it lets the action run regardless.
const int _navigatorWaitFrames = 30;

/// Runs [action] once [router] has a navigator. On a cold start the app state
/// mounts inside a frame while the router is still empty — its first page
/// comes from an async deep-link builder — so a queued shortcut launch
/// delivered at that frame is pushed onto nothing and is lost to the first
/// page. After [_navigatorWaitFrames] without a navigator the action runs
/// anyway: a launch is delivered late rather than never.
void whenRouterHasNavigator(
  StackRouter router,
  VoidCallback action, {
  int framesLeft = _navigatorWaitFrames,
}) {
  if (router.navigatorKey.currentState != null || framesLeft == 0) {
    action();
    return;
  }
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => whenRouterHasNavigator(router, action, framesLeft: framesLeft - 1),
  );
  WidgetsBinding.instance.ensureVisualUpdate();
}

/// Shows the Home tab that [routePath] stands for, and reports whether it
/// did. Navigating to the path would not: the router matches `/beans` to
/// Home with its Beans tab and pushes a second Home over the first, so the
/// tab is switched to in place. Only while Home is the page on top with
/// nothing pageless over it — a dialog, or a screen opened from Home with
/// `Navigator.push`, which the stack does not list: whatever covers Home is
/// left alone, and the caller navigates to the path as to any other route.
/// A Home that an earlier tap pushed over a page counts as Home too, so
/// repeated taps do not pile up Home pages.
bool showHomeTabForShortcut(StackRouter router, String routePath) {
  final tabName = _homeTabRouteName(routePath);
  if (tabName == null ||
      router.stackData.lastOrNull?.name != HomeRoute.name ||
      router.hasPagelessTopRoute) {
    return false;
  }
  final homeTabs = router.innerRouterOf<TabsRouter>(HomeRoute.name);
  if (homeTabs == null) return false;
  final tabIndex = homeTabs.stackData.indexWhere((tab) => tab.name == tabName);
  if (tabIndex < 0) return false;
  homeTabs.setActiveIndex(tabIndex);
  return true;
}
