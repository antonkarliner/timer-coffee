import Flutter
import UIKit

/// Keeps a widget tile's link for Dart until Flutter can take it.
///
/// Flutter hands Dart an opened URL only once the app has sent its first
/// frame, and gives up after three seconds (`FlutterEngine.mm`,
/// `sendDeepLinkToFramework:`); this app holds that frame back under the
/// splash until the library is ready. So a widget tap that cold-starts the
/// app on a slow launch would reach nobody. The scene delegate copies each
/// such link it is connected with here, without changing what Flutter does
/// with the URL: when Flutter delivers the link itself, Dart leaves the
/// copy; when it has given up, Dart takes it over the widgets channel
/// (`takePendingWidgetLink`). Dart clears it either way, so a link never
/// outlives the launch it was tapped in. Memory only: nothing is stored.
enum WidgetLinkBuffer {
  private static var pending: String?

  /// Whether [url] is a link Dart's widget-link observer consumes
  /// (`lib/utils/app_deep_link.dart`): the Brew tab link, or a link marked
  /// `source=widget`. iOS registers only the `timercoffee` scheme.
  static func isWidgetLink(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "timercoffee" else { return false }
    if url.host?.lowercased() == "brew" { return true }
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return items.contains { $0.name == "source" && $0.value == "widget" }
  }

  /// Keeps [url] as the link of this launch; a later one replaces it.
  static func keep(_ url: URL) {
    pending = url.absoluteString
  }

  /// Hands the kept link over and clears it.
  static func take() -> String? {
    defer { pending = nil }
    return pending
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
    // splash can hold that frame back longer. Keep a copy for Dart, which
    // clears it whether or not it uses it.
    for context in connectionOptions.urlContexts where WidgetLinkBuffer.isWidgetLink(context.url) {
      WidgetLinkBuffer.keep(context.url)
    }

    // Cold-start connection options cannot be filtered, so super also delivers the activity to Flutter.
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }
}
