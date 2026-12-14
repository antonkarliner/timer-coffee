import 'dart:async';

import 'package:coffee_timer/services/widget_link_channel.dart';
import 'package:coffee_timer/utils/widget_link_inbox.dart';
import 'package:flutter_test/flutter_test.dart';

/// The widget link iOS keeps for a cold start (S08-16): taken once the first
/// frame is away, delivered only when Flutter's own hand-over never came.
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

  testWidgets('a kept link goes to the inbox when Flutter delivered nothing', (
    tester,
  ) async {
    final (inbox, delivered) = readyInbox();
    final frame = Completer<void>();
    var taken = 0;

    final taking = takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: frame.future,
      pause: () async {},
      take: () async {
        taken++;
        return uri;
      },
    );
    // Nothing before the first frame is away.
    await tester.pump();
    expect(taken, 0);

    frame.complete();
    await tester.pump();
    await taking;

    expect(taken, 1);
    expect(delivered, [uri]);
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('a kept link is cleared and not delivered when Flutter did', (
    tester,
  ) async {
    final (inbox, delivered) = readyInbox();
    // Flutter's own hand-over, right after the first frame.
    inbox.deliver(uri);

    var taken = 0;
    await takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: Future<void>.value(),
      pause: () async {},
      take: () async {
        taken++;
        return uri;
      },
    );

    expect(taken, 1, reason: 'the kept link is cleared whatever happened');
    expect(delivered, [uri], reason: 'one push, not two');
    await tester.pump(const Duration(milliseconds: 350));
  });

  testWidgets('nothing kept leaves the inbox alone', (tester) async {
    final (inbox, delivered) = readyInbox();

    await takeNativeWidgetLink(
      inbox,
      firstFrameRasterized: Future<void>.value(),
      pause: () async {},
      take: () async => null,
    );

    expect(inbox.hasReceivedLink, isFalse);
    expect(delivered, isEmpty);
  });

  test('the default pause is the grace period', () {
    expect(nativeWidgetLinkGrace, const Duration(milliseconds: 300));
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
}
