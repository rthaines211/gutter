# macOS Target Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** SpinRack gets a `macos/` Flutter target whose Swift runner supervises a bundled `gutter-server` helper (folders as bookmarks, keychain password, restarts, logs), shows a menu bar item, and hands the running server to Dart over `app.spinrack/server`, so the Mac app reads from its own server. This replaces `gutter-server/macapp`.

**Architecture:** The supervisor is a port of `gutter-server/macapp/GutterServer/Server.swift` (origin/main), generalised from one folder to several. An Xcode Run Script phase builds the helper from the gutter-server repo (exported from a git ref, never from that checkout's working tree) as a universal binary in `Contents/MacOS/gutter-server`. Dart learns the port and password from the channel and makes the local server the default source. No direct database or archive access from Dart or Swift: everything else goes over the HTTP API at `127.0.0.1:<port>`.

**Tech Stack:** Flutter 3.41 / Dart, Riverpod 3, Swift (AppKit, Security, ServiceManagement), Go 1.27 (helper), xcodebuild.

**Spec:** `/Users/ryanhaines/Projects/.build-loop/context/spec.md` (phase 2, "Architecture"; roadmap entry `macos-target`). This entry was not split: the plan has 7 tasks.

## Decisions

Ryan's answers to earlier questions: none yet.

Claude's calls for this entry (open to correction):
- Bundle id `com.ryanhaines.spinrack`, product name `SpinRack`, macOS 13.0 minimum (`SMAppService`). The Mac build is the store flavor (no `FLAVOR` define).
- Not sandboxed. The helper is signed with hardened runtime (`-o runtime`); the app's hardened runtime is turned on with Developer ID signing/notarization (a later entry). Folders are still kept as security-scoped bookmarks, so the App Store build later is a small step. The helper has no entitlements.
- The helper is built from `GUTTER_SERVER_DIR` (default `$HOME/Projects/gutter-server`) at `GUTTER_SERVER_REF` (default `origin/main`) via `git archive`, so the build never reads or changes that checkout's working tree or branch.
- Folders are owned by the Swift side and passed as one `-bookmark` per folder (the helper's repeatable flag), which also turns on the parent-death watchdog in `main.go`. The admin API's add/remove-dir is not used on the Mac: `-bookmark` overrides `comic_dirs` at every launch.
- **Offline folders hold the start.** If any folder's bookmark can't be resolved without mounting (share unplugged, NAS asleep), the supervisor does not start the helper: `main.go` treats an unresolvable bookmark as fatal, and dropping that root would let a scan prune its series (anti-goal). Status shows the folder as offline with Retry; the library keeps browsing from the mirror. `ponytail:` ceiling: one offline share stops the server for all folders; upgrade path is a gutter-server flag that accepts an offline root by path.
- Data in `~/Library/Application Support/SpinRack`; password in the keychain under service `com.ryanhaines.spinrack.server`, account `GUTTER_PASSWORD`; default port 8081 (UserDefaults `port`). The Basic username Dart uses is `spinrack` (the server accepts any).
- The Mac build counts as Pro (`in_app_purchase` is never called on macOS). Turning on Review/Arcs/Creators/Recap for the Mac is left to the screen entries (`desktop-library`, `inbox-server`).
- First-run folder picking in Flutter is `desktop-library`'s. Here a folder is added from the menu bar item (or the `addFolder` channel method, which later screens call).
- Migration from today's LCS app (spec: Claude's call) is in this entry, since this entry replaces `macapp`.

## Global Constraints

- Never touch the `:8081` LCS on this Mac, its database, lcs.haineshome.org or the homelab container. Every manual run of the Mac app in this entry uses port **18081** (`defaults write com.ryanhaines.spinrack port -int 18081` before first launch) and sets `defaults write com.ryanhaines.spinrack migratedFromLCS -bool true` so migration never reads Ryan's real LCS install.
- Never write under `~/Mounts`. Manual runs use a throwaway library made by gutter-server's `scripts/mk-dev-library.sh` (read it via `git -C ~/Projects/gutter-server show origin/main:scripts/mk-dev-library.sh`) in `/tmp/spinrack-dev-library`.
- The supervisor never signals a process it didn't spawn. Port in use is reported, never resolved by killing.
- Never check out branches in `~/Projects/gutter-server`; read it with `git show origin/main:<path>`.
- Channel name `app.spinrack/server`. Helper path `Contents/MacOS/gutter-server`. Config keys the app owns: `port`, `db_path`, `writeback_disabled: true`.
- Read platform from `lib/config/platform.dart` (`isMac`, like `isAndroid`), never `Platform.isMacOS`, so tests can flip it. Tests run on a Mac host, so `test/flutter_test_config.dart` sets `isMac = false`.
- Riverpod 3 patterns from CLAUDE.md (no `StateProvider`, `.value` not `valueOrNull`). Don't `dart format` whole files.
- No credentials entered anywhere. Sign locally with whatever identity Xcode already has, else "Sign to Run Locally".

## Review Focus

1. **A folder on an unmounted share at launch** → helper not started, status `offline` names the folder, no series pruned; Retry (or the next launch) starts it once mounted. Test: `testOfflineFolderHoldsStart` (Task 3).
2. **Quit, menu Quit, or a crash of the app** → no helper left holding the port; relaunch starts cleanly. Test: `testStopKillsHelper` (Task 3) plus the force-quit check in Task 7.
3. **Port already in use** (another LCS, the old app) → state `stopped`, detail names the port, `suggestedPort` is the next free one; nothing is killed. Test: `testPortInUseReportsNextFree` (Task 3).
4. **The default source is a server the user typed** (Komga, a remote LCS) → the local server never overwrites it. Test: `keeps a user-typed default source` (Task 4).
5. **Password or port changed while running** → Dart's default source follows the new port and password after restart. Test: `follows port and password changes` (Task 4).

---

### Task 1: macOS target that builds and launches

**Files:**
- Create: `macos/` (via `flutter create --platforms=macos --org com.ryanhaines --project-name comic_reader_app .`)
- Modify: `macos/Runner/Configs/AppInfo.xcconfig` (`PRODUCT_NAME = SpinRack`, `PRODUCT_BUNDLE_IDENTIFIER = com.ryanhaines.spinrack`), `macos/Runner.xcodeproj/project.pbxproj` + `macos/Podfile` (deployment target 13.0), `macos/Runner/DebugProfile.entitlements` and `Release.entitlements` (no `app-sandbox`; keep `cs.allow-jit` etc. in DebugProfile), `macos/Runner/Info.plist` (copy the ATS keys from `ios/Runner/Info.plist`, at least `NSAllowsLocalNetworking`)
- Modify: `lib/config/platform.dart`, `test/flutter_test_config.dart`, `lib/providers/pro_provider.dart`, the iOS-only channel call sites below, `Makefile`, `test/config/brand_name_guard_test.dart`
- Test: `test/config/platform_mac_test.dart`

**Interfaces:**
- Produces: `bool isMac = !kIsWeb && Platform.isMacOS;` in `lib/config/platform.dart` (mutable, tests assign it). `make mac` → `flutter build macos --release`; `make mac-debug` → `flutter build macos --debug`.

- [ ] **Step 1: Write the failing tests.** `test/config/platform_mac_test.dart`: `test('Mac build counts as Pro', ...)` sets `isStore = true; isMac = true`, reads `proProvider` from a `ProviderContainer` (override `proStoreProvider` with `FakeProStore` from `test/providers/pro_provider_test.dart`, moved to a shared test helper if it isn't importable) and expects `true`; resets both in `tearDown`. In `brand_name_guard_test.dart` add `test('macOS product name is SpinRack')` expecting `File('macos/Runner/Configs/AppInfo.xcconfig')` to contain `PRODUCT_NAME = SpinRack`.
- [ ] **Step 2: Run** `flutter test test/config/` — expect FAIL (`isMac` undefined, no `macos/`).
- [ ] **Step 3: Scaffold and configure** with the `flutter create` command above, then the file changes listed. `ProNotifier.build` returns `true` when `isMac` (before touching the store). `flutter_test_config.dart` sets `isMac = false`.
- [ ] **Step 4: Gate iOS-only native calls on `isMac`** so nothing throws `MissingPluginException` at launch or in the reader: `app.comic_reader/push` registration (`lib/main.dart:116`), `files` channel (`download_provider.dart`, `local_import_provider.dart`, `page_sound.dart`, backup flags), `panels` (`onDevicePanels` returns false on Mac until `mac-reader` ports the bridge), `open_url`/`sleep_shortcut`, volume keys and screen brightness, `in_app_review`. `LocalImportButton`/`SampleComicButton` hide on Mac. Check each `pubspec.yaml` plugin compiles for macOS; one that doesn't is excluded from the Mac build by gating its import site, not removed.
- [ ] **Step 5: Run** `flutter test test/config/` (PASS), then `flutter build macos --debug` (succeeds), then `open build/macos/Build/Products/Debug/SpinRack.app` with port 18081 set (Global Constraints): the onboarding screen appears and nothing in `log stream --process SpinRack` shows a `MissingPluginException`. Screenshot with `screencapture -l` to `~/Projects/.build-loop/logs/macos-target-task1.png`.
- [ ] **Step 6: Commit** (`git add -A`, `git commit -F <msgfile>`): "macOS target: SpinRack builds and launches on the Mac".

### Task 2: Bundled Go helper build phase

**Files:**
- Create: `macos/scripts/build-helper.sh` (modelled on `gutter-server/macapp/build-helper.sh` at origin/main)
- Modify: `macos/Runner.xcodeproj/project.pbxproj` (Run Script phase "Build gutter-server helper" on the Runner target, after Copy Bundle Resources; input `$(SRCROOT)/scripts/build-helper.sh`, output `$(TARGET_BUILD_DIR)/$(EXECUTABLE_FOLDER_PATH)/gutter-server`)
- Test: `macos/scripts/check-helper.sh`

**Interfaces:**
- Produces: `SpinRack.app/Contents/MacOS/gutter-server`, universal (arm64 + x86_64), signed with `-o runtime`, found by `Bundle.main.url(forAuxiliaryExecutable: "gutter-server")`. Build settings read: `GUTTER_SERVER_DIR` (default `$HOME/Projects/gutter-server`), `GUTTER_SERVER_REF` (default `origin/main`).

- [ ] **Step 1: Write the check** `macos/scripts/check-helper.sh <app>`: fails unless `lipo -archs` on the helper prints both `arm64` and `x86_64`, `codesign --verify --strict` passes on the helper, and `gutter-server -h 2>&1` mentions `-bookmark`.
- [ ] **Step 2: Run** it on the Task 1 debug app — expect FAIL (no helper).
- [ ] **Step 3: Write `build-helper.sh`:** `git -C "$GUTTER_SERVER_DIR" archive "$GUTTER_SERVER_REF" | tar -x -C "$DERIVED_FILE_DIR/server-src"` (fresh directory each build), then the same per-arch CGO `go build -trimpath` + `lipo` + `codesign -f -s "${EXPANDED_CODE_SIGN_IDENTITY:--}" -o runtime --timestamp=none` as the macapp script, no entitlements. Fail with a clear message when `GUTTER_SERVER_DIR` isn't a git repo or the ref is missing. Add the phase to the pbxproj.
- [ ] **Step 4: Run** `flutter build macos --debug`, then `macos/scripts/check-helper.sh build/macos/Build/Products/Debug/SpinRack.app` — expect PASS. Confirm `git -C ~/Projects/gutter-server status -sb` is unchanged from before the build.
- [ ] **Step 5: Commit:** "macOS: bundle the gutter-server helper, built from gutter-server's main".

### Task 3: Server supervisor in the Swift runner

**Files:**
- Create: `macos/Runner/ServerSupervisor.swift`, `macos/Runner/Keychain.swift`
- Test: `macos/RunnerTests/ServerSupervisorTests.swift`

**Interfaces:**
- Produces (Swift, `@MainActor final class ServerSupervisor`):
  - `enum State: String { case stopped, starting, running, scanning, offline }`
  - `init(support: URL, defaults: UserDefaults, helperURL: URL?)` (`.shared` uses `~/Library/Application Support/SpinRack`, `.standard`, the bundled helper)
  - `func observe(_ f: @escaping () -> Void)` (every observer is called on each change; the channel and the menu each register one), `func status() -> [String: Any]` with keys `state`, `detail`, `port`, `activePort`, `password`, `urls` ([String]), `folders` ([{`path`, `online`}]), `scanned`, `total`, `launchAtLogin`, `suggestedPort` (Int or NSNull)
  - `boot()`, `restart()`, `stop()`, `addFolder(_ url: URL) throws`, `removeFolder(path: String)`, `setPort(_ p: Int)`, `setPassword(_ s: String)`, `setLaunchAtLogin(_ on: Bool) throws`, `var logURL: URL`
  - `nonisolated static func mergeConfig(_ existing: String?, setting: [(String, String)]) -> String` (copied as is), `static func backoff(failures: Int) -> TimeInterval` (`min(2^failures, 60)`), `static func helperArguments(config: URL, bookmarkFiles: [URL]) -> [String]`, `static func nextFreePort(after: Int) -> Int`
  - `enum Keychain { static func password(service: String) -> String?; static func setPassword(_:service:); static func newPassword() -> String }`, service constant `com.ryanhaines.spinrack.server`

- [ ] **Step 1: Write the failing tests** (XCTest, temp support dir, `UserDefaults(suiteName:)` per test, a fake helper script `#!/bin/sh` that `exec sleep 600` as `helperURL`):
  - `testMergeConfigReplacesAndAppends`: `"a: 1\nb: 2\n"` with `[("b","3"),("c","4")]` → `"a: 1\nb: 3\nc: 4\n"`.
  - `testHelperArgumentsOneBookmarkPerFolder`: two files → `["-config", cfg, "-bookmark", f0, "-bookmark", f1]`.
  - `testBackoffCapsAtSixty`: 1→2, 3→8, 10→60.
  - `testAddFolderDedupesAndPersists`: adding the same temp dir twice leaves one folder; a new supervisor on the same defaults lists it.
  - `testOfflineFolderHoldsStart`: a bookmark for a temp dir that is then deleted → after `boot()`, `state == .offline`, the folder's `online == false`, no process launched.
  - `testPortInUseReportsNextFree`: bind a listener on a free port, `setPort` it, `boot()` → `state == .stopped`, `detail` contains the port number, `suggestedPort` is a different port that binds.
  - `testStopKillsHelper`: with the fake helper, `boot()` then `stop()` → the recorded pid is gone (`kill(pid, 0) != 0`).
- [ ] **Step 2: Run** `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'` (after `flutter build macos --debug`) — expect FAIL (types missing).
- [ ] **Step 3: Implement**, porting `Server.swift`: bookmarks stored as `[Data]` under UserDefaults `folderBookmarks`; resolve with `.withSecurityScope, .withoutUI, .withoutMounting`, refresh stale ones, hold scope while running; before each launch write plain bookmarks `folder-<i>.bookmark` in the support dir; merge `config.yaml` (`port`, `db_path` = `<support>/gutter.db`, `writeback_disabled: true`); env `GUTTER_PASSWORD`; first start generates the password; port check by binding `127.0.0.1:<port>` before launch; restart with `backoff` on unexpected exit (reset after 60 s up); `stop()` is synchronous SIGTERM then SIGKILL after 3 s; `helper.log` with `[app]` lines, O_APPEND, rotated at 5 MB; poll `/library/refresh/status` every 5 s for `running`/`scanning` and `scanned`/`total`; `urls` from `getifaddrs` as today. Call every observer on each state change. No folders → `stopped`, detail "Add a comics folder to start the server."
- [ ] **Step 4: Run** the xcodebuild test command — expect PASS.
- [ ] **Step 5: Commit:** "macOS: server supervisor for the bundled helper, several folders".

### Task 4: `app.spinrack/server` channel and the local source in Dart

**Files:**
- Create: `macos/Runner/ServerChannel.swift`, `lib/services/mac_server.dart`, `lib/providers/mac_server_provider.dart`
- Modify: `macos/Runner/MainFlutterWindow.swift` (register the channel), `lib/main.dart` (read `macServerProvider` at launch when `isMac`)
- Test: `test/services/mac_server_test.dart`, `test/providers/mac_server_provider_test.dart`

**Interfaces:**
- Consumes: `ServerSupervisor` (Task 3); `SourceListNotifier.setDefaultServer`, `ServerSource`, `AuthType.basic` (`lib/providers/source_provider.dart`, `lib/models/server_source.dart`).
- Produces:
  - Channel methods (Dart → Swift): `status`, `start`, `stop`, `restart`, `addFolder` (opens `NSOpenPanel`, directories only, multiple selection; returns the new status or null when cancelled), `removeFolder {path}`, `retry`, `setPort {port}`, `setPassword {password}`, `setLaunchAtLogin {on}`, `showLogs`. Swift → Dart: `status` with the status map from an `observe` callback.
  - Dart: `class MacServerStatus { final String state; final String detail; final int port; final String password; final List<String> urls; final List<MacFolder> folders; final int scanned, total; final bool launchAtLogin; final int? suggestedPort; factory MacServerStatus.fromMap(Map<Object?, Object?>); String get localUrl => 'http://127.0.0.1:$port'; bool get isUp => state == 'running' || state == 'scanning'; }`, `class MacFolder { final String path; final bool online; }`
  - `class MacServer { MacServer([MethodChannel channel]); Future<MacServerStatus> status(); Future<MacServerStatus?> addFolder(); Future<void> start(), stop(), restart(), retry(); Future<void> removeFolder(String path); Future<void> setPort(int port); Future<void> setPassword(String password); Stream<MacServerStatus> get changes; }`
  - `final macServerProvider = NotifierProvider<MacServerNotifier, MacServerStatus?>(...)`: null off macOS; on status updates with `isUp`, adopts the local server into the default source.
  - `ServerSource? adoptLocalServer(ServerSource current, MacServerStatus status)`: returns the new default (custom type, `localUrl`, Basic `spinrack`/password) when `current.baseUrl` is empty or starts with `http://127.0.0.1:`, and differs from it; null otherwise.

- [ ] **Step 1: Write the failing tests.** `mac_server_test.dart` with `TestDefaultBinaryMessengerBinding` mock handler: `status()` parses a full map (`folders` with one offline folder, `suggestedPort` null); `addFolder()` returns null when the handler returns null; a Swift-side `status` call reaches `changes`. `mac_server_provider_test.dart`: `adopts the local server when no server is set up` (empty default → `http://127.0.0.1:18081`, basic, `spinrack`, password); `keeps a user-typed default source` (default `https://komga.example` → null); `follows port and password changes` (default already `http://127.0.0.1:18081` with old password, status port 18082 → new source with the new port and password); `ignores a stopped server` (state `stopped` → no change to `sourceListProvider`).
- [ ] **Step 2: Run** `flutter test test/services/mac_server_test.dart test/providers/mac_server_provider_test.dart` — expect FAIL.
- [ ] **Step 3: Implement** the Swift channel (main-thread calls into `ServerSupervisor.shared`, `FlutterError` with the error's message on `addFolder`/`setLaunchAtLogin` failures) and the Dart files. `ServerSupervisor.shared.boot()` runs from `applicationDidFinishLaunching`, not from Dart, so the server runs even before Flutter asks.
- [ ] **Step 4: Run** the tests (PASS), `flutter analyze` (no new issues), then the manual check: build, launch with port 18081, add `/tmp/spinrack-dev-library` from the menu bar (Task 5) or `addFolder`, and see the app leave onboarding and show the dev library's series. Screenshot to `~/Projects/.build-loop/logs/macos-target-task4.png`.
- [ ] **Step 5: Commit:** "macOS: app.spinrack/server channel; the app reads from its own server".

### Task 5: Menu bar item, window and Dock behaviour

**Files:**
- Create: `macos/Runner/StatusMenu.swift`
- Modify: `macos/Runner/AppDelegate.swift`, `macos/Runner/MainFlutterWindow.swift`, `macos/Runner/Base.lproj/MainMenu.xib` (app menu titles say SpinRack)

**Interfaces:**
- Consumes: `ServerSupervisor.shared` (`status()`, `observe`).
- Produces: an `NSStatusItem` (SF Symbol `books.vertical` stopped, `books.vertical.fill` otherwise) whose menu rebuilds on change: "SpinRack server: <State>", detail line, "Copy Server Address" submenu (one item per `urls`), Start/Stop (Start disabled with no folders), Retry when `offline`, "Open SpinRack" (shows and activates the main window), "Add Folder…", "Show Logs" (opens `logURL`), "Quit SpinRack" (⌘Q).

- [ ] **Step 1: Implement.** `applicationShouldTerminateAfterLastWindowClosed` → false. Closing the main window hides it and sets `.accessory` activation policy (no Dock icon); "Open SpinRack" and reopening from Finder/Dock (`applicationShouldHandleReopen`) set `.regular` and show it. `applicationWillTerminate` calls `ServerSupervisor.shared.stop()`. Folders opened with the app (`application(_:open:)`, Finder "Open With") call `addFolder`; keep the `public.folder` document type from macapp's `Info.plist`.
- [ ] **Step 2: Verify manually** (port 18081, dev library): the status item shows Running; Copy Server Address puts `http://<lan-ip>:18081` on the pasteboard (`pbpaste`); closing the window removes the Dock icon while `nc -z 127.0.0.1 18081` still succeeds; Open SpinRack brings the window back; Quit SpinRack leaves nothing listening (`lsof -nP -iTCP:18081 -sTCP:LISTEN` empty). Screenshot the open menu to `~/Projects/.build-loop/logs/macos-target-task5.png`.
- [ ] **Step 3: Run** `xcodebuild test …` (Task 3 command) and `flutter test` — still PASS.
- [ ] **Step 4: Commit:** "macOS: menu bar item; closing the window keeps the server running".

### Task 6: One-time import from today's LCS app

**Files:**
- Create: `macos/Runner/LCSMigration.swift`
- Modify: `macos/Runner/AppDelegate.swift` (run before `boot()`)
- Test: `macos/RunnerTests/LCSMigrationTests.swift`

**Interfaces:**
- Consumes: `ServerSupervisor` (`addFolder`, `setPort`, `setPassword`), `Keychain`.
- Produces: `struct LCSMigration { static let oldSupportDirs: [URL]` (`~/Library/Containers/com.ryanhaines.gutter.server/Data/Library/Application Support/Gutter`, `~/Library/Application Support/Gutter`); `static func findOldInstall(in dirs: [URL]) -> URL?` (first dir holding `folder.bookmark` or `config.yaml`); `static func port(fromConfig: String) -> Int?` (top-level `port:` line); `static func run(supervisor:, defaults:, dirs:, oldPassword: () -> String?)` }. Flag `migratedFromLCS` in UserDefaults; old keychain service `com.ryanhaines.gutter.server`; old bundle id `com.ryanhaines.gutter.server`.

- [ ] **Step 1: Write the failing tests:** `testPortFromConfig` (`"db_path: x\nport: 9191\n"` → 9191; no port line → nil); `testFindsOldInstall` (temp dirs, the second holds `config.yaml` → that dir); `testImportsFolderPortPassword` (old dir with a plain bookmark of a temp folder, `config.yaml` port 9191, `oldPassword` returning `"pw"` → supervisor has that folder, port 9191, password `pw`, `migratedFromLCS` true); `testRunsOnce` (flag already true → nothing imported); `testSkipsWhenFoldersExist` (supervisor already has a folder → nothing imported, flag set).
- [ ] **Step 2: Run** the xcodebuild test command — expect FAIL.
- [ ] **Step 3: Implement.** The database is not copied (the new app rescans). An unresolvable old bookmark imports port and password only. Before importing, if `NSRunningApplication.runningApplications(withBundleIdentifier: "com.ryanhaines.gutter.server")` is non-empty, show an `NSAlert` ("LCS is still running. Quit it so SpinRack can serve your comics?" — Quit LCS / Not Now); Quit calls `terminate()` on it and waits up to 5 s; Not Now leaves the flag unset so the next launch asks again. The alert sits behind a closure parameter so tests never show it.
- [ ] **Step 4: Run** the tests — expect PASS. Do not run migration against the real install (Global Constraints).
- [ ] **Step 5: Commit:** "macOS: carry folder, port and password over from the LCS app".

### Task 7: Release build check and docs

**Files:**
- Modify: `CLAUDE.md` (a **macOS** bullet under Architecture: supervisor, channel methods, bookmarks and the offline-hold rule, helper build settings, data and keychain locations, `isMac`; Build & Run: `make mac`, the 18081/`migratedFromLCS` rule for test runs), `README.md` (build-on-Mac lines)

- [ ] **Step 1: Run** `make mac`, then `macos/scripts/check-helper.sh build/macos/Build/Products/Release/SpinRack.app` (PASS).
- [ ] **Step 2: Run the release app end to end** (port 18081, dev library): the library shows the dev series and a comic opens to its first page; then `kill -9` the app and confirm within 5 s that nothing listens on 18081 (the helper's watchdog). Screenshot to `~/Projects/.build-loop/logs/macos-target-task7.png`.
- [ ] **Step 3: Run** `flutter test` and the xcodebuild tests — PASS (the two known flakes in CLAUDE.md pass alone).
- [ ] **Step 4: Update docs** as listed.
- [ ] **Step 5: Commit:** "macOS: docs for the Mac target and its bundled server".
