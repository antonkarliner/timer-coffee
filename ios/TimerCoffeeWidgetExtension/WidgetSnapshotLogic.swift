import Foundation

// Pure helpers for the widget views and the timeline provider. Every one
// takes its inputs as parameters (a clock, a calendar, the snapshot) so the
// logic stays testable without a device.

/// The count of brews in the calendar day of `date` — "the number of
/// `recentBrewTimes` that fall in the device's current calendar day". The
/// count drops to zero at midnight and follows a time-zone change without
/// the app, the same rule the diary groups by (`_localCivilDay`).
func widgetBrewCount(in snapshot: WidgetSnapshot, onDayOf date: Date, calendar: Calendar = .current) -> Int {
    snapshot.recentBrewTimes.filter {
        calendar.isDate(Date(timeIntervalSince1970: $0), inSameDayAs: date)
    }.count
}

/// The last brew's age, rounded down the way the pictures show it: under a
/// minute, minutes, whole hours, whole days, then months (after 30 days).
/// This differs from the diary, which can say "1 hour 47 minutes ago".
enum WidgetRelativeTimeBucket: Equatable {
    case justNow
    case minutes(Int)
    case hours(Int)
    case days(Int)
    case months(Int)

    static let secondsPerMinute: TimeInterval = 60
    static let secondsPerHour: TimeInterval = 3600
    static let secondsPerDay: TimeInterval = 86_400
    /// The month bucket starts where the day bucket ends; `relativeTimeMonthsAgo`
    /// is the last-brew time after 30 days and `relativeTimeYearsAgo` is
    /// never on a widget.
    static let secondsPerMonth: TimeInterval = 30 * secondsPerDay

    static func bucket(forElapsed seconds: TimeInterval) -> WidgetRelativeTimeBucket {
        switch seconds {
        case ..<secondsPerMinute: .justNow
        case ..<secondsPerHour: .minutes(Int(seconds / secondsPerMinute))
        case ..<secondsPerDay: .hours(Int(seconds / secondsPerHour))
        case ..<secondsPerMonth: .days(Int(seconds / secondsPerDay))
        default: .months(Int(seconds / secondsPerMonth))
        }
    }

    static func bucket(from brewDate: Date, to date: Date) -> WidgetRelativeTimeBucket {
        bucket(forElapsed: max(0, date.timeIntervalSince(brewDate)))
    }
}

/// The link a tile opens: one tap target per tile. A recipe link carries
/// `?source=widget`, which is what makes the app apply its onboarding gate;
/// it uses the recipe's own method id. Everything else opens the Brew tab.
enum WidgetTileLink {
    static let brewTab = URL(string: "timercoffee://brew")!

    static func recipe(methodId: String, recipeId: String) -> URL {
        URL(string: "timercoffee://recipes/\(methodId)/\(recipeId)?source=widget")!
    }

    /// The link for a tile that shows (or falls back to) the last brew.
    static func lastBrew(_ lastBrew: WidgetSnapshot.LastBrew?) -> URL {
        guard let recipeId = lastBrew?.recipeId, let methodId = lastBrew?.methodId else {
            return brewTab
        }
        return recipe(methodId: methodId, recipeId: recipeId)
    }
}

/// The next local midnight — the moment "today" changes and the count drops
/// to zero.
func widgetNextMidnight(after date: Date, calendar: Calendar = .current) -> Date {
    let startOfDay = calendar.startOfDay(for: date)
    return calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? date
}

/// The dates the timeline needs entries for: the moments the rounded
/// last-brew time changes (the first pass's rule: every five minutes while
/// the brew is under an hour old, then every full hour since the brew, then
/// at the hour of day the brew was logged), and midnight for the count.
/// Entries in a generated timeline are free; the app's reload builds them.
enum WidgetRefreshSchedule {
    static let fiveMinutes: TimeInterval = 5 * 60
    /// Apple's minimum spacing is about five minutes; the hourly and daily
    /// marks are farther apart than that by construction.
    static let oneHour: TimeInterval = 3600
    /// Bound for the day-mark walk; every recent brew is at most a few years
    /// old, and the walk ends at the next midnight long before this.
    static let maxDayMarks = 400

    /// Entries strictly after `now`, sorted, up to and including the next
    /// midnight. With no last brew the count still needs its midnight entry.
    static func entryDates(
        now: Date,
        lastBrewAt: Date?,
        calendar: Calendar = .current
    ) -> [Date] {
        let midnight = widgetNextMidnight(after: now, calendar: calendar)
        var dates: Set<Date> = [midnight]

        if let brew = lastBrewAt, brew <= now {
            let elapsed = now.timeIntervalSince(brew)

            // Every five minutes while the brew is under an hour old.
            let nextFiveMinuteIndex = Int(elapsed / fiveMinutes) + 1
            var mark = brew + Double(nextFiveMinuteIndex) * fiveMinutes
            while mark < brew + oneHour {
                dates.insert(mark)
                mark += fiveMinutes
            }

            // Every full hour since the brew, up to the first day.
            var hour = Int(elapsed / oneHour) + 1
            while hour < 24 {
                dates.insert(brew + Double(hour) * oneHour)
                hour += 1
            }

            // From one day on, at the hour of day the brew was logged, so
            // "2 days ago" turns at the right time. Calendar math so a
            // daylight-saving shift keeps the clock time.
            for day in 1...maxDayMarks {
                guard let dayMark = calendar.date(byAdding: .day, value: day, to: brew) else { break }
                if dayMark >= midnight { break }
                dates.insert(dayMark)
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
