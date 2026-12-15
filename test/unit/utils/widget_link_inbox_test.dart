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

  testWidgets('a tap right after a detach is held, not dropped', (
    tester,
  ) async {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    inbox.routerReady();
    inbox.deliver(uri);
    // Let the handling finish and arm its drop window before the detach.
    await tester.pump();
    expect(delivered, [uri]);
    await tester.pump(const Duration(milliseconds: 200));

    // The account app goes away inside the window; nothing is attached.
    inbox.detach(handler);
    final second = Uri.parse('timercoffee://brew?x=1');
    inbox.deliver(second);

    inbox.attach(handler);
    inbox.routerReady();
    expect(
      delivered,
      [uri, second],
      reason: 'the window went with the detached handler; the tap was held',
    );
    await tester.pump();

    // The first handling's window, had the detach not cancelled it, would
    // end now and let a further tap through. The new attachment is inside
    // its own window, which is closed.
    await tester.pump(const Duration(milliseconds: 150));
    inbox.deliver(Uri.parse('timercoffee://brew?x=3'));
    expect(delivered, [uri, second]);
    await endOfWindow(tester);
  });

  testWidgets('a detached handler that ends later opens no drop window', (
    tester,
  ) async {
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

    // Detached while still handling; the next attachment handles its own
    // link, and its own window ends.
    inbox.detach(slowHandler);
    inbox.attach(handler);
    inbox.routerReady();
    final second = Uri.parse('timercoffee://brew?x=1');
    inbox.deliver(second);
    expect(delivered, [uri, second]);
    await endOfWindow(tester);

    // Only now does the old handler finish: the drop is not its to restart.
    release.complete();
    await tester.pump();
    final third = Uri.parse('timercoffee://brew?x=3');
    inbox.deliver(third);
    expect(delivered, [uri, second, third]);
    await endOfWindow(tester);
  });

  testWidgets('retire ends the attachment and drops the held link', (
    tester,
  ) async {
    final inbox = WidgetLinkInbox();
    inbox.attach(handler);
    // Tapped while an owner's library is still loading: held.
    inbox.deliver(uri);
    expect(delivered, isEmpty);

    // The owner changes: the account shell retires the attachment at once,
    // before the leaving state is disposed.
    inbox.retire();
    // The tap that follows belongs to the incoming owner, which has no
    // handler attached yet: held.
    final second = Uri.parse('timercoffee://brew?x=1');
    inbox.deliver(second);

    // The leaving state is disposed later; its detach must leave the
    // incoming tap alone.
    inbox.detach(handler);
    inbox.attach(handler);
    inbox.routerReady();
    expect(delivered, [second]);
    await endOfWindow(tester);
  });

  testWidgets('retire also ends a handling still in flight', (tester) async {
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

    // The owner changes while the leaving handler is still running: the
    // next attachment is not held out by it.
    inbox.retire();
    release.complete();
    await tester.pump();
    inbox.attach(handler);
    inbox.routerReady();
    inbox.deliver(uri);
    expect(delivered, [uri, uri]);
    await endOfWindow(tester);
  });

  testWidgets('an attachment can tell whether it is still the current one', (
    tester,
  ) async {
    final inbox = WidgetLinkInbox();
    expect(inbox.attachment, isNull, reason: 'nobody is attached');

    inbox.attach(handler);
    final first = inbox.attachment;
    expect(first, isNotNull);

    // The owner changes: not current from that moment.
    inbox.retire();
    expect(inbox.attachment, isNot(first));

    // Another state attaches with the same callback — two account states'
    // tear-offs can be equal: a new token, not the old one.
    inbox.attach(handler);
    final second = inbox.attachment;
    expect(second, isNot(first));
    inbox.detach(handler);
    expect(inbox.attachment, isNull);
    await endOfWindow(tester);
  });

  test('the generation changes at a retire, and only then', () {
    final inbox = WidgetLinkInbox();
    final start = inbox.generation;
    inbox.attach(handler);
    inbox.routerReady();
    inbox.detach(handler);
    expect(inbox.generation, start,
        reason: 'an attachment going is not an owner change');

    inbox.retire();
    expect(inbox.generation, start + 1);
    inbox.retire();
    expect(inbox.generation, start + 2);
  });
}
