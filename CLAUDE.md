# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

# Gutter (comic reader app)

Flutter comic reader for iPad and iPhone (Android in preparation) that reads self-hosted libraries: the Gutter server (Go, separate repo `gutter-server`), Komga, Kavita, OPDS catalogs, or comics imported onto the device. On the App Store as "Gutter"; the personal build installs as "Longbox". Source-available under PolyForm Noncommercial (`LICENSE`); third-party assets are listed in `NOTICE`.

## Common commands

- `flutter pub get` — install dependencies
- `flutter analyze --no-fatal-infos` — lint (infos are allowed; warnings are not)
- `flutter test` — full suite (~3 min); `make check` runs analyze + test and gates every device build
- `flutter test test/reader/page_reader_flow_test.dart` — one file; add `--plain-name "<test name>"` for one test
- `dart run build_runner build --delete-conflicting-outputs` — regenerate `lib/services/mirror/mirror_database.g.dart` after changing drift tables. A schema change also bumps `schemaVersion` and adds an `if (from < N)` step to `onUpgrade` in `mirror_database.dart`.

## Tech Stack

- Flutter SDK ^3.11.0, Dart
- State management: flutter_riverpod ^3.3.1
- Image caching: cached_network_image ^3.4.1
- HTTP: http ^1.6.0
- Persistence: shared_preferences ^2.5.5
- Volume keys: flutter_volume_controller ^1.3.4
- Charts: fl_chart ^0.70.2

## Architecture

- **Riverpod providers** for all state management (browse, library, reader, settings, reading_list)
- **Service layer**: `ApiClient` (HTTP), `PagePrefetcher` (intelligent page preloading)
- **Models** with JSON serialization (fromJson/toJson)
- Screens → Widgets → Providers → Services → API
- **Local-first mirror**: a drift database per source (`lib/services/mirror/`) is the source of truth for Library, Read tab, and series detail — providers stream from it. `SyncEngine` does push-then-pull (outbox = `SyncQueue`) on launch, resume, online transition, refresh gestures, and after mutations. Covers sync to `<docs>/covers/<sourceId>/` and are rendered by `SeriesGridTile` with network fallback. Library filter/sort/facets are computed locally (`library_view.dart`). Progress writes are local-first: write to the mirror first, then PUT to the server, enqueue on failure.
- **Pro** (`proProvider`, `lib/providers/pro_provider.dart`): one non-consumable IAP `com.ryanhaines.gutter.pro` via `in_app_purchase` behind `ProStore` (tests fake it). Personal = always Pro. `main.dart` reads it at launch so StoreKit re-deliveries are caught. Gates call `requirePro(context, ref, reason:)` (opens `ProSheet`): new downloads (`requireProDownloads`: the first `freeDownloads` = 3 are free, pref `free_downloads`; the 3rd opens the sheet right after it starts), Panels/Bubbles zoom (free in `zoomTrialIssues` = 3 issues, the first opened (zoom turned on for it) and the next ones it is on in: `zoomTrialCovers`, pref `zoom_trial_comics`, 1.0.6's `zoom_trial_comic` counts as the first; elsewhere the reader sets the mode back to Off with a note; the sheet shows once, when the last free issue is finished, else when the next issue opens) (Komga gets Panels only, found on the device by `panel_detector.dart`), spread steps (also free in the zoom trial issues, `inZoomTrial`), page curl (free in `curlTrialIssues` = 1 issue, pref `curl_trial_comics`, opt-in: nothing turns it on; the first issue opened or selected with Curl on; elsewhere the reader saves Slide back with a note, or the sheet once (`takeCurlTrialOffer`); Aa's Curl segment opens the sheet when no free issue is left; on a finished exit only one offer shows: zoom trial, then curl trial (`trialExitOffer`), then `takeFinishOffer`), adding a server, the Stats screen. The sheet shows `GuidedZoomPreview`, a drawn animation of guided zoom (iOS only). Komga sessions go to `cache/<sourceId>/sessions.json` (`LocalSessionStore`, serialized appends) and stats are computed locally (`local_stats.dart`). App Store copy lives in `docs/app-store/`; keep it true to the build.
- **Komga sources** (`SourceType.komga`): `apiClientProvider` returns `KomgaClient extends ApiClient`, which overrides only what the mirror, reader, progress and downloads call. `fetchSync` is a full pull (`POST /api/v1/series/list` + `/books/list`, unpaged) mapped into the `/sync` shape; `serverHasQueues: false` keeps local queues. Komga pages are 1-based (`pageUrl`, `SourceUrls.page`, downloads); completed progress maps to `current_page == total_pages`. `isCustomSourceProvider` now means "Gutter server" and gates server-only features (collections, rename, metadata edit, templates, rescan, chapter detect; in the reader: Chapters, Clip a panel, creator links in Credits, and panel/balloon fetches). Komga Credits come from the book's own authors (`KomgaClient.fetchIssueCredits`). Every source type syncs into the mirror. Image loads and cover sync add credentials via `SourceAuthClient` (the global `CachedNetworkImageProvider.defaultCacheManager`), same-origin only; build cover/page URLs with `SourceUrls` (`source_url_guard_test` fails on hardcoded `/comics/$id/cover`).
- **Kavita sources** (`SourceType.kavita`, 0.9+): `KavitaClient` follows the Komga pattern (both mix in `LocalReaderData` for local settings/sessions/stats/queues). A Kavita *chapter* is the app's issue; ids are Kavita ints as strings. Sync = `POST /api/Series/all-v2` + one `GET /api/Series/volumes` per series. Auth is the account's auth key in `X-API-Key`; onboarding trades a username/password for it (`POST /api/Account/login` → `apiKey`) and saves only the key. `/api/Reader/image` also needs `apiKey=` in the query, so page URLs carry it. Pages are 0-based; Kavita `pagesRead` is the app's `current_page` (finished = `pages`). Progress writes need volume/series/library ids: cached from sync, else `GET /api/Reader/chapter-info`. Unread = `mark-multiple-unread`.
- **Local source** (`SourceType.local`, "On this iPad", iOS only in v1: `comicFilePickerProvider` calls `pickComics` on the `files` channel, `ComicPicker` in `AppDelegate.swift`, which returns temp copies that the import deletes; `.cbz` is an imported type in `Info.plist`): `importCbz` (`lib/services/local_import.dart`) unpacks a CBZ into the downloads layout (`downloads/<sourceId>/<comicId>/pages/<n>.<ext>` + `metadata.json`), so the reader opens it as a downloaded comic; series/number come from the file name. `LocalClient` builds `fetchSync` from those directories (disk is the truth; `progress_ids` lists every comic so the mirror keeps local progress), answers every other request 404 with no network, and is always "reachable". `baseUrl` is `local:` (`localBaseUrl`), not empty: empty means "no server set up". Cover and page URLs keep the Gutter layout under `local:` and `SourceAuthClient` answers them from the page files, so cover widgets are unchanged. Importing is free (no `requirePro`, never `DownloadManager.enqueue`): `LocalImportNotifier.pickAndImport` imports, calls `DownloadManager.adopt` and forces a sync. Entry points (`LocalImportButton`): onboarding and Servers ("Import comics from Files", exempt from the add-a-server Pro gate), the Library header (a + with tooltip "Import comics") and the empty Library ("Import comics"). "Try a sample comic" (`SampleComicButton`, under the import button on onboarding and the empty Library) runs `LocalImportNotifier.importSample`: the bundled CC BY `assets/sample/pepper_carrot_001.cbz` goes through the same one-step import (as `Pepper&Carrot 001.cbz`, so series Pepper&Carrot #1), a second tap just opens the Library, and its credit (`sampleComicCredit`) shows under the button and in `LicenseRegistry`. `isLocalSourceProvider` hides download controls (an issue row gets Delete instead). iCloud backup is per source (`applyBackupFlags`, every launch and when the source list changes): each server's `downloads/<id>` is excluded, the local source's is not, and the old flag on the shared `downloads/` parent is cleared (`excludeFromBackup` takes `{path, exclude}`). Android excludes all of `downloads/` statically.
- **OPDS sources** (`SourceType.opds`, OPDS 1.x + OPDS-PSE): `OpdsClient` follows the Komga pattern. `baseUrl` is the origin only; the catalog path is `ServerSource.catalogPath` (keychain: Kavita's carries its API key), `address` = both. Every request goes to `baseUrl`; links to another host are dropped, same host on another scheme/port is rebased (servers behind proxies), so the login never leaves the origin. `fetchSync` crawls the catalog (root views like On Deck/Latest/Collections skipped, `next` pages followed, feeds and books deduped, `maxFeeds` cap); a feed with streamable books is a series. A comic id is base64url of `<pse:count>|<PSE template>` (relative to the catalog), so `pageUrl`/`SourceUrls`/downloads need no lookup; a series id is its feed path. Pages are 0-based. Books without PSE are skipped (logged). Progress is local only (`progress: []`, `progress_ids` = every comic). Kavita's OPDS quirks: read-state glyphs before titles, a "Continue Reading from:" duplicate entry, every `<updated>` = request time (ignored).
- **Covers**: issue covers go through `issueCoverUrlProvider(id)` (synced path from the mirror, else `comicCover(id)`), never `source.comicCover(id)` directly. Komga/Kavita cover URLs carry `?v=`/`&v=` = the file's last-modified, and a series' `updated_at` = its newest book, so changed covers refetch; `CoverSyncer` evicts replaced files from the image cache.
- **`gutterFeaturesProvider`** (personal build on a Gutter server) gates Remote, push registration, Creators, Review, Arcs and smart filters in one place. Komga and Kavita answer unknown paths with their web app's HTML and a 200, so an ungated call fails silently.
- **Offline mode** (`connectivityProvider` false): online-only destinations (`onlineOnlyDestinations`: Creators, Review, Stats) hide from the rail/tab bar, as do More's Remote/Stats rows and the reader's Claude button; Library tiles dim when no issue is on the device (`onDeviceProvider`) or badge "N on iPad"; Read-tab shelves keep only on-device comics; the banner reads "Offline · N comics on this iPad" and taps to Downloads (only from root screens).
- **Servers** (`ServersScreen`, from Settings → Servers and More): `ServerActions` (`lib/providers/server_actions.dart`) owns the source lifecycle. A login-only edit (same type + normalized URL, `sameServer`) keeps the source id and all its data. A type or address change adds a new id and *forgets* the old one; so does Sign out (the last server leaves a blank default with a fresh id → onboarding). Forget = keychain, prefs, `mirror_<id>.sqlite*`, `covers/<id>`, `cache/<id>` (outbox), downloads. `confirmLeaveServer` flushes the outbox first and asks if anything is left. Select the next source *before* deleting files so the mirror DB closes. Widgets build cover URLs from `activeSourceProvider.baseUrl`, not `ServerConfig.serverUrl` (that pref only seeds the default source).
- **Android** (`android/`, `com.ryanhaines.gutter`, "Gutter"): read `isAndroid` (`lib/config/platform.dart`), not `Platform.isAndroid`, so tests can flip it (the suite runs as iOS). `MainActivity.kt` implements only the `files` channel; `panels` isn't ported, so `onDevicePanels` is false and non-Gutter sources show no ZOOM row. `deviceNoun` says tablet/phone; store copy uses `storeName`. Play setup: `docs/app-store/play-console.md`.
- **macOS** (`macos/`, `com.ryanhaines.spinrack`, product `LCS` (the Mac app is **LCS: Local Comic Server**, Ryan's naming of Dec 16 2026; the iOS app is SpinRack; `appName` is `LCS` under `isMac`, `macAppFullName` is the window title; the Swift module stays `SpinRack` via `PRODUCT_MODULE_NAME`, and the bundle id, keychain service, `app.spinrack/server` channel, `spinrack` username and Application Support folder keep the old name), macOS 13+, store flavor, not sandboxed (the helper is signed with hardened runtime; the app's hardened runtime comes with Developer ID signing/notarization, later), counts as Pro): the app bundles and runs its own Gutter server. Read `isMac` (`lib/config/platform.dart`), never `Platform.isMacOS`; `flutter_test_config.dart` sets it false so the suite stays iOS. `appDataDirectory()` is Application Support on the Mac (else ~/Documents, a TCC prompt) and every data path uses it, the drift mirror too (`DriftNativeOptions(databaseDirectory:)`). iOS-only channels (`files`, `panels`, `open_url`) are skipped under `isMac`. **Helper**: the Xcode phase `macos/scripts/build-helper.sh` builds gutter-server from `GUTTER_SERVER_REF` (default the last-fetched `origin/main`: it never fetches, so `git -C ~/Projects/gutter-server fetch` first for the latest) of `GUTTER_SERVER_DIR` (default `~/Projects/gutter-server`) via `git archive`, never its working tree, as a universal CGO binary at `Contents/MacOS/gutter-server`, signed hardened runtime with no entitlements; `macos/scripts/check-helper.sh <app>` checks universal, `codesign --verify --strict` and the `-bookmark` flag. **Supervisor** (`ServerSupervisor.swift`, `.shared`, started from `AppDelegate`, not Dart): comics folders are security-scoped bookmarks (UserDefaults `folderBookmarks`) resolved `.withoutUI, .withoutMounting`; any folder that doesn't resolve holds the start (state `offline`, detail names it, Retry restarts) so the helper never prunes an unmounted share. Port = UserDefaults `port` (default 8081); a port in use → `stopped`, detail names it, `suggestedPort` = next free; the supervisor never kills anything but the helper it spawned (the one other kill is the LCS migration's user-confirmed `terminate()` of a running LCS app) (SIGTERM, SIGKILL after 3 s, synchronous on quit). It writes only `port`, `db_path`, `writeback_disabled: true` into `config.yaml` (other keys kept), passes plain bookmark files as `-bookmark`, `GUTTER_PASSWORD` in the env, restarts a crashed helper with backoff (2^n s, max 60), polls `/library/refresh/status` every 5 s. The helper exits when the app dies (its parent-death watchdog). Data in `~/Library/Application Support/SpinRack` (`config.yaml`, `gutter.db`, `helper.log`, rotated at 5 MB, with `[app]` lines). Password in the login keychain: service `com.ryanhaines.spinrack.server` (UserDefaults `keychainService` overrides it), account `GUTTER_PASSWORD`, made only when the item doesn't exist (any other read error leaves the server `stopped`, never replaces it); Basic username `spinrack` (`macServerUsername`). **Channel** `app.spinrack/server` (`ServerChannel.swift`): `status`, `start`, `stop`, `restart`, `retry`, `addFolder` (folder panel, null on cancel), `removeFolder`, `setPort`, `setPassword`, `setLaunchAtLogin` (`SMAppService`), `showLogs`; every change is pushed back as `status`. Dart: `MacServer` (`lib/services/mac_server.dart`) behind `macServerClientProvider`, never `MacServer()` (a second instance steals the channel's one handler); `macServerProvider` adopts the server as the default source (`adoptLocalServer`) only when it has no server or already points at `http://127.0.0.1:`, never a server the user typed. **Icons**: the Mac app has its own mark, the comic house (Ryan's pick, Dec 16 2026), not the SpinRack rack: `tools/make_lcs_icons.py` writes `assets/brand/lcs-*.svg`, the macOS `AppIcon` set and the `MenuBarIcon` template image (dimmed while stopped); change them only through it. **Menu bar** (`StatusMenu.swift`): "LCS: <state>", Copy Server Address, Start/Stop/Retry, Open LCS, Add Folder…, Show Logs, Quit LCS; closing the window keeps the server running (accessory policy, no Dock icon; reopen shows it); folders opened with the app become comics folders. **LCS migration** (`LCSMigration.swift`, once, before the first start): with no folders and an old LCS install (`folder.bookmark`/`config.yaml` in its container or `~/Library/Application Support/Gutter`), asks to quit the older LCS menu bar app (gutter-server's `macapp`, bundle `com.ryanhaines.gutter.server`; "Not Now" asks next launch), imports folder, port and password (keychain `com.ryanhaines.gutter.server`), not the DB (the server rescans), then sets `migratedFromLCS`; it never mounts, so an offline old folder sets `lcsFolderPending` and later launches retry just the folder. Gotchas: under XCTest there is no Flutter engine (`AppDelegate.underTest`, guard in `MainFlutterWindow.awakeFromNib`; Dart's keychain reads would prompt and hang the test host) and the supervisor isn't touched. `flutter_secure_storage` uses the legacy keychain (`MacOsOptions(useDataProtectionKeyChain: false)`, so no keychain-access-groups entitlement). `AppDelegate` must not call super in `applicationDidFinishLaunching`/`applicationWillTerminate` (FlutterAppDelegate doesn't implement them; the exception is swallowed and the rest silently skipped).
- **Desktop (Mac)**: `LayoutBreakpoint.isDesktop` (`isMac` && width >= 900; the window's minimum is 960×640, so narrower only in a full-screen split, which falls back to the rail). `libraryFeaturesProvider` = `gutterFeaturesProvider || (isMac && isCustomSourceProvider)` turns on Review (labelled **Inbox** on the Mac), Arcs, Creators and the review count for an LCS source; push, Remote and the other personal-only features stay on `gutterFeaturesProvider`. `DesktopSidebar` (`sidebarVisibleProvider`, not persisted): Home (the Read destination), Inbox, a Library group (Series, Arcs, Creators, Queues), Collections, Smart Lists, and a footer with the server's state that opens Servers; no Downloads/Stats/Settings rows (Stats is Home's Recap card). `MacMenus` (`lib/widgets/mac_menus.dart`, wraps `MaterialApp.builder` so it covers every route; `useMenuBar: false` under test): LCS (Settings… ⌘,), File (Add Folder… ⇧⌘O, Close Window ⌘W: the server keeps running), Edit (Cut/Copy/Paste/Select All as intents to the focused widget: a Flutter menu bar replaces the default one), View (Toggle Sidebar ⌃⌘S, full screen), Go (⌥⌘1–6), Window; ⌘F opens Series and focuses `librarySearchFocusProvider` (closing an open detail). ⌘1–⌘3 are reserved for the reader's layouts (`mac-reader`) and ⌘K for the palette (`inbox-server`). **First run** (`macFirstRunProvider`, `MacFirstRunScreen`): shown when the server has no folders and pref `mac_first_run_done` isn't set; stays until Done (folders → live scan grid → iPad address/QR/password → optional ComicVine key); null until the first status (3 s fallback to false). Home on the desktop is titled Home with `InboxCard`/`WeekCard` (`home_cards.dart`). Series on the desktop: a tile tap swaps the grid (kept mounted under `Offstage`) for `DesktopSeriesDetail` (Back/Esc return), not the split panel: header, "Not matched yet." banner from `reviewQueueProvider`, Issues tab = `IssuesTable` (natural number sort, `TableSelection` click/⌘/⇧, ⌘A, Return/double-click open, right-click Mark as Read/Unread for the selection, Add to Queue, Show in Finder only for `http://127.0.0.1:`), Files tab (folder path, file names, `WritebackBadge`). Channel methods added for these: `qrCode` (CoreImage PNG), `revealInFinder`, `setComicVineKey`/`hasComicVineKey` (keychain account `GUTTER_COMICVINE_KEY`, passed to the helper as that env var; saving restarts it), `closeWindow`, `openUrl` (https only); folder status entries carry `writable` and `hasComics` (null while the background check runs; cached until the folder list changes).
- **One-handed reading** (Thumb tap layout, `tapZoneLayout == 'thumb'`): zones come from `layoutRegions` (`tap_zone_layout.dart`), shaped by `thumbHand` ('right' default, mirrored for 'left'; kept on the device under pref `reader_thumb_hand`, since the Gutter server has no column for it; the curl `pageSound` toggle is kept the same way under `reader_page_sound`) and form factor (iPad: tall forward strip on the held edge, small back zone at its top; phone: the lower reach on the held side). In page mode a long press opens `OneHandMenu` (Back, Panels, Pages, Settings, Close) beside the press; letting go does nothing, a button acts on a tap, a tap elsewhere closes it, and Pages shows a thumbnail column on the held edge. Other layouts keep the long press for balloon swaps. Free; a Pro gate would go in `_openOneHandMenu`.
- **Intentional sort change**: local recent/recently_read/unread sorts use natural direction (desc = newest/most first), unlike the legacy server's pre-inverted comparators. Do not "fix" this back.

## Project Structure

```
lib/
  config/       # AppTheme, ServerConfig, LayoutBreakpoint, string_utils
  models/       # Series, ComicFile, ComicInfo, ReadingProgress, etc.
  providers/    # Riverpod providers and notifiers (settings, library, reader, sidebar, etc.)
  screens/      # ReaderScreen, LibraryScreen, BrowseScreen, SeriesDetailScreen, etc.
  services/     # ApiClient, PagePrefetcher, PanSequenceController, display_rect_calculator, page_transform_calculator, spread_detector
  widgets/      # PageReader, ScrollReader, ZoomWrapper, SeriesDetailPanel, ShimmerBox, StaggeredEntry, IpadSidebar, etc.
test/           # Mirrors lib/ (services/, providers/, screens/, widgets/…); test/reader/ is the reader integration suite
docs/           # Design specs, plans (docs/plans), roadmap, App Store/Play copy (docs/app-store)
fastlane/metadata/  # Store listing text per locale (de-DE, en-US, es-MX, fr-FR, pt-BR)
tools/store_screenshots/  # frame.py + captions.json: frames raw captures as localized store screenshots
```

## Build & Run

- `make ipad` / `make iphone` — release build installed to the device (IDs in `Makefile.local`); `-debug` variants for debug builds
- **Two flavors, one codebase.** `isStore` (`lib/config/flavor.dart`) is true unless built with `--dart-define=FLAVOR=personal`, which only the Makefile's personal targets pass. Store hides personal-only features (push, Claude, Review, Creators, Arcs, Remote, labeller, Recap, log viewer), has no default server (first launch shows `OnboardingScreen`) and defaults volume keys off. `NavigationNotifier.go` redirects store-hidden destinations to Read. Tests run as personal (`test/flutter_test_config.dart`); store tests set `isStore = true` and reset it.
- Bundle id, home-screen name and entitlements come from `ios/Flutter/Flavor.xcconfig` (untracked), which the Makefile writes before every build: personal = `com.ryanhaines.comicReaderApp`/SpinRack (was Longbox until 1.0.9)/push entitlement, store = `com.ryanhaines.gutter`/SpinRack/no entitlements (the store app was called Gutter until 1.0.9; the bundle id, IAP id, URLs and storage keys keep the old name so users keep their data and Pro). `make store-ipad` installs the store app beside the personal one; `make store-ipa` archives it. `flutter run` uses whichever Flavor.xcconfig the last `make` wrote, and signing fails if there is none.
- Installs use `xcrun devicectl device install app`, which upgrades in place and keeps the app's data (server URL, mirror DB, downloads). Don't use `flutter install` — it uninstalls first and wipes everything.
- Personal builds read device IDs, the push key and the default server from the untracked `Makefile.local` (see `CLAUDE.local.md`). Without it the build has no default server and no baked-in push key.
- `unlock` runs first and only prompts for the login password when the keychain is actually locked.
- `make devices` — list connected devices
- Store app on the iPhone: `make -o check store-ipad IPAD_DEVICE_ID=<iPhone id>` (no `store-iphone` target). `-o check` skips the test step.
- Mac: `make mac` (release) / `make mac-debug` build `build/macos/Build/Products/<Release|Debug>/LCS.app` (the helper phase needs Go and a gutter-server clone); then `macos/scripts/check-helper.sh <app>`. With Xcode 27 and Flutter 3.41 a universal release fails in `release_unpack_macos` ("does not contain architectures"): Flutter runs `lipo <f> -verify_arch arm64 x86_64` and Xcode 27's lipo takes one arch. Until Flutter fixes it, `FLUTTER_XCODE_ARCHS=arm64 make mac` builds an arm64-only app (the helper stays universal). Swift tests: `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'`. Dev/test runs must never touch the real LCS on 8081: before the first launch `defaults write com.ryanhaines.spinrack port -int 18081`, `defaults write com.ryanhaines.spinrack migratedFromLCS -bool true` and `defaults write com.ryanhaines.spinrack keychainService -string com.ryanhaines.spinrack.server.dev`, use a throwaway library (gutter-server's `scripts/mk-dev-library.sh`), and re-sign each build with one stable identity (helper with `-o runtime`, then the app): ad-hoc rebuilds change the signature, so every legacy-keychain read prompts.
- `xcrun devicectl list devices`: a device off the home Wi-Fi shows `unavailable` and installs fail.
- `make clean` — clean build artifacts
- `flutter run -d <device-id>` — debug build with live log streaming (required for debugPrint output)
- `make ipad-debug` does NOT stream logs — it only builds and installs
- Non-interactive build (keychain already unlocked): `make -o unlock ipad-release`. To leave uncommitted work out of the build, run it from a `git worktree add --detach … origin/main` checkout.
- The repo isn't `dart format`-clean: don't format whole files you edit, or the diff fills with unrelated reformatting.
- Codesigning errors (`errSecInternalComponent`): run `security lock-keychain ~/Library/Keychains/login.keychain-db && security unlock-keychain ~/Library/Keychains/login.keychain-db`. If that fails, run `security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k YOUR_PASSWORD ~/Library/Keychains/login.keychain-db`
- Prevent recurring keychain lock: `security set-keychain-settings ~/Library/Keychains/login.keychain-db` (disables auto-lock timeout)
- An empty server scans on first start; `/library/refresh/status` reports progress (the Library shows it).

## Backend API

Configurable base URL (no built-in default in public builds). Backend: the Go/SQLite server, a separate repo. Every endpoint needs `Authorization` (Basic with any username + `GUTTER_PASSWORD`, or `Bearer GUTTER_API_KEY`); `/healthz` is open; `GET /` is the status page. Key endpoints:

- `GET /browse?path=` — file system browsing
- `GET /comics/{id}/pages/{num}` — comic page images
- `GET /comics/{id}/cover` — cover thumbnail (low res)
- `GET /comics/{id}/info` — comic metadata
- `GET /library` — series library (supports sort, filter, search, facet params)
- `GET /sync?since=<unix_ms>` — delta sync: changed series with inline issues, changed progress, full series_ids/progress_ids lists for pruning, and a server_time watermark in unix ms
- `GET /facets/{facet}` — distinct values for publisher/writer/genre/year with filter-aware counts
- `PUT /reading/{id}` — save reading progress + bookmarks; optional read_at (unix ms) — server returns 409 if not newer than stored read_at (outbox drops 409s as resolved)
- `PUT /reading/batch` — batch update progress (mark series read)
- `DELETE /reading/batch` — batch delete progress (mark series unread)
- `GET /reading` — reading list (in_progress items with currentPage)
- Note: `GET /reading/{id}` for single comic progress does NOT exist — use the list endpoint or pass progress from the caller
- `GET/POST /collections`, `PUT/DELETE /collections/{id}` — user-created series collections
- `POST /collections/{id}/series`, `DELETE /collections/{id}/series/{seriesId}` — collection membership
- `GET/POST /presets`, `PUT/DELETE /presets/{id}`, `POST /presets/{id}/reset` — reader presets (auto-seeds 3 defaults)
- `GET/POST /smart-filters`, `PUT/DELETE /smart-filters/{id}`, `GET /smart-filters/{id}/series` — rule-based filters
- `POST /reading/sessions` — record a reading session (comic_id, series_id, started_at, pages_read, duration_s; rejects <5s)
- `GET /stats/summary` — pre-computed dashboard (all-time/week/month totals, pages-per-day, top genres/publishers)
- `GET /stats/history?page=1&limit=20` — paginated reading session log with series enrichment
- `GET /creators` — library creators (series-level enrichment), with id, name, roles and seriesIds
- `GET /creators/{personId}` — header + bibliography (CV volumes, owned/partial/none). Bibliography is null when there's no localcv or the index is still building (`bibliographyPending`)
- `GET /creators/lookup?name=` — person matches for id-0 credits
- `GET /creators/volumes/{id}` — unowned volume detail
- `GET /creators/issues/{comicId}` — per-issue credits; 404 when there's no CV issue id
- The credits index is a sidecar `creators_index.db` next to `localcv.db`, rebuilt in the background when localcv's size or mtime changes (~15s)
- Marking as unread = DELETE the progress record. Setting currentPage=0 with totalPages>0 makes it "in progress", not "unread".
- Errors are JSON: {"error": "message"}; 500 bodies are generic (detail is server-logged).

## Responsive Layout

- Breakpoint: `LayoutBreakpoint.isTablet(context)` — width >= 768px; `LayoutBreakpoint.isDesktop(context)` — `isMac` and width >= 900
- **Phone**: `FloatingTabBar`, 5 tabs: Read(0), Library(1), Creators(2), Review(3), More(4).
- **iPad**: `IconRail` driven by the `NavDestination` enum. New destinations are appended to the END of the enum so stored indices don't shift; `creators` is last.
- **Desktop (Mac)**: `DesktopSidebar` instead of the rail (see Architecture → Desktop); the same `IndexedStack` of screens, in fixed Row slots so a sidebar toggle or resize keeps every screen's state.
- **Library header**: Segmented control (All Series / Collections / Sources) + inline filter chip bar with facet picker sheet
- **Library split view**: On iPad, tapping a series opens `SeriesDetailPanel` on the right, at 0.40 width in landscape and 0.46 in portrait, with no animation (local `_selectedSeriesId` state). The Creators tab uses the same split for `CreatorDetailPanel`.
- **Reader chrome on iPad**: `ReaderTopBar(rail: true)` is a vertical rail (side set in Aa → More → Rail, `railSideProvider`, `ReaderTopBar.railTop`); the bottom `FilmstripScrubber` bar stays on both form factors. Chrome shows only on swipe up — no tap bands near the rail.
- `SeriesDetailPanel` is a reusable widget used by both the library split view (`onClose` callback) and `SeriesDetailScreen` (full-screen wrapper). Panel mode uses a compact vertical layout (cover above title); full-screen uses side-by-side.

## UI Animation Patterns

- **Library panel slide**: no animation (a plain swap)
- **Hero cover transitions**: Flutter default (~300ms). Wrap Hero children in `Material(type: MaterialType.transparency)` to fix flight rendering with PanelFrame's BoxDecoration/shadows.
- **Opening a comic** (`readerRoute`, `cover_flight_route.dart`): the cover flies (380ms) to the page's contain rect and holds while the reader loads underneath; the reader calls `CoverReveal.of(context)?.ready()` when its first page is visible (also in scroll mode and dead ends), then the cover cross-fades (160ms) and a zoomed first step eases in from identity. Any new reader exit path that never shows a page must call `ready()` too, or the cover holds for the 4s limit. Closing (420ms) re-finds the tile's `CoverAnchor` when the pop starts (shelves reorder while reading), fades the reader off the cover as it flies home, and fades the cover in place when the tile isn't on screen.
- **Brand mark and splash**: `SpinRackMark` / `SpinRackPainter` (`lib/widgets/spinrack_mark.dart`) draw the spinner rack on a 120 grid; `SpinRackSplash` turns the rack once and stops on the resting pose. With covers saved on the device (`splashCoversProvider`: series covers under `covers/<sourceId>/`, in-progress series first, then read, then newest added, via `MirrorDatabase.recentSeriesIds`; never the network) the comics are those covers (`SpinRackPainter.covers`, filled front-first by `coverSlots`, most recent facing out on the middle shelf) and it ends on them; with none it shows drawn comics and ends on the app icon. Covers that load after the comics appear fade in (`coverFade`). App icons (iOS set, Android mipmaps) and `assets/brand/spinrack-mark.*` come from `tools/make_spinrack_icons.py` (same geometry); `ic_launcher_foreground.xml` is the same mark as a vector. Change both together. The name beside the mark (splash, Settings → About, share card, onboarding) is `wordmarkText` ("SpinRack" in both builds, never all caps) set with `AppTheme.wordmarkStyle`: Sora SemiBold (`assets/fonts/Sora-SemiBold.ttf`; its OFL text `Sora-OFL.txt` is a bundled asset that `main.dart` adds to the licenses list).
- **Shimmer loading**: `ShimmerBox` widget — 1500ms repeating LinearGradient sweep (surface1 → surface2 → surface1). Replaces CircularProgressIndicator in loading states.
- **Staggered entrances**: `StaggeredEntry` widget — 300ms fade+slide per item, 50ms stagger offset. NOT used on library grid (items start at opacity 0, looks like blank tiles while covers load). Used on home shelves and browse lists.
- **Haptics**: `selectionClick()` for nav taps, `mediumImpact()` for bookmarks and pull-to-refresh.
- **Bottom sheet state**: Don't use StatelessWidget with snapshot values for bottom sheets that show mutable state. Use ConsumerWidget watching the provider so the UI updates on interaction (e.g., SortPickerSheet).
- Display name helper: `stripComicExtension()` in `lib/config/string_utils.dart` — strips .cbz/.cbr/.cb7/.pdf from display names. Use everywhere a file path becomes a visible name.
- In a header `Row`, don't put a `Flexible` next to a `Spacer`: they split the free space and push trailing buttons mid-row. Use `Expanded` + `Align`.

## Key Design Decisions

### Riverpod 3.x Patterns
- No `StateProvider` — use `NotifierProvider` with a `Notifier<T>` class instead
- `AsyncNotifier` has a built-in `update()` method — don't name your own methods `update()`, use `edit()` or similar
- Active selection state pattern: `class FooNotifier extends Notifier<int?> { void select(int? id) => state = id; }`
- `valueOrNull` doesn't exist — use `.value` (nullable getter)

- `CachedNetworkImageProvider` is used in both PagePrefetcher and display widgets so they share the same cache layer. Do not use plain `NetworkImage` for prefetching.
- Image cache is set to 200 images / 512 MB in main.dart for large comic pages. Cache is cleared on reader exit.
- Prefetcher preloads 5 pages ahead (8 during fast flipping).

### Reader Transform System

- Images always render with `BoxFit.contain`. Fit modes (fitScreen/fitWidth/fitHeight) are handled by Matrix4 transforms on the InteractiveViewer, not by changing BoxFit.
- `display_rect_calculator` computes where the image actually renders on screen (the contain rect). `page_transform_calculator` takes that rect + fit mode and produces Matrix4 transforms.
- Spread detection: `width/height > 1.0`. Single pages are portrait (~0.65 aspect); a two-page spread doubles the width (~1.3+), so the two populations are cleanly separated and a `> 1.0` cut is robust. (Was `> 1.3`, which sat at the lower edge of the spread cluster and missed some.) Portrait spreads: full view → zoom left half → middle (centered on the fold, overlapping both pages) → zoom right half (each half fits the viewport). Landscape spreads: full view → cols×rows grid at half-width zoom, columns at most half a viewport apart, so each row is left → middle (fold centered) → right (Ryan's ask, Dec 18 2026; both builds). RTL reverses the order. Do NOT change landscape grid to halves — it was already working.
- Pan rule: `ZoomWrapper` sets `panEnabled: _isScaled && allowPan()` (scale > 1.01). Pan is off at 1x to prevent dragging into black. The reader passes `allowPan: _offStep || zoom-locked`, so on a reader-set step (fit width, landscape auto-zoom, spread/panel/bubble steps) one-finger vertical drags don't pan — they show the chrome; a user pinch (off-step) or a carried-over zoom lock enables pan. (The old `disablePinch`/`disablePan` props were removed as dead code.)
- fitScreen auto-zooms when the contain rect is narrower than 95% of a landscape viewport (`page_transform_calculator.dart`) — a portrait page on a landscape screen starts zoomed (multi-step), not identity. Tests wanting single-step tap-to-advance use fitHeight.
- To prevent visual flash on page load: image renders at opacity 0 until `onImageLoaded` fires, transform is applied, then page is marked "ready" and shown at opacity 1.
- `InteractiveViewer`: use `constrained: true` (not false — false causes black screen), `boundaryMargin: infinity`, `minScale: 1.0`.
- Volume keys use `flutter_volume_controller` (monitors system volume changes). iOS does not send volume keys as KeyEvents.
- `settingsProvider` is async (fetches from API). Wait for it to load before showing reader content, otherwise default settings flash then jump.
- `fitWidth`/`fitHeight` BoxFit mapping is swapped from user perspective: "Fit Width" (page width fills screen) = `BoxFit.fitHeight` in the display rect calculator.
- Page turn animations: 'slide' (default PageScrollPhysics), 'curl' (finger-following page curl, zoom steps first; Pro, see above; `pageSound` toggle under it in Aa plays a self-made sound file, so no licence entry), 'fade' (crossfade overlay), 'none' (instant jump). Fade swipe falls back to slide. Guard `fadeToPage()` with `isFading` to prevent duplicate triggers from post-frame callbacks. During a fade the `PageView` stays mounted under the overlay Stack — removing it detaches the `PageController` and `jumpToPage()` asserts.
- Scroll mode progress: `ScrollReader` reads the page covering the top from real item layout, post-frame (scroll notifications arrive before layout). Never estimate as offset/viewportHeight: fit-width pages on a landscape iPad are ~2 screens tall. The reader passes the *current* page as `initialPage`, not `widget.initialPage`.
- Rebuilding a page's steps for the page already on screen (setting change, rotation) passes `keepPlace: true` to `_recalculateTransforms`, which lands via `PanSequenceController.jumpToNearest`. `setTransforms` alone resets to step 0, which is right only for a newly turned page.
- None mode: `NeverScrollableScrollPhysics` + GestureDetector for swipe. Apply transforms with `instant: true` to avoid briefly showing wrong position.
- Zoom lock: captures `TransformationController.value` on `onInteractionEnd`. Cleared on double-tap reset. Does not persist across reader sessions.
- `PageReaderState` is public (not `_PageReaderState`) for GlobalKey access to `fadeToPage()` and `isFading`.

### Backend Route Gotchas

- Go 1.26 ServeMux panics if two patterns with wildcards are ambiguous (e.g., `/library/{id}/cover` vs `/library/facets/{facet}` both match `/library/facets/cover`). Keep wildcard routes under different prefixes.
- ComicInfo.xml creator fields are often comma-separated ("Tom King, Scott Snyder") and may have ComicVine IDs appended ("Mark Waid [40724]"). The `splitCreators` + `stripComicVineID` functions in `server/facets.go` handle both.
- Backend scan reads metadata from first issue only per series (not all issues) — scanning all issues takes 5+ minutes for large libraries.

### Navigation Gotchas

- Home screen uses `IndexedStack` — providers don't auto-dispose. No manual invalidation needed for library/read-tab data: the mirror streams (`readTabProvider`, `libraryProvider`) self-update when the mirror changes. (`homeProvider` was retired in favor of `readTabProvider`.)
- `PageController(initialPage: N)` works but the sync callback in `_buildReaderBody` can stomp it on the first frame if the provider state is still at 0. Guard the first-frame sync.
- Pass `initialPage` from the caller (e.g., `ReadingProgress.currentPage`) rather than re-fetching progress in the reader provider.

## Testing

```
flutter test
```

`test/flutter_test_config.dart` runs every test as the personal flavor on iOS (see Build & Run and Android).

`test/reader/` is the reader integration suite: it pumps the real `ReaderScreen` against an in-test HTTP server (`fake_comic_server.dart`) via `harness.dart` (`pumpReader`, `settleImages`, `disposeReader`, `useComicServer`). Never use `pumpAndSettle` there (repeating shimmer timers); real HTTP and image decode only progress inside `tester.runAsync` (use `settleImages`).

- Reader tests run on an 800×600 surface, which counts as tablet (the rail is on). `fitScreen` zooms a portrait page there, so a tap advances a step, not the page: set `server.settings = {'page_fit': 'fitHeight'}` when testing page turns.
- Don't `await settingsProvider.notifier.save()` in widget tests: its PUT is real HTTP and hangs outside `runAsync`. Call it, then `settleImages`.
- To check position, assert on what's on screen (item rects), not the reader's reported page: a wrong estimate reports itself consistently.
- `download_manager_test` "journal enqueue…" flakes under full-suite load and passes alone.
- `reader_chrome_test` "fitWidth step: vertical drag…" flakes under full-suite load and passes alone.
- A bare `ProviderContainer` that calls `NavigationNotifier.go` needs `gutterFeaturesProvider.overrideWithValue(true)`. Widgets with issue covers need `issueCoverPathsProvider` overridden (`Stream.value(const {})`).
- Phone-layout widget tests use 600 wide, not 390: Library/Arcs header rows overflow with the Ahem test font.
- `brand_name_guard_test` fails on user-visible Longbox / Gutter-as-app-name strings; Gutter server keeps its name.

## Releases and store copy

- Version lives only in `pubspec.yaml` (`version: 1.0.6+11`). A release bump is its own PR titled `chore: <version> (<build>)`, plus release notes when there are any.
- Store text is in `fastlane/metadata/<locale>/` (name, subtitle, description, keywords, promotional text, release notes) for all five locales; change every locale together. There is no Fastfile: the metadata is the source copy for App Store Connect. Background, keyword research and review notes are in `docs/app-store/`.
- Screenshots: `python3 tools/store_screenshots/frame.py --device ipad --shot read --capture raw/read.png --out out/` (needs Pillow); captions per locale in `captions.json`.
- Keep store copy true to what the build does (see Pro above).

## Worktrees

`.config/wt.toml` (worktrunk) runs `flutter pub get` when a worktree is created and copies ignored files listed in `.worktreeinclude`. `Makefile.local`, `CLAUDE.local.md` and `ios/Flutter/Flavor.xcconfig` are untracked, so a fresh checkout has none of them.

Personal deploy notes, device setup and local tooling: see `CLAUDE.local.md` (untracked).
