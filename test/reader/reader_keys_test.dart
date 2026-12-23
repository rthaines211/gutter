import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/series_direction_provider.dart';
import 'package:comic_reader_app/providers/settings_provider.dart';
import 'package:comic_reader_app/widgets/reader_aa_panel.dart';
import 'package:comic_reader_app/screens/reader_screen.dart';
import 'package:comic_reader_app/widgets/focus_tap.dart';
import 'package:comic_reader_app/widgets/page_jump_pill.dart';
import 'package:comic_reader_app/widgets/scroll_reader.dart';
import 'package:comic_reader_app/widgets/spread_reader.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// The Mac reader's keys: arrows and space turn pages, ⌘1–⌘3 pick the
/// layout, ⌘G opens the page jump, Esc closes it or the reader.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()
      ..comics['c1'] = List.filled(5, portraitPage)
      ..manifest = List.filled(5, const Size(1000, 1500)),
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

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k,
      {bool meta = false, bool shift = false}) async {
    if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(k);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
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

  testWidgets('arrow right turns forward', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(pageOnScreen(tester), 1);
    expect(h.stateOf(tester).currentPage, 1);
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(pageOnScreen(tester), 0);
    await disposeReader(tester);
  });

  testWidgets('rtl arrows are flipped', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'rtl'};
    final h = await pumpReader(tester,
        server: server, tempDir: env, initialPage: 2);
    await settle(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(pageOnScreen(tester), 1);
    expect(h.stateOf(tester).currentPage, 1);
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(pageOnScreen(tester), 2);
    await disposeReader(tester);
  });

  testWidgets('space and shift space', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    await key(tester, LogicalKeyboardKey.space);
    await key(tester, LogicalKeyboardKey.space);
    expect(pageOnScreen(tester), 2);
    await key(tester, LogicalKeyboardKey.space, shift: true);
    expect(pageOnScreen(tester), 1);
    expect(h.stateOf(tester).currentPage, 1);
    await disposeReader(tester);
  });

  testWidgets('cmd 2 switches to double', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env, initialPage: 1);
    await settle(tester);
    expect(find.byType(SpreadReader), findsNothing);
    await key(tester, LogicalKeyboardKey.digit2, meta: true);
    final c =
        ProviderScope.containerOf(tester.element(find.byType(ReaderScreen)));
    expect(c.read(settingsProvider).value!.pageLayout, 'double');
    final view = tester.getRect(find.byType(SpreadReader));
    final shown = find
        .descendant(
            of: find.byType(SpreadReader), matching: find.byType(Image))
        .evaluate()
        .where((e) => tester.getRect(find.byWidget(e.widget)).overlaps(view));
    expect(shown.length, 2);

    await key(tester, LogicalKeyboardKey.digit3, meta: true);
    expect(c.read(settingsProvider).value!.readingMode, 'scroll');
    expect(find.byType(ScrollReader), findsOneWidget);
    await key(tester, LogicalKeyboardKey.digit1, meta: true);
    expect(c.read(settingsProvider).value!.readingMode, 'page');
    expect(c.read(settingsProvider).value!.pageLayout, 'single');
    expect(find.byType(SpreadReader), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('cmd g opens the page jump', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    await key(tester, LogicalKeyboardKey.keyG, meta: true);
    expect(find.byType(PageJumpPill), findsOneWidget);
    expect(find.byKey(const Key('pageJumpPill.field')), findsOneWidget);
    // Typing in the field doesn't turn pages.
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(h.stateOf(tester).currentPage, 0);
    // Esc closes the field, not the reader.
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('pageJumpPill.field')), findsNothing);
    expect(find.byType(ReaderScreen), findsOneWidget);
    // And the keys work again.
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(h.stateOf(tester).currentPage, 1);
    await disposeReader(tester);
  });

  testWidgets('escape closes the reader', (tester) async {
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env, overRoute: true);
    await settle(tester);
    await key(tester, LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(ReaderScreen), findsNothing);
    expect(find.text('below'), findsOneWidget);
    await disposeReader(tester);
  });

  testWidgets('scroll mode: space scrolls most of a screen', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_mode': 'scroll'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    final list = find.descendant(
        of: find.byType(ScrollReader), matching: find.byType(Scrollable));
    double offset() =>
        tester.state<ScrollableState>(list.first).position.pixels;
    expect(offset(), 0);
    await key(tester, LogicalKeyboardKey.space);
    final h = tester.getSize(find.byType(ScrollReader)).height;
    expect(offset(), moreOrLessEquals(h * 0.9, epsilon: 1));
    await key(tester, LogicalKeyboardKey.space, shift: true);
    expect(offset(), moreOrLessEquals(0, epsilon: 1));
    await disposeReader(tester);
  });

  testWidgets('ios ignores the keys', (tester) async {
    isMac = false;
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.space);
    expect(h.stateOf(tester).currentPage, 0);
    expect(pageOnScreen(tester), 0);
    await disposeReader(tester);
  });

  testWidgets('rtl series opens right to left', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'ltr'};
    final h = await pumpReader(tester,
        server: server,
        tempDir: env,
        seriesId: 'S',
        initialPage: 2,
        extraPrefs: {'reader_series_direction': '{"S":"rtl"}'});
    await settle(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(pageOnScreen(tester), 1);
    expect(h.stateOf(tester).currentPage, 1);
    await disposeReader(tester);
  });

  testWidgets('Aa by keyboard: opens, keeps the arrows, Esc returns to the page',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    tester.state<ReaderScreenState>(find.byType(ReaderScreen)).showChrome();
    await tester.pump(const Duration(milliseconds: 350));

    bool onAa() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<FocusTap>()
            ?.key ==
        const Key('reader.aa');
    for (var i = 0; i < 10 && !onAa(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onAa(), isTrue);
    await key(tester, LogicalKeyboardKey.space);
    expect(find.byType(ReaderAaPanel), findsOneWidget);
    expect(h.stateOf(tester).currentPage, 0, reason: 'Space pressed Aa, not the page');

    // First stop is FIT's Height, then Width.
    await key(tester, LogicalKeyboardKey.tab);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.enter);
    expect(h.containerOf(tester).read(settingsProvider).value!.pageFit, 'fitWidth');
    expect(h.stateOf(tester).currentPage, 0);

    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byType(ReaderAaPanel), findsNothing);
    expect(find.byType(ReaderScreen), findsOneWidget);
    expect(onAa(), isTrue, reason: 'focus goes back to the button');
    await disposeReader(tester);
  });

  testWidgets('Aa by mouse: Space and the arrows stay in the menu, Esc gives them back',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    server.settings = {'page_fit': 'fitHeight'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    tester.state<ReaderScreenState>(find.byType(ReaderScreen)).showChrome();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byKey(const Key('reader.aa')),
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Nothing in the menu has focus yet; a held Space repeats.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    expect(h.stateOf(tester).currentPage, 0);
    expect(find.byType(ReaderAaPanel), findsOneWidget);

    // The page has the keys at once, while the menu is still sinking.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('Aa direction writes the series override, not the global',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'ltr'};
    final h = await pumpReader(tester,
        server: server, tempDir: env, seriesId: 'S', initialPage: 2);
    await settle(tester);
    final c = h.containerOf(tester);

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

    await pick('RTL');
    expect(c.read(seriesDirectionProvider), {'S': 'rtl'});
    expect(c.read(settingsProvider).value!.readingDirection, 'ltr');
    // This series now reads right to left. (Esc: the open menu has the arrows.)
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byType(ReaderAaPanel), findsNothing);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(pageOnScreen(tester), 1);

    // Another Aa setting leaves the override and the global value alone.
    await pick('Two Pages');
    expect(c.read(settingsProvider).value!.pageLayout, 'double');
    expect(c.read(seriesDirectionProvider), {'S': 'rtl'});
    expect(c.read(settingsProvider).value!.readingDirection, 'ltr');
    await disposeReader(tester);
  });

  testWidgets('cmd 2 keeps an rtl series override', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'ltr'};
    final h = await pumpReader(tester,
        server: server,
        tempDir: env,
        seriesId: 'S',
        initialPage: 2,
        extraPrefs: {'reader_series_direction': '{"S":"rtl"}'});
    await settle(tester);
    final c = h.containerOf(tester);
    await key(tester, LogicalKeyboardKey.digit2, meta: true);
    expect(c.read(settingsProvider).value!.pageLayout, 'double');
    expect(c.read(seriesDirectionProvider), {'S': 'rtl'});
    await key(tester, LogicalKeyboardKey.digit1, meta: true);
    expect(c.read(seriesDirectionProvider), {'S': 'rtl'});
    expect(c.read(settingsProvider).value!.readingDirection, 'ltr');
    await disposeReader(tester);
  });

  testWidgets('Aa LTR over an rtl series override sets it to ltr',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'rtl'};
    final h = await pumpReader(tester,
        server: server,
        tempDir: env,
        seriesId: 'S',
        initialPage: 2,
        extraPrefs: {'reader_series_direction': '{"S":"rtl"}'});
    await settle(tester);
    final c = h.containerOf(tester);
    tester.state<ReaderScreenState>(find.byType(ReaderScreen)).showChrome();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.bySemanticsLabel('Reader settings'));
    await tester.pump(); // the pop starts
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.descendant(
        of: find.byType(ReaderAaPanel), matching: find.text('LTR')));
    await settle(tester);
    expect(c.read(seriesDirectionProvider), {'S': 'ltr'});
    expect(c.read(settingsProvider).value!.readingDirection, 'rtl');
    await disposeReader(tester);
  });

  testWidgets('default fit shows the whole page: an arrow turns it',
      (tester) async {
    // No page_fit: the synced default fitScreen would zoom a portrait page
    // to the width of a landscape window.
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(h.stateOf(tester).currentPage, 1);
    expect(pageOnScreen(tester), 1);
    await disposeReader(tester);
  });

  testWidgets('another series keeps the global direction', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'ltr'};
    await pumpReader(tester,
        server: server,
        tempDir: env,
        seriesId: 'T',
        initialPage: 2,
        extraPrefs: {'reader_series_direction': '{"S":"rtl"}'});
    await settle(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(pageOnScreen(tester), 3);
    await disposeReader(tester);
  });
}
