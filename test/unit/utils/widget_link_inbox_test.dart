import 'dart:async';

import 'package:coffee_timer/utils/widget_link_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final uri = Uri.parse('timercoffee://brew');

  /// The links the inbox handed to the attached handler.
  final delivered = <Uri>[];

  setUp(delivered.clear);

  testWidgets('a link with nobody to handle it is held, then delivered once',
      (tester) async {
    final inbox = WidgetLinkInbox();
    inbox.deliver(uri);
    expect(delivered, isEmpty, reason: 'no handler is attached yet');

    Future<void> handler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(handler);
    inbox.routerReady();
    expect(delivered, [uri], reason: 'the held link is handed over');
  });

  testWidgets('a link with the router not ready yet is held', (tester) async {
    final inbox = WidgetLinkInbox();
    Future<void> handler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(handler);
    inbox.deliver(uri);
    expect(delivered, isEmpty, reason: 'the handler has no router to use yet');

    inbox.routerReady();
    expect(delivered, [uri]);
  });

  testWidgets('a link that arrives while another is still handled is dropped',
      (tester) async {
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
    await tester.pump();

    expect(delivered, [uri], reason: 'two quick taps must not push two pages');
  });

  testWidgets('a detach holds links until the next attach hands them over',
      (tester) async {
    final inbox = WidgetLinkInbox();
    Future<void> handler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(handler);
    inbox.routerReady();
    inbox.deliver(uri);
    // Let the handler finish, and its one-frame drop window end with it.
    await tester.pump();
    await tester.pump();
    expect(delivered, [uri]);

    inbox.detach(handler);
    final second = Uri.parse('timercoffee://brew?x=1');
    inbox.deliver(second);
    expect(delivered, [uri], reason: 'detached: the link is held');

    inbox.attach(handler);
    inbox.deliver(second);
    expect(delivered, [uri], reason: 'attaching resets the ready signal');
    inbox.routerReady();
    await tester.pump();
    expect(
      delivered,
      [uri, second],
      reason: 'delivered once, by the new handler',
    );
  });

  testWidgets('detaching a handler that is no longer attached removes nothing',
      (tester) async {
    final inbox = WidgetLinkInbox();
    Future<void> firstHandler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(firstHandler);
    // An account switch mounts the new state before it unmounts the old
    // one: the new attach happens first.
    Future<void> newHandler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(newHandler);
    // The old state's dispose now removes ITS handler — which is no longer
    // the attached one, and must not detach the new one.
    inbox.detach(firstHandler);
    inbox.routerReady();
    inbox.deliver(uri);
    await tester.pump();

    expect(delivered, [uri], reason: 'the new handler is still attached');
  });
}
