import 'package:flutter/services.dart';

import '../utils/widget_link_inbox.dart';

/// The channel the app shares with its iOS side for the widgets
/// (`ios/Runner/AppDelegate.swift`): the snapshot's save and clear, and the
/// links iOS kept for this launch.
const widgetMethodChannel = MethodChannel('com.coffee.timer/widgets');

/// The widget link iOS kept for this launch (`ios/Runner/SceneDelegate.swift`,
/// `WidgetLinkBuffer`), cleared on the way; taking it also tells iOS to keep
/// no more. Null when there is none, off iOS, or the channel is not there.
Future<Uri?> takePendingWidgetLink() async {
  try {
    final reply = await widgetMethodChannel.invokeMethod<Object?>(
      'takePendingWidgetLink',
    );
    // A reply of another type, or one that is no URI, is nothing to deliver.
    if (reply is! String) return null;
    return Uri.tryParse(reply);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// Takes the widget link iOS kept for this launch and hands it to [inbox].
///
/// iOS hands Flutter an opened URL only once the app has sent its first
/// frame, and gives up after three seconds (`FlutterEngine.mm`,
/// `sendDeepLinkToFramework:`); the splash holds that frame back until the
/// library is ready. So until Dart's first frame is away, iOS keeps every
/// widget link it is opened with — the one that launched the app, and any
/// tapped during the launch, the newest of them — and keeps the engine from
/// delivering them (`WidgetLinkKeeper`). Once that frame is rasterized
/// Flutter's own path works, so the kept link is taken then, with nothing
/// to wait for: the engine has not delivered it and will not, and a tap
/// from now on arrives through Flutter.
///
/// The link is not handed over when the owner changed meanwhile
/// ([WidgetLinkInbox.retire]): it was tapped while that owner's library was
/// still loading.
Future<void> takeNativeWidgetLink(
  WidgetLinkInbox inbox, {
  required Future<void> firstFrameRasterized,
  Future<Uri?> Function()? take,
}) async {
  final generation = inbox.generation;
  await firstFrameRasterized;
  final link = await (take ?? takePendingWidgetLink)();
  if (link == null || inbox.generation != generation) return;
  inbox.deliver(link);
}
