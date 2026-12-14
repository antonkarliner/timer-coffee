import 'package:flutter/services.dart';

import '../utils/widget_link_inbox.dart';

/// The channel the app shares with its iOS side for the widgets
/// (`ios/Runner/AppDelegate.swift`): the snapshot's save and clear, and the
/// link iOS kept for this launch.
const widgetMethodChannel = MethodChannel('com.coffee.timer/widgets');

/// How long after the first frame Flutter gets to hand a cold-start link
/// over before the kept copy is taken instead. It delivers within moments
/// of that frame, or — having waited three seconds for it — never.
const nativeWidgetLinkGrace = Duration(milliseconds: 300);

/// The widget link iOS kept for this launch and did not hand over itself
/// (`ios/Runner/SceneDelegate.swift`, `WidgetLinkBuffer`), cleared on the
/// way; null when there is none, off iOS, or the channel is not there.
Future<Uri?> takePendingWidgetLink() async {
  try {
    final link = await widgetMethodChannel.invokeMethod<String>(
      'takePendingWidgetLink',
    );
    return link == null ? null : Uri.parse(link);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// Takes the widget link iOS kept for a cold start, unless Flutter delivered
/// it after all.
///
/// iOS hands Flutter an opened URL only once the app has sent its first
/// frame, and gives up after three seconds (`FlutterEngine.mm`,
/// `sendDeepLinkToFramework:`); the splash holds that frame back until the
/// library is ready. So iOS keeps a copy of a widget link it receives at a
/// cold start. Flutter delivers the link right after that first frame or
/// never: once [firstFrameRasterized] is done and [pause] has passed, the
/// copy is taken whatever happened — so a kept link never outlives the
/// launch it was tapped in — and goes to [inbox] only when no link reached
/// it, which is how Flutter's own delivery shows up here.
Future<void> takeNativeWidgetLink(
  WidgetLinkInbox inbox, {
  required Future<void> firstFrameRasterized,
  Future<void> Function()? pause,
  Future<Uri?> Function()? take,
}) async {
  await firstFrameRasterized;
  await (pause ?? _pause)();
  final link = await (take ?? takePendingWidgetLink)();
  if (link != null && !inbox.hasReceivedLink) inbox.deliver(link);
}

Future<void> _pause() => Future<void>.delayed(nativeWidgetLinkGrace);
