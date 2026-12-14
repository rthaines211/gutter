import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comic_reader_app/services/curl_geometry.dart';
import 'package:comic_reader_app/widgets/page_curl_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> _image() {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint());
  return rec.endRecording().toImage(1, 1);
}

void main() {
  tearDown(() => PageCurlShader.debugForceNull = false);

  testWidgets('shader load never throws', (tester) async {
    final p = await tester.runAsync(PageCurlShader.load);
    expect(p, anyOf(isNull, isA<ui.FragmentProgram>()));
  });

  testWidgets('debugForceNull makes load return null', (tester) async {
    PageCurlShader.debugForceNull = true;
    expect(await tester.runAsync(PageCurlShader.load), isNull);
  });

  testWidgets('shouldRepaint tracks progress and dy', (tester) async {
    final program = await tester.runAsync(PageCurlShader.load);
    if (program == null) {
      markTestSkipped('flutter_tester could not load the shader');
      return;
    }
    final sheet = (await tester.runAsync(_image))!;
    const geo = CurlGeometry(
        size: Size(800, 600), rtl: false, direction: CurlDirection.forward);
    final shader = program.fragmentShader();
    addTearDown(shader.dispose);
    PageCurlPainter make({double progress = 0.3, double dy = 0}) =>
        PageCurlPainter(
          shader: shader,
          sheet: sheet,
          geometry: geo,
          progress: progress,
          dy: dy,
          paper: Colors.white,
        );
    expect(make().shouldRepaint(make()), isFalse);
    expect(make(progress: 0.4).shouldRepaint(make()), isTrue);
    expect(make(dy: 10).shouldRepaint(make()), isTrue);

    // Paints without throwing at both ends and mid-turn.
    for (final p in [0.0, 0.5, 1.0]) {
      final rec = ui.PictureRecorder();
      make(progress: p).paint(Canvas(rec), const Size(800, 600));
      rec.endRecording();
    }
  });

  testWidgets('progress 0 is the sheet, 1 is transparent, mid-turn mirrors for RTL',
      (tester) async {
    final program = await tester.runAsync(PageCurlShader.load);
    if (program == null) {
      markTestSkipped('flutter_tester could not load the shader');
      return;
    }
    const size = Size(100, 100);
    for (final rtl in [false, true]) {
      final pixels = await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFF0000));
        final sheet = await rec.endRecording().toImage(100, 100);
        Future<ByteData> render(double progress) async {
          final r = ui.PictureRecorder();
          PageCurlPainter(
            shader: program.fragmentShader(),
            sheet: sheet,
            geometry: CurlGeometry(
                size: size, rtl: rtl, direction: CurlDirection.forward),
            progress: progress,
            dy: 30,
            paper: Colors.white,
          ).paint(Canvas(r), size);
          final img = await r.endRecording().toImage(100, 100);
          return (await img.toByteData())!;
        }

        return [await render(0), await render(1), await render(0.5)];
      });
      final start = pixels![0], end = pixels[1];
      for (final i in [0, 50 * 100 + 50, 100 * 100 - 1]) {
        expect(start.getUint32(i * 4), 0xFF0000FF, reason: 'rtl=$rtl px $i');
        expect(end.getUint8(i * 4 + 3), 0, reason: 'rtl=$rtl px $i');
      }
      // Mid-turn on row 50: flat art behind the fold, the faint back of the
      // sheet over it, nothing past the bend. RTL is the mirror image.
      final mid = pixels[2];
      int at(int x) => 50 * 100 + (rtl ? 99 - x : x);
      expect(mid.getUint32(at(10) * 4), 0xFF0000FF, reason: 'rtl=$rtl flat');
      expect(mid.getUint8(at(40) * 4 + 3), 255, reason: 'rtl=$rtl back');
      expect(mid.getUint8(at(40) * 4 + 1), greaterThan(0x80),
          reason: 'rtl=$rtl back is mostly paper');
      expect(mid.getUint8(at(99) * 4 + 3), 0, reason: 'rtl=$rtl lifted');
    }
  });
}
