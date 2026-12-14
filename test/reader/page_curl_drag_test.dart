import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:comic_reader_app/screens/reader_screen.dart';
import 'package:comic_reader_app/services/curl_geometry.dart';
import 'package:comic_reader_app/widgets/page_curl_painter.dart';
import 'package:comic_reader_app/widgets/reader_toolbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// Curl mode's finger-following drag layer (`reader.curlDrag`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()..comics['c1'] = List.filled(4, portraitPage),
    (s) => server = s,
    () => server,
  );

  final overlay = find.byKey(const Key('reader.curlOverlay'));
  const width = 800.0;

  int pageOnScreen(WidgetTester tester) {
    for (final e in find
        .descendant(
            of: find.byType(PageView), matching: find.byType(CachedNetworkImage))
        .evaluate()) {
      if (tester.getRect(find.byWidget(e.widget)).contains(const Offset(400, 300))) {
        final url = (e.widget as CachedNetworkImage).imageUrl;
        return int.parse(RegExp(r'pages/(\d+)').firstMatch(url)!.group(1)!);
      }
    }
    fail('no page covers the centre');
  }

  Future<ReaderHarness> open(WidgetTester tester, {String fit = 'fitHeight'}) async {
    server.settings = {'page_fit': fit, 'page_animation': 'curl'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleUntil(tester, () => pageReady(tester));
    await settleImages(tester, rounds: 5);
    return h;
  }

  /// A finger drag in many small moves, with real time between them so the
  /// curl's snapshot can land mid-drag.
  /// True when the curl overlay was up before the finger lifted.
  Future<bool> drag(WidgetTester tester, Offset from, double dx,
      {int steps = 12, Duration step = const Duration(milliseconds: 40)}) async {
    final g = await tester.startGesture(from);
    var curled = false;
    for (var i = 1; i <= steps; i++) {
      await g.moveTo(from + Offset(dx * i / steps, 0));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(step);
      curled |= overlay.evaluate().isNotEmpty;
    }
    await g.up();
    return curled;
  }

  testWidgets('the drag layer is built only in curl mode', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'slide'};
    await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);
    expect(find.byKey(const Key('reader.curlDrag')), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('drag past halfway turns, short drag springs back', (tester) async {
    final h = await open(tester);
    expect(find.byKey(const Key('reader.curlDrag')), findsOneWidget);
    expect(await drag(tester, const Offset(700, 300), -0.6 * width), isTrue,
        reason: 'the curl follows the finger');
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    expect(overlay, findsNothing);

    // Slow and short: no fling, under halfway.
    await drag(tester, const Offset(700, 300), -0.2 * width,
        step: const Duration(milliseconds: 120));
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('a drag back curls to the previous page', (tester) async {
    final h = await open(tester);
    await drag(tester, const Offset(700, 300), -0.6 * width);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    await drag(tester, const Offset(100, 300), 0.6 * width);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 0);
    expect(pageOnScreen(tester), 0);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  // A back turn is a forward turn played in reverse: the previous page lies
  // flat left of the fold and the fold sits under the finger.
  for (final rtl in [false, true]) {
    testWidgets('back curl follows the finger (rtl=$rtl)', (tester) async {
      server.settings = {
        'page_fit': 'fitHeight',
        'page_animation': 'curl',
        if (rtl) 'reading_direction': 'rtl',
      };
      final h = await pumpReader(tester, server: server, tempDir: env);
      await settleUntil(tester, () => pageReady(tester));
      await settleImages(tester, rounds: 5);
      // Forward first, so page 0 has been shown.
      await drag(tester, Offset(rtl ? 100 : 700, 300), (rtl ? 0.6 : -0.6) * width);
      await settleImages(tester);
      expect(h.stateOf(tester).currentPage, 1);

      // Back: start 100 px in from the back edge, travel 240 px.
      final from = Offset(rtl ? 700 : 100, 300);
      final dx = rtl ? -240.0 : 240.0;
      final g = await tester.startGesture(from);
      PageCurlPainter? painter;
      for (var i = 1; i <= 12; i++) {
        await g.moveTo(from + Offset(dx * i / 12, 0));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 40));
      }
      for (final e in find.byType(CustomPaint).evaluate()) {
        final p = (e.widget as CustomPaint).painter;
        if (p is PageCurlPainter) painter = p;
      }
      if (painter == null) {
        await g.up();
        await disposeReader(tester);
        markTestSkipped('flutter_tester could not load the shader');
        return;
      }
      // The fold is 240 px in from the back edge (the finger's travel).
      final fold = painter.geometry.foldPoint(painter.progress).dx;
      expect(fold, moreOrLessEquals(rtl ? width - 240 : 240, epsilon: 30));

      // Pixels: a red sheet painted the same way covers the back edge's side
      // (front or the paper back folded over it) and has lifted off the far
      // side, where the current page shows.
      const size = Size(width, 600);
      final px = await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFF0000));
        final red = await rec.endRecording().toImage(800, 600);
        final shader = (await PageCurlShader.load())!.fragmentShader();
        final r = ui.PictureRecorder();
        PageCurlPainter(
          shader: shader,
          sheet: red,
          geometry: CurlGeometry(
              size: size, rtl: painter!.geometry.rtl, direction: painter.geometry.direction),
          progress: painter.progress,
          dy: painter.dy,
          paper: Colors.white,
        ).paint(Canvas(r), size);
        final img = await r.endRecording().toImage(800, 600);
        return (await img.toByteData())!;
      });
      int at(int x) => (300 * 800 + (rtl ? 799 - x : x)) * 4;
      expect(px!.getUint8(at(20) + 3), 255, reason: 'sheet at the back edge');
      expect(px.getUint8(at(20)), 0xFF, reason: 'red sheet, not empty');
      expect(px.getUint8(at(780) + 3), 0, reason: 'lifted off the far side');

      await g.up();
      await settleImages(tester);
      await disposeReader(tester);
    });
  }

  testWidgets('a drag back to a page never shown still turns (slides)', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'curl'};
    final h = await pumpReader(tester, server: server, tempDir: env, initialPage: 2);
    await settleUntil(tester, () => pageReady(tester));
    await drag(tester, const Offset(100, 300), 0.6 * width);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('RTL: a drag right curls to the next index', (tester) async {
    server.settings = {
      'page_fit': 'fitHeight',
      'page_animation': 'curl',
      'reading_direction': 'rtl',
    };
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleUntil(tester, () => pageReady(tester));
    expect(await drag(tester, const Offset(100, 300), 0.6 * width), isTrue);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('back curl on page 0 does nothing', (tester) async {
    final h = await open(tester);
    await drag(tester, const Offset(100, 300), 0.6 * width);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 0);
    expect(pageOnScreen(tester), 0);
    expect(overlay, findsNothing);
    expect(find.byType(ReaderScreen), findsOneWidget);
    await disposeReader(tester);
  });

  // fitScreen zooms a portrait page on the landscape surface: several steps.
  testWidgets('on a step page a drag moves a step first', (tester) async {
    final h = await open(tester, fit: 'fitScreen');
    expect(await drag(tester, const Offset(700, 300), -0.6 * width), isFalse,
        reason: 'a step moved, no curl');
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 0);
    var curled = false;
    for (var i = 0; i < 12 && h.stateOf(tester).currentPage == 0; i++) {
      curled = await drag(tester, const Offset(700, 300), -0.6 * width);
      await settleImages(tester); // past any 420 ms turn this drag started
    }
    expect(h.stateOf(tester).currentPage, 1);
    expect(curled, isTrue, reason: 'the last step turns with a finger curl');
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('zoom lock on, nothing locked yet: a drag still curls', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'curl', 'zoom_lock': true};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleUntil(tester, () => pageReady(tester));
    expect(await drag(tester, const Offset(700, 300), -0.6 * width), isTrue);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  // A pinch is set straight on the transform (as a pinch would leave it):
  // two-finger pinches are not reliable in the harness.
  testWidgets('after a pinch a drag pans, and its overscroll moves a step', (tester) async {
    final h = await open(tester, fit: 'fitScreen');
    final ctrl = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
        .transformationController!;
    final stepScale = ctrl.value.entry(0, 0);
    ctrl.value = Matrix4.identity()..scaleByDouble(stepScale * 2, stepScale * 2, 1, 1);
    await tester.pump();
    expect(find.byKey(const Key('reader.curlDrag')), findsNothing,
        reason: 'off the step: the layer steps aside');

    // A slow drag pans; no curl.
    final before = ctrl.value.getTranslation().x;
    expect(await drag(tester, const Offset(500, 300), -150,
        step: const Duration(milliseconds: 120)), isFalse);
    await settleImages(tester, rounds: 5);
    expect(ctrl.value.getTranslation().x, lessThan(before - 50), reason: 'it panned');
    expect(h.stateOf(tester).currentPage, 0);

    // Pan to the right edge, then fling on: the overscroll moves to the
    // next step (back at the step's scale), as in the other modes.
    for (var i = 0; i < 6; i++) {
      await tester.dragFrom(const Offset(700, 300), const Offset(-600, 0));
      await tester.pump();
    }
    // ZoomWrapper times the fling on the real clock: space the moves out.
    await drag(tester, const Offset(700, 300), -300, steps: 6);
    await settleImages(tester);
    expect(ctrl.value.entry(0, 0), moreOrLessEquals(stepScale, epsilon: 0.01),
        reason: 'overscroll animated to a step');
    expect(overlay, findsNothing);
    expect(h.stateOf(tester).currentPage, lessThanOrEqualTo(1), reason: 'one turn at most');
    await disposeReader(tester);
  });

  testWidgets('edge-exit strip still leaves the reader', (tester) async {
    await open(tester);
    await tester.dragFrom(const Offset(10, 300), const Offset(120, 0));
    await settleImages(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ReaderScreen), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('swipe up still shows chrome', (tester) async {
    await open(tester);
    await tester.timedDragFrom(
        const Offset(400, 450), const Offset(0, -150), const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(ReaderTopBar), findsOneWidget);
    await disposeReader(tester);
  });
}
