import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/widgets/desktop_sidebar.dart';
import 'package:comic_reader_app/widgets/shop_dialog.dart';

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  Future<BuildContext> pump(WidgetTester t, double width) async {
    t.view.physicalSize = Size(width, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const ProviderScope(
        child: MaterialApp(home: Scaffold(body: SizedBox.expand()))));
    return t.element(find.byType(SizedBox).first);
  }

  for (final width in [960.0, 1440.0]) {
    testWidgets('at $width a panel and a question sit mid-page', (t) async {
      final context = await pump(t, width);
      final page = (desktopSidebarWidth + width) / 2;
      showShopPanel<void>(context, child: const Text('panel'));
      await t.pumpAndSettle();
      Rect card() => t.getRect(find.descendant(
          of: find.byType(Dialog), matching: find.byType(Material)).first);
      expect(card().center, Offset(page, 350));
      expect(card().left, greaterThan(desktopSidebarWidth));

      // With the sidebar hidden the page is the whole window.
      ProviderScope.containerOf(context)
          .read(sidebarVisibleProvider.notifier)
          .toggle();
      await t.pumpAndSettle();
      expect(card().center.dx, width / 2);
      ProviderScope.containerOf(context)
          .read(sidebarVisibleProvider.notifier)
          .toggle();
      Navigator.pop(t.element(find.text('panel')));
      await t.pumpAndSettle();

      final answer = confirmShop(context,
          title: 'Remove this folder?', body: '/Comics', action: 'Remove');
      await t.pumpAndSettle();
      expect(card().center.dx, page);
      await t.tap(find.text('Remove'));
      await t.pumpAndSettle();
      expect(await answer, isTrue);
    });
  }

  testWidgets('a click outside answers no', (t) async {
    final context = await pump(t, 960);
    final answer =
        confirmShop(context, title: 'Delete?', body: '', action: 'Delete');
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(await answer, isFalse);
  });
}
