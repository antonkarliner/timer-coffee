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
/// tab is switched to in place.
///
/// The pages above the topmost Home (a recipe, Support, a form) are closed
/// first, the way the Back button closes them: `Navigator.maybePop`, one at
/// a time, so a page that refuses to close (unsaved changes) stops the
/// closing. So does a pageless route over the top — a dialog, or a screen
/// opened with `Navigator.push`, which the stack does not list: the
/// preparation or brewing screen. A brew in progress is never dismissed.
/// When the closing stops, the caller navigates to the path as to any other
/// route. A Home that an earlier tap pushed over a page counts as the
/// topmost Home: only pages above it are closed, nothing below it — a
/// brewing flow may sit under it.
Future<bool> showHomeTabForShortcut(
  StackRouter router,
  String routePath,
) async {
  final tabName = _homeTabRouteName(routePath);
  if (tabName == null) return false;
  final homeIndex = router.stackData.lastIndexWhere(
    (e) => e.name == HomeRoute.name,
  );
  if (homeIndex < 0 || router.hasPagelessTopRoute) return false;
  final navigator = router.navigatorKey.currentState;
  if (navigator == null) return false;
  final pagesAboveHome = router.stackData.length - homeIndex - 1;
  for (var left = pagesAboveHome; left > 0; left--) {
    // Checked on every turn: closing a page can uncover a pageless route —
    // the brewing screen under a recipe, say — which must not be dismissed.
    if (router.hasPagelessTopRoute) return false;
    final lengthBefore = router.stackData.length;
    await navigator.maybePop();
    // A page that refuses (`PopScope(canPop: false)`) reports handled but
    // pops nothing; stop rather than fall through to the tab switch.
    if (router.stackData.length >= lengthBefore) return false;
  }
  final homeTabs = router.innerRouterOf<TabsRouter>(HomeRoute.name);
  if (homeTabs == null) return false;
  final tabIndex = homeTabs.stackData.indexWhere((tab) => tab.name == tabName);
  if (tabIndex < 0) return false;
  homeTabs.setActiveIndex(tabIndex);
  return true;
}
