# LCS Server-First Layout: Five-PR Plan

> **For agentic workers:** each PR section is one session's job. Use superpowers:test-driven-development, and superpowers:executing-plans task by task. Read the spec first.

**Goal:** Make LCS open on, and be organised around, the server it runs.

**Architecture:** The Flutter window gets a Server page, a shorter sidebar and Mac-only Settings. The Swift runner reports problems and matching data over the existing `app.spinrack/server` channel. `gutter-server` learns that a folder can be offline without its series being pruned.

**Tech stack:** Flutter/Riverpod 3, Swift/AppKit, Go/SQLite.

**Spec:** `docs/superpowers/specs/2026-12-22-lcs-server-first-layout-design.md`

## Waves and file ownership

| PR | Wave | Repo | Owns these files | Starts when |
|---|---|---|---|---|
| 1 Server page and sidebar | 1 | gutter | `lib/` except the files PRs 2 and 3 own; `CLAUDE.md` | now |
| 3 Swift plumbing, menu bar, first run | 1 | gutter | `macos/`, `lib/screens/mac_first_run_screen.dart` and its tests | now |
| 4 Keep offline series | 1 | gutter-server | that repo | now |
| 2 Settings and Inbox | 2 | gutter | new `lib/screens/mac_settings_screen.dart`, `lib/widgets/mac_menus.dart`, the Inbox condition in `lib/providers/navigation_provider.dart`, the filter chips in `lib/screens/library_screen.dart`, `CLAUDE.md` | 1 and 3 are merged (done Dec 22) |
| 5 Serve while a folder is offline | 2 | gutter | `macos/Runner/ServerSupervisor.swift`, `macos/Runner/StatusMenu.swift` and their tests, `macos/scripts/check-helper.sh`, `lib/screens/mac_server_screen.dart` and its tests | 3 and 4 are merged (done Dec 22) |

A session that needs a change in a file it doesn't own stops and says so.

## Global constraints

- iPad, iPhone and Android behaviour must not change. Everything new is behind `isMac` (`lib/config/platform.dart`), never `Platform.isMacOS`.
- Never touch the real LCS: not port 8081, its `~/Library/Application Support/SpinRack` folder, its preferences or its keychain items.
- **Sessions do not launch the Mac app.** All builds share one preferences domain and support folder, so parallel runs would collide. Widget, Swift and Go tests only; the app itself is checked from the coordinating session.
- Nothing renames, moves or writes comic files. `writeback_disabled: true` stays.
- `macServerClientProvider` is the only `MacServer`; never call `MacServer()` in app code.
- Don't run `dart format` on whole files. No attribution lines in commits or PRs.
- Each session opens its PR against `main` and stops there. It never merges.
- Copy says "server", "comics folder", "offline", as in `GLOSSARY.md`.

## Shared interface (in the base commit)

Dart, `lib/services/mac_server.dart`:

- `MacServerStatus.problem`: `String?`, one of `'offline'`, `'port'`, `'crash'`, `'other'`, or null. Null until PR 3's Swift side sends it.
- `MacServerStatus.matchingData`: `String?`, the matching data file's path, or null when matching is off.
- `showLogs()`, `setLaunchAtLogin(bool on)`: the Swift side exists already.
- `chooseMatchingData()`, `clearMatchingData()`, `copyDiagnostics()`: PR 3 adds the Swift side.

Go, `gutter-server` command line (PR 4 produces, PR 5 consumes):

- `-offline <path>`, repeatable: a comics folder that exists in the library but can't be reached. It's used alongside `-bookmark` for the reachable ones.

## Review focus

1. A share unmounts mid-scan and leaves an empty folder: no series or progress is lost (PR 4).
2. A Mac that already has a Komga server selected: LCS shows its own server, and the saved Komga entry is still stored (PR 1).
3. The window is under 900 pt wide in a full-screen split: Server and Series are still reachable, removed pages aren't (PR 1).
4. The server is stopped when the window opens: the Server page shows Start, not a loading state or an onboarding form (PR 1).
5. The user cancels the matching data file panel: nothing changes and the server isn't restarted (PR 3).

---

## PR 1: Server page and sidebar

### Task 1: Navigation

**Files:** `lib/providers/navigation_provider.dart`, `lib/widgets/app_shell.dart`, `lib/widgets/icon_rail.dart`, `lib/widgets/mac_menus.dart`; tests beside the existing ones.

**Produces:** `NavDestination.server`, appended last. `homeDestination`: `server` when `isMac`, else `read`.

- [ ] Failing tests: on the Mac `navigationProvider` starts at `server`; `go(read)`, `go(arcs)`, `go(creators)` and `go(queues)` all land on `server`; off the Mac it starts at `read` and `go(server)` lands on `read`.
- [ ] Implement. `hiddenDestinationsProvider` on the Mac is `{read, downloads, queues, arcs, creators, stats, settings}` plus `review` without `libraryFeaturesProvider`; off the Mac it gains `server`. Every fallback to `NavDestination.read` in `navigation_provider.dart` and `app_shell.dart` uses `homeDestination`. `AppShell.tabletScreens` gets the page in enum order.
- [ ] The narrow Mac window's `IconRail` shows only Server, Inbox and Series. Test it at 800 wide.
- [ ] Go menu: Server ⌥⌘1, Inbox ⌥⌘2, Series ⌥⌘3, nothing else. Update `mac_menus_test.dart`.
- [ ] Run the full `flutter test`; commit.

### Task 2: LCS always uses its own server

**Files:** `lib/providers/mac_server_provider.dart`, `lib/providers/source_provider.dart`, `lib/app.dart`; `test/providers/mac_server_provider_test.dart`.

- [ ] Failing tests: with a Komga default source saved, an up status makes the active source `http://127.0.0.1:<port>`; the Komga source is still in the list, unchanged; a second status adds no second local source; a port or password change updates the local source in place and keeps its id.
- [ ] Implement by selecting or adding a local source. Never edit, delete or "forget" another source: forgetting removes its data.
- [ ] Test: with the server stopped and no source yet, `ComicReaderApp` shows the shell on the Mac, not `OnboardingScreen`.
- [ ] Commit.

### Task 3: Server page

**Files:** create `lib/screens/mac_server_screen.dart` and `test/screens/mac_server_screen_test.dart`. Move the address, QR and password block out of `_IpadStep` only by copying what's needed: `mac_first_run_screen.dart` belongs to PR 3.

**Produces:** `class MacServerScreen extends ConsumerWidget`; `List<ServerProblem> serverProblems(MacServerStatus s, int reviewCount)`, pure, in the same file.

Sections in order: Status, Needs attention, Connect a device, Folders.

- [ ] Failing tests for `serverProblems`: one row per folder with `online == false`; `suggestedPort != null` gives a port row; `problem == 'crash'` gives a crash row; `state == 'stopped'` with a non-empty `detail` and no other row gives that detail; `reviewCount > 0` gives a review row; a healthy status gives an empty list.
- [ ] Failing widget tests: "Needs attention" is absent when there are no problems; stopped shows Start and not Stop; running shows Stop and Restart; scanning shows "120 of 400"; the offline row's Retry calls `retry()`; the port row's button "Use port 8082" calls `setPort(8082)` then `start()`; the crash row's button calls `showLogs()`; the review row goes to `review`; the password is hidden until Show; Remove asks first, with "Your files aren't touched.", and only then calls `removeFolder`; no LAN address shows the not-on-a-network line and no QR code; no text says "connected device".
- [ ] While a folder is offline and the state is `offline`, the page says the server is stopped until the folder is back. This is true until PR 5.
- [ ] Implement; commit.

### Task 4: Sidebar and series page

**Files:** `lib/widgets/desktop_sidebar.dart`, `lib/widgets/desktop_series_detail.dart`, `lib/screens/library_screen.dart`; their tests.

- [ ] Failing sidebar tests: rows are Server, Inbox, Series, then collections and smart lists; Home, Arcs, Creators, Queues and "This Mac" are absent; the Server row has a state dot with a semantic label such as "Server, running".
- [ ] Failing series tests: the button reads "Read", is not a `FilledButton`, and opens `resumeIssueOf`; double-click still opens an issue.
- [ ] Failing Series test: with the server stopped, the library still lists from the mirror under a banner "The server is stopped." with a "Server" button that goes to `server`.
- [ ] Delete what this leaves unused: `home_cards.dart` and the Read screen's desktop branch, if nothing else uses them.
- [ ] Update `CLAUDE.md`'s Desktop (Mac) section. Run the full suite and `flutter analyze`; commit; open the PR.

---

## PR 3: Swift plumbing, menu bar and first run

### Task 1: Problem, matching data and diagnostics

**Files:** `macos/Runner/ServerSupervisor.swift`, `macos/Runner/ServerChannel.swift`, `macos/RunnerTests/ServerSupervisorTests.swift`.

- [ ] Failing tests: `status()["problem"]` is `offline` when a folder holds the start, `port` when the port is taken, `crash` after the helper exits by itself, `other` for any other failed start, and null when the user stopped it, when it's running, and when there are no folders.
- [ ] Implement as a stored value set where `detail` is set, and cleared on a successful start and on `stop()`.
- [ ] `config.yaml` stays the only store for matching data, so a path someone added by hand counts. Failing tests: `status()["matchingData"]` returns `localcv_db_path` from `config.yaml`, unquoted; `setMatchingData(_ url: URL?)` writes or removes just that line and keeps every other line; a path with a space or a quote survives a round trip.
- [ ] Channel: `chooseMatchingData` (one-file panel; cancel changes nothing and doesn't restart), `clearMatchingData`, `copyDiagnostics`.
- [ ] `diagnostics() -> String`: app and macOS version, state, problem, detail, port, folder paths with their flags, and the last 200 lines of `helper.log`. Failing test: with a password and ComicVine key set, and both present in the log, neither appears in the text.
- [ ] Commit.

### Task 2: Menu bar warning

**Files:** `macos/Runner/StatusMenu.swift`, tests in `macos/RunnerTests/`.

**Produces:** `static func warns(_ problem: String?) -> Bool`, pure.

- [ ] Failing tests: true for `offline`, `port`, `crash` and `other`; false for nil.
- [ ] The item shows an SF Symbol warning mark beside the LCS mark while it warns, with an accessibility label that names the problem. It dims only when stopped without a problem.
- [ ] Commit.

### Task 3: End of first run

**Files:** `lib/screens/mac_first_run_screen.dart`, `test/screens/mac_first_run_screen_test.dart`, `test/screens/mac_first_run_fakes.dart`.

- [ ] Failing tests: the last step has "Start LCS when I log in", ticked; Save and Skip each call `setLaunchAtLogin(true)` once; unticked, they call `setLaunchAtLogin(false)`; if that call throws, first run still finishes.
- [ ] Implement. No navigation code: the shell already opens on Server once PR 1 lands.
- [ ] Run the Swift tests and the full Flutter suite; commit; open the PR. Put the lines `CLAUDE.md` needs in the PR description, since PR 1 owns that file.

---

## PR 4: gutter-server keeps an offline folder's series

Work in a new worktree of `~/Projects/gutter-server` cut from `origin/main`. That checkout is on another branch with untracked files: leave it alone.

**Files:** `main.go`, `server/scanner.go`, their tests; the server's README or docs if flags are listed there.

- [ ] First, read every caller of `ScanLibrary` and every use of `ComicDirs` and library roots, plus anything else that deletes series, issues or progress. List them in the PR.
- [ ] Failing scanner tests with two folders, A readable and B offline: a scan indexes a new series in A; every series, issue and progress row from B is still there; a series really deleted from A is pruned; a folder that was removed from the settings is pruned as today.
- [ ] Failing test: B is on a different device from the one it had when the server started, and is now an empty readable folder. B's rows are kept. Compare the device id (`Stat_t.Dev`) recorded at start, through a variable the test can replace.
- [ ] The same check runs again just before pruning, so a share that vanishes mid-scan is covered. Failing test for it.
- [ ] Implement by sending these folders through the scanner's existing `skip` path, so `partial` and `readsSkipped` protect their series. An unreadable folder that wasn't declared offline keeps today's behaviour: abort without pruning.
- [ ] Add the `-offline` flag. Offline folders stay in the library roots so ids and paths still resolve, and are never opened at start. Failing test: starting with one good folder and one `-offline` folder works; asking for a page from B gives an error response, not a crash or a hang.
- [ ] `go vet ./... && go test ./...`; commit; open the PR.

---

## PR 2: Settings and Inbox (after 1 and 3 merge)

**Files:** create `lib/screens/mac_settings_screen.dart` and its test; modify `lib/widgets/mac_menus.dart`, `lib/providers/navigation_provider.dart`, `CLAUDE.md`.

- [ ] Failing tests: `review` is hidden on the Mac when `matchingData` is null and shown when it's set; off the Mac nothing changes; hiding it while it's open lands on Server; the review count isn't fetched while it's hidden.
- [ ] Failing tests for Settings: exactly the sections General, Server, Metadata, Reader, Advanced; no Servers, Downloads, Sleep, Pro, offline or rename rows.
- [ ] General: launch at login, theme, accent. Server: password and port, each confirming first that connected devices will need the new value; reject an empty password and a port outside 1–65535. Metadata: ComicVine key, matching data (choose, or remove), scan schedule through the server's `/admin/scan/schedule` (read its handler for the exact shape; disabled with a reason while the server is stopped). Reader: page layout and direction, through the existing settings notifiers. Advanced: Show Logs, Copy Diagnostics.
- [ ] `chooseMatchingData()` and `clearMatchingData()` can fail with a readable message (for example, the file isn't a database). Settings shows it; cancelling the panel shows nothing.
- [ ] While the first server status hasn't arrived, Inbox is hidden. The ⌥⌘2 menu item goes with it; Series keeps ⌥⌘3.
- [ ] Series on the Mac has no "On iPad" filter chip (LCS has no downloads). Failing test first; the iPad keeps it.
- [ ] Settings… (⌘,) opens this screen on the Mac. About, Privacy and Licenses go in the LCS menu.
- [ ] Update `CLAUDE.md`: Settings and Inbox, plus the lines PR 3 left in its description (`gh pr view 151`). Also replace the dev-run recipe under Build & Run: `defaults write com.ryanhaines.spinrack …` changes the real LCS when it's installed. What works is a copy of the app with its own bundle id (`com.ryanhaines.spinrack.lcstest`), re-signed, `CFFIXED_USER_HOME` and `HOME` set to a scratch home that has its own default keychain, and the `port`, `migratedFromLCS` and `keychainService` defaults written to that bundle id. Preferences ignore `CFFIXED_USER_HOME`, so the bundle id is what separates them. A re-signed build blocks on a keychain prompt for an item an earlier build made: use a new scratch keychain per build.
- [ ] Full suite and `flutter analyze`; commit; open the PR.

---

## PR 5: Serve while a folder is offline (after 3 and 4 merge)

**Files:** `macos/Runner/ServerSupervisor.swift`, `macos/Runner/StatusMenu.swift`, `macos/RunnerTests/ServerSupervisorTests.swift`; the offline sentence in `lib/screens/mac_server_screen.dart`.

- [ ] Failing tests: with one folder online and one offline the helper starts, with `-bookmark` for the first and `-offline <path>` for the second; the state is running and the problem is `offline`; with every folder offline it still doesn't start, as today.
- [ ] Failing test: a folder whose path can't be read from its bookmark is never passed as `-offline`; the start is held instead, since the server couldn't protect it.
- [ ] The helper's contract (server PR 20): `-offline` takes the absolute path the folder was last opened under; `-bookmark` and `-offline` together are the whole folder list, so leaving a folder out of both removes its series; a folder given as `-offline` stays offline until the helper restarts. Read `flags.go` in gutter-server's `origin/main` to confirm before relying on it.
- [ ] A share unmounting restarts the helper with that folder offline. A share mounting restarts it with the folder back; add the mount observer.
- [ ] The helper must support `-offline`: an older one would exit on the unknown flag. `check-helper.sh` checks for it, as it does for `-bookmark`.
- [ ] Change the Server page's offline line to say the other folders are still being served.
- [ ] Swift tests and the full Flutter suite; commit; open the PR. Don't edit `CLAUDE.md` (PR 2 has it): put the lines it needs in the PR description.

## After each wave (coordinating session)

Build each PR's app, run it on a test port, preferences and library, and look at every changed screen. For PR 5, really unmount a share. Then report to Ryan, who merges.
