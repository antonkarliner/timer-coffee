import Foundation
#if os(iOS)
import Flutter
#endif

/// Only Runner owns the intents. A foreground action can arrive before Flutter
/// installs its handler, so keep the payload until Dart explicitly consumes it.
@MainActor
final class DiscoveryLaunch {
  static let shared = DiscoveryLaunch()

  enum Action: String {
    case diary, beans, favorites, again, recipe, method
  }

  private var pending = [[String: Any]]()
  var notify: (() -> Void)?

  func open(_ action: Action, id: String? = nil, coffee: Double? = nil) {
    var payload: [String: Any] = ["action": action.rawValue, "source": "app_intent"]
    payload["id"] = id
    payload["coffee"] = coffee
    pending.append(payload)
    notify?()
  }

  func takeLaunch() -> [String: Any]? {
    pending.isEmpty ? nil : pending.removeFirst()
  }

  #if os(iOS)
  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.coffee.timer/system_discovery", binaryMessenger: messenger
    )
    notify = { channel.invokeMethod("launchAvailable", arguments: nil) }
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "takeLaunch": result(Self.shared.takeLaunch())
      case "setCatalog", "clearPersonal":
        guard #available(iOS 16, *) else { result(nil); return }
        do {
          let clear = call.method == "clearPersonal"
          let catalog = clear ? nil : try DiscoveryCatalog.decode(call.arguments)
          let update = DiscoveryStore.shared.enqueue(catalog, clearPersonal: clear)
          Task { @MainActor in
            do {
              try await update.value
              result(nil)
            } catch {
              result(FlutterError(code: "CATALOG_UPDATE_FAILED", message: nil, details: nil))
            }
          }
        } catch {
          result(FlutterError(code: "INVALID_CATALOG", message: nil, details: nil))
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
  #endif
}
