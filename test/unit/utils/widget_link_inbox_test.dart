import 'dart:async';

import 'package:coffee_timer/utils/widget_link_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final uri = Uri.parse('timercoffee://brew');

  /// The links the inbox handed to the attached handler.
  final delivered = <Uri>[];

  Future<void> handler(Uri link) async {
    delivered.add(link);
  }

  setUp(delivered.clear);

  test('a link with nobody to handle it is held, then delivered once', () {
    final inbox = WidgetLinkInbox();
    inbox.deliver(uri);
    expect(delivered, isEmpty, reason: 'no handler is attached yet');

    inbox.attach(handler);
    inbox.routerReady();
    expect(delivered, [uri], reason: 'the held link is handed over');
  });

  test('a link with the router not ready yet is held', () {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    inbox.deliver(uri);
    expect(delivered, isEmpty, reason: 'the handler has no router to use yet');

    inbox.routerReady();
    expect(delivered, [uri]);
  });

  test('a link that arrives while another is still handled is dropped', () async {
    final inbox = WidgetLinkInbox();
    final entered = Completer<void>();
    final release = Completer<void>();
    Future<void> slowHandler(Uri link) async {
      delivered.add(link);
      entered.complete();
      await release.future;
    }

    inbox.attach(slowHandler);
    inbox.routerReady();
    inbox.deliver(uri);
    await entered.future;

    inbox.deliver(
      Uri.parse('timercoffee://recipes/v60/recipe-1?source=widget'),
    );
    release.complete();
    await Future<void>.delayed(Duration.zero);

    expect(delivered, [uri], reason: 'two quick taps must not push two pages');
  });

  test('a detach holds links until the next attach hands them over', () async {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    inbox.routerReady();
    inbox.deliver(uri);
    await Future<void>.delayed(Duration.zero);
    expect(delivered, [uri]);

    inbox.detach(handler);
    final second = Uri.parse('timercoffee://brew?x=1');
    inbox.deliver(second);
    expect(delivered, [uri], reason: 'detached: the link is held');

    inbox.attach(handler);
    inbox.deliver(second);
    expect(delivered, [uri], reason: 'attaching resets the ready signal');
    inbox.routerReady();
    await Future<void>.delayed(Duration.zero);
    expect(delivered, [uri, second], reason: 'delivered once, by the new handler');
  });

  test('detaching a handler that is no longer attached removes nothing', () async {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    // An account switch mounts the new state before it unmounts the old
    // one: the new attach happens first.
    Future<void> newHandler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(newHandler);
    inbox.detach(handler);
    inbox.routerReady();
    inbox.deliver(uri);
    await Future<void>.delayed(Duration.zero);

    expect(delivered, [uri], reason: 'the new handler is still attached');
  });
}
