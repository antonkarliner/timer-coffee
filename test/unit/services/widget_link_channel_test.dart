import 'dart:async';

import 'package:coffee_timer/services/widget_link_channel.dart';
import 'package:coffee_timer/utils/widget_link_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

/// The widget link iOS keeps until Dart's first frame (S08-16): taken once
/// that frame is away, and handed to the inbox — the one road it has.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final uri = Uri.parse('timercoffee://recipes/v60/recipe-1?source=widget');

  /// An attached inbox with a ready router, and the links its handler got.
  (WidgetLinkInbox, List<Uri>) readyInbox() {
    final inbox = WidgetLinkInbox();
    final delivered = <Uri>[];
    inbox.attach((link) async => delivered.add(link));
    inbox.routerReady();
    return (inbox, delivered);
  }

  testWidgets('the kept link goes to the inbox once the first frame is away', (
    tester,
  ) async {
    final (inbox, delivered) = readyInbox();
    final frame = Completer<void>();
    var taken = 0;

    final taking = takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: frame.future,
      take: () async {
        taken++;
        return uri;
      },
    );
    // Nothing before the first frame is rasterized: until then the engine
    // would drop a tap, which is why iOS keeps it.
    await tester.pump();
    expect(taken, 0);

    frame.complete();
    await tester.pump();
    await taking;

    expect(taken, 1);
    expect(delivered, [uri]);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('the kept link waits in the inbox for a router that can act', (
    tester,
  ) async {
    final inbox = WidgetLinkInbox();
    final delivered = <Uri>[];
    await takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: Future<void>.value(),
      take: () async => uri,
    );
    expect(delivered, isEmpty, reason: 'nobody is attached yet');

    inbox.attach((link) async => delivered.add(link));
    expect(delivered, isEmpty, reason: 'attached, its router not ready');
    inbox.routerReady();
    expect(delivered, [uri]);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('nothing kept leaves the inbox alone', (tester) async {
    final (inbox, delivered) = readyInbox();

    await takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: Future<void>.value(),
      take: () async => null,
    );

    expect(delivered, isEmpty);
  });

  testWidgets('a link whose owner changed while it was taken is not handed '
      'over', (tester) async {
    final (inbox, delivered) = readyInbox();
    final reply = Completer<Uri?>();
    final taking = takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: Future<void>.value(),
      take: () => reply.future,
    );
    await tester.pump();

    // The owner changes while the link is still on its way from iOS: the
    // tap was made while that owner's library was loading.
    inbox.retire();
    reply.complete(uri);
    await taking;

    // The incoming owner attaches: the link is not theirs to open.
    inbox.attach((link) async => delivered.add(link));
    inbox.routerReady();
    expect(delivered, isEmpty);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('a link tapped after an owner change goes to the incoming '
      'owner', (tester) async {
    final inbox = WidgetLinkInbox();
    final delivered = <Uri>[];
    final frame = Completer<void>();
    final taking = takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: frame.future,
      take: () async => uri,
    );

    // The owner changes while the splash is still up. What iOS kept for the
    // leaving owner went with it, so a link the take finds was tapped after
    // the change.
    inbox.retire();
    frame.complete();
    await tester.pump();
    await taking;

    inbox.attach((link) async => delivered.add(link));
    inbox.routerReady();
    expect(delivered, [uri]);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('a take that fails closes the buffer all the same', (
    tester,
  ) async {
    final (inbox, delivered) = readyInbox();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(widgetMethodChannel, (call) async {
      methods.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(widgetMethodChannel, null));

    // Left open, the buffer would keep every later tap and deliver none.
    await takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: Future<void>.value(),
      take: () async => throw StateError('the channel is gone'),
    );

    expect(methods, ['takePendingWidgetLink']);
    expect(delivered, isEmpty);
  });

  test('clearNativeWidgetLink asks iOS to drop the kept link', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(widgetMethodChannel, (call) async {
      methods.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(widgetMethodChannel, null));

    await clearNativeWidgetLink();

    expect(methods, ['clearPendingWidgetLink']);
  });

  test('clearNativeWidgetLink is nothing without a native side', () async {
    // No handler is registered for the channel under flutter_test: the
    // future main starts unawaited never fails.
    await clearNativeWidgetLink();
  });

  test('takePendingWidgetLink is null without a native side', () async {
    // No handler is registered for the channel under flutter_test.
    expect(await takePendingWidgetLink(), isNull);
  });

  testWidgets('takePendingWidgetLink reads the channel and parses the link', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var asked = 0;
    messenger.setMockMethodCallHandler(widgetMethodChannel, (call) async {
      if (call.method != 'takePendingWidgetLink') return null;
      asked++;
      return asked == 1 ? uri.toString() : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(widgetMethodChannel, null));

    expect(await takePendingWidgetLink(), uri);
    expect(await takePendingWidgetLink(), isNull, reason: 'cleared natively');
  });

  testWidgets('a reply that is no link is nothing to deliver', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final replies = <Object?>[42, ':'];
    messenger.setMockMethodCallHandler(widgetMethodChannel, (call) async {
      return replies.isEmpty ? null : replies.removeAt(0);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(widgetMethodChannel, null));

    // Another type, then a string that is no URI: neither throws, and the
    // future `main` starts unawaited never fails.
    expect(await takePendingWidgetLink(), isNull);
    expect(await takePendingWidgetLink(), isNull);
  });
}
