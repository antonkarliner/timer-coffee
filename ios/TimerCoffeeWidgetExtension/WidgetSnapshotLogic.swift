import Foundation

// Pure helpers for the widget views and the timeline provider. Every one
// takes its inputs as parameters (a clock, a calendar, the snapshot) so the
// logic stays testable without a device.

/// The count of brews in the calendar day of `date` — "the number of
/// `recentBrewTimes` that fall in the device's current calendar day", the
/// same rule the diary groups by (`_localCivilDay`). The count is taken in
/// the calendar in effect when the entry renders; the timeline's entry
/// dates were placed by the calendar in effect when it was generated, so a
/// time-zone change moves the marks only at the next reload.
func widgetBrewCount(in snapshot: WidgetSnapshot, onDayOf date: Date, calendar: Calendar = .current) -> Int {
    snapshot.recentBrewTimes.filter {
        calendar.isDate(Date(timeIntervalSince1970: $0), inSameDayAs: date)
    }.count
}

/// The last brew's age, rounded down the way the pictures show it: under a
/// minute, minutes, whole hours, whole days, then months (after 30 days).
/// Minutes and hours come from the elapsed time; a day is complete when
/// the clock reaches the brew's time (`calendar.dateComponents`), the same
/// anniversary rule the refresh marks follow — so a daylight-saving day
/// cannot make the label and the marks disagree. This differs from the
/// diary, which can say "1 hour 47 minutes ago".
enum WidgetRelativeTimeBucket: Equatable {
    case justNow
    case minutes(Int)
    case hours(Int)
    case days(Int)
    case months(Int)

    static let secondsPerMinute: TimeInterval = 60
    static let secondsPerHour: TimeInterval = 3600
    static let secondsPerDay: TimeInterval = 86_400
    /// The month bucket starts where the day bucket ends, and the months
    /// keep counting past twelve — a three-year-old brew reads "36 months
    /// ago". `relativeTimeMonthsAgo` is the last-brew time from 30 days on;
    /// `relativeTimeYearsAgo` is never on a widget.
    static let daysPerMonth = 30
    /// The oldest brew the arithmetic considers. A real brew is years old
    /// at most; a corrupt timestamp — the snapshot's JSON decodes any
    /// finite double — clamps here instead of trapping an `Int(...)` of a
    /// `Double` or walking the calendar past its supported years.
    static let maxAgeSeconds: TimeInterval = 100 * 365.25 * secondsPerDay

    /// `Int` of a `Double` that cannot trap: the value is clamped into
    /// `0 ... limit` first. `Int(...)` traps outside `Int`'s range and
    /// `Int(clamping:)` needs an integer, so the bound does the same job.
    private static func clampedCount(_ value: Double, limit: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(max(value, 0), limit))
    }

    static func bucket(
        from brewDate: Date,
        to date: Date,
        calendar: Calendar = .current
    ) -> WidgetRelativeTimeBucket {
        let elapsed = max(0, date.timeIntervalSince(brewDate))
        if elapsed < secondsPerMinute { return .justNow }
        if elapsed < secondsPerHour {
            // The branch bounds the quotient under 60; the clamp keeps any
            // conversion of a corrupt timestamp from trapping.
            return .minutes(clampedCount(elapsed / secondsPerMinute, limit: 59))
        }
        // The brew clamped into the calendar's supported range.
        let brew = max(brewDate, date.addingTimeInterval(-maxAgeSeconds))
        let components = calendar.dateComponents([.day, .hour], from: brew, to: date)
        let days = components.day ?? 0
        if days == 0 {
            // In the hour a clock change repeats, one wall-clock hour has
            // passed since the brew and the calendar counts none.
            return .hours(max(1, components.hour ?? 0))
        }
        if days < daysPerMonth {
            return .days(days)
        }
        return .months(days / daysPerMonth)
    }
}

/// The link a tile opens: one tap target per tile. A recipe link carries
/// `?source=widget`, which is what makes the app apply its onboarding gate;
/// it uses the recipe's own method id. Everything else opens the Brew tab.
enum WidgetTileLink {
    static let brewTab = URL(string: "timercoffee://brew")!

    /// Path-segment characters minus `/`: `.urlPathAllowed` keeps the
    /// slash, and a slash inside an id would add a path segment.
    private static let pathSegment = CharacterSet.urlPathAllowed
        .subtracting(CharacterSet(charactersIn: "/"))

    /// The recipe link, or nil when the ids out of storage build no URL —
    /// the caller falls back to the Brew tab. Each id is one
    /// percent-encoded path segment (a `/` in an id cannot add a segment,
    /// start the query or begin a fragment), and `source` is a query item.
    static func recipe(methodId: String, recipeId: String) -> URL? {
        guard let method = methodId.addingPercentEncoding(withAllowedCharacters: pathSegment),
              let recipe = recipeId.addingPercentEncoding(withAllowedCharacters: pathSegment) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "timercoffee"
        components.host = "recipes"
        components.percentEncodedPath = "/\(method)/\(recipe)"
        components.queryItems = [URLQueryItem(name: "source", value: "widget")]
        return components.url
    }

    /// The recipe link of the last brew, when its ids build one — the same
    /// decision the accessibility hint follows.
    static func recipeLink(for lastBrew: WidgetSnapshot.LastBrew?) -> URL? {
        guard let lastBrew, let recipeId = lastBrew.recipeId else { return nil }
        return recipe(methodId: lastBrew.methodId, recipeId: recipeId)
    }

    /// The link for a tile that shows (or falls back to) the last brew.
    static func lastBrew(_ lastBrew: WidgetSnapshot.LastBrew?) -> URL {
        recipeLink(for: lastBrew) ?? brewTab
    }
}

/// The next local midnight — the moment "today" changes and the count drops
/// to zero. The day interval's end, so a day that starts at 01:00 (a
/// spring-forward midnight that does not exist) still ends at the next
/// day's 00:00.
func widgetNextMidnight(after date: Date, calendar: Calendar = .current) -> Date {
    calendar.dateInterval(of: .day, for: date)?.end ?? date
}

/// The dates the timeline needs entries for: the moments the rounded
/// last-brew time changes (the first pass's rule: every five minutes while
/// the brew is under an hour old, then every full hour since the brew, then
/// at the hour of day the brew was logged), and midnight for the count.
/// Entries are not what WidgetKit budgets — reloads are — and the app's
/// reload builds this timeline whenever the snapshot changes.
enum WidgetRefreshSchedule {
    static let fiveMinutes: TimeInterval = 5 * 60
    /// Apple's minimum spacing is about five minutes; the hourly and daily
    /// marks are farther apart than that by construction.
    static let oneHour: TimeInterval = 3600

    /// Entries strictly after `now`, sorted, up to the next midnight. Every
    /// mark — the five-minute and the hourly ones too — is bounded by that
    /// day boundary, so a late-evening brew cannot keep `.atEnd` pending
    /// into the next day. With no last brew the count still needs its
    /// midnight entry.
    static func entryDates(
        now: Date,
        lastBrewAt: Date?,
        calendar: Calendar = .current
    ) -> [Date] {
        let midnight = widgetNextMidnight(after: now, calendar: calendar)
        var dates: Set<Date> = [midnight]

        if let brewAt = lastBrewAt, brewAt <= now {
            // Clamped into the calendar's supported range: a corrupt
            // timestamp must not trap an `Int(...)` conversion.
            let brew = max(brewAt, now.addingTimeInterval(-WidgetRelativeTimeBucket.maxAgeSeconds))
            let elapsed = min(now.timeIntervalSince(brew), WidgetRelativeTimeBucket.maxAgeSeconds)

            // Every five minutes while the brew is under an hour old.
            let nextFiveMinuteIndex = Int(elapsed / fiveMinutes) + 1
            var mark = brew + Double(nextFiveMinuteIndex) * fiveMinutes
            while mark < brew + oneHour, mark < midnight {
                dates.insert(mark)
                mark += fiveMinutes
            }

            // Every full hour since the brew, up to the first day. The day
            // turns at the brew's hour of day, as the bucket counts it, not
            // after 24 hours: on a 25-hour day the 24th hour comes before
            // the day does and needs its entry.
            let firstDay = calendar.date(byAdding: .day, value: 1, to: brew)
                ?? brew + WidgetRelativeTimeBucket.secondsPerDay
            var hour = Int(elapsed / oneHour) + 1
            while true {
                let hourMark = brew + Double(hour) * oneHour
                guard hourMark < firstDay, hourMark < midnight else { break }
                dates.insert(hourMark)
                hour += 1
            }

            // From one day on, at the hour of day the brew was logged, so
            // "2 days ago" turns at the right time. Calendar math so a
            // daylight-saving shift keeps the clock time. The walk starts
            // at the first anniversary after `now` — earlier anniversaries
            // are past, and the strict-after-`now` filter would discard
            // them.
            let completedDays = calendar.dateComponents([.day], from: brew, to: now).day ?? 0
            var dayMark = calendar.date(byAdding: .day, value: completedDays + 1, to: brew)
            while let mark = dayMark, mark < midnight {
                dates.insert(mark)
                dayMark = calendar.date(byAdding: .day, value: 1, to: mark)
            }
        }

        return dates.filter { $0 > now }.sorted()
    }
}

/// The app's method glyphs are the Coffeico font of the `coffeico_plus`
/// package. The code points are the package's Dart source
/// (`lib/coffeico_plus.dart`); the method ids to glyph mapping mirrors
/// `lib/utils/icon_utils.dart`, where an unknown id gets the generic
/// `coffee_maker` glyph, as does the Brew tab.
enum Coffeico {
    static let bean: UInt32 = 0xf109
    static let coffeeMaker: UInt32 = 0xf10a

    /// Set by the bundle once the font file is registered. Until then a
    /// code point would draw as a box, and for good if registration failed,
    /// so the views draw a system symbol instead.
    private static var fontRegistered = false

    static var isFontRegistered: Bool { fontRegistered }

    static func markFontRegistered() { fontRegistered = true }

    static let methodGlyphs: [String: UInt32] = [
        "aeropress": 0xf101,
        "chemex": 0xf102,
        "clever": 0xf103,
        "frenchpress": 0xf104,
        "v60": 0xf105,
        "kalita": 0xf106,
        "origami": 0xf107,
        "wilfa": 0xf108,
        "espresso": 0xf10b,
        "batchbrew": 0xf10a,
        "switch": 0xf10e,
        "melitacone": 0xf10f,
        "beehousedripper": 0xf110,
        "phinfilter": 0xf111,
        "neapolitanflippot": 0xf112,
        "mokapot": 0xf113,
        "siphonbrewer": 0xf114,
        "cezve": 0xf115,
        "tricolate": 0xf116,
        "pulsar": 0xf117,
        "ufodripper": 0xf118,
        "oreabrewer": 0xf119,
        "aprilbrewer": 0xf11a,
        "ceadohoopbrewer": 0xf11b,
        "oxorapidbrewer": 0xf11c,
        "timemoreb75": 0xf11d,
        "esprobloom": 0xf11e,
        "weberworkshopsbird": 0xf120,
        "cafecflower": 0xf121,
        "cupping": 0xf122,
        "fellowstagg": 0xf123,
    ]

    static func glyph(forMethodId methodId: String?) -> UInt32 {
        guard let methodId else { return coffeeMaker }
        return methodGlyphs[methodId] ?? coffeeMaker
    }

    static func string(forGlyph glyph: UInt32) -> String {
        String(UnicodeScalar(glyph)!)
    }
}
