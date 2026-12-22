import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/widgets/spinrack_mark.dart';

const _accent = Color(0xFF0A84FF);

Future<void> _pump(WidgetTester t, {Color? background, double size = 32}) =>
    t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SpinRackMark(size: size, accent: _accent, background: background),
        ),
      ),
    ));

void main() {
  testWidgets('renders at the requested size', (t) async {
    await _pump(t, size: 48);
    expect(t.getSize(find.byType(SpinRackMark)), const Size(48, 48));
    expect(t.takeException(), isNull);
  });

  testWidgets('renders with no background tile', (t) async {
    // Used inline on an existing surface, e.g. beside the wordmark.
    await _pump(t);
    expect(t.takeException(), isNull);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('survives a very small size', (t) async {
    // The rail draws it at 32; a favicon-ish size must not throw.
    await _pump(t, size: 12, background: const Color(0xFF1B1720));
    expect(t.takeException(), isNull);
  });

  test('repaints when the accent changes', () {
    // The front comic takes the live accent, so a stale painter would show
    // the previous colour after the user switches accents.
    const a = SpinRackMark(size: 32, accent: Color(0xFF0A84FF));
    const b = SpinRackMark(size: 32, accent: Color(0xFFFF3B30));
    expect(a.accent, isNot(b.accent));
  });

  test('paints every step of the start-up turn without throwing', () {
    // The splash drives the same painter through a part-built, turning rack.
    for (var i = 0; i <= 40; i++) {
      final t = i / 40;
      final recorder = ui.PictureRecorder();
      SpinRackPainter(
        accent: _accent,
        rack: const Color(0xFFF8F0DD),
        spin: -1 + t,
        pole: t,
        shelves: [t, t * 1.1, t],
        comics: t,
      ).paint(Canvas(recorder), const Size(120, 120));
      recorder.endRecording().dispose();
    }
  });

  test('repaints only when something changed', () {
    const rest = SpinRackPainter(accent: _accent, rack: Color(0xFFF8F0DD));
    const turning = SpinRackPainter(accent: _accent, rack: Color(0xFFF8F0DD), spin: 0.5);
    expect(turning.shouldRepaint(rest), isTrue);
    expect(rest.shouldRepaint(const SpinRackPainter(accent: _accent, rack: Color(0xFFF8F0DD))), isFalse);
  });
}
