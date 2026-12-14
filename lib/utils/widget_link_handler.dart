import 'dart:async';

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
///   brewing screen), a navigation in flight — the path is navigated to as
///   any other route, which opens a second Home above what is there, so a
///   brew in progress is never dismissed. A page above Home that refuses
///   to close (`PopScope(canPop: false)`) ends the launch as Back would:
///   nothing is opened over the dialog the refusal raised.
/// - A recipe link marked `source=widget` is pushed on top of whatever is
///   there, through [navigateToRoute]; a push never unwinds the stack, so
///   a brew under it keeps running. A marked link with no host is consumed
///   and does nothing, and a marked link to a Home tab path is pushed —
///   not switched in place, as the shortcut would; the extension produces
///   neither.
///
/// [navigateToRoute] is started, not awaited: its future completes only
/// when the pushed page is popped, and the handler must not stay busy for
/// a page's whole life — a widget tap has to work while the pushed page is
/// still open. Implementations handle and log their own failures, as the
/// app state's `_navigateToRoute` does.
Future<void> handleWidgetAppDeepLink(
  Uri uri, {
  required OnboardingService onboarding,
  required StackRouter router,
  required Future<void> Function(String routePath) navigateToRoute,
}) async {
  if (showOnboardingForShortcutLikeLink(onboarding, router)) return;
  if (isBrewTabAppDeepLink(uri)) {
    if (await showHomeTabForShortcut(router, brewTabRoutePath)) return;
    unawaited(navigateToRoute(brewTabRoutePath));
    return;
  }
  final path = hostFormAppDeepLinkPath(uri);
  if (path == null) return;
  unawaited(navigateToRoute(path));
}
