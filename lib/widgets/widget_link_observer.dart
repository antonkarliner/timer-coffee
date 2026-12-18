import 'package:flutter/widgets.dart';

import '../utils/app_deep_link.dart';
import '../utils/widget_link_inbox.dart';

/// Consumes links that must be pushed before the router can unwind the stack.
///
/// `auto_route`'s warm-link path closes every pageless route on top — a
/// dialog, the brewing screen — before its deep-link builder runs, and at
/// a cold start the link can arrive before a router exists. This widget is
/// the root of what the account shell builds, so it exists from the first
/// frame, above the loading app and above the account app, and is asked
/// before the router's own observer. The Brew tab link
/// (`timercoffee://brew`, from any source — the tab it stands for is worth
/// opening from wherever it was tapped) and any app-scheme link marked
/// `source=widget` go into the [inbox]. Regular recipe links also go there
/// while a pageless route needs protecting, even under a previous link.
class WidgetLinkObserver extends StatefulWidget {
  const WidgetLinkObserver({super.key, required this.inbox, required this.child});

  final WidgetLinkInbox inbox;
  final Widget child;

  @override
  State<WidgetLinkObserver> createState() => _WidgetLinkObserverState();
}

class _WidgetLinkObserverState extends State<WidgetLinkObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // Before the child Router mounts, so this observer is asked first.
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final uri = routeInformation.uri;
    if (isBrewTabAppDeepLink(uri) ||
        isWidgetSourceAppDeepLink(uri) ||
        (widget.inbox.hasPagelessRoute && regularRecipeLinkPath(uri) != null)) {
      widget.inbox.deliver(uri);
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
