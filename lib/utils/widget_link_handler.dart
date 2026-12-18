import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/services/onboarding_service.dart';

import 'app_deep_link.dart';
import 'home_tab_shortcuts.dart';

/// Acts on a widget tile's link or a regular link over a pageless route.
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
/// - A recipe link marked `source=widget` is resolved against the current
///   library before pushing, so a brew under it keeps running. A marked
///   link with no host does nothing, and one to a Home tab path is pushed —
///   not switched in place, as the shortcut would; the extension produces
///   neither.
///
/// The owner can change while the handler awaits — a link handed over as
/// the account is swapped out — so [isCurrent] is asked after every await:
/// a navigation that is no longer this account's ends where it stands.
///
/// [navigateToRoute] is started, not awaited: its future completes only
/// when the pushed page is popped, and the handler must not stay busy for
/// a page's whole life — a widget tap has to work while the pushed page is
/// still open. It is given [isCurrent] to ask after its own awaits.
/// Implementations handle and log their own failures, as the app state's
/// `_navigateToRoute` does.
Future<void> handleWidgetAppDeepLink(
  Uri uri, {
  required OnboardingService onboarding,
  required StackRouter router,
  required Future<RecipeDetailRoute?> Function(String id) resolveRecipe,
  required bool Function() isCurrent,
  required Future<void> Function(String routePath, bool Function() isCurrent)
  navigateToRoute,
}) async {
  // Follow the same path as an ordinary deep link, but push above the
  // protected route. Only widget links use the widget's recipe resolver.
  final regularPath = regularRecipeLinkPath(uri);
  if (regularPath != null) {
    unawaited(navigateToRoute(regularPath, isCurrent));
    return;
  }
  if (showOnboardingForShortcutLikeLink(onboarding, router)) return;
  final recipeLink = uri.host == 'recipes' && uri.pathSegments.length == 2;
  if (recipeLink) {
    final destination = await resolveRecipe(uri.pathSegments.last);
    if (!isCurrent()) return;
    if (destination != null) {
      unawaited(router.push(destination));
      return;
    }
  }
  if (isBrewTabAppDeepLink(uri) || recipeLink) {
    // Also true when the caller's right to navigate lapsed while the pages
    // above Home were closing: the launch then ends, nothing more navigated.
    if (await showHomeTabForShortcut(
      router,
      brewTabRoutePath,
      isCurrent: isCurrent,
    )) {
      return;
    }
    unawaited(navigateToRoute(brewTabRoutePath, isCurrent));
    return;
  }
  final path = hostFormAppDeepLinkPath(uri);
  if (path == null) return;
  unawaited(navigateToRoute(path, isCurrent));
}
