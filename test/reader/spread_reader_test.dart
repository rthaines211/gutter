import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/models/reader_settings.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/settings_provider.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/screens/reader_screen.dart';
import 'package:comic_reader_app/widgets/filmstrip_scrubber.dart';
import 'package:comic_reader_app/widgets/reader_aa_panel.dart';
import 'package:comic_reader_app/widgets/spread_reader.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// The Mac's two-page layout: pages pair into spread units from the
/// manifest, a landscape page shows alone, RTL mirrors a unit.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()
      ..comics['c1'] = const [
        portraitPage,
        portraitPage,
        portraitPage,
        landscapeSpread,
        portraitPage,
        portraitPage,
      ]
      ..manifest = const [
        Size(1000, 1500),
        Size(1000, 1500),
        Size(1000, 1500),
        Size(2400, 1500),
        Size(1000, 1500),
        Size(1000, 1500),
      ],
    (s) => server = s,
    () => server,
  );
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  const doublePref = {'reader_page_layout': 'double'};

  /// Page index -> on-screen rect of every page image the spread view shows.
  Map<int, Rect> pagesOnScreen(WidgetTester tester) {
    final view = tester.getRect(find.byType(SpreadReader));
    final out = <int, Rect>{};
    for (final e in find
        .descendant(of: find.byType(SpreadReader), matching: find.byType(Image))
        .evaluate()) {
      final img = e.widget as Image;
      final url = (img.image as CachedNetworkImageProvider).url;
      final r = tester.getRect(find.byWidget(img));
      if (r.overlaps(view)) {
        out[int.parse(RegExp(r'pages/(\d+)').firstMatch(url)!.group(1)!)] = r;
      }
    }
    return out;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await settleImages(tester, rounds: 10);
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> forward(WidgetTester tester) async {
    await tester.tapAt(const Offset(700, 300));
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
  }

  testWidgets('double shows two pages', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester,
        server: server, tempDir: env, initialPage: 1, extraPrefs: doublePref);
    await settle(tester);
    final pages = pagesOnScreen(tester);
    expect(pages.keys.toSet(), {1, 2});
    expect(pages[1]!.left, lessThan(pages[2]!.left));
    await disposeReader(tester);
  });

  testWidgets('spread page shows alone', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester,
        server: server, tempDir: env, extraPrefs: doublePref);
    await settle(tester);
    expect(pagesOnScreen(tester).keys.toSet(), {0});
    await forward(tester);
    expect(pagesOnScreen(tester).keys.toSet(), {1, 2});
    await forward(tester);
    final pages = pagesOnScreen(tester);
    expect(pages.keys.toSet(), {3});
    expect(pages[3]!.width, greaterThan(pages[3]!.height));
    expect(h.stateOf(tester).currentPage, 3);
    await disposeReader(tester);
  });

  testWidgets('a manifest of the wrong length pairs from decoded sizes',
      (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    server.manifest = List.filled(5, const Size(1000, 1500));
    await pumpReader(tester,
        server: server, tempDir: env, initialPage: 3, extraPrefs: doublePref);
    await settle(tester);
    // Page 3 decodes landscape, so it leaves [3, 4] and shows alone.
    final pages = pagesOnScreen(tester);
    expect(pages.keys.toSet(), {3});
    expect(pages[3]!.width, greaterThan(pages[3]!.height));
    await disposeReader(tester);
  });

  testWidgets('arrow in double after a fit change moves to the next unit',
      (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester, server: server, tempDir: env,
        initialPage: 1);
    await settle(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(ReaderScreen)));
    Future<void> save(ReaderSettings Function(ReaderSettings) edit) async {
      c.read(settingsProvider.notifier).save(edit(c.read(settingsProvider).value!));
      await settle(tester);
    }

    await save((s) => s.copyWith(pageLayout: 'double'));
    expect(pagesOnScreen(tester).keys.toSet(), {1, 2});
    // Fit width zooms page 1 (decoded in single) into steps; double has none.
    await save((s) => s.copyWith(pageFit: 'fitWidth'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(pagesOnScreen(tester).keys.toSet(), {3});
    expect(h.stateOf(tester).currentPage, 3);
    await disposeReader(tester);
  });

  testWidgets('a missing local page still hands over from the cover',
      (tester) async {
    var failed = 0;
    await tester.pumpWidget(MaterialApp(
      home: SpreadReader(
        controller: PageController(),
        units: const [
          [0],
          [1, 2],
        ],
        pageUrlBuilder: (p) => 'http://unused/$p',
        localPagesPath: '${env.path}/no-such-dir',
        rtl: false,
        onPageChanged: (_) {},
        onPageFailed: () => failed++,
      ),
    ));
    await tester.pump();
    expect(failed, greaterThan(0));
  });

  testWidgets('rtl unit puts the lower page on the right', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'rtl'};
    await pumpReader(tester,
        server: server, tempDir: env, initialPage: 1, extraPrefs: doublePref);
    await settle(tester);
    final pages = pagesOnScreen(tester);
    expect(pages.keys.toSet(), {1, 2});
    expect(pages[1]!.left, greaterThan(pages[2]!.left));
    await disposeReader(tester);
  });

  testWidgets('layout switch keeps the page', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester,
        server: server, tempDir: env, initialPage: 4, extraPrefs: doublePref);
    await settle(tester);
    expect(pagesOnScreen(tester).keys.toSet(), {4, 5});

    Future<void> pick(String label) async {
      tester.state<ReaderScreenState>(find.byType(ReaderScreen)).showChrome();
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pump(const Duration(milliseconds: 350));
      if (find.byType(ReaderAaPanel).evaluate().isEmpty) {
        await tester.tap(find.bySemanticsLabel('Reader settings'));
        await tester.pump(); // the pop starts
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.tap(find.descendant(
          of: find.byType(ReaderAaPanel), matching: find.text(label)));
      await settle(tester);
    }

    await pick('Single');
    expect(find.byType(SpreadReader), findsNothing);
    expect(h.stateOf(tester).currentPage, 4);
    final shown = tester
        .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
        .where((w) {
      final r = tester.getRect(find.byWidget(w));
      return r.left >= 0 && r.right <= 1200 && r.width > 0;
    }).map((w) => w.imageUrl);
    expect(shown.any((u) => u.endsWith('/pages/4')), isTrue,
        reason: 'page 4 on screen in single');

    await pick('Two Pages');
    expect(pagesOnScreen(tester).keys.toSet(), {4, 5});
    await disposeReader(tester);
  });

  testWidgets('turning zoom on in double goes to single pages, with a note',
      (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester,
        server: server, tempDir: env, initialPage: 1, extraPrefs: doublePref);
    await settle(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(ReaderScreen)));
    // Not awaited: save() PUTs over real HTTP, which only runs in runAsync.
    c.read(settingsProvider.notifier).save(
        c.read(settingsProvider).value!.copyWith(zoomMode: 'panels'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Panels zoom uses single pages.'), findsOneWidget);
    await settle(tester);
    expect(c.read(settingsProvider).value!.pageLayout, 'single');
    expect(find.byType(SpreadReader), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('zoom on from elsewhere: another edit keeps Two Pages',
      (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'zoom_mode': 'panels'};
    await pumpReader(tester,
        server: server, tempDir: env, initialPage: 1, extraPrefs: doublePref);
    await settle(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(ReaderScreen)));
    c.read(settingsProvider.notifier).save(
        c.read(settingsProvider).value!.copyWith(pageFit: 'fitWidth'));
    await tester.pump();
    await tester.pump();
    await settle(tester);
    expect(find.text('Panels zoom uses single pages.'), findsNothing);
    expect(c.read(settingsProvider).value!.pageLayout, 'double');
    await disposeReader(tester);
  });

  testWidgets('series context: past the last unit is the end card, saved read',
      (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    const issues = [
      SeriesIssue(id: 'c1', name: 'Issue 1', coverUrl: '', status: 'reading'),
      SeriesIssue(id: 'c2', name: 'Issue 2', coverUrl: '', status: 'unread'),
    ];
    final h = await pumpReader(tester,
        server: server,
        tempDir: env,
        seriesIssues: issues,
        currentIssueIndex: 0,
        initialPage: 4,
        extraPrefs: doublePref);
    await settle(tester);
    expect(pagesOnScreen(tester).keys.toSet(), {4, 5});
    await forward(tester);
    expect(find.byKey(const Key('endcard.next')), findsOneWidget);
    expect(h.stateOf(tester).currentPage, 6);
    // The end card highlights nothing on the scrubber (not the cover).
    tester.state<ReaderScreenState>(find.byType(ReaderScreen)).showChrome();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 350));
    final scrubber = find.byType(FilmstripScrubber, skipOffstage: false);
    expect(tester.widget<FilmstripScrubber>(scrubber).highlightPages, isEmpty);
    await disposeReader(tester);
    final put = server
        .requestsWhere((r) => r.method == 'PUT' && r.path == '/reading/c1')
        .last;
    expect(put.jsonBody!['current_page'], 6,
        reason: 'current_page == total_pages is what marks it read');
  });

  testWidgets('finishing reports the last page', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester,
        server: server, tempDir: env, initialPage: 1, extraPrefs: doublePref);
    await settle(tester);
    await forward(tester); // [3]
    await forward(tester); // [4, 5], the last unit
    expect(pagesOnScreen(tester).keys.toSet(), {4, 5});
    expect(h.stateOf(tester).currentPage, 5);
    await disposeReader(tester);
    final put = server
        .requestsWhere((r) => r.method == 'PUT' && r.path == '/reading/c1')
        .last;
    // No series context: the last page saves as read (page count).
    expect(put.jsonBody!['current_page'], 6);
  });
}
