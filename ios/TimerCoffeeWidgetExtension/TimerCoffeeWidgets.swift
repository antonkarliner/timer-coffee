import WidgetKit
import SwiftUI

// The three widget configurations of audit finding S08-16 (the Live
// Activity is the fourth member of the bundle). Names and descriptions come
// from the extension's String Catalog. Families as Anton settled them on
// 13 Dec 2026: `brew` is the Lock Screen circular accessory only.

/// The method glyph of the last brew whose recipe is still in the library,
/// the label, and the recipe name in three lines.
struct LastRecipeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "last-recipe", provider: WidgetSnapshotProvider(schedule: .lastRecipe)) { entry in
            LastRecipeWidgetView(entry: entry)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .configurationDisplayName(Text("widgetLastRecipe"))
        .description(Text("widgetGalleryLastRecipe"))
        .supportedFamilies([.systemSmall])
    }
}

/// Brews today on the Home Screen, and the count with the last brew in the
/// three Lock Screen accessory families. One name, one description.
struct BrewsTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "brews-today", provider: WidgetSnapshotProvider()) { entry in
            BrewsTodayWidgetView(entry: entry)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .configurationDisplayName(Text("widgetBrewsToday"))
        .description(Text("widgetGalleryBrewsToday"))
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// The app's mark alone in the Lock Screen's circular accessory; a tap
/// opens the Brew tab. The margins are off, so the view measures the mark
/// on the whole accessory. No sample data needed: the view has no state.
struct BrewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "brew", provider: BrewWidgetProvider()) { entry in
            BrewWidgetView(snapshot: entry.snapshot)
        }
        .contentMarginsDisabled()
        .configurationDisplayName(Text("widgetBrew"))
        .description(Text("widgetGalleryBrew"))
        .supportedFamilies([.accessoryCircular])
    }
}
