# SpinRack for Mac: one app that serves, manages and reads comics

Date: 2026-12-14. Status: draft for approval.
Repos: `~/Projects/gutter` (SpinRack, Flutter) and `~/Projects/gutter-server` (LCS server, Go, plus today's `macapp/`).

## Intent

Today LCS on the Mac is a menu bar icon, a small Settings window, and a web console at `/_admin`. All reading happens in SpinRack on iPad and iPhone. Ryan wants a real app UI on the Mac, both for reading and for managing the library, and asked to aim high ("shoot for the moon").

The app runs its own server on the Mac. It's also meant to be downloaded by other people, not just Ryan, so first run, empty states and error states have to be polished.

Success: someone with a folder (or NAS share) of CBZ/CBR files installs one app, picks their folders, and within minutes is reading on the Mac and on their iPad, with metadata matching as a pleasant yes/no inbox rather than an admin chore.

## Goals

- One Mac app, SpinRack, that supervises the LCS server and is its main front end: library, reader, management.
- The same screens and features as SpinRack on iPad, laid out for a desktop window.
- Several library folders, including network shares, and comics found at any folder depth.
- Metadata review as a keyboard-driven Inbox.
- Shipped as a direct download (Developer ID, notarized).

## Non-goals (v1)

- Connecting the Mac app to a remote LCS server (for example the homelab copy). The API-client design must not rule it out, but there's no UI for it in v1.
- Mac App Store build: that comes in v1.x.
- Per-person accounts. It stays one shared password, as today.
- Widgets, Spotlight indexing, Quick Look for CBZ.
- Removing the web console. It stays for headless and Docker users.

## Anti-goals

- Anything that renames, moves or writes files without the user asking. Writeback and organize stay off by default, are previewed per series, and are never bulk by default. One bad rename of a stranger's library would sink the app.
- Deleting series because a network share is offline. Offline is a normal, visible state.
- A Mac app that's just the web console in a window.
- Splitting into two Mac apps that users have to keep in step.

## Approaches considered

| | Approach | Trade-off |
|---|---|---|
| A | All-native Swift app (SwiftUI shell, AppKit reader), as a client of the LCS API | Best Mac feel, one window per comic. But it rewrites the library, reader, Inbox and sync that SpinRack already has (~56k lines of Dart), and every future feature gets built twice. |
| **B (chosen)** | **SpinRack gains a macOS target and becomes the Mac app; the LCS server supervisor moves into its macOS runner** | Reuses SpinRack's screens, API client, cache and reader; one product on Mac and iPad. It feels less native than A, and Flutter's multi-window support is limited, so the reader opens inside the main window in v1. |
| C | Two Mac apps: LCS (menu bar server plus native management screens) and SpinRack for Mac (reader) | Two installs to explain and keep in step. |

Ryan picked B because it reuses what's built and gives one product on Mac and iPad. Wrapping the web console in a web view was dropped: it isn't the app being asked for.

## Decisions Ryan made

1. Approach B: SpinRack becomes the Mac app with the server built in.
2. On the user's own Macs the app runs its own server. Remote-server mode is not v1.
3. First release is a direct download (Developer ID). The App Store comes later.
4. The scanner looks inside nested folders: any folder that directly holds comic files is a series, at any depth.
5. SpinRack is `~/Projects/gutter`, and it gets rebranded to SpinRack. The build flavors currently say "Longbox" (personal) and "Gutter" (store), in the `Makefile`.
6. Matching data for other people: the app offers the ComicVine dump as a download (matching needs `localcv_db_path`, see `gutter-server/config.example.yaml`; matching is off without it). First run gets an optional "Download matching data" step showing the size, and the server is pointed at the file. **Gate before public release:** confirm that ComicVine's terms allow redistributing the dump. If they don't, the public v1 ships without matching (the Inbox shows only for users who supply their own dump) and live-API matching becomes v1.x work.

Claude's calls, open to correction:
- One shared password in v1 (accounts later).
- The rebrand is the first piece of work, so the Mac build ships under the right name.
- Product shape follows the Fable design review below.
- **Migration from today's LCS app:** a one-time import on first launch when an old LCS install is found (sandbox container `~/Library/Containers/com.ryanhaines.gutter.server` or `Application Support/Gutter`). It carries over the folder choice, port and keychain password, so paired iPads keep working. It doesn't copy the database: the new app rescans. If the old app is still running, the new one asks to quit it rather than fight over the port.
- **Updates:** Sparkle, with a signed appcast built by Woodpecker CI. Server fixes ship inside app updates (the Go helper is bundled).
- **One Mac target in v1:** the public build. Ryan uses it too. A personal-flavor Mac build (push, Claude, labeller) is later work.

## Product design

### Window and navigation

One main window with a sidebar. The sidebar is mostly the library. Management lives in one **Inbox** item (with a badge) and a **Server** area, because most people who download the app mainly read.

```
┌ Sidebar ─────────┬─────────────────────────────────────────────┐
│ Home             │ Continue Reading                            │
│ Inbox (12)       │ [cover][cover][cover][cover]                │
│ ── Library ──    │ Up Next (queues)                            │
│ Series           │ Recently Added                              │
│ Arcs             │ ┌ 12 series need a look ─── Review ▸ ┐      │
│ Creators         │ └─────────────────────────────────────┘     │
│ Queues           │ This week: 9 issues · 3h 10m   Recap ▸      │
│ ── Collections ──│                                             │
│ ── Smart Lists ──│                                             │
│                  │                                             │
│ ● This Mac       │                                             │
│   Running · 4,812│ ← click opens Server                        │
└──────────────────┴─────────────────────────────────────────────┘
```

- The menu bar icon stays (from today's `macapp`). Closing the window leaves the server running. The Dock icon shows only while a window is open.
- ⌘K is a search and command palette: series, issues, creators, arcs, plus commands like "Rescan".
- Standard Mac menus and shortcuts: ⌘F, ⌘, (Settings), ⌘W, full screen.

### First run

1. Choose folders: **Add Folder…** as many times as needed, local or network. Each row shows a "read-only" pill if the volume can't be written.
2. **Folder check before scanning**: report folders with no comics at any depth, so an obvious mistake shows up before the scan.
3. A live scan: covers fill a grid as they're found ("Found 312 of ~1,700"), not a bare progress bar.
4. "Read on your iPad": the server address, a QR code and the password.
5. Optional: a ComicVine key for metadata. Writeback isn't mentioned at all.

### Series detail

Header with cover, publisher, years, creators and read progress, plus a **Continue #n** button. An Issues table: sortable, multi-select, context menu with mark read/unread, add to queue, Show in Finder. A Files tab shows the folder path and per-issue writeback status and errors, if writeback is on. Unmatched series show a "Not matched yet. Review" banner that links to the Inbox.

### Inbox (the signature screen)

```
┌ Needs review (12) ┬───────────────────────────────────────────┐
│ ▸ Batman (2016)   │  Your folder            Best guess        │
│   Saga            │  [cover]       ≟        [cover]           │
│   …               │  85 files · 2016-20     DC · 2016 · 85    │
│ ─ Organize (3)    │                                           │
│ ─ Failed (1)      │  [N] Not this  [S] Search…  [⏎] Confirm   │
│                   │  [X] Don't match               8 of 12 ▸  │
└───────────────────┴───────────────────────────────────────────┘
   [ Confirm 41 high-confidence matches ]
```

- Keyboard-first with auto-advance (as `server/admin/templates/match_review.html` does today). ⌘Z undoes by unconfirming.
- Search… opens a sheet of cover results.
- Organize (v1.x) shows old path → new path per series, applied one series at a time with confirmation.
- On read-only sources, Organize and Writeback are replaced by one line explaining why.
- Empty state: "All caught up. 214 series matched."

### Server area

Tabs: **Status · Sources · Devices · Metadata · Logs**.
- **Status:** running state, Start/Stop/Restart, addresses with copy buttons (LAN and Tailscale), password with show/copy, launch at login, library counts, scan progress with Cancel, a health list (database, covers, each source online, ComicVine key).
- **Sources:** library folders with add/remove, read-only and online/offline per source, Retry for offline ones.
- **Devices:** connect cards (SpinRack QR, KOReader steps, OPDS URL) and a "seen recently" list (needs server work, see below).
- **Metadata:** ComicVine/Metron keys, the writeback opt-in (behind a sheet that says exactly what it does to files), scan schedule.
- **Logs:** helper log and activity, with "Copy diagnostics".

States to design: server stopped (the library still browses from cache, with a banner and Start), crash (last log lines plus Copy diagnostics), port in use (name it and offer the next free port), source offline (amber row, series kept, pages won't open), scanning.

### Reader (Mac)

Built on SpinRack's existing reader (`lib/screens/reader_screen.dart` and its services), adapted for desktop input:
- Layouts: single, double with automatic spread pairing (cover and landscape pages stay single), continuous vertical. ⌘1, ⌘2, ⌘3.
- Fit height, fit width, original size. Pinch to zoom around the cursor. Two-finger double tap toggles fit and 100%.
- Paging with trackpad swipe, arrow keys, space and shift-space, and clicks on the left or right third. Right-to-left mode per series flips swipes, arrows, spread order and the scrubber.
- A scrubber with page thumbnails, ⌘G to go to a page.
- Chrome hides after 2 seconds idle. Native full screen.
- Progress syncs with SpinRack on other devices ("iPad is on page 19. Jump?").
- **Guided view:** SpinRack already detects panels on the device with CoreML (`ios/Runner/PanelBridge.swift`, `lib/services/panel_detector.dart`). CoreML runs on macOS, so the bridge can be ported, and guided view works for everyone, not only for books with server-side sidecars.
- v1 opens the reader inside the main window (Flutter multi-window is limited). One window per comic is v2.

## Architecture

- **SpinRack gets a `macos/` Flutter target.** Its Swift runner hosts:
  - the server supervisor, moved from `gutter-server/macapp/GutterServer/Server.swift`: spawn the Go helper, restart on exit, logs, keychain password
  - folder bookmarks
  - the menu bar item
  These talk to Dart over a MethodChannel (`app.spinrack/server`).
- **The Go helper binary is bundled** in the app (`Contents/MacOS/gutter-server`), built and signed by a build phase like `macapp/build-helper.sh`. The parent-death watchdog in `main.go` (~line 45) stays.
- **The app talks to its own server over the same HTTP JSON API** SpinRack uses today, at `127.0.0.1:<port>`. There's no direct database or archive access from Dart or Swift. That keeps one source of truth and leaves remote-server mode open later.
- **Layout:** SpinRack already has `lib/config/layout_breakpoint.dart` and wide layouts on some screens. The Mac adds a desktop breakpoint with a persistent sidebar, Mac menus (`PlatformMenuBar`) and keyboard shortcuts.
- **Native bridges to port to macOS:** `PanelBridge` (CoreML, should port nearly as is). `PushBridge` isn't needed on the Mac (the Mac doesn't receive SpinRack pushes in v1).
- **Packages:** check each dependency in `pubspec.yaml` for macOS support at build time. `flutter_volume_controller` and `screen_brightness` are iOS reader niceties and can be skipped on macOS. `in_app_purchase` and `in_app_review` are off on the direct-download build.
- **Sandbox:** the direct-download build is hardened runtime and notarized. Whether it's sandboxed is the builder's call (today's `LCS (Developer ID)` scheme isn't). Folder access uses bookmarks either way, so the App Store build later is a smaller step.
- **Data location:** the direct-download build uses `~/Library/Application Support/SpinRack` (today's Developer ID build uses `Application Support/Gutter`).

## Flavors and features

SpinRack has two flavors (`lib/config/flavor.dart`, the `Makefile`). **Personal** ("Longbox", `com.ryanhaines.comicReaderApp`) has everything. **Store** ("Gutter", `com.ryanhaines.gutter`, on the App Store with a Pro in-app purchase) hides push, Claude, Review, Creators, Arcs, Remote, the labeller, Recap and the log viewer. `gutterFeaturesProvider` gates the Gutter-server-only features.

The Mac app for other people is built on the store flavor, but this design puts the Inbox (Review), Arcs, Creators and Recap at its centre.

**Claude's call (Ryan was unsure):**
- The v1 direct download is **free, with everything unlocked**. Pro is App Store only, so the Mac build has `in_app_purchase` off and counts as Pro.
- Review, Arcs, Creators and Recap are on in the public Mac build when the source is an LCS server.
- The iPad App Store app is unchanged in v1.
- Pricing (and whether these features come to the iPad store build) gets decided before the Mac App Store build in v1.x.

SpinRack also reads from Komga, Kavita, OPDS and local files. Those sources stay available on the Mac. The server area and Inbox show only for the bundled LCS server.

## Server work (gutter-server)

The real cost of the project. Each item benefits SpinRack on iPad and the web console too.

| Change | Why |
|---|---|
| Repeatable `-bookmark` (one per root), so `cfg.ComicDirs` holds several folders (`main.go:49` currently replaces them with one) | Multiple library folders |
| Scanner recursion: any folder that directly holds comic files is a series, at any depth (`server/scanner.go`, the phase 1 enumeration ~line 92) | Decision 4. Today ~530 Timeless Tales issues are missed |
| JSON endpoints for admin actions that are HTML form posts under `/_admin/` today: match run, confirm-all, unconfirm, set volume, repin, organize plan/apply, writeback toggle, scan schedule, add/remove dirs. Keep the mutual-exclusion guards in `server/admin/admin.go` (~60-112) | Inbox and Server area |
| An event stream (SSE) for scan, match, organize and writeback jobs | Live progress without polling |
| Logs and activity as JSON | Server ▸ Logs, diagnostics |
| A page manifest per comic (width and height per page) | Spread pairing without downloading every page |
| Page thumbnails | Reader scrubber |
| A device registry with last seen | Devices list |
| Per-source flags: writable, online | Read-only and offline states |
| Issue-level search | ⌘K |
| Version and capabilities in `/healthz` | Older servers, and remote mode later |

These changes reach the homelab container whenever it updates. Recursion especially: series IDs come from folder names, so most existing series keep their IDs, but a parent folder that holds a few files of its own becomes a series too. Test against a copy of the homelab library database before shipping.

## Phasing

0. **Rebrand** SpinRack (display names, bundle IDs as needed, icons and strings) in `~/Projects/gutter`.
1. **Server groundwork:** multiple roots, recursion, JSON admin API, events, source flags, `/healthz` version.
2. **macOS target:** SpinRack builds and runs on the Mac against a local server, with the supervisor, menu bar, folders and bundled helper. That replaces `gutter-server/macapp`.
3. **v1 screens:** desktop layout and sidebar, first run, Home, Series, Series detail, reader on Mac with spreads, RTL, scrubber and guided view, Inbox for matching, Server area, ⌘K. Developer ID, notarized.
4. **v1.x:** Organize and writeback opt-in flows, editing collections and smart lists, Mac App Store build.
5. **v2 and moonshot:** one window per comic, connecting to remote servers, iPad remote and handoff, widgets, Spotlight, Quick Look, per-person accounts, offline downloads from remote servers.

Riskiest parts, hardest first: the JSON admin API (size, plus keeping the guards); bookmarks to SMB shares (stale after unmount, sleep and wake); making the reader feel native on the Mac in Flutter; renames and writeback on other people's libraries.

## Left to the builder

- The exact JSON shapes of the new endpoints, and the SSE event format.
- How the rebrand handles the existing bundle IDs and App Store listing (keep store IDs where changing them would lose installs).
- Whether the direct-download build is sandboxed.
- Which SpinRack screens need desktop-specific layouts and which work as they are at a wide breakpoint.
- What happens to `gutter-server/macapp` once SpinRack for Mac replaces it (retire or keep as a minimal server-only app).

<!-- flow-decisions:start -->
## Decisions

| Who | Stage | Decision | Why | Confirmed |
|---|---|---|---|---|
| You | Brainstorm | SpinRack (Flutter, ~/Projects/gutter) gains a macOS target and becomes the Mac app, with the LCS server supervisor built in (Approach B) | Reuses ~56k lines of reader/library code; one product on Mac and iPad | ✓ |
| You | Brainstorm | On the user's own Macs the app runs its own server; remote-server mode is not v1 | User answered "own server" | ✓ |
| You | Brainstorm | First Mac release is a direct download (Developer ID); Mac App Store build follows in v1.x | Faster, fewer sandbox limits on SMB and multiple folders | ✓ |
| You | Brainstorm | Scanner recurses: any folder holding comic files becomes a series at any depth | Fixes the ~530 missed issues and the first-run trap for new users | ✓ |
| Claude | Build · Task 2 | adoptFolderCase also builds root-relative ids (via store.RootOf, falling back to the parent dir) | Otherwise a case-only rename of a nested series would migrate its issues to Base(dir)-relative ids that don't resolve | pending |
| You | Build | Same-named folders under different parents stay separate series; twins merge only when they share a parent | Base-name merging hid real issues (Variant Covers); user confirmed keep separate | ✓ |
| Claude | Build · Task 6 | Nested series id = per-segment slugs of the root-relative path joined by "--"; top-level ids stay slugify(name) | Makes twins require a shared parent, can't collide with a plain slug, and leaves existing ids alone | pending |
<!-- flow-decisions:end -->
