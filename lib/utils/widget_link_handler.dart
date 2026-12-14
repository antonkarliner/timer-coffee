import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/services/onboarding_service.dart';

import 'app_deep_link.dart';
import 'home_tab_shortcuts.dart';

/// Acts on a widget tile's link once the router can navigate (S08-16).
/// The app state hands this to its [WidgetLinkInbox] — see
/// `lib/widgets/widget_link_observer.dart` for why the link arrives here
/// instead of through the router's deep-link builder.
///
/// The home-screen shortcuts' rules:
///
/// - With onboarding incomplete, onboarding is pushed unless it is already
///   on top, nothing is completed, and nothing is navigated.
/// - The Brew tab link (`timercoffee://brew`) is the "Start brewing"
///   shortcut: back to the topmost Home with its Brew tab switched in
///   place, pages above Home closed the way Back closes them. When that is
///   not possible — a pageless route on top (a dialog, the preparation or
///   brewing screen), a page that refuses to close, a navigation in
///   flight — the path is navigated to as any other route, which opens a
///   second Home above what is there, so a brew in progress is never
///   dismissed.
/// - A recipe link marked `source=widget` is pushed on top of whatever is
///   there, through [navigateToRoute]; a push never unwinds the stack, so
///   a brew under it keeps running.
///
/// [navigateToRoute] is the app state's `_navigateToRoute`, which awaits
/// the deep-link onboarding gate before it pushes.
Future<void> handleWidgetAppDeepLink(
  Uri uri, {
  required OnboardingService onboarding,
  required StackRouter router,
  required Future<void> Function(String routePath) navigateToRoute,
}) async {
  if (showOnboardingForShortcutLikeLink(onboarding, router)) return;
  if (isBrewTabAppDeepLink(uri)) {
    if (await showHomeTabForShortcut(router, brewTabRoutePath)) return;
    await navigateToRoute(brewTabRoutePath);
    return;
  }
  final path = hostFormAppDeepLinkPath(uri);
  if (path == null) return;
  await navigateToRoute(path);
}
