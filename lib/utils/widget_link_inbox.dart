import 'dart:async';

import 'app_logger.dart';

/// Holds the widget links that arrive before anybody can act on them, and
/// hands them over once one can.
///
/// The platform delivers a widget tap as a push-route message at the first
/// frame of the app — at a cold start that frame is the loading app, long
/// before the account router exists, and a warm tap would otherwise reach
/// auto_route, which closes every pageless route on top before it hands a
/// link to the deep-link builder. The [WidgetLinkObserver] above both apps
/// puts the widgets' links — the Brew tab link and links marked
/// `source=widget` — in here instead, and the account state attaches its
/// handler and signals when its router can navigate.
class WidgetLinkInbox {
  Future<void> Function(Uri uri)? _handler;
  bool _routerReady = false;
  bool _handling = false;
  Uri? _held;
  Timer? _handlingWindow;

  /// Puts [uri] in the inbox. A link that arrives while another tap's
  /// navigation is still starting is dropped, so two deliveries of one tap
  /// never push two pages; the drop lasts only the short window after the
  /// handler returned (see [_handle]). Anything earlier — no handler
  /// attached yet, or the router not ready — is held until it can be
  /// handled; the newest tap replaces an older held one.
  void deliver(Uri uri) {
    if (_handling) return;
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
    _routerReady = false;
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
  void detach(Future<void> Function(Uri uri) handler) {
    if (_handler != handler) return;
    _handler = null;
    _routerReady = false;
    _held = null;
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
    if (handler == null) return;
    _handling = true;
    _handlingWindow?.cancel();
    try {
      await handler(uri);
    } catch (error, stackTrace) {
      AppLogger.warning(
        'Could not handle a widget link',
        errorObject: error,
        stackTrace: stackTrace,
      );
    } finally {
      // The handler ends with its own work — the gate, the shortcut's pops,
      // the push being issued — and does not wait for the pushed page's
      // life. The drop survives a short window after it returned, so two
      // deliveries in one turn still give one push. A timer, not a frame:
      // nothing schedules frames while the app is hidden or paused, and a
      // drop must not last until the first frame after resume.
      _handlingWindow?.cancel();
      _handlingWindow = Timer(const Duration(milliseconds: 300), () {
        _handling = false;
        _handlingWindow = null;
      });
    }
  }
}
