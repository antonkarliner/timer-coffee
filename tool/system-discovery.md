# System discovery

## What ships

| Surface | Scope |
| --- | --- |
| iOS 17+ Home Screen | Last recipe opens the most recent available recipe. Brews today shows the count and latest brewing method. |
| iOS 17+ Lock Screen | Brews today supports inline, circular and rectangular layouts. The circular Brew button opens the Brew tab. The existing Live Activity stays in the same widget bundle. |
| iOS 16+ Shortcuts | Open a recipe, browse a method, Brew Again, open Diary, Beans or Favorites, find recipes, get details, calculate amounts and open a recipe with a dose |
| Siri App Shortcuts | Recipe, method, Brew Again, Diary and Beans have localized phrases. For example, “Brew again with Timer.Coffee”. |
| iOS 18+ Spotlight | Indexed recipe and method entities with stable IDs. Personal content uses a separate protected index. |
| iOS 27 with a supporting compiler | Assistant-only system.open schema for the same catalog. Assistant availability depends on the device and OS. |
| iOS Home Screen quick actions | Last recipe shows the recipe name and brewer icon. For personal recipes it uses a generic icon and no name when Personal recipes is off or unavailable. My Beans and Brew Diary are available even without a recent brew. |
| Android launcher | Last recipe, My Beans, Brew Again and Brew Diary appear when available within the launcher limit. Android 8+ launchers that support pins can add a recipe from its detail screen. |
| Android 12+ AppSearch | System-visible recipe documents with localized labels, aliases, method and a launch URL. Each launcher decides what it displays. Android pins remain limited to built-in recipes. |

Android 16 AppFunctions are a public-catalog-only debug experiment. Enable them with `-PcatalogAppFunctions=true` to test search, details and amount calculation through AppFunctionManager. The release manifest excludes the service. Validate the official Jetpack toolchain, schema generation, Connected Apps enrollment and actual Gemini invocation before shipping this integration.

## Data and navigation

Flutter watches recipes, localizations and brewing methods in the active local library after onboarding. Personal recipes include both created recipes and imported copies, even for offline guests. They are enabled by default on supported devices. **Settings → Privacy & data → Personal recipes** changes one preference on that device across all accounts. It leaves the built-in catalog available.

Numeric IDs represent built-in recipes. Personal recipes use a stable opaque ID derived from the local partition and recipe ID. A tap resolves it against live recipes in the active library, including the current visibility settings. When a guest library migrates and the app assigns new recipe IDs, a saved shortcut may need the recipe selected again. Raw account IDs, import references, attribution, steps, notes and preferences are excluded from the discovery payload. The iOS first-run fallback uses only the bundled seed. iOS stores personal recipe names and brew parameters separately under complete file protection. Android AppSearch keeps only searchable names, methods, aliases and an opaque launch link in the personal namespace.

Edits, deletion, undo, method visibility and locale changes refresh the catalog. Opt-out and a library change request removal of personal results. A failed operation is retried when Flutter publishes the next snapshot. Deletion disables affected Android pins and restoration enables them again.

The app writes a separate widget snapshot to `group.timer.coffee` under `widget.snapshot`. Its 64 most recent brew times determine the daily count. The newest brew and newest available recipe can differ after a deletion. Widgets show the active library independently of the Personal recipes setting. The app clears the snapshot on a library change and refreshes it on edits, sync, resume and language changes. WidgetKit schedules the actual refresh.

Widget taps and system actions wait for a ready navigator. A widget recipe link carries a public ID or an opaque personal ID. The app resolves the current recipe and method before navigation and falls back to Brew if the recipe is gone. Opening a widget leaves onboarding and any active brew intact. A widget tap does not enable discovery or republish a private recipe.

Brew Again resolves the latest repeatable diary entry locally. The user reviews the recipe before continuing. Opening the shortcut does not start a timer. Bag names and history stay out of system indexes.

General analytics records `discovery_launch` with source, action and handling outcome. Handled means the app accepted a navigation request. It says nothing about a completed brew. Direct recipe, method and repeat flows carry `discovery_source` to brew events only with both categories enabled. Voice text and search queries are excluded.

## Verification

Run the normal Flutter setup, route generator, analyzer and tests from AGENTS.md. Run `bash ios/DiscoveryTests/run.sh` on a Mac with Xcode 27 to validate availability, extracted metadata, phrase translations, widget catalog parity, search, calculations and queue handling. The script formats widget counts at 1, 2, 5, 21 and 101 in every locale. It writes disposable fixtures under `TMPDIR`. For the protected cache test, run on an unlocked Mac where protected writes are available.

From android/, use the Gradle version in gradle/wrapper/gradle-wrapper.properties. Substitute the corresponding installed Gradle binary if the wrapper script is absent. Run `./gradlew :app:testDebugUnitTest :app:assembleDebug`. For the experiment, run `./gradlew -PcatalogAppFunctions=true :app:assembleDebug :app:assembleDebugAndroidTest`. On an isolated Android 16 test device, install the debug app, finish onboarding and wait for indexing. Install the test APK and run `adb shell am instrument -w com.coffee.timer.test/androidx.test.runner.AndroidJUnitRunner`. Confirm the platform index and system calls separately.

For a small guest fixture, add `-e personalRecipeIds "p_…,p_…"` before the instrumentation runner with the expected opaque IDs. Pass an empty string after switching personal discovery off. This checks the actual app database in AppSearch alongside the separate 65-recipe test index. The test only reads the first page of up to 100 personal results. On the offline Android 16 Pixel emulator on 15 December 2026, the app index passed all three states (two personal results, zero, two). Pixel Launcher showed no recipe card and listed only Contacts and Play Store in Apps in Search.

Before release, verify on actual devices.

1. Launch from a terminated app and again while open. Confirm one destination per tap and no replay from Android Recents. Verify onboarding and an active brew stay in place.
2. On iPhone, try a localized Siri phrase, tap a Spotlight match and run a Shortcuts workflow from Find Recipes to Get Recipe Details. Verify locked-device authentication for personal sections.
3. For recipe 105, calculate with 18 g and expect 300 ml. Open with dose, cancel and confirm saved values did not change.
4. Pin a recipe on Android. Switch languages, hide and restore its method, change launcher icon and repeat. Check the system result, pin label and destination.
5. As an offline guest, create a recipe and open its search result. Rename, delete and restore it. With an imported copy, repeat the search in a different app language.
6. Turn off Personal recipes. Confirm both kinds disappear from search, previously saved personal recipe intents stop resolving, and built-ins still work. Restart, change accounts and confirm the switch stays off. Turn it back on and check only the current library returns.
7. Switch accounts, remove the previous bag and try Brew Again. Check review values, the missing bag and the empty diary fallback.
8. Add Last recipe and Brews today to the Home Screen, then add Brew and Brews today to the Lock Screen. Check a guest-created recipe and a saved import with Personal recipes both on and off. Verify a tap opens the live recipe exactly once after a cold launch, a rename or a change of method. Delete the recipe and check that a stale tap opens Brew.
9. Check local midnight, a language change, right-to-left layout, larger text, and the Live Activity during an active brew.
10. After opening the update, long-press the app icon on iOS and Android. Verify Start brewing is gone. On iPhone, brew a personal Chemex recipe and check its name and brewer. Turn off Personal recipes and check that Last recipe still opens it with no subtitle and the generic coffee maker icon. Switch libraries and check that no previous title or brewer remains.
