import SwiftUI
import WidgetKit

// The tile views, drawn as the design sheets show
// (`output/design/_shots/ios-widgets/`, the `final-*`, `home-a-*`, `lock-*`
// and `lock-brew-circ` sheets). Every view shows words only through the
// String Catalog, with the environment locale set from the snapshot's
// `locale`, so the widget speaks the app's language. The gallery's name and
// description are rendered by the system outside the tile tree: they follow
// the device language.

/// The app writes a bare language code into the snapshot. The catalog's
/// codes differ for three languages, as the project's regions do, so the
/// lookup by the app's code could miss them and leave the tile in English.
enum WidgetLocale {
    private static let catalogCodes = ["no": "nb", "pt": "pt-PT", "zh": "zh-Hans"]

    static func catalogLocale(forAppLocale code: String) -> Locale {
        Locale(identifier: catalogCodes[code] ?? code)
    }
}

private extension View {
    /// The language of every label: the app's locale at the moment it wrote
    /// the snapshot — the lookup, the plural categories and the digits —
    /// and the layout direction that goes with it, so an Arabic snapshot
    /// draws right-to-left on an English phone. Applied outside the
    /// accessibility modifiers, so the spoken labels are covered too. With
    /// no snapshot — a fresh install before the app first ran — the
    /// device's language.
    func widgetLocale(from snapshot: WidgetSnapshot?) -> some View {
        let locale = snapshot.map { WidgetLocale.catalogLocale(forAppLocale: $0.locale) } ?? Locale.current
        return environment(\.locale, locale)
            .environment(\.layoutDirection,
                         locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight)
    }
}

/// One Coffeico glyph, drawn like the app's `Icon(Coffeico.…)`:
/// `Font.custom("Coffeico", fixedSize:)` over the package's code points —
/// a glyph keeps its size and does not scale with Dynamic Type. Until the
/// font file is registered (and for good, if that failed) the code point
/// would draw as a box, so a system symbol stands in.
struct CoffeicoGlyph: View {
    let codePoint: UInt32
    let size: CGFloat

    var body: some View {
        if Coffeico.isFontRegistered {
            Text(Coffeico.string(forGlyph: codePoint))
                .font(Font.custom("Coffeico", fixedSize: size))
        } else {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: size))
        }
    }
}

// MARK: - Last recipe (Home Screen, small)

/// The method glyph of the brew shown, the label, the recipe name in three
/// lines (scaled with the capped Dynamic Type, cut with a tail ellipsis on
/// the third line); with no such brew, the bean, "No brews yet" and "Brew
/// Coffee", as on "Brews today". A tap opens the recipe, or the Brew tab
/// when there is none. Dynamic Type is capped where the widget creates
/// this view (`TimerCoffeeWidgets.swift`), so these `@ScaledMetric` fonts
/// read the capped environment.
struct LastRecipeWidgetView: View {
    let entry: WidgetSnapshotEntry

    @ScaledMetric(relativeTo: .body) private var captionSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var itemTitleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 20
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var recipe: WidgetSnapshot.LastRecipe? { entry.snapshot?.lastRecipe }

    /// Whether the header may wrap: up to the `xLarge` text size its two
    /// lines sit in the row the 32 pt glyph sizes, and the name keeps its
    /// three lines. From `xxLarge` the scaled label would outgrow the glyph
    /// and take the recipe name's room, so it keeps one line and shrinks.
    private var headerWraps: Bool { dynamicTypeSize <= .xLarge }

    var body: some View {
        content
            .containerBackground(for: .widget) { Color("WidgetSurface") }
            .widgetURL(recipe.flatMap { WidgetTileLink.recipe(methodId: $0.methodId, recipeId: $0.recipeId) } ?? WidgetTileLink.brewTab)
            .widgetLocale(from: entry.snapshot)
    }

    @ViewBuilder
    private var content: some View {
        if let recipe {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 4) {
                    CoffeicoGlyph(codePoint: Coffeico.glyph(forMethodId: recipe.methodId), size: 32)
                    Spacer(minLength: 4)
                    // A long label ("Последний рецепт", about 80 pt here)
                    // wraps or shrinks a little before it is cut.
                    Text("widgetLastRecipe")
                        .font(.system(size: captionSize))
                        .foregroundStyle(Color("WidgetMutedText"))
                        .lineLimit(headerWraps ? 2 : 1)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.trailing)
                }
                Text(recipe.recipeName)
                    .font(.system(size: itemTitleSize, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("widgetA11yLastRecipe \(recipe.recipeName). \(recipe.methodName)."))
            .accessibilityHint(Text("widgetA11yHintRecipe"))
        } else {
            noBrewContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("widgetNoBrewsYet"))
                .accessibilityHint(Text("widgetA11yHintBrew"))
        }
    }

    /// The no-brew state: the bean glyph where the method glyph sits, the
    /// label beside it, and "Brew Coffee" in the name's place.
    private var noBrewContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                CoffeicoGlyph(codePoint: Coffeico.bean, size: 32)
                Text("widgetNoBrewsYet")
                    .font(.system(size: captionSize))
                    .foregroundStyle(Color("WidgetMutedText"))
                    // As the label above: two lines in the glyph's row.
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            Text("homescreenbrewcoffee")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Brews today (Home Screen, small; Lock Screen accessories)

/// Routes by family: concept A ("Tally") on the Home Screen, the three
/// accessory families on the Lock Screen.
struct BrewsTodayWidgetView: View {
    let entry: WidgetSnapshotEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemSmall: BrewsTodayTileView(entry: entry)
        case .accessoryCircular: BrewsTodayCircularView(entry: entry)
        case .accessoryRectangular: BrewsTodayRectangularView(entry: entry)
        case .accessoryInline: BrewsTodayInlineView(entry: entry)
        default: EmptyView()
        }
    }
}

/// What the small tile and the accessories share: the count of the entry's
/// calendar day, the last brew, and the rounded time of it.
struct BrewsTodayState {
    let count: Int
    let lastBrew: WidgetSnapshot.LastBrew?
    let timeBucket: WidgetRelativeTimeBucket?

    init(entry: WidgetSnapshotEntry) {
        self.count = entry.snapshot.map { widgetBrewCount(in: $0, onDayOf: entry.date) } ?? 0
        self.lastBrew = entry.snapshot?.lastBrew
        if let at = entry.snapshot?.lastBrew?.at {
            self.timeBucket = .bucket(from: Date(timeIntervalSince1970: at), to: entry.date)
        } else {
            self.timeBucket = nil
        }
    }

    var hasHistory: Bool { lastBrew != nil }

    /// The header at zero brews: "No brews today" when there is a history —
    /// brews on earlier days — and "No brews yet" only on a library with
    /// no brew at all.
    var emptyHeaderText: Text {
        hasHistory ? Text("widgetNoBrewsToday") : Text("widgetNoBrewsYet")
    }

    /// The rounded time, as the catalog spells each bucket.
    var timeText: Text? {
        guard let timeBucket else { return nil }
        switch timeBucket {
        case .justNow: return Text("relativeTimeJustNow")
        case .minutes(let count): return Text("relativeTimeMinutesAgo \(count)")
        case .hours(let count): return Text("relativeTimeHoursAgo \(count)")
        case .days(let count): return Text("relativeTimeDaysAgo \(count)")
        case .months(let count): return Text("relativeTimeMonthsAgo \(count)")
        }
    }
}

/// The Home Screen tile: label, count (or "Brew Coffee"), and the two
/// last-brew lines pinned to the bottom. Dynamic Type is capped where the
/// widget creates this view (`TimerCoffeeWidgets.swift`), so these
/// `@ScaledMetric` fonts read the capped environment; under large text the
/// last-brew lines are dropped and what remains is centered.
struct BrewsTodayTileView: View {
    let entry: WidgetSnapshotEntry

    @ScaledMetric(relativeTo: .body) private var captionSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 20
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Under the cap the label may take two lines and the last-brew lines
    /// are dropped; without them the header and the main line are centered.
    private var isLargeText: Bool { dynamicTypeSize >= .xxLarge }

    private var state: BrewsTodayState { BrewsTodayState(entry: entry) }

    var body: some View {
        content
            .widgetURL(WidgetTileLink.lastBrew(state.lastBrew))
            .widgetLocale(from: entry.snapshot)
    }

    private var showsLastBrewLines: Bool { state.hasHistory && !isLargeText }

    var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            // With a count the header keeps one line at the usual text
            // sizes: a second one would take the last-brew lines' room on
            // the smallest tile, and a long label shrinks to fit instead of
            // being cut — to 0.6 of 14 pt for the widest, Greek's and
            // Turkish's ("Παρασκευές σήμερα"), which are also the widget's
            // name in the gallery and keep their words. From `xLarge` the
            // scaled label would not fit one line, and there is room for
            // two beside the last-brew lines. With no brew today there are
            // no last-brew lines, and the empty label may wrap.
            HStack(alignment: .center, spacing: 4) {
                if state.count > 0 {
                    Text("widgetBrewsToday")
                        .font(.system(size: captionSize))
                        .foregroundStyle(Color("WidgetMutedText"))
                        .lineLimit(dynamicTypeSize >= .xLarge ? 2 : 1)
                        .minimumScaleFactor(0.6)
                } else {
                    state.emptyHeaderText
                        .font(.system(size: captionSize))
                        .foregroundStyle(Color("WidgetMutedText"))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                CoffeicoGlyph(codePoint: Coffeico.bean, size: 16)
            }
            if state.count > 0 {
                // Formatted, not verbatim: the count comes in the locale's
                // digits, as the app prints every count.
                Text(state.count, format: .number)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .widgetAccentable()
                    .padding(.top, 4)
            } else {
                Text("homescreenbrewcoffee")
                    .font(.system(size: titleSize, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            if showsLastBrewLines, let lastBrew = state.lastBrew {
                Spacer(minLength: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: lastBrew.methodName)
                        .font(.system(size: captionSize))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    if let timeText = state.timeText {
                        timeText
                            .font(.system(size: captionSize))
                            .foregroundStyle(Color("WidgetMutedText"))
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: showsLastBrewLines ? .topLeading : .center
        )
        .containerBackground(for: .widget) { Color("WidgetSurface") }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityHint(WidgetTileLink.recipeLink(for: state.lastBrew) != nil
            ? Text("widgetA11yHintRecipe")
            : Text("widgetA11yHintBrew"))
    }

    /// "3 brews today. Last brew Hario V60, 2 hours ago." — or, with no brew
    /// today, "No brews today. Last brew …", or on a first day "No brews yet".
    private var accessibilityLabelText: Text {
        guard let lastBrew = state.lastBrew else { return Text("widgetNoBrewsYet") }
        if state.count > 0 {
            return Text("widgetA11yBrewsToday \(state.count) \(lastBrew.methodName) \(state.timeText ?? Text(verbatim: ""))")
        }
        return Text("widgetA11yNoBrewsToday \(lastBrew.methodName) \(state.timeText ?? Text(verbatim: ""))")
    }
}

/// The Lock Screen circle: the bean glyph and the count, in the system's
/// translucent disc (`AccessoryWidgetBackground` is the system's).
struct BrewsTodayCircularView: View {
    let entry: WidgetSnapshotEntry

    private var state: BrewsTodayState { BrewsTodayState(entry: entry) }

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 2) {
                CoffeicoGlyph(codePoint: Coffeico.bean, size: 14)
                Text(state.count, format: .number)
                    .font(.system(size: 18, weight: .semibold))
                    .widgetAccentable()
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetTileLink.lastBrew(state.lastBrew))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.count > 0
            ? Text("widgetBrewsTodayCount \(state.count)")
            : state.emptyHeaderText)
        .widgetLocale(from: entry.snapshot)
    }
}

/// The Lock Screen rectangle: the count line and "Today", then the method
/// glyph and the time of the last brew. With no brew today the header says
/// so and "Today" would say it twice.
struct BrewsTodayRectangularView: View {
    let entry: WidgetSnapshotEntry

    private var state: BrewsTodayState { BrewsTodayState(entry: entry) }

    /// Between the method and the time when the row is spoken: Arabic's
    /// comma in a right-to-left tile, a Latin one elsewhere.
    private var spokenSeparator: String {
        let locale = entry.snapshot.map { Locale(identifier: $0.locale) } ?? Locale.current
        return locale.language.characterDirection == .rightToLeft ? "، " : ", "
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if state.count > 0 {
                Text("diaryMonthBrews \(state.count)")
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .widgetAccentable()
                Text("timePeriodToday")
                    .font(.system(size: 14))
                    .lineLimit(1)
            } else {
                state.emptyHeaderText
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .widgetAccentable()
            }
            if let lastBrew = state.lastBrew, let timeText = state.timeText {
                HStack(alignment: .center, spacing: 4) {
                    CoffeicoGlyph(codePoint: Coffeico.glyph(forMethodId: lastBrew.methodId), size: 14)
                    timeText
                        .font(.system(size: 14))
                        .lineLimit(1)
                }
                // The glyph is hidden from VoiceOver; the row speaks the
                // method and the time itself.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: lastBrew.methodName) + Text(verbatim: spokenSeparator) + timeText)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetTileLink.lastBrew(state.lastBrew))
        .accessibilityElement(children: .combine)
        .widgetLocale(from: entry.snapshot)
    }
}

/// The Lock Screen inline: the bean glyph and one line — "{n} brews today",
/// or "No brews yet" at zero.
struct BrewsTodayInlineView: View {
    let entry: WidgetSnapshotEntry

    private var state: BrewsTodayState { BrewsTodayState(entry: entry) }

    var body: some View {
        // The narrowest slot of the four, shared with the system's date: a
        // sentence ("3 Brühvorgänge heute") is cut in most languages, so a
        // counted day is the bean and the number; VoiceOver still gets the
        // sentence. An empty label shrinks a little before it is cut.
        HStack(alignment: .center, spacing: 6) {
            if state.count > 0 {
                CoffeicoGlyph(codePoint: Coffeico.bean, size: 18)
                    .accessibilityHidden(true)
                Text(state.count, format: .number)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                    .widgetAccentable()
            } else {
                state.emptyHeaderText
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .widgetAccentable()
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetTileLink.lastBrew(state.lastBrew))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.count > 0
            ? Text("widgetBrewsTodayCount \(state.count)")
            : state.emptyHeaderText)
        .widgetLocale(from: entry.snapshot)
    }
}

// MARK: - Brew (Lock Screen, circular only)

/// The app's mark alone, centred in the system's translucent disc:
/// `AccessoryWidgetBackground()`, drawn as the Brews today circle draws
/// it. No text, no branch on the rendering mode: the template image takes
/// the colour the system gives it. The accessory declares an empty
/// container background. The mark is measured on the whole accessory —
/// the widget's configuration declares `contentMarginsDisabled()`, and
/// the mark is 0.775 of the shorter side of the frame the family gives
/// (the notes' share was measured on the accessory's side, not inside
/// the system's margins). One simulator run must confirm the disc and
/// the size: the notes left the disc open ("not found in the
/// documentation"). The snapshot is read for its locale alone, so the
/// spoken label speaks the app's language like every other tile.
struct BrewWidgetView: View {
    let snapshot: WidgetSnapshot?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height) * 0.775
            ZStack {
                AccessoryWidgetBackground()
                Image("AppMark")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: side, height: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WidgetTileLink.brewTab)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("homescreenbrewcoffee"))
        .accessibilityHint(Text("widgetA11yHintBrew"))
        .widgetLocale(from: snapshot)
    }
}
