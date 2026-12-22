import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/screens/reader_screen.dart';
import 'package:comic_reader_app/widgets/filmstrip_scrubber.dart';
import 'package:comic_reader_app/widgets/page_reader.dart';
import 'package:comic_reader_app/widgets/reader_toolbar.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// The Mac reader with a mouse and trackpad: clicks on the thirds, trackpad
/// swipes and pinch, and chrome that shows on move and hides when idle.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()..comics['c1'] = List.filled(5, portraitPage),
    (s) => server = s,
    () => server,
  );
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await settleImages(tester, rounds: 10);
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  /// The page whose image covers the middle of the view.
  int pageOnScreen(WidgetTester tester) {
    final mid = tester.getRect(find.byType(ReaderScreen)).center;
    for (final e in find.byType(CachedNetworkImage).evaluate()) {
      final w = e.widget as CachedNetworkImage;
      if (tester.getRect(find.byWidget(w)).contains(mid)) {
        return int.parse(
            RegExp(r'pages/(\d+)').firstMatch(w.imageUrl)!.group(1)!);
      }
    }
    fail('no page in the middle of the view');
  }

  Future<TestGesture> mouseAt(WidgetTester tester, Offset p) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: p);
    addTearDown(mouse.removePointer);
    return mouse;
  }

  Future<void> click(WidgetTester tester, Offset p) async {
    await tester.tapAt(p, kind: PointerDeviceKind.mouse);
    // Past the double-click window, then the page turn.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
  }

  testWidgets('click right third turns forward', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final r = tester.getRect(find.byType(ReaderScreen));
    await click(tester, Offset(r.right - 40, r.center.dy));
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('click right third turns forward with chrome up', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final r = tester.getRect(find.byType(ReaderScreen));
    final p = Offset(r.right - 140, r.center.dy);
    final mouse = await mouseAt(tester, p - const Offset(10, 0));
    await mouse.moveTo(p);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReaderTopBar), findsOneWidget);
    await click(tester, p);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('click middle third toggles chrome', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final mid = tester.getRect(find.byType(ReaderScreen)).center;
    await click(tester, mid);
    expect(find.byType(ReaderTopBar), findsOneWidget);
    expect(pageOnScreen(tester), 0);
    await click(tester, mid);
    expect(find.byType(ReaderTopBar), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('trackpad swipe turns the page', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final mid = tester.getRect(find.byType(ReaderScreen)).center;
    final pad = TestPointer(1, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(pad.panZoomStart(mid));
    // Small steps, as a trackpad sends them, past half the page (the events
    // carry no timestamps, so there's no fling).
    for (var i = 1; i <= 50; i++) {
      await tester.sendEventToBinding(
          pad.panZoomUpdate(mid, pan: Offset(-10.0 * i, 0)));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await tester.sendEventToBinding(pad.panZoomEnd());
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('pinch zooms around the cursor', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final c = tester
        .widget<PageReader>(find.byType(PageReader))
        .transformationController!;
    const at = Offset(350, 250);
    final before = c.toScene(at);
    final pad = TestPointer(1, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(pad.panZoomStart(at));
    for (var i = 1; i <= 50; i++) {
      await tester.sendEventToBinding(
          pad.panZoomUpdate(at, scale: 1 + 0.02 * i));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await tester.sendEventToBinding(pad.panZoomEnd());
    await tester.pump(const Duration(milliseconds: 400));
    // The recognizer takes the first ~5% as its slop.
    expect(c.value.getMaxScaleOnAxis(), closeTo(2 / 1.06, 0.05));
    expect((c.toScene(at) - before).distance, lessThan(1));
    await disposeReader(tester);
  });

  testWidgets('chrome shows on move and hides after two seconds',
      (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final mid = tester.getRect(find.byType(ReaderScreen)).center;
    final mouse = await mouseAt(tester, mid);
    await mouse.moveTo(mid + const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReaderTopBar), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ReaderTopBar), findsNothing);
    final cursor = find.byKey(const Key('reader.cursor'));
    expect(tester.widget<MouseRegion>(cursor).cursor, SystemMouseCursors.none);
    await disposeReader(tester);
  });

  testWidgets('chrome stays while hovering the scrubber', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final mid = tester.getRect(find.byType(ReaderScreen)).center;
    final mouse = await mouseAt(tester, mid);
    await mouse.moveTo(mid + const Offset(20, 0));
    // One frame starts the slide-in, the next runs it.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final bar = tester.getRect(find.byType(FilmstripScrubber));
    await mouse.moveTo(bar.center);
    await tester.pump(const Duration(milliseconds: 3000));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ReaderTopBar), findsOneWidget);
    // Leaving the bar starts the idle clock again.
    await mouse.moveTo(mid);
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ReaderTopBar), findsNothing);
    await disposeReader(tester);
  });
}
