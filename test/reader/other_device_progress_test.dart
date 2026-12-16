import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/widgets/scroll_reader.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// Mac: a progress row changed by another device offers a jump.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()
      ..comics['c1'] = List.filled(25, portraitPage)
      ..settings = {'page_fit': 'fitHeight'},
    (s) => server = s,
    () => server,
  );
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  Future<ReaderHarness> open(WidgetTester tester) async {
    final h = await pumpReader(tester,
        server: server, tempDir: env, initialPage: 3);
    await settleImages(tester);
    await tester.runAsync(() => h.mirrorDb
        .saveProgressLocal(comicId: 'c1', currentPage: 3, totalPages: 25));
    await settleImages(tester, rounds: 3);
    return h;
  }

  Future<void> remote(WidgetTester tester, ReaderHarness h, int page) async {
    await tester.runAsync(() => h.mirrorDb
        .saveProgressLocal(comicId: 'c1', currentPage: page, totalPages: 25));
    await settleImages(tester, rounds: 3);
  }

  testWidgets('remote change prompts', (tester) async {
    final h = await open(tester);
    await remote(tester, h, 18);
    expect(find.text('Another device is on page 19.'), findsOneWidget);
    await tester.tap(find.text('Jump'));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 18);
    await disposeReader(tester);
  });

  testWidgets('scroll mode: Jump puts the page at the top', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_mode': 'scroll'};
    final h = await open(tester);
    await remote(tester, h, 18);
    await tester.tap(find.text('Jump'));
    await settleImages(tester, rounds: 5);
    await tester.pump(const Duration(milliseconds: 400));
    final view = tester.getRect(find.byType(ScrollReader));
    final page = find.byWidgetPredicate(
        (w) => w is CachedNetworkImage && w.imageUrl.endsWith('/pages/18'));
    expect(page, findsOneWidget, reason: 'page 19 is built');
    final r = tester.getRect(page);
    expect(r.top, lessThanOrEqualTo(view.top + 1));
    expect(r.bottom, greaterThan(view.top + 1));
    await disposeReader(tester);
  });

  testWidgets('same remote page prompts once', (tester) async {
    final h = await open(tester);
    await remote(tester, h, 18);
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .hideCurrentSnackBar();
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(() => h.mirrorDb.saveProgressLocal(
        comicId: 'c1', currentPage: 18, totalPages: 25, chapters: const []));
    await settleImages(tester, rounds: 3);
    expect(find.text('Another device is on page 19.'), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('own write does not prompt', (tester) async {
    final h = await open(tester);
    // An undoable jump holds the saved page at the origin while the screen
    // is far away: the write is ours and must not offer a jump back.
    final n = h.notifierOf(tester);
    n.holdProgressAt(10);
    await tester.pump(const Duration(seconds: 3));
    await settleImages(tester, rounds: 3);
    expect(find.textContaining('Another device'), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('another comic\'s write does not prompt', (tester) async {
    final h = await open(tester);
    // Far from the stored page, before the debounced save lands.
    h.notifierOf(tester).goToPage(10);
    await tester.pump();
    await tester.runAsync(() => h.mirrorDb
        .saveProgressLocal(comicId: 'other', currentPage: 1, totalPages: 9));
    await settleImages(tester, rounds: 3);
    expect(find.textContaining('Another device'), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('small difference does not prompt', (tester) async {
    final h = await open(tester);
    await remote(tester, h, 4);
    expect(find.textContaining('Another device'), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('ios never prompts', (tester) async {
    isMac = false;
    final h = await open(tester);
    await remote(tester, h, 18);
    expect(find.textContaining('Another device'), findsNothing);
    await disposeReader(tester);
  });
}
