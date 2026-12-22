import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/services/curl_geometry.dart';

void main() {
  const size = Size(400, 600);
  test('LTR forward: leftward drag grows progress, clamped', () {
    final g = CurlGeometry(size: size, rtl: false, direction: CurlDirection.forward);
    expect(g.progressForDrag(0), 0);
    expect(g.progressForDrag(-200), closeTo(0.5, 1e-9));
    expect(g.progressForDrag(-1000), 1);
    expect(g.progressForDrag(100), 0);
  });
  test('RTL forward mirrors LTR forward', () {
    final g = CurlGeometry(size: size, rtl: true, direction: CurlDirection.forward);
    expect(g.progressForDrag(200), closeTo(0.5, 1e-9));
    expect(g.progressForDrag(-200), 0);
  });
  test('LTR back: rightward drag grows progress', () {
    final g = CurlGeometry(size: size, rtl: false, direction: CurlDirection.back);
    expect(g.progressForDrag(200), closeTo(0.5, 1e-9));
  });
  test('fold moves from leading edge to the far edge', () {
    final g = CurlGeometry(size: size, rtl: false, direction: CurlDirection.forward);
    expect(g.foldPoint(0).dx, 400);
    expect(g.foldPoint(1).dx, 0);
    expect(g.foldPoint(0.5, dy: 100).dy, 400);
    expect(g.foldAngle(0.5), 0);
    expect(g.foldAngle(0.5, dy: 300).abs(), lessThanOrEqualTo(0.35));
    final b = CurlGeometry(size: size, rtl: false, direction: CurlDirection.back);
    expect(b.foldPoint(0).dx, 0);
    expect(b.foldPoint(1).dx, 400);
  });
  test('completion: half way or a fling', () {
    final g = CurlGeometry(size: size, rtl: false, direction: CurlDirection.forward);
    expect(g.shouldComplete(0.49, 0), isFalse);
    expect(g.shouldComplete(0.5, 0), isTrue);
    expect(g.shouldComplete(0.1, -800), isTrue);
    expect(g.shouldComplete(0.6, 800), isFalse);
  });
}
