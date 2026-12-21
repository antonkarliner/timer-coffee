# Café 2026 and Wild Brews

Open Wild Brews in More → Your Coffee. After the first opening this goes to
the album. A sealed pack goes back to its seam. About → Season Specials
replays the story at `/yearly_stats_story_26`. The Home invitation appears
as soon as the app is updated and runs through 15 January 2027. A January
reservation takes priority throughout January.
The invitation shows the café before a visit, a saved wrapper if sealed and
a place setting for a January booking. Dismissing it hides that invitation
while Home stays mounted. It shares a banner slot with contribution thanks.

## Rehearsing a fresh album

Build the native app with `--dart-define=WILD_BREWS_PREVIEW=true` to rehearse
with a fresh album. The banner clock stays on 24 December 2026. The café reads
the active diary and writes album progress to an in-memory database for
that library. Album sync, letter reminders and January reminders are disabled. Reopening the
screen keeps progress. Quitting the process starts a fresh rehearsal.
Omit this flag from production builds.

## Implementation plan and boundaries

1. Build a single read of the active local library in `album.dart`. The
   diary uses local calendar dates, excludes deleted and future entries,
   and only counts newly logged bags whose UUIDv7 includes a date.
   Rhythm uses logged timestamps (finish for a timer, chosen time for a
   manual entry). Archive summaries use edition labels for retrospective
   dates. Private recipe names stay out of exported statistics.
   The order to guess is the unique most frequent recipe, dose and water
   combination, with at least two matching entries. A tied order, a diary
   with only beans and a first visit each have a separate fallback.
2. Play the café with the reusable StoryPlayer in `story.dart`. Enter,
   guess the usual, turn the globe, meet Fig, toast, look up, read Anton’s
   note, receive the gift. Support is voluntary. A known supporter sees
   thanks. Everyone can choose monthly or one-time support or continue to
   the same gift without donating.
3. My globe checks all synced, undeleted 2026 timer completions in one
   authenticated `get_recap_countries_2026` call. Only the two local year
   boundary offsets in minutes go up. Distinct country codes come back.
   The database calls Finish’s `get_brew_peers` for each preceding minute.
   Guests and servers missing the annual RPC (`PGRST202`) keep the labelled
   sample of up to six timed brews. Empty annual results, network failures
   and permission errors never trigger uploads of local brew times.
   Drop matches on exit. Worldwide totals are independent of My globe.
4. Evaluate the rules in time order in `earn.dart`. Store the first
   qualifying snapshot of each design when keeping or opening a pack.
   Reopening preserves the contents of an issued pack, its frozen dates,
   figures and the original sky. The Host and Starkeeper bookend up to
   six highlights. On new packs only, the Host stores a frozen list of
   opening prints and themed letters of up to four more cards each.
   The first letter is ready in the album. Each later brew or logged bag
   after issue makes another available, even while the album is closed. Mail accumulates
   without an expiry date. Up to eight original prints need no scheduled letter.
   Through December 31 in local time, new achievements get immediate
   postscripts. Late imports use the activity date, even in January. The
   mailbox checks through January, and loading the album catches later
   imports. A kept pack holds its mail until the first opening.
   Each extra print uses the existing key and an optional `ps` field
   identifying awards earned together. Per-card `2026:seen.NNN` receipts
   preserve tears across devices. The Host, original ordinal keys, pins
   and snapshots are unchanged. Older clients display extra prints directly.
   After the last postscript is read, the 2026 album includes Fig’s closing
   note from January 1 onward. The note has no badge, alert or read receipt.
   The original print stays pinned across years. Meeting its rule again
   adds one dated stamp per year from 2027, except for keepsakes and
   back issues. Stamps store the date and threshold figure only.
   Apply migrations 20261217120000 and 20261217150000 for mail, stamps
   and partially read letters before distributing this client. The previous constraint rejects the new progress keys.
   Until then, letter progress and stamps wait locally for a retry.
   A ready letter has a tearable envelope. Dismissing it leaves the cards sealed.
   More shows an unread envelope whenever mail is ready. On a saved brew,
   the oldest letter may replace a coffee fact once on this device, with
   a 24-hour gap between surprises. It never replaces a higher-priority card.
   After the first letter, the album and notification settings offer an
   optional local reminder. An unopened letter gets one alert after 48 hours,
   at most once per seven days per device. Opening it locally or syncing
   a read cancels the alert. The switch is per library on this device.
   The album feather leads to Beans → Explore. Only tapping the feather there
   after opening the main pack awards Scout. It works without recommendations or consent.
   Grand Prix 2024 pairs Podium with The Apprentice. Air Mail
   2025 pairs the busiest month with The Postmaster and the busiest day.
   The first day wins a tie. Each back issue needs a brew in that year.
   The newest unopened back issue peeks out under the grid. The clue
   scrolls to it. Only opening it adds its year tab and uncovers the next
   available issue. Dismissing a wrapper keeps it sealed. X on a print
   returns to the current grid. Swipe to slide and tap to flip. A year tab
   links to its original story. The front has the rule and award date, the
   back has a snapshot or keepsake story. The ability is playable on either side.
5. Keep the 58 numbered designs and five extras in `edition.dart`.
   Never recycle a number. Preserve older assets, grading and rule
   semantics when adding an edition. The Stagg slot assumes method ID
   `fellowstagg` and a custom recipe, including saved imports. A soft deletion of that
   recipe leaves previous brews eligible. The method is still a reserved
   slot until the separate seed release.
6. Use the same PrintFace for a card and its PNG. The localized rule
   and Timer.Coffee mark stay on the print. Card statistics are opt-in.
   Invitations and the year image have separate previews. Initials and
   invitation text are transient. Sharing uses the system sheet.
7. Keep January reservations in the current library. Only ask for a
   local notification on explicit opt-in when notifications are enabled.

## Sound and abilities

The first visit starts muted. While muted, the café shows a labelled sound prompt. Café scenes wait
for input and omit Pause. The sound button in the café, pack and album
controls a single `RecapSound` for the route. Starting a new cue replaces
the previous one. Muting, pausing the café, backgrounding, interruptions
and leaving the route stop playback. The device or browser remembers the sound choice across
visits. Restoring it does not play the bell. No setting or event is uploaded. The [sound credits](../../tool/recap/SOUNDS.md)
list the CC0 sources for all 65 clips. With Python 3, NumPy and FFmpeg on PATH, run
`python3 tool/recap/chimes.py --download --preview` to rebuild the WAVs
and listen to `artifacts/cafe-sounds-v4.wav`.

Of the 63 designs, 62 open a replayable ability. The Scout opens coffee
recommendations. `ability.dart` handles details, accessibility, replay
and PNG export. `abilities/stage.dart` draws a shared stage with separate
rhythm, brewer and special painters. New designs should use a permanent
print number, a motif in the appropriate painter and a sound mapped by
`RecapCue.ability`. Read the frozen award. For example, a brewer shows
the first five recorded doses, with a dash for any unknown measurement.
Keep labels readable without motion, with larger text and without sound.
Verify the design with the sample awards in `test/recap/abilities_test.dart`.

## Persistence

Drift schema 42 adds `recap_prints` per library. Each edition key holds
a versioned frozen snapshot and the pin state, or an opened, sealed or
reservation marker. During a verified private handoff the destination
keeps its existing prints, combines pins and remaps the chosen recipe.
Podium recipe IDs follow the same recipe mapping as the transferred brews.
Opened takes precedence over sealed. Even a small new pack has a fixed
opening. A member’s existing Host wins. On a conflict, full letters are
matched by their contents and individual opened prints in a partly shared
letter use insert-only `2026:seen.NNN` markers. An offline client waits for
the winning Host before sending positional progress. Previously issued
albums without a manifest remain fully visible. Schema 43 adds the acknowledged
revision and a pending pin edit token. A guest remains local until a
verified handoff. January reservations and alerts remain device-local.

The companion backend migration creates `public.user_recap_prints` and
`sync_recap_prints`. Migration 20261217010000 and the account export
were deployed on 17 December 2026.
Only a signed-in owner can sync. The first server snapshot wins for each
print. Distinct prints merge. Pins use a per-print revision. The first
edit based on the current revision wins and a stale writer receives
the accepted state. A newer local tap during upload remains pending.
New installs pull the original serialized prints even without a diary.

Sync runs after verified sign-in, at startup, on foregrounding, on album
entry and after edits. Tap the cloud to retry. Check for the cloud with
a tick before uninstalling. A failed transfer leaves the data in Drift.
Device removal warns about unsent prints and pins and removes the local
copy. Deleting the account cascades to its server prints.

### One-time QA reset with live sync

Use the standard build with the reset-aware sync client. Leave
`WILD_BREWS_PREVIEW` off. There is no reset button or client reset RPC.
Only after explicit approval, the operator locks the verified account,
advances its counter and removes its album rows in one transaction. See
`scripts/tests/recap_resets.sql` in the backend for a synthetic example.
Accounts without a reset keep the original array request format.

After a reset, an old build can display its offline copy but cannot sync its
album through the RPC. Open the updated app online on each device. On the
first sync the app discards pre-reset prints, pins, mail, reservations and
opening progress, writes the local counter atomically and cancels that
library’s recap reminders. It then pulls any new collection from another
device. Subsequent sessions resume normal sync with that counter. Unsynced
guest keepsakes lack a counter and stay out of an already reset album.
Diary, bean and recipe transfers continue. Opening a new pack can earn the
same cards again from the unchanged history.

## Engagement analytics

General usage analytics controls the six events below. Each carries an
`action` from [WildBrewsEvent](../services/wild_brews_analytics.dart).
Only sharing also carries a `format` (card, invitation or year).

| Event | What it measures |
| --- | --- |
| `wild_brews_story` | Story starts, including replays, and finishes that reach the pack |
| `wild_brews_album` | Album grid visits, including returns from a card |
| `wild_brews_pack` | Sealing for later, first opening, reopening and archive opening |
| `wild_brews_card` | Grid selections, browsing, flips, powers and saved pin changes |
| `wild_brews_share` | Studio opens, export requests, platform results and errors |
| `wild_brews_mail` | Finish impressions and taps, notification and album taps, and successful letter openings |

A `RecapRoute` screen view can lead to either the story or the album.
Count distinct installations for reach. For completion, pair starts and
finishes in order within a session. Share success reflects a platform
result and cannot establish delivery. A mail tap can precede a cancelled
opening. Card identities, mail content and export payloads stay out of
these events.

## Verification before release

Run `/Users/antonkarliner/flutter/bin/flutter test test/recap` after code
generation. The tests use in-memory databases and a simulated peer response.
Check the full app suite, then verify sharing, sound, backgrounding, the
purchase sheet, an actual guest handoff and a January reminder on approved
devices. Review long translations, right-to-left layouts, card names and
illustrations in context. The sound source is `tool/recap/chimes.py`.
