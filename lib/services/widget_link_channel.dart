import 'package:flutter/services.dart';

import '../utils/app_logger.dart';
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

/// Tells iOS to drop the widget link it keeps, because the owner changed
/// (`WidgetLinkBuffer.clear`): a tap made for the leaving owner's library
/// must not open on the next one's. The buffer stays open, so a tap made
/// from now on is the incoming owner's and reaches [takeNativeWidgetLink].
/// A failure is swallowed: nothing is kept off iOS or before the handler is
/// registered, and there is nobody to tell it to in the other cases.
Future<void> clearNativeWidgetLink() async {
  try {
    await widgetMethodChannel.invokeMethod<void>('clearPendingWidgetLink');
  } on MissingPluginException {
    // Nothing kept there.
  } on PlatformException {
    // Nothing to do with it here.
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
/// An owner change while the link is on its way from iOS
/// ([WidgetLinkInbox.retire]) means it was tapped for the leaving owner: it
/// is not handed over. A change before the take drops what iOS kept with it
/// ([clearNativeWidgetLink]), so a link the take still finds was tapped after
/// the change, for the incoming owner, and goes through.
/// Should the take itself fail, the buffer is closed all the same: left
/// open, iOS would keep every later tap and deliver none of them, for the
/// rest of the process. A tap from then on is Flutter's, as after any take.
Future<void> takeNativeWidgetLink(
  WidgetLinkInbox inbox, {
  required Future<void> firstFrameRasterized,
  Future<Uri?> Function()? take,
}) async {
  try {
    await firstFrameRasterized;
    // Read here, not when this is started: an owner change before this point
    // cleared what iOS kept, so a link still there is the incoming owner's.
    // The count guards the take's own flight — a change while the reply is
    // on its way means the link was tapped before it.
    final generation = inbox.generation;
    final link = await (take ?? takePendingWidgetLink)();
    if (link == null || inbox.generation != generation) return;
    inbox.deliver(link);
  } catch (error, stackTrace) {
    AppLogger.error(
      'Widget link take failed',
      errorObject: error,
      stackTrace: stackTrace,
    );
    // Asking for the link once more closes the buffer, whatever it answers.
    await takePendingWidgetLink();
  }
}
