import Foundation

/// The one JSON value the app writes into the app group for the Home Screen
/// and Lock Screen widgets (audit finding S08-16, phase 1): key
/// `widget.snapshot`, type Data, UTF-8 JSON, in
/// `UserDefaults(suiteName: "group.timer.coffee")`. This type mirrors the
/// Dart side (`lib/models/widget_snapshot.dart`) exactly; keys the type does
/// not know are ignored by `JSONDecoder`.
///
/// An absent key decodes as nil — the app leaves `lastBrew` out when there
/// is no history and `lastBrew.recipeId` out when the recipe is gone, and
/// never writes null. A `v` other than the version this extension decodes,
/// or data that does not decode, gives the no-data state, never a crash.
struct WidgetSnapshot: Codable, Equatable {
    /// The schema version this extension decodes (`widgetSnapshotVersion` on
    /// the Dart side). A snapshot with any other one is the no-data state.
    static let currentVersion = 1

    let v: Int
    let writtenAt: Double
    let locale: String
    /// Epoch seconds, newest first, at most 64. The count of "today" is the
    /// number of these in the device's current calendar day.
    let recentBrewTimes: [Double]
    let lastBrew: LastBrew?
    let lastRecipe: LastRecipe?

    /// The newest brew. `recipeId` is present only while that recipe is in
    /// the library; without it the tile's tap falls back to the Brew tab.
    struct LastBrew: Codable, Equatable {
        let at: Double
        let methodId: String
        let methodName: String
        let recipeId: String?
    }

    /// The newest brew whose recipe is still in the library: what the "Last
    /// recipe" tile shows and opens.
    struct LastRecipe: Codable, Equatable {
        let methodId: String
        let methodName: String
        let recipeId: String
        let recipeName: String
    }
}

/// Reads the snapshot the way `BrewingData.swift` reads its keys: one app
/// group, one key, decoded whole — the app writes the value whole, so the
/// extension never sees a half-updated state.
enum WidgetSnapshotStore {
    static let appGroupID = "group.timer.coffee"
    static let snapshotKey = "widget.snapshot"

    /// The snapshot from the app group, or nil when there is none, it does
    /// not decode, its schema version is not the one this extension decodes,
    /// or the group suite cannot be opened — no fallback to the extension's
    /// own defaults, which the app never writes.
    static func load(defaults: UserDefaults? = nil) -> WidgetSnapshot? {
        guard let defaults = defaults ?? UserDefaults(suiteName: appGroupID) else { return nil }
        guard let data = defaults.data(forKey: snapshotKey) else { return nil }
        guard let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return nil }
        guard snapshot.v == WidgetSnapshot.currentVersion else { return nil }
        return snapshot
    }
}
