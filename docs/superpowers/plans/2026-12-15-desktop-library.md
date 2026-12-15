# Desktop Library Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On the Mac, SpinRack's library screens are laid out for a desktop window: a desktop breakpoint with a persistent sidebar, Mac menus and shortcuts, a first-run flow for the bundled server, Home, Series and a desktop Series detail.

**Architecture:** One new shell branch (`AppShell._buildDesktop`) shows `DesktopSidebar` plus the same `IndexedStack` of destination screens the iPad uses. Mac-only pieces sit behind `isMac` (`lib/config/platform.dart`) and `LayoutBreakpoint.isDesktop`. Native work (folder checks, QR image, Show in Finder, the ComicVine key, closing the window) goes over the existing `app.spinrack/server` channel. Everything else reuses current providers: mirror streams, `reviewQueueProvider`, `statsSummaryProvider`, `queueActionsProvider`, `markIssue`.

**Tech Stack:** Flutter 3.41 / Dart, Riverpod 3, `PlatformMenuBar` (Flutter widgets), Swift (AppKit, CoreImage, Security), XCTest.

**Spec:** `/Users/ryanhaines/Projects/.build-loop/context/spec.md` ("Window and navigation", "First run", "Series detail", "Flavors and features"; phase 3). Roadmap entry `desktop-library`. **Not split:** the plan has 11 tasks, so this PR covers the whole entry.

## Decisions

Ryan's answers to earlier questions: none yet.

Claude's calls for this entry (open to correction):
- **Desktop breakpoint:** `LayoutBreakpoint.isDesktop(context)` = `isMac && width >= 900`. The main window's minimum content size is 960×640, so a normal Mac window is always desktop. A narrower window (full-screen split view) falls back to the iPad rail.
- **Features on the Mac:** Review (shown as **Inbox**), Arcs, Creators and Recap are on in the Mac build when the source is a Gutter/LCS server (spec, "Flavors and features"). This is a new `libraryFeaturesProvider` = `gutterFeaturesProvider || (isMac && isCustomSourceProvider)`, used for destinations, the review count and Recap. `gutterFeaturesProvider` itself is unchanged, so push, Remote and the other personal-only features stay off on the Mac.
- **Sidebar:** Home (the Read destination, labelled Home), Inbox (badge), a Library group (Series = Library, Arcs, Creators, Queues), Collections, Smart Lists, and a footer with the server's state and series count. Clicking the footer opens Settings → Servers until `inbox-server` adds the Server area. Downloads and Stats aren't in the sidebar on the Mac (the server is on this Mac; Stats is reached from Home's Recap card). `SidebarV2` (unreachable since the rail replaced it) is deleted; `DesktopSidebar` takes over its collection and smart-filter rows.
- **Menus:** SpinRack (About, Settings… ⌘,, Services, Hide, Hide Others, Show All, Quit), File (Add Folder… ⇧⌘O, Close Window ⌘W), View (Toggle Sidebar ⌃⌘S, Enter Full Screen from the system), Go (Home ⌥⌘1, Inbox ⌥⌘2, Series ⌥⌘3, Arcs ⌥⌘4, Creators ⌥⌘5, Queues ⌥⌘6), Window (Minimize, Zoom, Bring All to Front). Plus ⌘F, which opens Series and focuses its search. ⌘1–⌘3 are left free for the reader's layouts (`mac-reader`), and ⌘K for the palette (`inbox-server`). ⌘W closes the window and the server keeps running (macos-target behaviour).
- **First run** shows only on the Mac, at a launch where the server has no folders and pref `mac_first_run_done` isn't set. Once shown, it stays up until Done, even after folders are added. A migrated LCS install (folders already imported) skips it.
- **Folder check** is done in Swift (the supervisor already owns the bookmarks): each folder reports `writable` and `hasComics` (any `.cbz .cbr .cb7 .pdf` file at any depth; the enumeration stops at the first match and runs off the main thread). Continue needs at least one folder with comics. Folders with none show a warning and are kept unless the user removes them.
- **QR code** comes from CoreImage (`CIQRCodeGenerator`) over the channel, so there's no new pub dependency. It encodes the first LAN URL from `status.urls`, which is what SpinRack's onboarding asks for.
- **The ComicVine key** is kept in the login keychain (same service as the password, account `GUTTER_COMICVINE_KEY`) and passed to the helper as the env var `GUTTER_COMICVINE_KEY` (`main.go` reads it), not written into `config.yaml`. Saving it restarts the helper.
- **"Download matching data"** (spec decision 6) is not in this entry. It needs ComicVine's redistribution terms confirmed first, and its download host is unresolved. It goes with `inbox-server`, which owns matching.
- **Series detail on the desktop** replaces the grid in the content area: click a series, the detail fills the pane, and Back (or Esc) returns. It doesn't use the 40% split panel, because the Issues table needs the width. The iPad split view is unchanged.
- **Show in Finder** reveals `<series.folderPath>/<issue.name>` if that file exists, else the series folder. `folder_path` is absolute on Gutter servers. It's only offered when the source is this Mac's server (`baseUrl` starts with `http://127.0.0.1:`).
- **Add to queue** adds the issue's series to a queue: queues are series lists (`QueueActions.addSeries`).
- **Files tab:** the folder path (Copy, Show in Finder) and one row per issue with its file name and the existing `WritebackBadge` when `writebackStatus` is set. The Mac writes `writeback_disabled: true`, so badges show only for servers where writeback was turned on elsewhere.

## Global Constraints

- Never touch the `:8081` LCS on this Mac, its database, lcs.haineshome.org or the homelab container. Manual Mac runs use the dev settings from CLAUDE.md (Build & Run → Mac): `defaults write com.ryanhaines.spinrack port -int 18081`, `migratedFromLCS -bool true`, `keychainService -string com.ryanhaines.spinrack.server.dev`, a throwaway library from gutter-server's `scripts/mk-dev-library.sh` in `/tmp/spinrack-dev-library`. To see first run again: `defaults delete com.ryanhaines.spinrack folderBookmarks`, and remove the `flutter.mac_first_run_done` key from the app's shared preferences.
- Never write under `~/Mounts`. Never check out branches in `~/Projects/gutter-server`.
- Read platform as `isMac` / `isAndroid`, never `Platform.isMacOS`. Tests that need the Mac set `isMac = true` and reset it in `tearDown`; `flutter_test_config.dart` keeps the suite iOS.
- Use `macServerClientProvider`, never `MacServer()`.
- Riverpod 3 patterns from CLAUDE.md (no `StateProvider`, `.value`). Don't `dart format` whole files.
- Copy rules: "SpinRack" (never all caps), "Inbox" on the Mac for what the iPad calls Review. No "Longbox"/"Gutter" as the app name (`brand_name_guard_test`). Writeback isn't mentioned in first run.
- Image URLs only via `issueCoverUrlProvider` / `SourceUrls` (`source_url_guard_test`).

## Review Focus

1. **A network share that's slow or asleep when added in first run**: the row shows "Checking…", the UI never blocks, and the check finishes or reports offline. Test: `testHasComicsRunsOffMainAndReportsNilWhileChecking` (Task 3).
2. **Every folder added in first run is empty or wrong**: Continue stays disabled with a clear line, and the server never scans an empty root silently. Test: `continue needs a folder with comics` (Task 5).
3. **A non-LCS source on the Mac (Komga/Kavita/OPDS/local)**: no Inbox, Arcs or Creators rows, and no endpoint calls that would hit Komga's HTML 200. Test: `komga source hides LCS rows` (Task 2).
4. **Multi-select then mark read on 50+ issues**: every issue is marked through the local-first path, the table keeps its selection and sort, and nothing blocks. Test: `mark read applies to every selected issue` (Task 9).
5. **The window is resized below the desktop width or goes full screen**: the shell switches between the sidebar and the rail without losing the destination or the open series. Test: `resizing keeps destination` (Task 2).

---

### Task 1: Desktop breakpoint, Mac library features, window minimum size

**Files:**
- Modify: `lib/config/layout_breakpoint.dart`, `lib/providers/providers.dart`, `lib/providers/navigation_provider.dart`, `lib/providers/review_provider.dart`, `macos/Runner/MainFlutterWindow.swift`
- Test: `test/config/desktop_breakpoint_test.dart`

**Interfaces:**
- Produces: `static const double desktop = 900.0;` and `static bool isDesktop(BuildContext context)` on `LayoutBreakpoint`. `final libraryFeaturesProvider = Provider<bool>((ref) => ref.watch(gutterFeaturesProvider) || (isMac && ref.watch(isCustomSourceProvider)));` in `providers.dart`. `hiddenDestinationsProvider` and `reviewCountProvider` watch `libraryFeaturesProvider` instead of `gutterFeaturesProvider`.

- [ ] **Step 1: Write the failing tests** in `desktop_breakpoint_test.dart`: `isDesktop is false off the Mac at 1400 wide`; `isDesktop is true on the Mac at 1000 and false at 800` (set `isMac = true`, pump a `MediaQuery` of that width); `store Mac build with a custom source shows review, arcs, creators` (`isStore = true; isMac = true`, `ProviderContainer` overriding `isCustomSourceProvider` with `true`, expect `hiddenDestinationsProvider` is empty); `store Mac build with Komga hides them` (`isCustomSourceProvider` false → equals `storeHiddenDestinations`); `store iPad build unchanged` (`isMac = false`, custom source → `storeHiddenDestinations`). Reset `isStore`/`isMac` in `tearDown`.
- [ ] **Step 2: Run** `flutter test test/config/desktop_breakpoint_test.dart`. Expected: FAIL (`isDesktop` and `libraryFeaturesProvider` undefined).
- [ ] **Step 3: Implement** the interfaces above. In `MainFlutterWindow.awakeFromNib` set `contentMinSize = NSSize(width: 960, height: 640)`, and grow the frame to at least that if it's smaller.
- [ ] **Step 4: Run** the test file, then `flutter test test/providers test/widgets`. Expected: PASS.
- [ ] **Step 5: Commit** (`git add -A`, `git commit -F <msgfile>`): "Desktop breakpoint; Inbox, Arcs and Creators on the Mac with an LCS source".

### Task 2: Desktop sidebar and shell

**Files:**
- Create: `lib/widgets/desktop_sidebar.dart`
- Modify: `lib/widgets/app_shell.dart`, `lib/widgets/icon_rail.dart` (drop the `SidebarV2` comment)
- Delete: `lib/widgets/sidebar_v2.dart`
- Test: `test/widgets/desktop_sidebar_test.dart`

**Interfaces:**
- Consumes: `LayoutBreakpoint.isDesktop`, `libraryFeaturesProvider`/`hiddenDestinationsProvider` (Task 1), `macServerProvider` (`MacServerStatus.state`), `libraryProvider` (series count), `collectionsProvider`, `smartFilterListProvider`, `activeCollectionProvider`, `librarySmartFilterProvider`, `reviewCountProvider`.
- Produces: `class DesktopSidebar extends ConsumerWidget` (width 232). `final sidebarVisibleProvider = NotifierProvider<SidebarVisibleNotifier, bool>(...)` with `void toggle()` (default true, not persisted). `AppShell` builds `_buildDesktop` when `isDesktop`: `[if (sidebarVisible) DesktopSidebar(), hairline, Expanded(IndexedStack as _buildTablet)]`. Pull the `IndexedStack` + `ScanIndicator` column out of `_buildTablet` into one helper that both use.

- [ ] **Step 1: Write the failing widget tests** (1280×800 surface, `isMac = true`, overrides for `issueCoverPathsProvider`, `macServerProvider`, `libraryProvider`, `reviewCountProvider` = 12, `collectionsProvider`/`smartFilterListProvider` with one item each, `gutterFeaturesProvider` handled through `isCustomSourceProvider` = true):
  - `shows sidebar rows`: finds `Home`, `Inbox`, `Series`, `Arcs`, `Creators`, `Queues`, the collection's name, the smart list's name, the text `12` (badge), and the footer `Running · 3 series` (state `running` capitalised; count = `libraryProvider` length).
  - `komga source hides LCS rows`: `isCustomSourceProvider` false → no `Inbox`, `Arcs`, `Creators`.
  - `tapping a collection opens Series filtered`: tap it → `navigationProvider` is `library`, `activeCollectionProvider` is its id, `librarySmartFilterProvider` is cleared.
  - `footer opens Servers`: tap the footer → a `ServersScreen` is pushed.
  - `resizing keeps destination`: go to `arcs`, resize to 800 wide → `IconRail` shows and `navigationProvider` is still `arcs`; back to 1280 → `DesktopSidebar` shows.
  - `toggle hides the sidebar`: `sidebarVisibleProvider.notifier.toggle()` → no `DesktopSidebar`.
- [ ] **Step 2: Run** `flutter test test/widgets/desktop_sidebar_test.dart`. Expected: FAIL (no `DesktopSidebar`).
- [ ] **Step 3: Implement.** Rows follow `SidebarV2`'s `_NavRow`/`_GroupHeader` look (13pt rows, accent fill on the active row, 10pt uppercase group headers "Library", "Collections", "Smart Lists"), with the `SpinRackMark` and the `wordmarkText` in `AppTheme.wordmarkStyle` at the top. Collections and Smart Lists groups are omitted when empty or when `!libraryFeaturesProvider`. Footer: a status dot (green running/scanning, amber offline, grey stopped) and "This Mac", with `<State> · <n> series` below it, shown only when `macServerProvider` isn't null. Leave room at the top for the traffic lights (28pt).
- [ ] **Step 4: Run** the test file and `flutter test test/widgets`. Expected: PASS.
- [ ] **Step 5: Commit**: "Desktop sidebar on the Mac".

### Task 3: Channel additions in Swift and Dart

**Files:**
- Modify: `macos/Runner/ServerSupervisor.swift`, `macos/Runner/ServerChannel.swift`, `macos/Runner/Keychain.swift`, `lib/services/mac_server.dart`
- Test: `macos/RunnerTests/ServerSupervisorTests.swift`, `test/services/mac_server_test.dart` (create if missing)

**Interfaces:**
- Produces (Swift → status map): each `folders` entry gains `"writable": Bool` (`FileManager.isWritableFile(atPath:)` and not `volumeIsReadOnlyKey`) and `"hasComics": Bool?` (nil while checking). `static func folderHasComics(_ url: URL) -> Bool`: a `FileManager.enumerator` that skips hidden files and package contents and returns true at the first file whose lowercased extension is in `["cbz", "cbr", "cb7", "pdf"]`. It runs on a background queue per folder, keyed by path and cached until the folder list changes, and calls `changed()` when done.
- Produces (channel methods): `qrCode {text}` → PNG `FlutterStandardTypedData` (CIQRCodeGenerator, correction "M", scaled ×10, no interpolation); `revealInFinder {path}` → `NSWorkspace.activateFileViewerSelecting` on the path if it exists, else its parent; `setComicVineKey {key}` → keychain account `GUTTER_COMICVINE_KEY` (empty deletes it), then `restart()`; `hasComicVineKey` → Bool; `closeWindow` → `NSApp.mainWindow?.performClose(nil)`; `openUrl {url}` → `NSWorkspace.shared.open` for `https` URLs only (others are ignored). `launch()` sets `env["GUTTER_COMICVINE_KEY"]` when the key exists.
- Produces (Dart): `MacFolder` gains `final bool writable; final bool? hasComics;` (`fromMap` defaults: writable true, hasComics null). `MacServer` methods: `Future<Uint8List> qrCode(String text)`, `Future<void> revealInFinder(String path)`, `Future<void> setComicVineKey(String key)`, `Future<bool> hasComicVineKey()`, `Future<void> closeWindow()`, `Future<void> openUrl(String url)`.

- [ ] **Step 1: Write the failing tests.** XCTest: `testHasComicsFindsNestedFile` (temp dir `a/b/c/x.CBZ` → true), `testHasComicsFalseForEmptyTree` (only `.txt`/`.jpg` → false), `testHasComicsRunsOffMainAndReportsNilWhileChecking` (status right after adding a folder has `hasComics` = NSNull/nil; after waiting on an expectation it's true), `testComicVineKeyPassedAsEnv` (with the dev keychain service from the test setup, the env built for launch contains `GUTTER_COMICVINE_KEY`; pull env building into `func helperEnvironment() -> [String: String]` to test it). Dart: `fromMap reads writable and hasComics` (missing keys → `true`/`null`), and `qrCode returns bytes` with a mocked `MethodChannel` (`TestDefaultBinaryMessengerBinding`).
- [ ] **Step 2: Run** `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'` and `flutter test test/services/mac_server_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** both again. Expected: PASS (all earlier supervisor tests too).
- [ ] **Step 5: Commit**: "Server channel: folder checks, QR code, Show in Finder, ComicVine key, close window".

### Task 4: Mac menus and shortcuts

**Files:**
- Create: `lib/widgets/mac_menus.dart`
- Modify: `lib/app.dart` (wrap `home` in `MacMenus` when `isMac`), `lib/screens/library_screen.dart` (search `FocusNode` reachable from outside)
- Test: `test/widgets/mac_menus_test.dart`

**Interfaces:**
- Consumes: `navigationProvider`, `sidebarVisibleProvider` (Task 2), `macServerClientProvider` (`addFolder`, `closeWindow`; Task 3).
- Produces: `List<PlatformMenuItem> macMenus(MacMenuActions a)`: a pure function with the menus from Decisions. `class MacMenuActions { final VoidCallback settings, addFolder, closeWindow, toggleSidebar, find; final void Function(NavDestination) go; }`. `class MacMenus extends ConsumerWidget` wraps its child in `PlatformMenuBar(menus: macMenus(...))`, plus `Shortcuts`/`Actions` for ⌘F so it also works while a text field has focus. `final librarySearchFocusProvider = Provider<FocusNode>(...)` (disposed with the provider), used by the Library search field.
- Provided items: `about`, `servicesSubmenu`, `hide`, `hideOtherApplications`, `showAllApplications`, `quit`, `toggleFullScreen`, `minimizeWindow`, `zoomWindow`, `arrangeWindowsInFront`, each behind `PlatformProvidedMenuItem.hasMenu`. Settings… pushes `SettingsScreen` on `navigatorKey`. Go items for hidden destinations are omitted (read `hiddenDestinationsProvider`).

- [ ] **Step 1: Write the failing tests:** `menus have the expected titles` (`SpinRack`, `File`, `View`, `Go`, `Window`); `settings is cmd-comma` (find the `PlatformMenuItem` labelled `Settings…`, its `shortcut` equals `SingleActivator(LogicalKeyboardKey.comma, meta: true)`); `go items call go` (invoke Series' `onSelected` → `go(NavDestination.library)` recorded); `add folder is shift-cmd-O`; `close window is cmd-W`. Widget test `cmd-F focuses library search` (desktop surface, `isMac = true`, send ⌘F → `navigationProvider` is `library` and `librarySearchFocusProvider` has focus). Under test, wrap with `MacMenus(useMenuBar: false)` so no platform channel is touched; the default is true.
- [ ] **Step 2: Run** `flutter test test/widgets/mac_menus_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** the test file. Expected: PASS. Manual check comes in Task 11 (⌘C/⌘V still work in a text field once Flutter owns the menu bar; if not, add an Edit menu with Cut/Copy/Paste/Select All that send `CopySelectionTextIntent` etc. via `Actions.invoke` on the primary focus).
- [ ] **Step 5: Commit**: "Mac menus and shortcuts".

### Task 5: First run, part 1: gate and folders

**Files:**
- Create: `lib/providers/mac_first_run_provider.dart`, `lib/screens/mac_first_run_screen.dart`
- Modify: `lib/app.dart`
- Test: `test/screens/mac_first_run_screen_test.dart`

**Interfaces:**
- Consumes: `macServerProvider`, `macServerClientProvider` (`addFolder`, `removeFolder`), `MacFolder.writable/hasComics` (Task 3), `sharedPrefsProvider`.
- Produces: `class MacFirstRunNotifier extends Notifier<bool?>`: null until the first status arrives; then `true` if `isMac && pref 'mac_first_run_done' != true && status.folders.isEmpty`, else `false`. Once true, it stays true until `void finish()`, which sets the pref and makes it `false`. `final macFirstRunProvider = NotifierProvider<MacFirstRunNotifier, bool?>(...)`. In `app.dart`, when `isMac`: `null` → the splash's child is an empty scaffold; `true` → `MacFirstRunScreen`; else the existing `needsServer ? Onboarding : AppShell`. `class MacFirstRunScreen extends ConsumerStatefulWidget` holds a step index (`folders`, `scan`, `ipad`, `metadata`). This task builds the `folders` step.
- Folders step copy: title "Choose your comics folders", line "Add each folder or network share that holds comics. SpinRack finds comics in folders at any depth." Button **Add Folder…**. Each row: folder name in bold, full path below, a "read-only" pill when `!writable`, "Checking…" while `hasComics == null`, a warning row "No comics found in this folder or its subfolders" when `false`, and a remove (×) button. Footer: **Continue** (enabled only when some folder has `hasComics == true`); when folders exist but none has comics, the line "None of these folders has comics yet. Add another folder to continue."

- [ ] **Step 1: Write the failing tests** (desktop surface, `isMac = true`, a fake `MacServer` subclass overriding `status`/`addFolder`/`removeFolder` with a `changes` controller, injected via `macServerClientProvider`): `shows first run with no folders and no pref`; `skips first run when folders exist at launch`; `skips first run when the pref is set`; `stays on first run after a folder is added`; `read-only pill and checking state` (folder `writable: false, hasComics: null` → finds `read-only` and `Checking…`); `continue needs a folder with comics` (one `hasComics: false` → Continue disabled + the warning line; add one with `true` → enabled).
- [ ] **Step 2: Run** `flutter test test/screens/mac_first_run_screen_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** the test file and `flutter test test/app_test.dart` (if it exists; otherwise the whole `test/widgets`). Expected: PASS.
- [ ] **Step 5: Commit**: "Mac first run: choose and check folders".

### Task 6: First run, part 2: live scan, iPad pairing, ComicVine key

**Files:**
- Modify: `lib/screens/mac_first_run_screen.dart`
- Test: `test/screens/mac_first_run_screen_test.dart`

**Interfaces:**
- Consumes: `macServerProvider` (`state`, `scanned`, `total`, `urls`, `password`), `libraryProvider` (series stream), `syncEngineProvider` (`sync({bool force})`), `MacServer.qrCode`, `setComicVineKey`, `hasComicVineKey` (Task 3), `macFirstRunProvider.notifier.finish()` (Task 5).
- **Scan step:** title "Scanning your library". Line: `Found <scanned> of ~<total>` while `state == 'scanning'` (`Found <n> comics` once running; `Starting the server…` before it's up). Below it, a cover grid of `libraryProvider` series (newest first, at most 60 tiles, `SeriesGridTile` without tap). While the step shows, each status push calls `ref.read(syncEngineProvider)?.sync()` at most once per 5 s, so covers fill in as they're found. **Continue** is always enabled ("the scan keeps going in the background").
- **iPad step:** title "Read on your iPad". Line: "In SpinRack on your iPad, add a server with this address and password." The address is the first `urls` entry that isn't `127.0.0.1`, else `localUrl`, with a Copy button. A 180pt QR image of that address, from `qrCode`. The password is hidden (`••••••`) with Show and Copy. With no LAN address, the line "This Mac isn't on a network right now. Connect it to Wi-Fi to read on your iPad." replaces the QR.
- **Metadata step:** title "Metadata (optional)". Line: "A free ComicVine API key fills in series details like publisher, years and creators. You can add it later in Settings." A text field labelled "ComicVine API key" and a "Get a key" button that opens `https://comicvine.gamespot.com/api/` with `MacServer.openUrl` (Task 3; the iOS `open_url` channel is skipped on the Mac, and there's no `url_launcher` dependency). Buttons: **Skip** and **Save** (Save calls `setComicVineKey`; both then call `finish()`). Writeback is not mentioned.

- [ ] **Step 1: Write the failing tests:** `scan step counts and grows the grid` (status `scanning, scanned 312, total 1700` → `Found 312 of ~1,700`, with a thousands separator; pushing a second `libraryProvider` value with 3 series → 3 `SeriesGridTile`s); `scan step syncs at most every 5 seconds` (fake `SyncEngine` counter: 3 status pushes within 1 s → 1 sync); `ipad step shows LAN address, QR and hidden password` (urls `['http://127.0.0.1:18081','http://192.168.1.20:18081']` → finds `http://192.168.1.20:18081`, an `Image` from the fake `qrCode`, no plain password until Show is tapped); `ipad step without LAN` (only loopback → the Wi-Fi line, no `Image`); `save key finishes` (enter `abc`, Save → fake records `setComicVineKey('abc')`, and `macFirstRunProvider` is false); `skip finishes without a key`.
- [ ] **Step 2: Run** the test file. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** the steps above.
- [ ] **Step 4: Run** the test file. Expected: PASS.
- [ ] **Step 5: Commit**: "Mac first run: live scan, iPad pairing, ComicVine key".

### Task 7: Home on the desktop

**Files:**
- Modify: `lib/screens/read_screen.dart`, `lib/widgets/desktop_sidebar.dart` (Home label only if needed)
- Create: `lib/widgets/home_cards.dart`
- Test: `test/screens/read_screen_desktop_test.dart`

**Interfaces:**
- Consumes: `reviewCountProvider`, `libraryFeaturesProvider` (Task 1), `statsSummaryProvider` (`thisWeek.issuesFinished`, `thisWeek.timeReadS`), `navigationProvider`, `RecapScreen`.
- Produces: `class InboxCard extends ConsumerWidget`, which shows only when `reviewCountProvider > 0`: "`<n>` series need a look" with **Review ▸**, which calls `go(NavDestination.review)`. `class WeekCard extends ConsumerWidget`, which shows only when `libraryFeaturesProvider` and `thisWeek.issuesFinished > 0`: "This week: `<n>` issues · `<h>h <m>m`" (minutes only under an hour, e.g. `45m`), with **Recap ▸**, which pushes `RecapScreen`. On the desktop, `ReadScreen` lays these two cards out in one row after its shelves. The page title is "Home" on the desktop ("Read" elsewhere). Shelf order stays Continue Reading, Up next, Just added (the spec's Recently Added).

- [ ] **Step 1: Write the failing tests** (desktop surface, `isMac = true`, the read-tab overrides `read_screen` tests already use): `inbox card with count` (12 → `12 series need a look`; tap Review → `navigationProvider` is `review`); `no inbox card at zero`; `week card formats time` (`issuesFinished 9, timeReadS 11400` → `This week: 9 issues · 3h 10m`); `week card under an hour` (`2700` → `45m`); `no cards off desktop` (`isMac = false`); `title is Home on desktop`.
- [ ] **Step 2: Run** `flutter test test/screens/read_screen_desktop_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces above. Pluralise "issue"/"issues" and "series" stays "series".
- [ ] **Step 4: Run** the test file and `flutter test test/screens`. Expected: PASS.
- [ ] **Step 5: Commit**: "Home on the Mac: Inbox and week cards".

### Task 8: Desktop Series detail: header, banner, tabs; Series grid opens it

**Files:**
- Create: `lib/widgets/desktop_series_detail.dart`
- Modify: `lib/screens/library_screen.dart` (on desktop, `_selectedSeriesId` swaps the grid for `DesktopSeriesDetail` instead of opening the split)
- Test: `test/widgets/desktop_series_detail_test.dart`

**Interfaces:**
- Consumes: `seriesDetailProvider(id)` (`SeriesDetail`), `reviewQueueProvider` (`items[].seriesId`), `navigationProvider`, the `readerRoute` the panel's resume button uses (copy how `SeriesDetailPanel._buildResumeLabel` picks the resume issue: in-progress first, else first unread).
- Produces: `class DesktopSeriesDetail extends ConsumerStatefulWidget { final String seriesId; final VoidCallback onBack; }`. Header: cover (160 wide) | name, then `publisher · <first year>–<last year>` (first = `startYear ?? year`, last = the latest year among the issues' `coverDate`s; one year if they're equal; omit missing parts), then creators (writer/penciller from the series, joined with ", "), then a progress bar with `<read> of <total> read`, then **Continue #n** (`Start #n` when nothing's been read, `Read again` when all are read; `One-shot` series say Continue/Start without a number). A tab bar: **Issues** | **Files**; Task 9 fills Issues and Task 10 fills Files (placeholders until then). Banner above the tabs when the series is in `reviewQueueProvider`: "Not matched yet." + **Review**, which calls `go(NavDestination.review)`; only when `libraryFeaturesProvider`. A Back button and Esc both call `onBack`.
- In `LibraryScreen`, when `LayoutBreakpoint.isDesktop(context)`, a tile tap sets `_selectedSeriesId` and the body becomes `DesktopSeriesDetail`. Back clears it. Grid scroll position is kept: keep the grid mounted under an `Offstage`.

- [ ] **Step 1: Write the failing tests** (desktop surface, `isMac = true`, `seriesDetailProvider` override with a 3-issue series: publisher `DC`, years 2016–2020, writer `Tom King`, issue #2 in progress): `header shows publisher, years, creators, progress` (`DC · 2016–2020`, `Tom King`, `0 of 3 read`); `continue names the in-progress issue` (`Continue #2`); `start when unread` (`Start #1`); `banner when unmatched` (review queue has the series → `Not matched yet.`; tap Review → nav is `review`); `no banner when matched`; `esc goes back` (send Esc → `onBack` called). In `library_screen` tests: `desktop tap opens full detail, not split` (`find.byType(DesktopSeriesDetail)`, `find.byType(SeriesDetailPanel)` none).
- [ ] **Step 2: Run** the test file. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** it and `flutter test test/screens/library_screen_test.dart test/widgets`. Expected: PASS (the iPad split tests unchanged).
- [ ] **Step 5: Commit**: "Desktop series detail header, unmatched banner, tabs".

### Task 9: Issues table: sort, multi-select, context menu

**Files:**
- Create: `lib/widgets/issues_table.dart`, `lib/services/table_selection.dart`
- Modify: `lib/widgets/desktop_series_detail.dart` (Issues tab)
- Test: `test/services/table_selection_test.dart`, `test/widgets/issues_table_test.dart`

**Interfaces:**
- Consumes: `SeriesIssue`, `markIssue({ref, issue, seriesId, read})` (`series_action_sheet.dart`), `queuesProvider`/`queueActionsProvider.addSeries(queue, seriesId)`, `MacServer.revealInFinder` (Task 3), `issueCoverUrlProvider`, the reader open the panel uses.
- Produces: `class TableSelection { Set<int> get selected; void click(int i); void toggle(int i); void extend(int i); void all(int count); void clear(); }`: plain click selects only `i` and sets the anchor; `toggle` (⌘-click) flips `i` and sets the anchor; `extend` (⇧-click) selects anchor..i inclusive, replacing the previous range. `enum IssueSort { number, title, date, pages, status }` with ascending/descending. Number sort is natural (`2` < `10`, `1.5` between `1` and `2`; missing numbers last). `class IssuesTable extends ConsumerStatefulWidget { final String seriesId; final List<SeriesIssue> issues; }`.
- Columns: `#`, Title (`title ?? displayName`), Cover date, Pages (`totalPages`), Status (Unread / `Page n of m` / Read). Header click sorts by that column, a second click reverses it, and an arrow shows the direction. Selection is kept by issue id across sorts. ⌘A selects all. Double-click or Return opens the reader on the first selected issue. Right-click opens a menu (`showMenu` at the pointer): **Mark as Read**, **Mark as Unread** (each applied to every selected issue, or the clicked row when it isn't selected), **Add to Queue ▸** (submenu of queue names; adds the series), **Show in Finder** (only when the source is this Mac's server; one issue: `<folderPath>/<issue.name>`).

- [ ] **Step 1: Write the failing tests.** `table_selection_test.dart`: `click selects one`, `toggle adds and removes`, `extend selects range from anchor` (click 2, extend 5 → {2,3,4,5}; extend 0 → {0,1,2}), `all selects count`. `issues_table_test.dart` (5 issues numbered `1, 2, 10, 1.5, null`): `default sort is natural number` (row order 1, 1.5, 2, 10, then the null); `header click reverses`; `selection survives sort` (select #10, sort by title → #10 still selected); `mark read applies to every selected issue` (select 3 via ⇧-click, right-click, Mark as Read → a fake marker records exactly those 3 ids with `read: true`; inject the marker via a `@visibleForTesting` `markIssueOverride` parameter defaulting to `markIssue`); `show in finder hidden for remote sources` (source `https://lcs.example` → no `Show in Finder`); `show in finder reveals the file` (`127.0.0.1` source → fake records `/lib/Saga/Saga 001.cbz`).
- [ ] **Step 2: Run** both test files. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** both. Expected: PASS.
- [ ] **Step 5: Commit**: "Issues table with sort, multi-select and context menu".

### Task 10: Files tab

**Files:**
- Modify: `lib/widgets/desktop_series_detail.dart` (Files tab)
- Test: `test/widgets/desktop_series_detail_test.dart`

**Interfaces:**
- Consumes: `SeriesDetail.series.folderPath`, `SeriesIssue.name`, `writebackStatus`, `writebackError`, `WritebackBadge` (`issue_list_view.dart`), `MacServer.revealInFinder`.
- Produces: the Files tab with the folder path (selectable text) plus **Copy** and **Show in Finder** (only for this Mac's server), then one row per issue: the file name (`issue.name`), and a `WritebackBadge` with `writebackError` as its tooltip when `writebackStatus != null`. With an empty `folderPath` (Komga/Kavita/OPDS), the tab shows "This source doesn't share file locations." and no rows.

- [ ] **Step 1: Write the failing tests:** `files tab shows path and files` (path `/lib/Saga`, `Saga 001.cbz` row); `copy puts the path on the clipboard` (mock the `SystemChannels.platform` `Clipboard.setData` call); `writeback badge only when status set`; `empty path explains`.
- [ ] **Step 2: Run** the test file. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** the test file. Expected: PASS.
- [ ] **Step 5: Commit**: "Series Files tab".

### Task 11: Run it on the Mac, docs, full suite

**Files:**
- Modify: `CLAUDE.md` (a **Desktop (Mac)** bullet under Architecture: the breakpoint, `DesktopSidebar`, `libraryFeaturesProvider`, `MacMenus`, `macFirstRunProvider`/`mac_first_run_done`, `DesktopSeriesDetail`/`IssuesTable`, the new channel methods, and the ⌘ shortcuts reserved for `mac-reader`/`inbox-server`; update the Responsive Layout section; remove the `SidebarV2` mentions), `docs/app-store/` only if it describes Mac screens (keep it true to the build)
- Screenshots: `/Users/ryanhaines/Projects/.build-loop/logs/desktop-library-*.png`

- [ ] **Step 1: Full suite.** Run `flutter analyze` (no new issues) and `flutter test`. Expected: PASS, apart from the two known flakes in CLAUDE.md, which must pass when run alone.
- [ ] **Step 2: Swift tests.** `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'`. Expected: PASS.
- [ ] **Step 3: Build.** `FLUTTER_XCODE_ARCHS=arm64 make mac-debug` (fetch gutter-server first: `git -C ~/Projects/gutter-server fetch`), then `macos/scripts/check-helper.sh build/macos/Build/Products/Debug/SpinRack.app`. Expected: build succeeds, and the check passes.
- [ ] **Step 4: Manual run with the dev settings** from Global Constraints (port 18081, dev keychain service, throwaway library, no folder bookmarks). Check, and screenshot each (`screencapture -l <windowid>` or `screencapture -R`) to the logs directory: first run (add `/tmp/spinrack-dev-library`, plus an empty `/tmp/spinrack-empty`, and see its warning), the live scan grid, the iPad step with a QR, skipping the key; then the sidebar with Home, Inbox, Series, Arcs, Creators, Queues and the footer; Home's cards; Series → a series → header, Issues table (sort, ⇧-click, right-click → Mark as Read, Show in Finder opens Finder), the Files tab; menus: ⌘, opens Settings, ⌘F focuses search, ⌘W closes the window and the server keeps running (menu bar item still shows Running), ⌃⌘S hides the sidebar, Enter Full Screen works, ⌘C/⌘V work in the search field. Fix anything that fails (with a test where it's logic) before going on.
- [ ] **Step 5: Commit**: "Desktop library: docs and Mac run".
