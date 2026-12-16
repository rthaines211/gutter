# Page curl page turn — design

Date: 2026-12-14. Status: draft for approval.

## Intent

Add a **Curl** page turn: the page bends like paper under the finger and
turns over. Two reasons, both the owner's:

1. The owner wants a page curl in the reader.
2. Store appeal: a visible, easy-to-show feature for SpinRack (screenshots,
   preview video, Pro feature list).

Success: on the iPad a curl that follows the finger looks like paper (bend,
back of page, shadow), runs smoothly, and never breaks guided zoom, RTL,
the end card or progress.

## Goals

- New value `curl` for the existing `pageAnimation` setting
  (`page_animation` in settings JSON). Aa → PAGES → Page turn gets a 4th
  segment: Slide / Fade / Curl / None (order is the builder's call).
- **Follows the finger.** Drag across the page: the page bends
  around a moving fold under the finger. Release past halfway of the page
  width (or with a fast fling in the turn direction) → turn completes;
  otherwise it springs back. A drag the other way curls the previous
  page back in.
- **Taps, volume keys, thumb strip, remote and every other programmatic turn**
  (`_turnPage` in `reader_screen.dart` and the provider→controller sync) play
  the same curl as a short animation (~400 ms, builder tunes).
- **Back of page:** the back of the turning sheet shows a faint mirrored
  copy of its own art, tinted toward paper colour (thin comic paper).
- **Shadows:** a soft shadow cast by the curl on the page underneath, and
  shading along the fold on the sheet itself.
- **Sound:** a short paper sound on each completed turn (not on a
  spring-back). Silent when the device is muted. A toggle "Page sound" in
  the same Aa PAGES group, shown only when Curl is selected, default on.
- **Pro with a preview:** Curl works without Pro in **1** free issue. After
  that, a non-Pro reader opening an issue with Curl selected gets the
  setting saved back to `slide`, plus a note; the Pro sheet is offered once
  (same pattern as the guided-zoom trial in `pro_provider.dart` /
  `reader_screen.dart` ~L385–420). Personal build is always Pro.

## Non-goals

- No curl in scroll mode (scroll reader has no page turns).
- No two-page book view; the reader still shows one page (or one spread
  image) at a time.
- No curl for the cover-flight open/close animation.
- No new audio or animation package.

## Anti-goals (failure even if it "works")

- A visible jump at the start or end of a turn (wrong zoom, wrong page,
  flash of black).
- Breaking guided-zoom steps: a swipe/tap must still move through steps
  first, and only the real page turn curls.
- Dropped frames that make it feel worse than Slide on an iPad Air 5.
- Sound when the device is on silent.

## Constraints (from the codebase)

- Page turns today: `PageReader` (`lib/widgets/page_reader.dart`) wraps a
  `PageView`; `fade` already draws an overlay `Stack` above the `PageView`
  and jumps the controller under it. The `PageView` must stay child 0 of
  that Stack (see comment at the Stack: changing tree shape recreated the
  scroll position and looped fades). Curl uses the same Stack.
- `onPageChanged` is guarded by `_isFading`; curl needs the same guard so
  the jump under the overlay does not double-fire.
- `pageAnimation == 'none'` uses `NeverScrollableScrollPhysics` and its own
  horizontal-drag detector; Curl does the same (the `PageView` must not
  scroll — the curl gesture owns horizontal drags at page level).
- Zoom: `ZoomWrapper`/InteractiveViewer, `PanSequenceController` steps,
  `landingTransformFor(index, viewport)` gives the landing transform of the
  target page (fade already uses it). Pan rule and zoom lock unchanged.
- Older app versions read `curl` as slide (they only special-case `fade`
  and `none`), so the shared Gutter-server setting is safe across devices.
- Reader tests (`test/reader/`, `harness.dart`) can't check shader pixels;
  they can check state: page index, overlay present/absent, guard flags,
  setting fallback, trial counting.
- iOS and Android (Impeller on both). Shaders are bundled via
  `flutter: shaders:` in `pubspec.yaml` and loaded with
  `FragmentProgram.fromAsset`.

## Approaches

| | Approach | Trade-off |
|---|---|---|
| **A (picked)** | **GPU fragment shader**: picture of the current view, bent around a cylinder in a `.frag` shader; back-of-page mirror and shadows in the same pass. | Best look, smooth at 120 Hz, best for store video. New to the app (first shader); pixels only verifiable on device. |
| B | Dart mesh: picture cut into vertical strips, drawn with `Canvas.drawVertices` along the cylinder. | Pure Dart, easier to test; stepped fold edge, harder back-of-page, more CPU per frame. |
| C (dropped) | Pub package (`page_flip`, `turn_page_transition`). | Flat clip-path folds, no bend; they own the page widgets, which breaks zoom steps, InteractiveViewer and the prefetcher. |

The owner picked **A**.

## How it works (decided)

1. **Snapshot overlay.** When a curl starts (finger down at page level, or
   a programmatic turn), take a picture of what is on screen now — the
   current page *as currently zoomed* — via a `RepaintBoundary` around the
   page area (`toImage` at device pixel ratio). Also have the destination
   page visible underneath: jump the `PageView` to the target page with its
   landing transform applied (as fade does), so the area the curl uncovers
   is the real next page.
2. **Draw.** A `CustomPainter` draws the
   snapshot through the curl shader over the `PageView`. Uniforms: fold
   position/angle from the finger (or the animation value), cylinder
   radius, viewport size, direction (LTR/RTL), paper tint.
3. **Back turns** (previous page): the previous page is the sheet that curls
   *in* over the current one. Snapshot the current page as the underlayer
   and render the previous page with its landing transform (last step,
   since `_turnPageBack` lands at the end) as the sheet. Builder decides
   how to get that picture (offscreen render of the overlay page, as fade's
   `_buildFadeOverlay` already builds one).
4. **Finish.** On completion, remove the overlay, call `onPageChanged` +
   prefetcher once, clear the guard. On spring-back, jump the `PageView`
   back (or never move it until release — builder's call), no page change.
5. **Direction.** LTR: turn forward from the right edge, back from the left.
   RTL mirrored.
6. **Zoom steps.** Gestures go to guided-zoom steps first, exactly as now.
   A curl only starts when the turn is a real page turn (last step forward,
   first step back), or when not zoomed. A user pinch (off-step, scale >
   1.01) keeps pan; a horizontal drag then pans, it does not curl.
   **The curl follows the finger on zoomed step pages too (owner's
   decision).** Today a step page only learns of a page turn when the
   gesture ends (`onOverscroll` → `_handleOverscroll` → `_turnPage`,
   `reader_screen.dart` ~L1797), which is too late. So Curl mode needs a
   drag layer ahead of the InteractiveViewer that decides at drag start:
   - not on the boundary step → next/previous step (as today);
   - on the boundary step in the turn direction, or unzoomed → curl,
     following the finger;
   - off-step (user pinch) or zoom-locked → pan (as today).
   This applies only when `pageAnimation == 'curl'`; Slide/Fade/None keep
   today's gesture path unchanged. This is the riskiest part: build and
   check it on device first. (Most iPad pages are multi-step because
   fitScreen auto-zooms portrait pages in landscape; the store video is
   shot there.)
   - Where a drag may start (my call): anywhere on the page, not only a
     narrow edge zone; direction of the drag picks forward or back.
     Existing edge gestures win over the curl: the 24 px `reader.edgeExit`
     strip (swipe in to leave) and the one-hand thumb strip keep their
     gestures, unchanged.
7. **End card / series context.** Turning onto the end card curls like any
   page.
8. **Sound.** A CC0 paper sound in `assets/`, played through a new method
   on an existing native channel (`AppDelegate.swift`,
   `MainActivity.kt`) — iOS `AudioServicesPlaySystemSound` (respects the
   silent switch); Android `SoundPool`, silent when ringer mode is not
   normal. Credit added to `LicenseRegistry` like `sampleComicCredit`.
9. **Pro trial.** New constants beside the zoom trial: `curlTrialIssues = 1`,
   pref key `curl_trial_comics`, own note/over/last strings, own
   offer-shown key. Separate from the 3 zoom-trial issues. Selecting Curl
   in Aa without Pro and with no free issue left opens `requirePro` instead.
   - **Opt-in (owner's decision):** no auto-enable. Unlike
     `claimZoomTrial`, nothing turns Curl on; Slide stays the default. The
     free issue is the first issue opened (or in which Curl is selected)
     with Curl on.
   - **Offer timing (my call):** as the zoom trial — once, when the free
     curl issue is finished (`_leaveFinished`), else at the next open with
     Curl selected. If more than one offer is due on the same exit, only
     one shows: zoom-trial offer first, then curl, then `takeFinishOffer`;
     the others wait for a later exit.

## Left to the builder

- Shader math (cylinder projection, radius, how the mirror is tinted,
  shadow falloff) and tuning on device.
- Exact animation duration/curve for programmatic turns and the spring.
- Fling velocity threshold.
- Snapshot resolution vs memory (pages are large; ~device-pixel-ratio
  is the starting point).
- What to show if the snapshot fails (fall back to a slide for that turn).
- Segment order in Aa and the sound file choice (CC0, short, quiet).
- Where the drag detector lives (PageReader vs ReaderScreen), as long as
  chrome swipe-up and the one-hand thumb strip still work.

## Testing

- Unit: trial counting (`curlTrialCovers` etc.), settings JSON round-trip
  for `curl` and the sound toggle.
- Reader suite (`test/reader/`): with `page_animation: curl` and
  `page_fit: fitHeight`, a tap turns exactly one page, the overlay is gone
  after the turn, progress is saved once, RTL turns the right way, zoom
  steps advance before a curl, end card reachable; non-Pro second issue
  falls back to slide with the note.
- Device: look and frame rate on iPad Air 5 and iPhone 17 Pro, silent
  switch, RTL comic, a spread page, a guided-zoom comic.
