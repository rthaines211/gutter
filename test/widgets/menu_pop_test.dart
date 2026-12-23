import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/widgets/focus_tap.dart';
import 'package:comic_reader_app/widgets/menu_pop.dart';

/// A button at the top right with a menu of three cards under it.
class _Host extends StatefulWidget {
  const _Host({required this.taps, this.reduceMotion = false});
  final List<String> taps;
  final bool reduceMotion;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final _button = GlobalKey();
  bool open = false;
  void set(bool v) => setState(() => open = v);

  @override
  Widget build(BuildContext context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: widget.reduceMotion),
        child: Stack(children: [
          Positioned(
            top: 10,
            right: 10,
            child: FocusTap(
              key: _button,
              ring: Colors.red,
              pressedScale: 0.9,
              onTap: () => set(!open),
              child: const SizedBox(width: 44, height: 44, child: Text('Aa')),
            ),
          ),
          Positioned.fill(
            child: MenuPop(
              open: open,
              anchor: () => (_button.currentContext!.findRenderObject()! as RenderBox)
                  .localToGlobal(const Offset(22, 22)),
              onDismiss: () => set(false),
              top: 70,
              right: 10,
              width: 300,
              child: Column(children: [
                for (final n in ['one', 'two', 'three'])
                  MenuPopCard(
                    key: Key(n),
                    child: FocusTap(
                      ring: Colors.red,
                      onTap: () => widget.taps.add(n),
                      child: SizedBox(width: 280, height: 100, child: Text(n)),
                    ),
                  ),
              ]),
            ),
          ),
        ]),
      );
}

void main() {
  late List<String> taps;

  Future<_HostState> pump(WidgetTester t, {bool reduceMotion = false}) async {
    taps = [];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: _Host(taps: taps, reduceMotion: reduceMotion))));
    return t.state<_HostState>(find.byType(_Host));
  }

  double opacity(WidgetTester t, String card) => t
      .widget<Opacity>(find.descendant(of: find.byKey(Key(card)), matching: find.byType(Opacity)))
      .opacity;
  // The card's painted middle, transforms included.
  Offset middle(WidgetTester t, String card) => t.getCenter(find.text(card));

  testWidgets('touch: opens from the button, farthest card first, and settles',
      (t) async {
    await pump(t);
    expect(find.text('one'), findsNothing);
    await t.tap(find.text('Aa'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 64));
    expect(opacity(t, 'three'), greaterThan(opacity(t, 'one')));
    final early = middle(t, 'three');
    await t.pumpAndSettle();
    expect(middle(t, 'three').dy, greaterThan(early.dy), reason: 'moves away from the button');
    for (final n in ['one', 'two', 'three']) {
      expect(opacity(t, n), 1);
    }
    await t.tap(find.text('two'));
    expect(taps, ['two']);
  });

  testWidgets('a tap outside closes it; closing cards take no input', (t) async {
    final host = await pump(t);
    host.set(true);
    await t.pumpAndSettle();
    await t.tapAt(const Offset(40, 500));
    await t.pump();
    expect(host.open, isFalse);
    await t.pump(const Duration(milliseconds: 32));
    expect(find.text('two'), findsOneWidget, reason: 'still sinking');
    await t.tapAt(middle(t, 'two'));
    expect(taps, isEmpty);
    await t.pumpAndSettle();
    expect(find.text('two'), findsNothing);
  });

  testWidgets('turning around midway continues from where it is', (t) async {
    final host = await pump(t);
    host.set(true);
    await t.pump();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    final o = opacity(t, 'three'), y = middle(t, 'three').dy;
    expect(o, inExclusiveRange(0.2, 1.0));
    host.set(false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1));
    expect(opacity(t, 'three'), closeTo(o, 0.1));
    expect(middle(t, 'three').dy, closeTo(y, 6));
    await t.pump(const Duration(milliseconds: 60));
    host.set(true);
    await t.pumpAndSettle();
    expect(opacity(t, 'one'), 1);
    await t.tap(find.text('one'));
    expect(taps, ['one']);
  });

  testWidgets('a press that slides off the button does not open it', (t) async {
    final host = await pump(t);
    final g = await t.startGesture(t.getCenter(find.text('Aa')));
    await t.pump(const Duration(milliseconds: 150));
    double scale() => t.widget<AnimatedScale>(find.byType(AnimatedScale).first).scale;
    expect(scale(), 0.9);
    await g.moveBy(const Offset(-200, 200));
    await t.pump();
    expect(scale(), 1);
    await g.up();
    await t.pumpAndSettle();
    expect(host.open, isFalse);
  });

  testWidgets('system back closes the menu, not the screen', (t) async {
    final host = await pump(t);
    host.set(true);
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(host.open, isFalse);
    expect(find.text('Aa'), findsOneWidget);
  });

  testWidgets('keyboard: opens, moves, presses, Esc closes, focus returns',
      (t) async {
    final host = await pump(t);
    Future<void> key(LogicalKeyboardKey k) async {
      await t.sendKeyEvent(k);
      await t.pumpAndSettle();
    }

    await key(LogicalKeyboardKey.tab);
    final button = FocusManager.instance.primaryFocus;
    await key(LogicalKeyboardKey.enter);
    expect(host.open, isTrue);
    await key(LogicalKeyboardKey.tab);
    await key(LogicalKeyboardKey.space);
    expect(taps, ['one']);
    await key(LogicalKeyboardKey.arrowDown);
    await key(LogicalKeyboardKey.enter);
    expect(taps, ['one', 'two']);
    // Tab stays in the menu.
    await key(LogicalKeyboardKey.tab);
    await key(LogicalKeyboardKey.tab);
    await key(LogicalKeyboardKey.enter);
    expect(taps, ['one', 'two', 'one']);
    await key(LogicalKeyboardKey.escape);
    expect(host.open, isFalse);
    expect(FocusManager.instance.primaryFocus, button);
  });

  testWidgets('a held key presses once', (t) async {
    final host = await pump(t);
    host.set(true);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    for (final k in [LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
      taps.clear();
      await t.sendKeyDownEvent(k);
      await t.sendKeyRepeatEvent(k);
      await t.sendKeyRepeatEvent(k);
      await t.sendKeyUpEvent(k);
      expect(taps, ['one']);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Reduce Motion fades in place, all cards together', (t) async {
    final host = await pump(t, reduceMotion: true);
    host.set(true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final at = middle(t, 'three');
    expect(opacity(t, 'one'), inExclusiveRange(0, 1));
    expect(opacity(t, 'one'), opacity(t, 'three'));
    await t.pumpAndSettle();
    expect(middle(t, 'three'), at);
    host.set(false);
    await t.pumpAndSettle();
    expect(find.text('one'), findsNothing);
  });
}
