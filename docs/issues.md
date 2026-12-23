# Issue tracker

Open work for LCS (the Mac app and its server) and SpinRack (iPad and iPhone).
Long-term plans are in [roadmap.md](roadmap.md).

**How to use it:** add new items at the bottom of a table with the next number.
Never reuse a number. When something is finished, move its row to Done with the
date and the PR.

**Next number: 26**

## In progress

| # | Where | Item | Notes |
|---|---|---|---|
| 23 | LCS app and server | Claude helps match metadata | [Design](superpowers/specs/2026-12-23-claude-match-metadata-design.md). Suggests and saves one match at a time |

## Bugs

| # | Where | Item | Notes |
|---|---|---|---|
| 3 | LCS app | A series with no year shows "0" under its title | Seen on Dec 22 with test comics that have no metadata. Probably a year of 0 treated as a real year in `seriesMetaLine` (`lib/widgets/desktop_series_detail.dart`) |
| 4 | LCS app | The sidebar and first run show the SpinRack rack icon, not the LCS comic house | Both use `SpinRackMark`. The LCS mark is `assets/brand/lcs-icon.svg` |
| 5 | Server | `TestOPDSErrorsAndAuth` fails at random, about 1 run in 10 | Also on `main`. It fails while deleting its temp folder. Can turn CI red on any PR |
| 6 | SpinRack | `spread_zoom_test.dart` can time out when the full suite runs | Passes alone |
| 18 | SpinRack | `local_source_test.dart` import tests fail at random when the Mac is busy | Also on `main`. The `settle` helper waits a fixed short time for real file work. Likely fix: wait until the result shows instead |
| 20 | LCS app | ⌘, does nothing while the Add Folder window is open | Seen on Dec 22. Settings opened from the menu once that window was cancelled. The cause isn't confirmed, and the shortcut wasn't tried again |

## To check

| # | Where | Item | Notes |
|---|---|---|---|
| 7 | Server | Offline folders on a real network share | Passed with a disk image that was forced to disconnect (Dec 22). Not tried with a real network share |
| 8 | Server | A share mounted *inside* a comics folder isn't protected when it disconnects | Known gap from server PR 20 |
| 24 | LCS app | The first download: signed, notarized, and updating itself | Scripts and steps are ready, never run on a Mac yet. [Shipping LCS](lcs/shipping.md) |

## Ideas

Not designed yet. Each needs a short design before anyone builds it.

| # | Where | Item | Notes |
|---|---|---|---|
| 10 | LCS app | A more modern look | Ready to start: the Settings screen is merged |
| 11 | Server | Decide what happens to the browser admin site (`/_admin`) | It overlaps the LCS app. Settle this before 10 |
| 21 | LCS app | A clearer name for "Reading server" in Settings | It confused Ryan while setting it up: LCS is a server too. It means the server the iPad reads from, where the reading history is |
| 25 | Server | Join Kavita's volume and Specials folders into one series | Komga's layout already works. [What it would take](lcs/shipping.md#later-libraries-laid-out-for-komga-or-kavita) |

## On GitHub

These SpinRack issues are tracked there. The link has the details.

| # | Item |
|---|---|
| 12 | [Reading Stats opened from More has no back button on phone](https://github.com/rthaines211/spinrack/issues/113) |
| 13 | [Stats charts are silent to VoiceOver](https://github.com/rthaines211/spinrack/issues/101) |
| 14 | [History list can show duplicate or out-of-order rows after a refresh](https://github.com/rthaines211/spinrack/issues/100) |
| 15 | [Issues Finished and Series Completed are always 0 on Komga, Kavita, OPDS and local sources](https://github.com/rthaines211/spinrack/issues/99) |
| 16 | [Streak and pages-per-day chart break across a clock change](https://github.com/rthaines211/spinrack/issues/97) |
| 17 | [In scroll mode, jumps don't move the page but do move saved progress](https://github.com/rthaines211/spinrack/issues/92) |

## Done

| Item | Finished |
|---|---|
| LCS has its own Privacy text (19) | Dec 23, 2026, with the download setup |
| Claude adds series to your queues ([design](superpowers/specs/2026-12-22-claude-reading-queue-design.md)) | Dec 23, 2026, [local-comic-server#22](https://github.com/rthaines211/local-comic-server/pull/22) and [spinrack#160](https://github.com/rthaines211/spinrack/pull/160) |
| Claude suggests what to read next, from the homelab's history ([design](superpowers/specs/2026-12-22-claude-reading-suggestions-design.md)) | Dec 22, 2026, [local-comic-server#21](https://github.com/rthaines211/local-comic-server/pull/21) and [spinrack#158](https://github.com/rthaines211/spinrack/pull/158) |
| The server keeps running when one comics folder is offline | Dec 22, 2026, [spinrack#154](https://github.com/rthaines211/spinrack/pull/154) |
| LCS Settings screen; Inbox hidden without matching data | Dec 22, 2026, [spinrack#153](https://github.com/rthaines211/spinrack/pull/153) |
| LCS opens on a Server page, with Server, Inbox and Series | Dec 22, 2026, [spinrack#152](https://github.com/rthaines211/spinrack/pull/152) |
| Menu bar warning, matching data support, start at login | Dec 22, 2026, [spinrack#151](https://github.com/rthaines211/spinrack/pull/151) |
| The server keeps the series of an offline folder | Dec 22, 2026, [local-comic-server#20](https://github.com/rthaines211/local-comic-server/pull/20) |
