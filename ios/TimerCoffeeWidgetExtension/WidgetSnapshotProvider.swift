import WidgetKit
import Foundation

/// One moment a tile renders at: the entry date is what the view reads the
/// count and the relative time against, so an entry placed at midnight
/// shows zero brews of the new day.
struct WidgetSnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

/// The provider for the "Last recipe" and "Brews today" tiles. The gallery
/// preview (`isPreview`) carries sample data, since the gallery is where the
/// widget is first seen, before any brew exists; the timeline is built from
/// the snapshot in the app group, with an entry for now and entries at the
/// moments the rounded last-brew time changes and at midnight, when "today"
/// changes.
struct WidgetSnapshotProvider: TimelineProvider {
    /// The timeline's shape. Brews today follows the rounded age and the
    /// count: an entry for now, then the future marks, policy `.atEnd` —
    /// after the last entry WidgetKit asks for a fresh timeline, which
    /// reads the snapshot again. The last-recipe tile never changes on its
    /// own — the app's reload on every snapshot write updates it — so it
    /// takes one entry dated now, and asks for a fresh timeline a day
    /// later: the self-heal for a reload WidgetKit drops over its budget,
    /// which would otherwise leave the tile stale until the next save.
    enum Schedule {
        case brewsToday
        case lastRecipe
    }

    private let schedule: Schedule

    init(schedule: Schedule = .brewsToday) {
        self.schedule = schedule
    }

    func placeholder(in context: Context) -> WidgetSnapshotEntry {
        Self.sampleEntry()
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetSnapshotEntry) -> Void) {
        if context.isPreview {
            completion(Self.sampleEntry())
        } else {
            let now = Date()
            completion(WidgetSnapshotEntry(date: now, snapshot: WidgetSnapshotStore.load()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetSnapshotEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshotStore.load()
        switch schedule {
        case .lastRecipe:
            completion(Timeline(
                entries: [WidgetSnapshotEntry(date: now, snapshot: snapshot)],
                policy: .after(now.addingTimeInterval(24 * 60 * 60))
            ))
        case .brewsToday:
            let lastBrewAt = snapshot?.lastBrew.map { Date(timeIntervalSince1970: $0.at) }
            let dates = WidgetRefreshSchedule.entryDates(now: now, lastBrewAt: lastBrewAt)
            // The entry for now first: after a reload the widget has
            // something to show before the first future mark. .atEnd: after
            // the last entry WidgetKit asks for a fresh timeline, which
            // reads the snapshot again.
            let entries = [WidgetSnapshotEntry(date: now, snapshot: snapshot)]
                + dates.map { WidgetSnapshotEntry(date: $0, snapshot: snapshot) }
            completion(Timeline(entries: entries, policy: .atEnd))
        }
    }

    /// What the gallery and the placeholder show: sample data in the
    /// device's language, never user data. The brews sit at fixed hours of
    /// one day — today at a late-morning hour, or yesterday while the day
    /// has not reached it — so the tally shows at any wall-clock hour; the
    /// old sample subtracted hours from `now` and showed the empty state
    /// before 02:00. The entry is dated at the same anchor, so the count
    /// and the age match it.
    static func sampleEntry(
        now: Date = Date(),
        locale: String? = nil
    ) -> WidgetSnapshotEntry {
        let languageCode = locale
            ?? Locale.current.language.languageCode?.identifier
            ?? "en"
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: now)
        var anchor = calendar.date(bySettingHour: 11, minute: 0, second: 0, of: startOfDay) ?? startOfDay
        if anchor > now {
            anchor = calendar.date(byAdding: .day, value: -1, to: anchor) ?? startOfDay
        }
        let snapshot = WidgetSnapshot(
            v: WidgetSnapshot.currentVersion,
            writtenAt: now.timeIntervalSince1970,
            locale: languageCode,
            recentBrewTimes: [
                anchor.addingTimeInterval(-2 * 3600),
                anchor.addingTimeInterval(-4 * 3600),
                anchor.addingTimeInterval(-7 * 3600)
            ].map { $0.timeIntervalSince1970 },
            lastBrew: .init(
                at: anchor.addingTimeInterval(-2 * 3600).timeIntervalSince1970,
                methodId: "v60",
                methodName: "Hario V60",
                recipeId: "101"
            ),
            lastRecipe: .init(
                methodId: "v60",
                methodName: "Hario V60",
                recipeId: "101",
                recipeName: "Hoffmann V60"
            )
        )
        return WidgetSnapshotEntry(date: anchor, snapshot: snapshot)
    }
}

/// The Brew accessory has no state to draw: its placeholder, snapshot and
/// timeline are the same view with one entry, policy `.never` — the mark
/// never changes on its own, and the app's reloads update the locale the
/// snapshot carries. The snapshot is read for its locale alone, so the
/// spoken label speaks the app's language like every other tile.
struct BrewWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetSnapshotEntry {
        WidgetSnapshotEntry(date: Date(), snapshot: WidgetSnapshotStore.load())
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetSnapshotEntry) -> Void) {
        completion(WidgetSnapshotEntry(date: Date(), snapshot: WidgetSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetSnapshotEntry>) -> Void) {
        completion(Timeline(entries: [WidgetSnapshotEntry(date: Date(), snapshot: WidgetSnapshotStore.load())], policy: .never))
    }
}
