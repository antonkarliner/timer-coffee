import 'dart:async';

import 'package:coffee_timer/utils/widget_link_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final uri = Uri.parse('timercoffee://brew');

  /// The links the inbox handed to the attached handler.
  final delivered = <Uri>[];

  /// Ends the short drop window a handled link leaves open, so a further
  /// delivery is handled rather than dropped — and no timer is left
  /// pending when the test ends.
  Future<void> endOfWindow(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 350));

  setUp(delivered.clear);

  Future<void> handler(Uri link) async {
    delivered.add(link);
  }

  testWidgets('a link with nobody to handle it is held, then delivered once',
      (tester) async {
    final inbox = WidgetLinkInbox();
    inbox.deliver(uri);
    expect(delivered, isEmpty, reason: 'no handler is attached yet');

    inbox.attach(handler);
    inbox.routerReady();
    expect(delivered, [uri], reason: 'the held link is handed over');
    await endOfWindow(tester);
  });

  testWidgets('a link with the router not ready yet is held', (tester) async {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    inbox.deliver(uri);
    expect(delivered, isEmpty, reason: 'the handler has no router to use yet');

    inbox.routerReady();
    expect(delivered, [uri]);
    await endOfWindow(tester);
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
    await endOfWindow(tester);

    expect(delivered, [uri], reason: 'two quick taps must not push two pages');
  });

  testWidgets('a detach holds links until the next attach hands them over',
      (tester) async {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    inbox.routerReady();
    inbox.deliver(uri);
    await endOfWindow(tester);
    expect(delivered, [uri]);

    inbox.detach(handler);
    final second = Uri.parse('timercoffee://brew?x=1');
    inbox.deliver(second);
    expect(delivered, [uri], reason: 'detached: the link is held');

    inbox.attach(handler);
    inbox.deliver(second);
    expect(delivered, [uri], reason: 'attaching resets the ready signal');
    inbox.routerReady();
    expect(
      delivered,
      [uri, second],
      reason: 'delivered once, by the new handler',
    );
    await endOfWindow(tester);
  });

  testWidgets('a held link does not cross a detach', (tester) async {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    // Held before the detach: the router is not ready yet.
    inbox.deliver(uri);
    expect(delivered, isEmpty);

    // The account app goes away — its held link goes with it. A link
    // tapped during one account's load must not be pushed into the next
    // account's library.
    inbox.detach(handler);
    inbox.attach(handler);
    inbox.routerReady();
    expect(delivered, isEmpty, reason: 'the held link was cleared');

    final second = Uri.parse('timercoffee://brew?x=1');
    inbox.deliver(second);
    expect(delivered, [second], reason: 'the inbox still works');
    await endOfWindow(tester);
  });

  testWidgets('detaching a handler that is no longer attached removes nothing',
      (tester) async {
    final inbox = WidgetLinkInbox();
    Future<void> firstHandler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(firstHandler);
    // When the partition shell swaps the account app out, the old handler
    // detaches before the next state attaches; should the order ever be
    // the other way around, a stale handler must not remove the current
    // one.
    Future<void> newHandler(Uri link) async {
      delivered.add(link);
    }

    inbox.attach(newHandler);
    inbox.detach(firstHandler);
    inbox.routerReady();
    inbox.deliver(uri);
    await endOfWindow(tester);

    expect(delivered, [uri], reason: 'the new handler is still attached');
  });
}
