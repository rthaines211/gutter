import 'package:comic_reader_app/config/app_theme.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/widgets/one_hand_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final calls = <String>[];
  setUp(calls.clear);

  Widget menu({
    Offset anchor = const Offset(760, 300),
    int current = 0,
    int total = 12,
    bool? panelsOn = false,
  }) =>
      OneHandMenu(
        anchor: anchor,
        currentPage: current,
        totalPages: total,
        pageUrlBuilder: (p) => 'https://example.com/$p.jpg',
        accent: AppTheme.accent,
        panelsOn: panelsOn,
        onPanels: () => calls.add('panels'),
        onBack: () => calls.add('back'),
        onSettings: () => calls.add('settings'),
        onClose: () => calls.add('close'),
        onJump: (p) => calls.add('jump $p'),
        onDismiss: () => calls.add('dismiss'),
      );

  Widget host(Widget child) => ProviderScope(
        overrides: [activeSourceProvider.overrideWithValue(ServerSource.createDefault(url: ''))],
        child: MaterialApp(home: Scaffold(body: child)),
      );

  Finder key(String k) => find.byKey(Key(k));

  testWidgets('fans out beside a right-hand press, toward the middle', (tester) async {
    await tester.pumpWidget(host(menu()));
    for (final k in ['back', 'panels', 'pages', 'settings', 'close']) {
      expect(key('oneHand.$k'), findsOneWidget);
      // Left of the thumb, clear of it.
      expect(tester.getRect(key('oneHand.$k')).right, lessThan(760 - 30));
    }
    // Top to bottom in the mockup's order, centered on the press.
    final ys = [for (final k in ['back', 'panels', 'pages', 'settings', 'close']) tester.getCenter(key('oneHand.$k')).dy];
    expect(ys, orderedEquals([...ys]..sort()));
    expect((ys.first + ys.last) / 2, closeTo(300, 2));
  });

  testWidgets('a left-hand press mirrors it', (tester) async {
    await tester.pumpWidget(host(menu(anchor: const Offset(40, 300))));
    for (final k in ['back', 'pages', 'close']) {
      expect(tester.getRect(key('oneHand.$k')).left, greaterThan(40 + 30));
    }
  });

  testWidgets('a press near the top or bottom keeps every button on screen', (tester) async {
    await tester.pumpWidget(host(menu(anchor: const Offset(760, 590))));
    final size = tester.getSize(find.byType(Scaffold));
    expect(tester.getRect(key('oneHand.close')).bottom, lessThanOrEqualTo(size.height));
    await tester.pumpWidget(host(menu(anchor: const Offset(760, 4))));
    expect(tester.getRect(key('oneHand.back')).top, greaterThanOrEqualTo(0));
  });

  testWidgets('no Panels without panel data; lit when guided zoom is on', (tester) async {
    await tester.pumpWidget(host(menu(panelsOn: null)));
    expect(key('oneHand.panels'), findsNothing);
    bool? toggled() => tester
        .widget<Semantics>(find.descendant(of: key('oneHand.panels'), matching: find.byType(Semantics)).first)
        .properties
        .toggled;
    await tester.pumpWidget(host(menu(panelsOn: true)));
    expect(toggled(), isTrue);
    await tester.pumpWidget(host(menu(panelsOn: false)));
    expect(toggled(), isFalse);
  });

  testWidgets('letting go of the press does nothing, even over a button', (tester) async {
    final shown = ValueNotifier(false);
    await tester.pumpWidget(host(ValueListenableBuilder<bool>(
      valueListenable: shown,
      builder: (_, on, _) => on ? menu() : const SizedBox.expand(),
    )));
    // The long-press finger is down before the menu exists.
    final g = await tester.startGesture(const Offset(760, 300));
    shown.value = true;
    await tester.pump();
    await g.moveTo(tester.getCenter(key('oneHand.back')));
    await g.up();
    await tester.pump();
    expect(calls, isEmpty);
    expect(key('oneHand.back'), findsOneWidget);
  });

  testWidgets('each button acts on a tap; a tap off them dismisses', (tester) async {
    await tester.pumpWidget(host(menu()));
    for (final k in ['back', 'panels', 'settings', 'close']) {
      await tester.tap(key('oneHand.$k'));
    }
    expect(calls, ['back', 'panels', 'settings', 'close']);
    calls.clear();
    await tester.tapAt(const Offset(100, 100));
    expect(calls, ['dismiss']);
  });

  testWidgets('Pages swaps the buttons for a page column on the held edge', (tester) async {
    await tester.pumpWidget(host(menu(current: 20, total: 40)));
    await tester.tap(key('oneHand.pages'));
    await tester.pump();
    expect(calls, isEmpty, reason: 'Pages opens the column, it does not jump');
    expect(key('oneHand.back'), findsNothing);
    final column = tester.getRect(key('oneHand.pageColumn'));
    final width = tester.getSize(find.byType(Scaffold)).width;
    expect(column.right, greaterThan(width - 20)); // along the right edge

    // Opens on the current page, outlined.
    expect(key('oneHand.page.20'), findsOneWidget);
    expect(column.contains(tester.getCenter(key('oneHand.page.20'))), isTrue);
    final outlined = tester
        .widgetList<Container>(find.descendant(of: key('oneHand.page.20'), matching: find.byType(Container)))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .any((d) => (d.border as Border?)?.top.color == AppTheme.accent);
    expect(outlined, isTrue);

    await tester.tap(key('oneHand.page.21'));
    expect(calls, ['jump 21']);
  });

  testWidgets('the page column follows a left-hand press to the left edge', (tester) async {
    await tester.pumpWidget(host(menu(anchor: const Offset(30, 300))));
    await tester.tap(key('oneHand.pages'));
    await tester.pump();
    expect(tester.getRect(key('oneHand.pageColumn')).left, lessThan(20));
    await tester.tapAt(const Offset(600, 300));
    expect(calls, ['dismiss']);
  });
}
