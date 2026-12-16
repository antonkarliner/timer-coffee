# Café 2026 and Wild Brews

Open Wild Brews in More → Your Coffee. After the first opening this goes to
the album. A sealed pack goes back to its seam. About → Seasonal specials
replays the story at `/yearly_stats_story_26`. The home invitation runs from
24 December through 15 January, with a January reservation taking priority.

## Implementation plan and boundaries

1. Build a single read of the active local library in `album.dart`. The
   diary uses local calendar dates, excludes deleted and future entries,
   and only counts newly logged bags whose UUIDv7 includes a date.
   The order to guess is the unique most frequent recipe, dose and water
   combination, with at least two matching entries. A tied order, a diary
   with only beans and a first visit each have a separate fallback.
2. Play the café with the reusable StoryPlayer in `story.dart`. Enter,
   guess the usual, turn the globe, meet Fig, toast, look up, read Anton’s
   note, receive the gift. Support is voluntary. A known supporter sees
   thanks. No action in the shop changes the contents of the pack.
3. Use the existing authenticated peer service only for up to six recorded
   timer completions. Each lookup covers the previous minute. Discard all
   peer information on exit. The worldwide total is water in litres over
   the inclusive 2026 range. A missing result never implies a local match.
4. Evaluate the rules in time order in `earn.dart`. Store the first
   qualifying snapshot of each design when keeping or opening a pack.
   Reopening adds newly qualifying designs and preserves frozen dates,
   figures and the original sky. The Host and Sunkeeper bookend up to
   six highlights. Every earned print goes into the album. Scout is a
   free extra. Podium and Air Mail are back issues for 2024 and 2025.
5. Keep the 58 numbered designs and three extras in `edition.dart`.
   Never recycle a number. Preserve older assets, grading and rule
   semantics when adding an edition. The Stagg slot assumes method ID
   `fellowstagg` and a user-created recipe. Confirm with its seed release.
6. Use the same PrintFace for a card and its PNG. The localized rule
   and Timer.Coffee mark stay on the print. Card statistics are opt-in.
   Invitations and the year image have separate previews. Initials and
   invitation text are transient. Sharing uses the system sheet.
7. Keep January reservations in the current library. Only ask for a
   local notification on explicit opt-in when notifications are enabled.

## Persistence

Drift schema 42 adds `recap_prints` per library. Each edition key holds
a versioned frozen snapshot and the pin state, or an opened, sealed or
reservation marker. During a verified private handoff the destination
keeps its existing prints, combines pins and remaps the chosen recipe.
Opened takes precedence over sealed. Explicit library removal includes
these rows in the local loss warning and deletion.

The synced diary can reconstruct achievements on another device. Exact
prints, pins, reservations and discovery state currently stay on-device.
For cross-device preservation, plan a separate owner-scoped backend
migration and test duplicate prints, conflicting pins and offline retries
before enabling any upload. No remote schema changes are part of this version.

## Verification before release

Run `/Users/antonkarliner/flutter/bin/flutter test test/recap` after code
generation. The tests use in-memory databases and a simulated peer response.
Check the full app suite, then verify sharing, sound, backgrounding, the
purchase sheet, an actual guest handoff and a January reminder on approved
devices. Review long translations, right-to-left layouts, card names and
illustrations in context. The sound source is `tool/recap/chimes.py`.
