import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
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
/// anyway unless [stillWaiting] is supplied. Native launch queues must wait
/// for a real navigator, but stop polling if the account tree is disposed.
void whenRouterHasNavigator(
  StackRouter router,
  VoidCallback action, {
  int framesLeft = _navigatorWaitFrames,
  bool Function()? stillWaiting,
}) {
  if (stillWaiting?.call() == false) return;
  if (router.navigatorKey.currentState != null ||
      (framesLeft == 0 && stillWaiting == null)) {
    action();
    return;
  }
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => whenRouterHasNavigator(
      router,
      action,
      framesLeft: framesLeft > 0 ? framesLeft - 1 : 0,
      stillWaiting: stillWaiting,
    ),
  );
  // After the initial budget, just observe the next natural frame (when
  // AutoRoute mounts its navigator). Avoid spinning during slow startup.
  if (framesLeft > 0) WidgetsBinding.instance.ensureVisualUpdate();
}

/// The onboarding gate every home-screen launch goes through: a launcher
/// shortcut, and — from the widgets (S08-16) — a widget tile's link. While
/// onboarding is incomplete, onboarding is pushed unless it is already on
/// top, nothing is completed, and the caller must not navigate. Returns
/// whether the gate handled the launch.
///
/// A shortcut is hidden until onboarding is complete; a widget tile cannot
/// be hidden, so its tap is gated here instead. Should an entry on the
/// launcher left by an older build still be tapped, it ends the same way:
/// completing onboarding is the user's step, not a side effect of a launch
/// from outside.
bool showOnboardingForShortcutLikeLink(
  OnboardingService onboarding,
  StackRouter router,
) {
  if (onboarding.onboardingComplete) return false;
  final topRoute = router.stackData.lastOrNull?.name;
  if (topRoute != OnboardingRoute.name) {
    unawaited(router.push(const OnboardingRoute()));
  }
  return true;
}

/// Reports whether the launch is handled, so that the caller must not
/// navigate. It is when the tab that [routePath] stands for is showing.
/// Navigating to the path would not do: the router matches `/beans` to Home
/// with its Beans tab and pushes a second Home over the first, so the tab is
/// switched in place.
///
/// It is also when the page on top closed nothing: the tap ends the way Back
/// ends there, with nothing more closed and nothing opened over it. In the
/// app that is a form refusing to leave unsaved changes behind, which opens
/// its own dialog.
///
/// It is not when a pageless route is on top — a dialog, or a screen opened
/// with `Navigator.push`, which the stack does not list: the preparation or
/// brewing screen — whether it was on top to begin with or a pop uncovered
/// it, as closing the recipe page that Pulse opened over itself uncovers
/// Pulse. Nor is it when a pop changed the stack in any other way than by
/// closing the page above the topmost Home: the Navigator can still be
/// missing a page pushed in the same turn, and the pop can then hit one this
/// launch did not mean to close. In both cases the caller navigates to the
/// path as to any other route, which opens a second Home above what is
/// there, so a brew in progress is never dismissed.
///
/// The pages above the topmost Home (a recipe, Support, a form) are closed
/// first, the way the Back button closes them: `Navigator.maybePop`, one at
/// a time. Nothing is opened over a page that refuses: Flutter would put
/// the pushed Home above the dialog the refusal had raised, until Back. A
/// Home that an earlier tap pushed over a page counts as the topmost Home:
/// only pages above it are closed, nothing below it — a brewing flow may
/// sit under it.
///
/// [isCurrent] belongs to a caller whose right to navigate can lapse while
/// this awaits — an account that is being swapped out. Asked after every
/// await and before the tab is switched; once it says no, the launch ends
/// as a refusal ends it: true is returned and nothing more is navigated.
Future<bool> showHomeTabForShortcut(
  StackRouter router,
  String routePath, {
  bool Function()? isCurrent,
}) async {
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
    // The Navigator has not built a page the router already lists, a push
    // in the same turn: nothing above Home is there to close yet.
    if (!navigator.canPop()) return false;
    await navigator.maybePop();
    if (isCurrent != null && !isCurrent()) return true;
    // The loop counted the router's pages but popped the Navigator's actual
    // top route, and a page can have been pushed in the same turn, before
    // the Navigator built it — a navigation in flight. Read what the pop
    // did off the router's stack: anything but exactly one page gone with
    // the topmost Home still where it was is not the pop this loop asked
    // for, and the caller navigates as to any other route.
    final lengthAfter = router.stackData.length;
    if (lengthAfter == lengthBefore) {
      // A page that refuses (`PopScope(canPop: false)`) pops nothing and
      // has raised its own dialog where it has one, as the app's forms do.
      // The launch ends here like Back's: a Home pushed now would cover
      // that dialog until Back.
      return true;
    }
    if (lengthAfter != lengthBefore - 1 ||
        router.stackData[homeIndex].name != HomeRoute.name) {
      return false;
    }
  }
  // Closing the last page above Home can itself uncover a pageless route —
  // Pulse under the recipe page it opened — which must not be dismissed or
  // switched underneath.
  if (router.hasPagelessTopRoute) return false;
  final homeTabs = router.innerRouterOf<TabsRouter>(HomeRoute.name);
  if (homeTabs == null) return false;
  final tabIndex = homeTabs.stackData.indexWhere((tab) => tab.name == tabName);
  if (tabIndex < 0) return false;
  if (isCurrent != null && !isCurrent()) return true;
  homeTabs.setActiveIndex(tabIndex);
  return true;
}
