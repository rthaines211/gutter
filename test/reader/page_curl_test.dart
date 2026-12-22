import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/settings_provider.dart';
import 'package:comic_reader_app/widgets/page_curl_painter.dart';
import 'package:comic_reader_app/widgets/page_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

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
  tearDown(() => PageCurlShader.debugForceNull = false);

  final overlay = find.byKey(const Key('reader.curlOverlay'));

  /// The page the PageView shows at the centre of the screen.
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

  Future<ReaderHarness> open(WidgetTester tester,
      {Map<String, dynamic> extra = const {}}) async {
    server.settings = {
      'page_fit': 'fitHeight',
      'page_animation': 'curl',
      ...extra,
    };
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);
    return h;
  }

  Future<void> tapAt(WidgetTester tester, double x) async {
    await tester.tapAt(Offset(x, 300));
    await tester.pump(const Duration(milliseconds: 260)); // tap timer
  }

  testWidgets('tap turns exactly one page with curl', (tester) async {
    final h = await open(tester);
    await tapAt(tester, 700);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('second tap during a curl does not double-turn', (tester) async {
    final h = await open(tester);
    await tester.tapAt(const Offset(700, 300));
    await tester.pump(const Duration(milliseconds: 260));
    await tester.tapAt(const Offset(700, 300));
    await tester.pump(const Duration(milliseconds: 260));
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('a programmatic curl shows the overlay mid-turn', (tester) async {
    final h = await open(tester);
    PageReaderState reader() => tester.state(find.byType(PageReader));
    final done = reader().curlToPage(1);
    expect(reader().isCurling, isTrue);
    // Let the snapshot and shader resolve, then stop inside the 420 ms turn.
    for (var i = 0; i < 10 && overlay.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(overlay, findsOneWidget);
    expect(h.stateOf(tester).currentPage, 0, reason: 'page changes at the end');
    await settleImages(tester);
    await tester.runAsync(() => done);
    expect(reader().isCurling, isFalse);
    expect(h.stateOf(tester).currentPage, 1);
    await disposeReader(tester);
  });

  testWidgets('back curl lands on the previous page', (tester) async {
    final h = await open(tester);
    await tapAt(tester, 700);
    await settleImages(tester);
    await tapAt(tester, 40);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 0);
    expect(pageOnScreen(tester), 0);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('RTL tap curls the other way', (tester) async {
    final h = await open(tester, extra: {'reading_direction': 'rtl'});
    // In RTL the left zone reads on (#93, rtl_turn_test); the curl just
    // mirrors.
    await tapAt(tester, 40);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('no shader falls back to slide', (tester) async {
    PageCurlShader.debugForceNull = true;
    final h = await open(tester);
    await tapAt(tester, 700);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('resize mid-curl cancels to a settled page', (tester) async {
    final h = await open(tester);
    await tapAt(tester, 700);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await settleImages(tester);
    expect(overlay, findsNothing);
    expect(h.stateOf(tester).currentPage, anyOf(0, 1));
    expect(tester.takeException(), isNull);
    await disposeReader(tester);
  });

  testWidgets('switching to slide mid-curl is safe', (tester) async {
    final h = await open(tester);
    await tapAt(tester, 700);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
    final container = h.containerOf(tester);
    final s = container.read(settingsProvider).value!;
    // Not awaited: save() PUTs /settings, which only completes inside runAsync.
    container.read(settingsProvider.notifier).save(s.copyWith(pageAnimation: 'slide'));
    await settleImages(tester);
    expect(overlay, findsNothing);
    expect(h.stateOf(tester).currentPage, anyOf(0, 1));
    expect(tester.takeException(), isNull);
    await disposeReader(tester);
  });

  testWidgets('leaving the reader mid-curl is safe', (tester) async {
    await open(tester);
    await tapAt(tester, 700);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
    await disposeReader(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back curl to a page never shown slides instead', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'curl'};
    final h = await pumpReader(tester, server: server, tempDir: env, initialPage: 2);
    await settleImages(tester);
    await tester.tapAt(const Offset(40, 300));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 50));
      expect(overlay, findsNothing, reason: 'page 1 was never shown: no curl');
    }
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  // fitScreen zooms a portrait page on the landscape surface: several steps,
  // first one at the top of the page, last one at the bottom.
  testWidgets('a cancelled back curl does not land the next page on its last step',
      (tester) async {
    final h = await open(tester, extra: {'page_fit': 'fitScreen'});
    Rect pageRect(int page) {
      final e = find
          .descendant(of: find.byType(PageView), matching: find.byType(CachedNetworkImage))
          .evaluate()
          .firstWhere((e) => (e.widget as CachedNetworkImage).imageUrl.contains('pages/$page'));
      return tester.getRect(find.descendant(
          of: find.byWidget(e.widget), matching: find.byType(Image)).first);
    }
    Future<void> tapUntil(double x, int page) async {
      for (var i = 0; i < 12 && h.stateOf(tester).currentPage != page; i++) {
        await tapAt(tester, x);
        await settleImages(tester, rounds: 8);
      }
      expect(h.stateOf(tester).currentPage, page);
    }

    await tapUntil(700, 1); // page 0 shown and ready
    final firstStepTop = pageRect(1).top;
    await tapAt(tester, 40); // first step of page 1: back curl to page 0
    // Wait for the curl itself, not a fixed 40 ms: under a loaded machine the
    // snapshot can take longer, and the resize then lands before the curl.
    for (var i = 0; i < 20 && overlay.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(overlay, findsOneWidget, reason: 'resize must land mid-curl');
    // Same orientation, new size: cancels the curl, no step rebuild.
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await settleImages(tester);
    expect(overlay, findsNothing);
    expect(h.stateOf(tester).currentPage, 1);

    await tapUntil(700, 2);
    expect(pageRect(2).top, moreOrLessEquals(firstStepTop, epsilon: 2),
        reason: 'page 2 opens on its first step, not its last');
    await disposeReader(tester);
  });

  testWidgets('progress is saved once per curl turn', (tester) async {
    final h = await open(tester);
    List<RecordedRequest> puts() =>
        server.requestsWhere((r) => r.method == 'PUT' && r.path == '/reading/c1');
    final before = puts().length;
    await tapAt(tester, 700);
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 1);
    await tester.pump(const Duration(seconds: 3)); // past the 2 s save debounce
    await settleImages(tester, rounds: 5);
    final after = puts().sublist(before);
    expect(after, hasLength(1));
    expect(after.single.jsonBody!['current_page'], 1);
    await disposeReader(tester);
  });

  const issues = [
    SeriesIssue(id: 'c1', name: 'Issue 1', coverUrl: '', status: 'reading'),
    SeriesIssue(id: 'c2', name: 'Issue 2', coverUrl: '', status: 'unread'),
  ];

  Future<ReaderHarness> openLast(WidgetTester tester, {bool series = true}) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'curl'};
    final h = await pumpReader(tester,
        server: server,
        tempDir: env,
        seriesIssues: series ? issues : null,
        currentIssueIndex: series ? 0 : null,
        initialPage: 3);
    await settleUntil(tester, () => pageReady(tester));
    await settleImages(tester, rounds: 5);
    return h;
  }

  /// True when the curl overlay showed during the drag.
  Future<bool> dragForward(WidgetTester tester) async {
    var curled = false;
    final g = await tester.startGesture(const Offset(700, 300));
    for (var i = 1; i <= 12; i++) {
      await g.moveTo(Offset(700 - 40.0 * i, 300));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 40));
      curled |= overlay.evaluate().isNotEmpty;
    }
    await g.up();
    return curled;
  }

  testWidgets('a tap curls onto the end card', (tester) async {
    final h = await openLast(tester);
    await tester.tapAt(const Offset(700, 300));
    var curled = false;
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 40));
      curled |= overlay.evaluate().isNotEmpty;
    }
    await settleImages(tester);
    expect(curled, isTrue, reason: 'a curl, not a slide');
    expect(h.stateOf(tester).currentPage, 4, reason: 'the end card is index pageCount');
    expect(find.byKey(const Key('endcard.next')), findsOneWidget);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('a drag curls onto the end card', (tester) async {
    final h = await openLast(tester);
    expect(await dragForward(tester), isTrue, reason: 'the curl follows the finger');
    await settleImages(tester);
    expect(h.stateOf(tester).currentPage, 4);
    expect(find.byKey(const Key('endcard.next')), findsOneWidget);
    expect(overlay, findsNothing);
    await disposeReader(tester);
  });

  testWidgets('last page, no end card: forward neither curls nor turns', (tester) async {
    final h = await openLast(tester, series: false);
    var curled = false;
    await tester.tapAt(const Offset(700, 300));
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 40));
      curled |= overlay.evaluate().isNotEmpty;
    }
    final g = await tester.startGesture(const Offset(700, 300));
    for (var i = 1; i <= 12; i++) {
      await g.moveTo(Offset(700 - 40.0 * i, 300));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 40));
      curled |= overlay.evaluate().isNotEmpty;
    }
    await g.up();
    await settleImages(tester);
    expect(curled, isFalse);
    expect(h.stateOf(tester).currentPage, 3);
    expect(pageOnScreen(tester), 3);
    await disposeReader(tester);
  });

  group('page sound', () {
    const channel = MethodChannel('app.comic_reader/files');
    late int sounds;
    setUp(() {
      sounds = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'pageSound') sounds++;
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    testWidgets('plays on a turn', (tester) async {
      await open(tester);
      await tapAt(tester, 700);
      await settleImages(tester);
      expect(sounds, 1);
      await disposeReader(tester);
    });

    testWidgets('silent on spring-back', (tester) async {
      final h = await open(tester);
      final g = await tester.startGesture(const Offset(700, 300));
      await g.moveBy(const Offset(-40, 0));
      await tester.pump(const Duration(milliseconds: 50));
      await g.moveBy(const Offset(10, 0)); // back towards the edge it came from
      await tester.pump(const Duration(milliseconds: 50));
      await g.up();
      await settleImages(tester);
      expect(h.stateOf(tester).currentPage, 0, reason: 'did not turn');
      expect(sounds, 0);
      await disposeReader(tester);
    });

    testWidgets('silent when the setting is off', (tester) async {
      await open(tester, extra: {'page_sound': false});
      await tapAt(tester, 700);
      await settleImages(tester);
      expect(sounds, 0);
      await disposeReader(tester);
    });
  });
}
