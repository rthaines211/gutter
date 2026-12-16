# Mac Reader Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** SpinRack's reader works well on the Mac: single, double (automatic spread pairing) and continuous layouts on ⌘1/⌘2/⌘3, fit height/width/original size, keyboard, mouse and trackpad paging, right-to-left per series, a thumbnail scrubber with ⌘G, chrome that hides when idle, guided view from the on-device panel model, and a prompt when another device is further along.

**Architecture:** The existing `ReaderScreen` stays the one reader. The double layout is a new, separate `SpreadReader` widget (as `ScrollReader` is for continuous), fed by a pure `pairPages` function over page sizes from the server's `/comics/{id}/manifest`. Desktop input (keys, menus, mouse idle, the trackpad smart-zoom gesture) is added behind `isMac`. Guided view reuses the iOS Core ML bridge, compiled into the macOS target too. Per-series direction is a device-local override over the global setting.

**Tech Stack:** Flutter 3.41 / Dart, Riverpod 3, `PlatformMenuBar`, `Shortcuts`/`Actions`, Swift (AppKit, Core ML), XCTest.

**Spec:** `/Users/ryanhaines/Projects/.build-loop/context/spec.md` ("Reader (Mac)", phase 3; the server rows "page manifest" and "page thumbnails"). Roadmap entry `mac-reader`. **Not split:** the plan has 10 tasks, so this PR covers the whole entry.

## Decisions

Ryan's answers to earlier questions: none yet.

Claude's calls for this entry (open to correction):
- **Layouts:** ⌘1 single (`readingMode: 'page'`, `pageLayout: 'single'`), ⌘2 double (`'page'` + `'double'`), ⌘3 continuous vertical (the existing `'scroll'` mode). `pageLayout` is a new `ReaderSettings` field kept on the device (pref `reader_page_layout`, like `thumbHand`): the Gutter server's settings row has no column for it. Double is offered on the Mac only in this PR; the iPad reader is unchanged.
- **Double layout is its own widget** (`SpreadReader`), not a retrofit of `PageReader`: one `PageView` over spread units, each unit one or two pages side by side, fit to the window, pinch-zoomable. Zoom steps, page curl and guided view stay in the single layout. Turning on Panels/Bubbles while in double switches to single (a note says so).
- **Pairing:** the cover (page 0) is alone; a landscape page (`isSpread`) is alone; other pages pair in order; a portrait page that would pair across a landscape page stays alone. Sizes come from `/comics/{id}/manifest` (Gutter sources only: Komga/Kavita answer unknown paths with HTML 200). With no manifest, unknown pages count as portrait and the units are rebuilt as decoded sizes arrive, keeping the current page in view. Manifest `{0,0}` entries (unreadable pages) count as portrait.
- **Progress in double:** the reader reports a unit's first page, except the last unit, which reports its last page (so finishing marks the issue read).
- **Fit:** the existing fitHeight/fitWidth plus a new `pageFit: 'original'` (1 image pixel = 1 logical pixel ÷ device pixel ratio, i.e. 100%). `'original'` syncs to the server like the others (the server stores the string as is); an iPad that receives it treats it as fitScreen (the `_targetScale` default). Aa shows Original only on the Mac.
- **Two-finger double tap** is macOS's smart-magnify gesture, which Flutter doesn't deliver: `MainFlutterWindow` adds a local `NSEvent` monitor for `.smartMagnify` and sends `smartZoom {x, y}` (view coordinates, top-left origin) on a new channel `app.spinrack/reader`. The reader toggles between the fit transform and 100% centred on that point. Pinch already reaches `InteractiveViewer` as trackpad pan-zoom events, focal point under the cursor.
- **Keys (reader focused):** ←/→ page (flipped in RTL), space / shift-space forward/back, ⌘1–⌘3 layouts, ⌘G opens the existing `PageJumpPill`, Esc closes the reader (or the open sheet/pill first). They also appear in the View menu (Single Page, Two Pages, Continuous, Go to Page…) as intents the reader handles; outside the reader they do nothing.
- **Clicks:** the existing `standard` tap layout already gives the left/right thirds; on the Mac the middle third toggles chrome. **Chrome on the Mac** shows on mouse movement and hides after 2 s with no movement (and the cursor hides with it); it stays up while the pointer is over the top bar or scrubber. Swipe-up still works.
- **Right-to-left per series:** a device-local map (pref `reader_series_direction`, `{seriesId: 'ltr'|'rtl'}`) over the global `readingDirection`. On the Mac, Aa's direction control sets this series' value; Settings → Reader keeps the default. Comics with no series use the default. The iPad keeps today's global toggle.
- **Scrubber thumbnails** use `/comics/{id}/pages/{n}/thumbnail` (300 px JPEG) on Gutter sources; other sources and downloaded comics keep using the page itself. In RTL the scrubber runs right to left (page 1 at the right edge, strip reversed).
- **Guided view on the Mac:** `ios/Runner/PanelBridge.swift` and `ios/Runner/PanelDetector.mlpackage` are added to the macOS target by reference (one copy of each), with `#if os(macOS) import FlutterMacOS #else import Flutter #endif`. `onDevicePanels` becomes `!isAndroid`. The Mac counts as Pro, so no trial gating applies.
- **"Another device is on page N":** Mac only. While an issue is open, the mirror's progress row for it is watched; when it changes to a page at least 2 away from the current one and it isn't the page this reader last wrote, a snack bar says "Another device is on page 19." with **Jump**. The server doesn't record which device wrote progress, so the copy says "Another device", not "iPad".
- **Native full screen** is the View menu's system item (desktop-library); the reader hides its chrome in full screen like anywhere else. One window per comic stays v2.

## Global Constraints

- Never touch the `:8081` LCS on this Mac, its database, lcs.haineshome.org or the homelab container. Manual Mac runs use the dev settings from CLAUDE.md (Build & Run → Mac): `defaults write com.ryanhaines.spinrack port -int 18081`, `migratedFromLCS -bool true`, `keychainService -string com.ryanhaines.spinrack.server.dev`, and a throwaway library from gutter-server's `scripts/mk-dev-library.sh` in `/tmp/spinrack-dev-library` (include a book with a landscape spread page). Never write under `~/Mounts`; never check out branches in `~/Projects/gutter-server`.
- Read platform as `isMac` / `isAndroid`, never `Platform.isMacOS`. Tests that need the Mac set `isMac = true` and reset it in `tearDown`.
- Reader tests follow `test/reader/` rules (CLAUDE.md → Testing): `pumpReader`, `settleImages`, no `pumpAndSettle`, `page_fit: 'fitHeight'` when testing page turns, assert on what's on screen.
- Image URLs only via `SourceUrls` (`source_url_guard_test`). Riverpod 3 patterns. Don't `dart format` whole files.
- iPad/iPhone behaviour must not change: every new behaviour is behind `isMac` unless a task says otherwise, and the existing reader suite must pass unchanged.
- Copy: "SpinRack", never all caps; no "Longbox"/"Gutter" as the app name (`brand_name_guard_test`). Page numbers shown to people are 1-based.

## Review Focus

1. **A book whose page 1 is not the cover or whose spreads land on odd pages** (pairing shifts by one): every landscape page still shows alone and full, and no two pages that belong apart get glued across a spread. Test: `portrait page before a spread stays alone` (Task 1).
2. **Switching layout mid-issue** (⌘1 ↔ ⌘2 ↔ ⌘3 on page 37): the same page stays on screen and progress doesn't jump. Test: `layout switch keeps the page` (Task 2).
3. **RTL in double layout**: the lower page is on the right, → goes back, ← goes forward, and the scrubber runs right to left. Tests: `rtl unit puts the lower page on the right` (Task 2), `rtl arrows are flipped` (Task 3), `rtl scrubber starts at the right` (Task 6).
4. **A non-Gutter source on the Mac (Komga/Kavita/OPDS/local)**: no manifest or thumbnail requests, double layout still pairs from decoded sizes. Test: `komga source never asks for the manifest` (Task 1).
5. **The progress prompt firing on the reader's own writes** (or on every sync): it shows only for a change that came from elsewhere. Test: `own write does not prompt` (Task 9).

---

### Task 1: Page layout setting, spread pairing, page manifest

**Files:**
- Create: `lib/services/spread_pairing.dart`, `test/services/spread_pairing_test.dart`, `test/providers/page_manifest_test.dart`
- Modify: `lib/models/reader_settings.dart`, `lib/providers/settings_provider.dart`, `lib/services/api_client.dart`, `lib/providers/reader_provider.dart` (or a new provider beside it), `test/reader/fake_comic_server.dart`

**Interfaces:**
- Produces: `ReaderSettings.pageLayout` (`'single'` default | `'double'`), in `copyWith`, not in `toJson` (device-local, pref `reader_page_layout`, restored in `SettingsNotifier.build` like `thumbHand`, written in `save`).
- `List<List<int>> pairPages(List<Size?> sizes)`: units in reading order, each 1–2 ascending page indices, covering every page once. `int unitOf(List<List<int>> units, int page)`.
- `Future<List<Size?>> ApiClient.fetchPageManifest(String comicId)`: `GET /comics/{id}/manifest` → `{"pages":[{"width":w,"height":h},…]}`; a `{0,0}` entry → `null`.
- `final pageManifestProvider = FutureProvider.family<List<Size?>?, String>(...)`: null unless `isCustomSourceProvider` and the source isn't local; null on any error.
- `FakeComicServer` serves `/comics/{id}/manifest` from a settable `manifest` list.

- [ ] **Step 1: Write failing tests** in `spread_pairing_test.dart`, with `p = Size(650, 1000)`, `l = Size(1300, 1000)`:
  - `cover alone then pairs`: `pairPages([p,p,p,p,p])` == `[[0],[1,2],[3,4]]`
  - `spread alone`: `pairPages([p,p,p,l,p,p])` == `[[0],[1,2],[3],[4,5]]`
  - `portrait page before a spread stays alone`: `pairPages([p,p,l,p])` == `[[0],[1],[2],[3]]`
  - `unknown sizes count as portrait`: `pairPages([null,null,null])` == `[[0],[1,2]]`
  - `odd tail`: `pairPages([p,p,p,p])` == `[[0],[1,2],[3]]`; `pairPages([])` == `[]`; `unitOf([[0],[1,2],[3]], 2)` == 1
  - In `page_manifest_test.dart`: `fetches and maps zero entries to null` (fake server returns `[{650,1000},{0,0}]` → `[Size(650,1000), null]`), `komga source never asks for the manifest` (provider returns null and the fake server's request log has no `/manifest`).
- [ ] **Step 2:** `flutter test test/services/spread_pairing_test.dart test/providers/page_manifest_test.dart` → FAIL (undefined).
- [ ] **Step 3:** Implement the above; pairing uses `isSpread` from `spread_detector.dart`.
- [ ] **Step 4:** Same command → PASS. Also `flutter test test/models` (settings serialization unchanged: `toJson` has no `page_layout`).
- [ ] **Step 5:** Commit: "Reader: page layout setting, spread pairing and the page manifest".

### Task 2: Double layout (`SpreadReader`) wired into the reader

**Files:**
- Create: `lib/widgets/spread_reader.dart`, `test/reader/spread_reader_test.dart`
- Modify: `lib/screens/reader_screen.dart` (body switch near the `readingMode == 'scroll'` branch, ~2536; page reporting), `lib/widgets/reader_aa_panel.dart` (Mac: Single / Two Pages segment)

**Interfaces:**
- Consumes: `pairPages`, `unitOf`, `pageManifestProvider`, `ReaderSettings.pageLayout`.
- Produces: `SpreadReader({required PageController controller, required List<List<int>> units, required String Function(int page) pageUrlBuilder, String? localPagesPath, required bool rtl, required ValueChanged<int> onPageChanged, void Function(int page, int width, int height)? onImageLoaded, Color background})`. `onPageChanged` gets the page to report (unit's first page; last unit → its last page). In RTL the `PageView` is `reverse: true` and inside a unit the lower page is on the right.
- `ReaderScreen` uses `SpreadReader` when `isMac && readingMode == 'page' && pageLayout == 'double' && zoomMode == 'off'`; it keeps `units` in state, rebuilt from the manifest or from `onImageLoaded` sizes (keeping the current page's unit in view via `jumpToPage(unitOf(...))`). Prefetch keeps working on page indices.

- [ ] **Step 1: Write failing tests** (reader harness, `isMac = true`, settings `page_fit: fitHeight`, local pref `reader_page_layout: double`, a 6-page comic with manifest `[p,p,p,l,p,p]`):
  - `double shows two pages`: after `settleImages`, opening at page 1 shows images for pages 1 and 2 side by side (page 1's rect left of page 2's).
  - `spread page shows alone`: going forward twice lands on page 3 alone, its rect wider than tall.
  - `rtl unit puts the lower page on the right`: with `reading_direction: rtl`, page 1's rect is right of page 2's.
  - `layout switch keeps the page`: open at page 4 in double, switch to single via the Aa segment → page 4 on screen; switch back → unit `[4,5]`.
  - `finishing reports the last page`: on the last unit, the reader's saved progress is page 5.
- [ ] **Step 2:** `flutter test test/reader/spread_reader_test.dart` → FAIL.
- [ ] **Step 3:** Implement `SpreadReader` and the wiring. When zoom mode is turned on while in double, switch `pageLayout` to single and show "Panels zoom uses single pages."
- [ ] **Step 4:** `flutter test test/reader` → PASS (whole reader suite, unchanged tests too).
- [ ] **Step 5:** Commit: "Mac reader: two-page layout with automatic spread pairing".

### Task 3: Keyboard and the View menu

**Files:**
- Create: `lib/services/reader_intents.dart`, `test/reader/reader_keys_test.dart`
- Modify: `lib/screens/reader_screen.dart` (wrap the body in `Shortcuts`/`Actions` + an autofocus `Focus` on the Mac), `lib/widgets/mac_menus.dart` (View menu group), `test/widgets/mac_menus_test.dart` if present

**Interfaces:**
- Produces: `class ReaderLayoutIntent extends Intent { const ReaderLayoutIntent(this.layout); final String layout; }` (`'single' | 'double' | 'scroll'`), `class GoToPageIntent extends Intent { const GoToPageIntent(); }`. View menu items: Single Page ⌘1, Two Pages ⌘2, Continuous ⌘3, Go to Page… ⌘G, using `onSelectedIntent`.
- Reader keys: ←/→ → the same physical-edge path as taps (`TapAction.left/right`, so RTL flips), space → forward, shift-space → back, Esc → close the page-jump pill if open, else pop the reader. In scroll mode, arrows/space scroll by 90% of the viewport.

- [ ] **Step 1: Write failing tests** (`isMac = true`, fitHeight, 5-page comic): `arrow right turns forward`, `rtl arrows are flipped` (→ goes back), `space and shift space`, `cmd 2 switches to double` (`pageLayout` saved as double, two pages on screen), `cmd g opens the page jump` (finds `PageJumpPill`), `escape closes the reader`; and `ios ignores the keys` (`isMac = false`: → does nothing new).
- [ ] **Step 2:** `flutter test test/reader/reader_keys_test.dart` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test test/reader test/widgets` → PASS.
- [ ] **Step 5:** Commit: "Mac reader: keyboard paging, layout shortcuts and View menu items".

### Task 4: Original size, and two-finger double tap toggles fit ↔ 100%

**Files:**
- Create: `test/services/original_fit_test.dart`, `test/reader/smart_zoom_test.dart`
- Modify: `lib/services/page_transform_calculator.dart` (`_targetScale`, new `imagePixelSize`/`devicePixelRatio` params with defaults), `lib/screens/reader_screen.dart`, `lib/widgets/reader_aa_panel.dart`, `macos/Runner/MainFlutterWindow.swift`

**Interfaces:**
- Produces: `calculatePageTransforms(..., Size? imageSize, double devicePixelRatio = 1)`; for `fitMode == 'original'` the target scale is `(imageSize.width / devicePixelRatio) / containRect.width` (falls back to 1 when `imageSize` is null), then the existing chunking applies.
- Channel `app.spinrack/reader`, method `smartZoom`, args `{'x': double, 'y': double}` (Flutter view coordinates, top-left origin). Reader handler `void handleSmartZoom(Offset viewPoint)`: if the transform is at its fit step, zoom to 100% with `viewPoint` kept fixed; else return to the fit step.
- Swift: `NSEvent.addLocalMonitorForEvents(matching: .smartMagnify)` in `MainFlutterWindow.awakeFromNib` (skipped under XCTest), converting `event.locationInWindow` to the Flutter view (flip y), returning the event unchanged.

- [ ] **Step 1: Write failing tests:** `original size is 100 percent` (contain rect 650×1000 in a 1300×1000 viewport, image 1950×3000, dpr 2 → scale 1.5); `original without image size is identity`; `smart zoom toggles` (send a `smartZoom` platform message via `TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage`; transform scale goes from fit to >1 and back; the tapped point maps to the same image point before and after).
- [ ] **Step 2:** `flutter test test/services/original_fit_test.dart test/reader/smart_zoom_test.dart` → FAIL.
- [ ] **Step 3:** Implement; Aa's Fit row shows Height / Width / Original on the Mac.
- [ ] **Step 4:** Same tests + `flutter test test/services` → PASS; `xcodebuild build -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'` succeeds.
- [ ] **Step 5:** Commit: "Mac reader: original size, and smart zoom toggles fit and 100%".

### Task 5: Mouse and trackpad: clicks, swipes, pinch, idle chrome

**Files:**
- Create: `test/reader/mac_pointer_test.dart`
- Modify: `lib/screens/reader_screen.dart` (a `MouseRegion` over the reader on the Mac; a 2 s idle `Timer`), `lib/widgets/filmstrip_scrubber.dart` / reader top bar only if hover needs to hold the chrome

**Interfaces:**
- Produces: on the Mac, `onHover` shows chrome and restarts a `Timer(const Duration(seconds: 2))` that hides it; while hidden the cursor is `SystemMouseCursors.none`; pointer over the top bar or scrubber keeps the chrome. Middle-third click toggles chrome.

- [ ] **Step 1: Write failing tests** (`isMac = true`, fitHeight): `click right third turns forward` (mouse `tapAt`), `trackpad swipe turns the page` (a `TestPointer(1, PointerDeviceKind.trackpad)` `panZoomStart`/`panZoomUpdate(pan: Offset(-400, 0))`/`panZoomEnd` → next page on screen), `pinch zooms around the cursor` (trackpad `panZoomUpdate(scale: 2)` at a point; that image point stays under it), `chrome shows on move and hides after two seconds` (hover → top bar visible; `pump(2.1 s)` → hidden), `chrome stays while hovering the scrubber`.
- [ ] **Step 2:** `flutter test test/reader/mac_pointer_test.dart` → FAIL (at least the chrome tests; any input test that already passes stays as a guard).
- [ ] **Step 3:** Implement. If trackpad swipes don't reach the `PageView`, add `PointerDeviceKind.trackpad` to the reader's `ScrollConfiguration` `dragDevices` on the Mac.
- [ ] **Step 4:** `flutter test test/reader` → PASS.
- [ ] **Step 5:** Commit: "Mac reader: clicks, trackpad paging and chrome that hides when idle".

### Task 6: Scrubber: server thumbnails, RTL, double layout

**Files:**
- Modify: `lib/config/source_urls.dart`, `lib/widgets/filmstrip_scrubber.dart`, `lib/screens/reader_screen.dart` (pass `thumbUrlBuilder`, `rtl`, `highlightPages`), `test/config/source_urls_test.dart` (or the existing source URL test), `test/widgets/filmstrip_scrubber_test.dart`

**Interfaces:**
- Produces: `String SourceUrls.pageThumbnail(String id, int zeroBasedPage)`: `SourceType.custom` with a non-local base URL → `'$baseUrl/comics/<id>/pages/<n>/thumbnail'`; every other case → `page(id, zeroBasedPage)`.
- `FilmstripScrubber` gains `String Function(int page)? thumbUrlBuilder` (defaults to `pageUrlBuilder`), `bool rtl = false` (slider and strip mirrored: page 0 at the right), `Set<int> highlightPages = const {}` (double layout: both pages of the unit shown as current).

- [ ] **Step 1: Write failing tests:** `gutter thumbnail url`, `local and komga fall back to the page url`; `rtl scrubber starts at the right` (page 0's thumb rect is right of page 1's; dragging the slider leftwards raises the page); `double highlights both pages`.
- [ ] **Step 2:** Run those tests → FAIL.
- [ ] **Step 3:** Implement; downloaded comics keep `localPagesPath` thumbnails.
- [ ] **Step 4:** `flutter test test/widgets test/config test/source_url_guard_test.dart` → PASS (guard test path as in the repo).
- [ ] **Step 5:** Commit: "Scrubber: server page thumbnails, right-to-left, two-page highlight".

### Task 7: Right-to-left per series

**Files:**
- Create: `lib/providers/series_direction_provider.dart`, `test/providers/series_direction_test.dart`
- Modify: `lib/screens/reader_screen.dart` (every `readingDirection` read goes through the effective settings), `lib/widgets/reader_aa_panel.dart`

**Interfaces:**
- Produces: `class SeriesDirectionNotifier extends Notifier<Map<String, String>>` with `Future<void> set(String seriesId, String direction)`, pref `reader_series_direction` (JSON). `final seriesDirectionProvider = NotifierProvider<SeriesDirectionNotifier, Map<String, String>>(...)`. `ReaderSettings effectiveReaderSettings(ReaderSettings s, String? seriesId, Map<String, String> overrides)` → `s` with `readingDirection` replaced when `seriesId` has an override and `isMac`.
- On the Mac, Aa's direction control calls `set(seriesId, ...)` (no `settingsProvider.save`); with no series id it saves the global value as today.

- [ ] **Step 1: Write failing tests:** `override applies only to its series`, `ios ignores overrides`, `persists across a new container` (SharedPreferences mock), and a reader test `rtl series opens right to left` (override `rtl` for series S, global `ltr`: → goes back in that series, forward in another).
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test test/providers test/reader` → PASS.
- [ ] **Step 5:** Commit: "Mac reader: right-to-left per series".

### Task 8: Guided view on the Mac (Core ML panel bridge)

**Files:**
- Modify: `ios/Runner/PanelBridge.swift` (conditional import), `macos/Runner.xcodeproj/project.pbxproj` (add `../ios/Runner/PanelBridge.swift` to Runner sources and `../ios/Runner/PanelDetector.mlpackage` to Runner sources/resources so Xcode compiles it to `PanelDetector.mlmodelc`), `macos/Runner/MainFlutterWindow.swift` (keep a `PanelBridge` alive, not under XCTest), `lib/config/platform.dart` (`onDevicePanels => !isAndroid`, comment updated), `macos/RunnerTests/` (new test file, added to the RunnerTests target)
- Test: `macos/RunnerTests/PanelBridgeTests.swift`, `test/config/platform_test.dart` (or existing)

**Interfaces:**
- Consumes: the existing `app.comic_reader/panels` channel and `detectPanels` in `lib/services/panel_detector.dart`, unchanged.

- [ ] **Step 1: Write failing tests:** Swift `testPanelModelIsBundledAndLoads` (`Bundle.main.url(forResource: "PanelDetector", withExtension: "mlmodelc")` non-nil and `MLModel(contentsOf:)` succeeds); Dart `mac has on device panels` (`isMac = true` → `onDevicePanels` true; `isAndroid = true` → false).
- [ ] **Step 2:** `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'` and `flutter test test/config` → FAIL.
- [ ] **Step 3:** Implement. iOS must still build: `flutter build ios --no-codesign --debug` (or `xcodebuild` for the iOS scheme with signing off).
- [ ] **Step 4:** Both commands → PASS; `flutter test test/reader` → PASS (the Aa ZOOM row now shows on the Mac for non-Gutter sources too).
- [ ] **Step 5:** Commit: "Mac reader: guided view with the on-device panel model".

### Task 9: "Another device is on page N"

**Files:**
- Create: `test/reader/other_device_progress_test.dart`
- Modify: `lib/services/mirror/mirror_database.dart`, `lib/providers/reader_provider.dart` (remember the last page written), `lib/screens/reader_screen.dart`

**Interfaces:**
- Produces: `Stream<ReadingProgress?> MirrorDatabase.watchComicProgress(String comicId)`. `int? ReaderNotifier.lastWrittenPage`. Reader (Mac only) listens; when an emitted `currentPage` differs from the page on screen by ≥ 2 and != `lastWrittenPage`, it shows a `SnackBar` "Another device is on page ${p + 1}." with action **Jump** → `goToPage(p)`. At most one snack bar per distinct page.

- [ ] **Step 1: Write failing tests:** `remote change prompts` (write page 18 to the mirror row while the reader is on page 3 → text "Another device is on page 19." and Jump moves to page 18 on screen), `own write does not prompt` (turning pages → no snack bar), `small difference does not prompt` (page 4 while on 3), `ios never prompts`.
- [ ] **Step 2:** `flutter test test/reader/other_device_progress_test.dart` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test test/reader test/services` → PASS.
- [ ] **Step 5:** Commit: "Mac reader: offer to jump when another device is further along".

### Task 10: Docs and a real run on the Mac

**Files:**
- Modify: `CLAUDE.md` (Architecture → Desktop (Mac): a **Mac reader** paragraph covering `SpreadReader`/`pairPages`/manifest, `pageLayout` pref, ⌘1–3/⌘G/Esc and the View menu intents, `'original'` fit, the `app.spinrack/reader` `smartZoom` channel, idle chrome, `reader_series_direction`, `pageThumbnail`, the shared `PanelBridge`, `watchComicProgress` prompt; update the `onDevicePanels` mention under Android and the "⌘1–⌘3 are reserved" line), `docs/app-store/` only if any copy claims the Mac lacks these

- [ ] **Step 1:** `flutter analyze` → no new issues; `flutter test` → PASS (known flakes per CLAUDE.md re-run alone); `xcodebuild test` for macOS → PASS.
- [ ] **Step 2:** `FLUTTER_XCODE_ARCHS=arm64 make mac-debug` (dev defaults from Global Constraints first), re-sign per CLAUDE.md, launch, open a comic from the throwaway library. Check and screenshot into `/Users/ryanhaines/Projects/.build-loop/logs/mac-reader-*.png`: single, double (a spread alone), continuous; arrows/space/⌘G/Esc; click thirds; trackpad swipe and pinch (if no trackpad is attached, say so in the PR); chrome hiding after 2 s; RTL for one series; scrubber thumbnails; Panels zoom stepping through panels; full screen.
- [ ] **Step 3:** Update CLAUDE.md as above.
- [ ] **Step 4:** Commit: "Docs: the Mac reader".
