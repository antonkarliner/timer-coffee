import Flutter
import UIKit

/// A widget tile's link that Flutter would drop, kept for Dart until it can
/// take it.
///
/// Flutter hands Dart an opened URL only once the app has sent its first
/// frame, and gives up after three seconds (`FlutterEngine.mm`,
/// `sendDeepLinkToFramework:`); this app holds that frame back under the
/// splash until the library is ready. So a widget tap that cold-starts the
/// app on a slow launch would reach nobody, and so would a second tap
/// before that frame. Until Dart takes over ([take], once its first frame is
/// away) iOS keeps every such link here and the engine is kept from
/// delivering it itself, so a tap has one road into the app, not two. From
/// then on Flutter's own path carries the taps, as it does for any link.
/// Memory only: nothing is stored.
enum WidgetLinkBuffer {
  private static var pending: String?

  /// False once Dart has taken over ([take]); true from the launch on.
  private static var open = true

  /// Set when the scene delegate hands a launch's connection to Flutter:
  /// every later call of the keeper's launch method is the engine's
  /// fallback for that connection.
  private(set) static var sceneConnected = false

  static var isOpen: Bool { open }

  /// Whether [url] is a link Dart's widget-link observer consumes
  /// (`lib/utils/app_deep_link.dart`, `isBrewTabAppDeepLink` and
  /// `isWidgetSourceAppDeepLink`): the Brew tab link, or a link marked
  /// `source=widget`. Of the schemes that rule reads, iOS registers
  /// `timercoffee` (Info.plist; its other scheme is Google's sign-in
  /// callback). A repeated `source` key counts by its last value, as Dart's
  /// `Uri.queryParameters` reads it.
  static func isWidgetLink(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "timercoffee" else { return false }
    if url.host?.lowercased() == "brew" { return true }
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return items.last(where: { $0.name == "source" })?.value == "widget"
  }

  /// The scene delegate is handing a launch's connection to Flutter.
  static func sceneConnecting() {
    sceneConnected = true
  }

  /// Keeps [url] for Dart; a later tap replaces it, the newest being the
  /// one meant. Nothing is kept once Dart has taken over.
  static func keep(_ url: URL) {
    guard open else { return }
    pending = url.absoluteString
  }

  /// Hands the kept link over, clears it, and closes the buffer: Dart has
  /// its first frame now and takes every later tap through Flutter.
  static func take() -> String? {
    defer {
      pending = nil
      open = false
    }
    return pending
  }

  /// Drops the kept link, and stays open: the owner changed, and a tap kept
  /// for the leaving owner's library must not open on the next one's. A tap
  /// made from now on is the incoming owner's, and is kept as before.
  static func clear() {
    pending = nil
  }
}

/// Answers the engine's launch fallback for a widget link while
/// [WidgetLinkBuffer] is open, so the engine does not deliver the link
/// itself (`FlutterPluginAppLifeCycleDelegate.mm`,
/// `sceneWillConnectFallback:`, once per launch, for the URL the scene was
/// connected with). Registered as a plugin's lifecycle delegate ([register]);
/// it supports no scene lifecycle, which is what makes the engine ask it.
/// The URLs a scene is opened with while the buffer is open are kept by the
/// scene delegate instead (`SceneDelegate.scene(_:openURLContexts:)`), which
/// sees them one by one. The engine keeps that fallback for plugins without
/// a scene lifecycle; a Flutter upgrade that changes it is the moment to
/// read this file again.
final class WidgetLinkKeeper: NSObject, FlutterPlugin, FlutterApplicationLifeCycleDelegate {
  static let shared = WidgetLinkKeeper()

  /// Makes the keeper a receiver of the app delegate's lifecycle calls.
  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.addApplicationDelegate(shared)
  }

  /// The protocol's method takes the launch options as an untyped
  /// dictionary: the signature has to match it exactly, or the engine's
  /// `responds(to:)` does not find the method and nothing is ever asked.
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [AnyHashable: Any]
  ) -> Bool {
    // Nothing is kept once Dart has taken over: from then on a link is
    // Flutter's to deliver, and the fallback must not claim it.
    // By the key's string: a dictionary bridged from NSDictionary to
    // `[AnyHashable: Any]` holds its keys as `String`, and a
    // `LaunchOptionsKey` never equals one — with the struct as the key the
    // lookup found nothing, so nothing was kept and nothing claimed.
    guard
      WidgetLinkBuffer.isOpen,
      let url = launchOptions[UIApplication.LaunchOptionsKey.url.rawValue]
        as? URL,
      WidgetLinkBuffer.isWidgetLink(url)
    else { return true }
    WidgetLinkBuffer.keep(url)
    // Two calls reach this with a launch URL. The app's own launch call
    // comes before any scene connects: a false there would stop the launch
    // for every delegate after this one, so it is true. The engine's
    // fallback comes once the scene has connected, and reads false as "the
    // launch was handled": it then leaves the URL to the buffer.
    return !WidgetLinkBuffer.sceneConnected
  }
}

enum ExternalLinkRouting {
  // Determine if a URL should be opened externally (in Safari) rather than in the app
  static func shouldOpenExternally(_ url: URL) -> Bool {
    let urlString = url.absoluteString.lowercased()

    // If the URL contains external_url parameter or open_in_browser flag, open externally
    if urlString.contains("external_url=") || urlString.contains("open_in_browser=true") {
      return true
    }

    // Common external domains that should always open in browser
    let externalDomains = [
      "www.timer.coffee",
      "instagram.com",
      "facebook.com",
      "twitter.com",
      "x.com",
      "youtube.com"
    ]

    for domain in externalDomains {
      if urlString.contains(domain) {
        print("🌐 AppDelegate: External domain detected - \(domain)")
        return true
      }
    }

    return false
  }
}

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
          let incomingURL = userActivity.webpageURL else {
      super.scene(scene, continue: userActivity)
      return
    }

    print("🔍 AppDelegate: Received Universal Link - \(incomingURL.absoluteString)")

    if ExternalLinkRouting.shouldOpenExternally(incomingURL) {
      print("🌐 AppDelegate: Redirecting external URL to Safari - \(incomingURL.absoluteString)")

      UIApplication.shared.open(incomingURL, options: [:]) { success in
        if success {
          print("✅ AppDelegate: Successfully opened URL in Safari")
        } else {
          print("❌ AppDelegate: Failed to open URL in Safari")
        }
      }
      return
    }

    print("📱 AppDelegate: Passing internal URL to Flutter - \(incomingURL.absoluteString)")
    super.scene(scene, continue: userActivity)
  }

  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    // Before Dart's first frame Flutter would drop a widget link (and gives
    // up on one after three seconds), so while the buffer is open the widget
    // links of this event are kept for Dart, and the rest go on to Flutter.
    // One by one: the engine's own fallback answers for the whole set, and a
    // kept widget link would take a link that is not a widget's with it. A
    // set has no order, so of two widget links in one event either may be
    // the one kept.
    guard WidgetLinkBuffer.isOpen else {
      super.scene(scene, openURLContexts: URLContexts)
      return
    }
    var rest = Set<UIOpenURLContext>()
    for context in URLContexts {
      if WidgetLinkBuffer.isWidgetLink(context.url) {
        WidgetLinkBuffer.keep(context.url)
      } else {
        rest.insert(context)
      }
    }
    if !rest.isEmpty {
      super.scene(scene, openURLContexts: rest)
    }
  }

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    for userActivity in connectionOptions.userActivities {
      guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
            let incomingURL = userActivity.webpageURL else { continue }

      print("🔍 AppDelegate: Received Universal Link - \(incomingURL.absoluteString)")

      if ExternalLinkRouting.shouldOpenExternally(incomingURL) {
        print("🌐 AppDelegate: Redirecting external URL to Safari - \(incomingURL.absoluteString)")

        UIApplication.shared.open(incomingURL, options: [:]) { success in
          if success {
            print("✅ AppDelegate: Successfully opened URL in Safari")
          } else {
            print("❌ AppDelegate: Failed to open URL in Safari")
          }
        }
      }
    }

    // A widget tile launched the app. Flutter hands a launch URL over only
    // once the first frame is away, and gives up after three seconds; the
    // splash can hold that frame back longer. Keep a copy for Dart — before
    // super, so a plugin answering the connection first cannot lose it —
    // and tell the buffer the scene is connecting: the engine's fallback
    // for this URL follows inside super, and the keeper answers it.
    for context in connectionOptions.urlContexts where WidgetLinkBuffer.isWidgetLink(context.url) {
      WidgetLinkBuffer.keep(context.url)
    }
    WidgetLinkBuffer.sceneConnecting()

    // Cold-start connection options cannot be filtered, so super also delivers the activity to Flutter.
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }
}
