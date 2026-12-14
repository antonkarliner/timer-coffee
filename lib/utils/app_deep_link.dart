import 'package:coffee_timer/app_router.dart';
import 'package:coffee_timer/app_router.gr.dart';

/// Custom URL schemes the app registers (`timercoffee`, plus the legacy
/// `timercofee` typo on Android and the `app` scheme used in push payloads).
const appDeepLinkSchemes = {'timercoffee', 'timercofee', 'app'};

/// The host of the Brew tab link (`timercoffee://brew`). The tab is the
/// router's root path, so the host-form mapping sends it to `/`.
const brewTabDeepLinkHost = 'brew';

/// The route path the Brew tab link stands for — what
/// [hostFormAppDeepLinkPath] returns for it, and the path of the "Start
/// brewing" home-screen shortcut, which the link follows.
const brewTabRoutePath = '/';

/// Whether [uri] is an app-scheme link to the Brew tab (`timercoffee://brew`
/// and friends), the link every widget tile falls back to when what it
/// shows no longer exists. Only the host form counts: the root form
/// `timercoffee:///` is a different link that must keep today's behaviour.
/// The host is compared lower-cased, as `hostFormAppDeepLinkPath` compares
/// it, so `timercoffee://BREW` is the same link.
bool isBrewTabAppDeepLink(Uri uri) {
  if (!appDeepLinkSchemes.contains(uri.scheme.toLowerCase())) return false;
  return uri.host.toLowerCase() == brewTabDeepLinkHost;
}

/// Whether [uri] is an app-scheme link a widget tile opened: the widgets'
/// recipe links carry the query `source=widget`, because a widget's link
/// cannot be told from any other link with the same URL. Such a link gets
/// the home-screen shortcuts' onboarding gate; links from other apps and
/// from the web keep today's behaviour.
bool isWidgetSourceAppDeepLink(Uri uri) {
  if (!appDeepLinkSchemes.contains(uri.scheme.toLowerCase())) return false;
  return uri.queryParameters['source'] == 'widget';
}

/// The in-app route path for a custom-scheme link written with the page in
/// the host position, e.g. `timercoffee://taste-profile` → `/taste-profile`
/// and `timercoffee://beans/42?x=1` → `/beans/42?x=1`.
///
/// The router matches only `uri.path`, so without this a two-slash link
/// lands on Home. Returns null when nothing needs rewriting: other schemes,
/// links with no host (`timercoffee:///settings` already routes; the bare
/// `timercoffee://` auth callback must pass through untouched), or a host
/// that yields an empty path.
String? hostFormAppDeepLinkPath(Uri uri) {
  if (!appDeepLinkSchemes.contains(uri.scheme.toLowerCase())) return null;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return null;
  // The Brew tab is Home's root, not a page of its own: `timercoffee://brew`
  // maps to `/` and drops any query, which no other host-form link can
  // produce.
  if (host == brewTabDeepLinkHost) return '/';
  final path = '/$host${uri.path}';
  if (path == '/') return null;
  return uri.hasQuery ? '$path?${uri.query}' : path;
}

/// Whether [path] names a real page. The matcher resolves any unknown path
/// to Home's default tab (Brew Coffee), so that outcome counts as unknown;
/// `/hub` and `/beans` still count, as does every top-level route — and the
/// root itself, which the Brew tab link maps to on purpose.
bool isKnownAppRoute(AppRouter router, String path) {
  if (path == '/') return true;
  final matches = router.matcher.matchUri(
    Uri.parse(path),
    includePrefixMatches: false,
  );
  if (matches == null || matches.isEmpty) return false;
  if (matches.length != 1 || matches.first.name != HomeRoute.name) {
    return true;
  }
  return matches.first.children?.firstOrNull?.name != BrewingMethodsRoute.name;
}
