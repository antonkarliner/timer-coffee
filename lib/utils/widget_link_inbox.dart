import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app_logger.dart';

/// Holds the widget links that arrive before anybody can act on them, and
/// hands them over once one can.
///
/// A widget tap reaches Dart by one of two roads. Before the app's first
/// frame, through iOS: the engine delivers an opened URL only once a frame
/// exists and gives up after three seconds, so iOS keeps the link and
/// `main` takes it (`takeNativeWidgetLink`). After it, through Flutter's
/// route message, which is what a tap arrives as.
///
/// At a cold start that frame comes long before the account router can
/// navigate, and a warm tap would otherwise reach auto_route, which closes
/// every pageless route on top before it hands a link to the deep-link
/// builder. The [WidgetLinkObserver] above every root the startup builds
/// puts the widgets' links — the Brew tab link and links marked
/// `source=widget` — in here instead, and the account state attaches its
/// handler and signals when its router can navigate.
class WidgetLinkInbox {
  Future<void> Function(Uri uri)? _handler;
  bool _routerReady = false;

  // Keep track even when a link has pushed a page above the timer.
  // Checking only the current route would let the next link unwind it.
  var _pageless = <Route<dynamic>>{};
  bool get hasPagelessRoute => _pageless.any((route) => route.isActive);

  NavigatorObserver observeRoutes() => _PagelessObserver(_pageless);

  /// Changes with every attachment: the handler above is a method tear-off,
  /// and the next account state's tear-off can equal the last one's, so
  /// handling is tied to an attachment of its own, not to the callback.
  Object? _attachment;

  /// The attachment whose link is being handled, or whose handling has just
  /// ended: while it is set a further link is dropped (see [_handle]), and
  /// only the attachment that made the inbox busy ends it.
  Object? _busyFor;
  Timer? _window;
  Uri? _held;
  int _generation = 0;

  /// The current attachment's token: a new one at every [attach], none after
  /// [detach] or [retire]. A handler keeps the token it was attached under
  /// and can tell, after an await, whether it is still the current one —
  /// the owner may have changed meanwhile.
  Object? get attachment => _attachment;

  /// Changes at every [retire]: work begun for one owner's inbox, such as a
  /// link iOS is handing over, can tell that the owner changed meanwhile.
  int get generation => _generation;

  /// Puts [uri] in the inbox. A link that arrives while another tap's
  /// navigation is still starting is dropped, so two taps in one turn do
  /// not push two pages; the drop lasts only the short window after the
  /// handler returned (see [_handle]), and ends with its attachment.
  /// Anything earlier — no handler
  /// attached yet, or the router not ready — is held until it can be
  /// handled; the newest tap replaces an older held one.
  void deliver(Uri uri) {
    if (_busyFor != null) return;
    if (!_routerReady || _handler == null) {
      _held = uri;
      return;
    }
    unawaited(_handle(uri));
  }

  /// Attaches the handler that receives the links. Attaching resets the
  /// router-ready signal: the handler attaches before its router exists,
  /// and must signal [routerReady] once that router can navigate.
  void attach(Future<void> Function(Uri uri) handler) {
    _handler = handler;
    _pageless = {};
    _routerReady = false;
    // A new attachment starts clean: whatever the previous one was in the
    // middle of — a handling, its drop window — is not this one's.
    _attachment = Object();
    _window?.cancel();
    _window = null;
    _busyFor = null;
  }

  /// Removes [handler], clearing a link held for it — a link tapped during
  /// one account's load must not be pushed into the next account's
  /// library. A link delivered while nobody is attached is held, and is
  /// handed over once a handler attaches and its router is ready.
  ///
  /// Takes the handler to remove, and only removes the handler that is
  /// still attached. When the partition shell swaps the account app out it
  /// detaches before the next state attaches; should the order ever be the
  /// other way around — or two handlers race — a stale handler must not
  /// remove the current one. A link delivered in between is held.
  ///
  /// The drop window goes with the handler: a tap that arrives before the
  /// next attachment is for whoever attaches next.
  void detach(Future<void> Function(Uri uri) handler) {
    if (_handler != handler) return;
    _clear();
  }

  /// Ends the current attachment now, whoever it is, and drops a held link.
  /// The account shell calls this when the owner changes: the leaving
  /// state's handler stays attached until its state is disposed, and a tap
  /// in that time must not run on the leaving router; a link tapped while
  /// the leaving owner's library was still loading has no detach to clear
  /// it, and must not be pushed into the next owner's library. The leaving
  /// state's later [detach] then finds nothing of its own and leaves an
  /// incoming tap alone.
  void retire() {
    _generation++;
    _clear();
  }

  void _clear() {
    _handler = null;
    _pageless = {};
    _routerReady = false;
    _held = null;
    _attachment = null;
    _window?.cancel();
    _window = null;
    _busyFor = null;
  }

  /// Signals that the attached handler's router can navigate; hands a held
  /// link over.
  void routerReady() {
    _routerReady = true;
    final held = _held;
    if (held == null) return;
    _held = null;
    deliver(held);
  }

  Future<void> _handle(Uri uri) async {
    final handler = _handler;
    final attachment = _attachment;
    if (handler == null || attachment == null) return;
    _busyFor = attachment;
    try {
      await handler(uri);
    } catch (error, stackTrace) {
      AppLogger.warning(
        'Could not handle a widget link',
        errorObject: error,
        stackTrace: stackTrace,
      );
    } finally {
      _endHandling(attachment);
    }
  }

  /// Ends the handling of [attachment] with its short drop window: the
  /// handler ends
  /// with its own work — the gate, the shortcut's pops, the push being
  /// issued — and does not wait for the pushed page's life, so the drop
  /// survives a moment after it returned and two deliveries in one turn
  /// still give one push. A timer, not a frame: nothing schedules frames
  /// while the app is hidden or paused, and a drop must not last until the
  /// first frame after resume. Another attachment has taken over since —
  /// this one was detached — then it is not this one's to end.
  void _endHandling(Object attachment) {
    if (_busyFor != attachment) return;
    _window = Timer(const Duration(milliseconds: 300), () {
      if (_busyFor == attachment) {
        _busyFor = null;
        _window = null;
      }
    });
  }
}

class _PagelessObserver extends NavigatorObserver {
  _PagelessObserver(this.routes);

  final Set<Route<dynamic>> routes;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    routes.removeWhere((route) => !route.isActive);
    if (topRoute.settings is! Page) routes.add(topRoute);
  }
}
