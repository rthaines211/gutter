import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/screens/reader_screen.dart';
import 'package:comic_reader_app/widgets/one_hand_menu.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// One-handed reading: the Thumb tap layout plus the long-press menu.
/// The 800×600 test surface is tablet-sized, so the iPad strip applies.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    // fitHeight: identity single-step transform, so one tap turns one page.
    () => FakeComicServer()
      ..comics['c1'] = List.filled(12, portraitPage)
      ..settings = {'page_fit': 'fitHeight', 'tap_zone_layout': 'thumb'},
    (s) => server = s,
    () => server,
  );

  Finder key(String k) => find.byKey(Key(k));

  Future<void> longPress(WidgetTester tester, Offset at) async {
    final g = await tester.startGesture(at);
    await tester.pump(const Duration(milliseconds: 600));
    await g.up();
    await tester.pump();
  }

  Future<void> open(WidgetTester tester) async {
    await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);
  }

  testWidgets('a tap on the right-edge strip turns the page; the middle does not', (tester) async {
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 500));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 0);

    await tester.tapAt(const Offset(760, 400));
    await tester.pump(const Duration(milliseconds: 500));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 1);

    // The small zone at the top of the strip goes back.
    await tester.tapAt(const Offset(760, 40));
    await tester.pump(const Duration(milliseconds: 500));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 0);
    await disposeReader(tester);
  });

  testWidgets('left hand: the strip moves to the left edge', (tester) async {
    server.settings = {...server.settings, 'thumb_hand': 'left'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);
    await tester.tapAt(const Offset(760, 400));
    await tester.pump(const Duration(milliseconds: 500));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 0);

    await tester.tapAt(const Offset(60, 400));
    await tester.pump(const Duration(milliseconds: 500));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 1);
    await disposeReader(tester);
  });

  testWidgets("system back closes the menu, not the comic", (tester) async {
    await open(tester);
    await longPress(tester, const Offset(500, 300));
    expect(find.byType(OneHandMenu), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(OneHandMenu), findsNothing);
    expect(find.byType(ReaderScreen), findsOneWidget);
    await disposeReader(tester);
  });

  testWidgets('a long press opens the menu; letting go leaves it open and the page put', (tester) async {
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);
    await longPress(tester, const Offset(740, 300));
    expect(find.byType(OneHandMenu), findsOneWidget);
    expect(h.stateOf(tester).currentPage, 0);

    // A tap off the buttons closes it without turning the page.
    await tester.tapAt(const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(OneHandMenu), findsNothing);
    expect(h.stateOf(tester).currentPage, 0);
    await disposeReader(tester);
  });

  testWidgets('Pages, then a thumbnail, jumps there', (tester) async {
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);
    await longPress(tester, const Offset(740, 300));
    await tester.tap(key('oneHand.pages'));
    await tester.pump();
    // A flick down the column brings later pages into reach.
    await tester.ensureVisible(key('oneHand.page.4'));
    await tester.pump();
    await tester.tap(key('oneHand.page.4'));
    await tester.pump(const Duration(milliseconds: 400));
    await settleImages(tester, rounds: 5);
    expect(find.byType(OneHandMenu), findsNothing);
    expect(h.stateOf(tester).currentPage, 4);
    // A jump offers the way back, as the scrubber's does.
    expect(key('jumpchip.action'), findsOneWidget);
    await disposeReader(tester);
  });

  testWidgets('Back goes back a page; Settings opens the Aa panel', (tester) async {
    final h = await pumpReader(tester, server: server, tempDir: env, initialPage: 3);
    await settleImages(tester);
    await longPress(tester, const Offset(740, 300));
    await tester.tap(key('oneHand.back'));
    await tester.pump(const Duration(milliseconds: 500));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 2);

    await longPress(tester, const Offset(740, 300));
    await tester.tap(key('oneHand.settings'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Reading'), findsOneWidget);
    await disposeReader(tester);
  });

  testWidgets('Close leaves the reader', (tester) async {
    await open(tester);
    await longPress(tester, const Offset(740, 300));
    await tester.tap(key('oneHand.close'));
    await settleImages(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ReaderScreen), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('other layouts keep the long press to themselves', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'tap_zone_layout': 'standard'};
    await open(tester);
    await longPress(tester, const Offset(740, 300));
    expect(find.byType(OneHandMenu), findsNothing);
    await disposeReader(tester);
  });

  testWidgets('scroll mode keeps the long press to itself', (tester) async {
    server.settings = {...server.settings, 'reading_mode': 'scroll'};
    await open(tester);
    await longPress(tester, const Offset(740, 300));
    expect(find.byType(OneHandMenu), findsNothing);
    await disposeReader(tester);
  });
}
