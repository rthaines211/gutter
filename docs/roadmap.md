# Long-term roadmap

Written 2026-11-07 from an assessment session. Estimates are for one developer
and are rough.

| Priority | Item | Why |
|---|---|---|
| Now | Xcode 27.x build (macOS 27.2 installed; install Xcode 27.2) | Fills the iPhone Duo inner screen; App Store will require the SDK |
| Now | PDF test on the demo Komga/Kavita (10 min) | Shows whether app users can already read PDFs |
| Next | Android app | Biggest new audience; Komga/Kavita users need no Gutter server |
| Done, deployed | OPDS + KOReader sync in gutter-server (gutter-server PR #2, merged 2026-11-08) | Deployed 2026-11-09; OPDS checked on iPhone; kosync API checked |
| Later | PDF support in gutter-server | Some DRM-free sales ship only PDF; Humble comic bundles usually offer CBZ too |
| Later | Mac server app (DMG first, App Store after a spike) | Only helps Gutter server users |
| Later | Two-page mode | Helps iPad, Duo, Android tablets and desktop |
| Later | Windows app | Same Go server and Flutter code; wrapper differs |
| Skip | Kobo Sync, Send to Kindle | Brittle or one-way; Komga and KCC cover them |
| Skip | Humble Bundle library integration | No official customer API; see below |

## Parallel work (waves)

- Wave 1 (started 2026-11-08): cloud sessions for OPDS + KOReader sync
  (gutter-server, merged as PR #2, not yet deployed or tested) and Android
  (gutter). Mac server app spike waits for Xcode 27.
- Wave 2: install Xcode 27 with no local agents running; Mac app spike;
  Android device test; deploy OPDS.
- Wave 3: full Mac app, two-page mode (after Android merges), Windows.
- Limit: review and device tests. About 3 lanes at once.

## iPhone Duo

- Inner screen 626×890pt (portrait), outer 466pt. Apps fill the inner screen
  only when built with the iOS 27.1+ SDK; older builds letterbox at ~402pt.
- Fold/unfold is a size change; the reader already keeps place on it
  (`_recalculateTransforms(keepPlace: true)`).
- Done (PR #34): `deviceNoun` cutoff 700pt; reader sessions end only on
  `paused`, so Split View reading counts.
- Flutter fills `MediaQuery.displayFeatures` only on Android. Build any fold
  logic on it (works on Android foldables now, iOS when the engine PR lands);
  don't add UIKit-only plugins.

## Android (~5–8 weeks)

- No `Platform.isIOS` checks, no Cupertino widgets; all plugins support Android.
- Native work: `files` channel (~30 lines Kotlin); panel model: export
  `panel-ft-r2.pt` to TFLite/ONNX + Kotlin bridge (2–4 days). `push` and
  `open_url` are personal-only, skip.
- Also: cleartext HTTP network security config for local servers, Play
  Billing product for Pro, back gesture and edge-to-edge insets, device range.
- Play Store: new personal accounts need a closed test with 12 testers for
  14 days before production.
- First step: run on the emulator against the demo Komga (ask first, heavy build).
- Started (Lane 2, Wave 1): `android/` exists (`com.ryanhaines.gutter`,
  "Gutter"). Done: cleartext + user-CA network config, Kotlin `files` channel
  (free space; backup exclusion via `res/xml` rules), edge-to-edge,
  predictive back, platform-neutral copy (`isAndroid` in
  `lib/config/platform.dart`; `deviceNoun` says tablet/phone), hinge-aware
  split views (`splitPanelFraction`), Play Billing launch restore +
  acknowledge. Sleep "Run Shortcut" rows hidden (iOS Shortcuts).
- The panel model stays iOS and Mac only (Ryan, Nov 25 2026).
  `onDevicePanels` is false on Android: Komga/Kavita get no ZOOM row,
  Gutter servers keep server-side Panels/Bubbles.
- Built and run 2026-11-09 (JDK 21 from Homebrew, SDK in
  `/opt/homebrew/share/android-commandlinetools`, `flutter config` points at
  both). On a Pixel Tablet emulator (API 36) against the demo Komga:
  onboarding, first sync, Read tab and the reader work. Icon, launch colour
  and upload-key signing are in (`android/key.properties`, untracked).
- 2026-12-23: caught up with 1.1.0. Fixed: unpaid Play purchases unlocking
  Pro, volume keys, page curl on OpenGL devices, back in the one-hand menu,
  logins in backups, the share link. Added file import and the sample comic.
- TODO: Play Console app + `com.ryanhaines.gutter.pro` one-time product (see
  `docs/app-store/play-console.md`), closed test.
  The signed release bundle builds (2026-11-10, 57 MB). Checked on
  emulators (debug build): tablet and phone layouts, the Pro sheet, a
  4-issue download and reading it in airplane mode. Not checked yet: a real
  device, the release build on a device, Play Billing.

## PDF

- gutter-server: the scanner only adds `.cbz`/`.cbr` (`server/scanner.go:443`,
  `server/browse.go:20`). PDFs never reach the library. Leftover PDF code: raw
  download content type (`server/comic.go:214`), writeback skips PDFs, the
  app's metadata sheet has a PDF caption.
- Work: a PDF page renderer. Go has no good pure-Go one. Choices: MuPDF (CGO,
  AGPL), pdfium (CGO), or exec `pdftoppm` (poppler) like `tesseract`. The
  choice affects the Docker image and the Mac server app.
- App with Komga/Kavita: no format filter, so PDF books show up. Komga
  probably renders PDF pages to images; Kavita's web reader uses pdf.js, so
  `/api/Reader/image` may not serve PDF pages.
- **Test (do first):** put one public-domain PDF comic in
  `media-servers/komga-demo/comics`, rescan both demo servers (Komga deep scan
  + empty trash, Kavita forced scan), open it in Gutter on each. If Kavita
  fails, hide or label PDF books from Kavita until fixed.

## OPDS + KOReader sync (deployed)

- Status: merged in gutter-server PR #2 (2026-11-08), deployed 2026-11-09.
  kosync checked by hand with curl (login, push, pull). No KOReader device, so
  the KOReader steps below stay untested. OPDS checked on iPhone 2026-11-09
  with the login in the URL (`https://me:<password>@host/opds/`); the app's
  own sign-in form kept failing. Free clients: Panels needs Panels+ for OPDS,
  Chunky has no OPDS. Setup and known limits: gutter-server
  `docs/OPDS-KOREADER.md`.
- Built: OPDS 1.2 catalog at `/opds/` (series, recent, in-progress, search,
  raw CBZ/CBR download, OPDS-PSE page streaming) and a kosync server at
  `/kosync/` that maps KOReader pages to Gutter's reading progress both ways.
- To test after deploy (Wave 2):
  - KOReader on Kobo: add the catalog, download an issue, stream an issue.
  - KOReader sync: read a few pages, check the Gutter app shows the same page;
    then read further in Gutter and check KOReader picks it up.
  - Panels and Chunky on iPad: browse, stream pages, check the last page read.
  - A large library: the first sync of an unknown book scans for KOReader
    digests (capped at 10s per request).
- Known risks: page order can differ between KOReader and Gutter on oddly
  named archives; KOReader may not open CBR.
- Komga already has OPDS, Kobo Sync and KOReader Sync.
- OPDS (+ OPDS-PSE page streaming) reaches KOReader on Kobo and jailbroken
  Kindles, plus Panels/Chunky and similar apps.
- Test first: Kobo on the demo Komga + Gutter on iPad. If progress syncs both
  ways, Komga users already have Kobo support.

## Mac server app (~3–5 weeks)

- gutter-server already builds and runs natively on macOS (go-sqlite3 and
  go-unarr compile; only external program is `tesseract`).
- DMG (Developer ID + notarization) and Mac App Store are separate routes from
  one Xcode project. The App Store does not take DMGs.
- App Store risk: sandbox. The Go binary as an embedded helper inherits the
  sandbox but not folder access; the app must pass an implicit security-scoped
  bookmark that Go resolves via a CGO shim. Spike this first (1–2 days).
  Fallback: link Go as a `c-archive` (~1 extra week).
- Cheapest first step: Homebrew formula + `brew services` (~1 day).

## Skipped

- Humble Bundle: no official customer library API. Community tools use a
  reverse-engineered API (session cookie, `X-Requested-By: hb_android_app`)
  that can break and may break Humble's terms; a store app logging into it is
  an App Review risk. Instead: users download with Humble's site or a
  community downloader into their comics folder, and the server scans it.
  Humble comic bundles usually offer CBZ, which works today.

- Kobo Sync: reverse-engineered Kobo store API, 3–6 weeks, breaks when Kobo
  changes it. Komga handles it.
- Kindle: no model opens CBZ/CBR; needs KCC conversion to EPUB and Send to
  Kindle. One-way, no progress sync.
