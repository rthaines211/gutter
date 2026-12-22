import 'dart:ui';

import 'package:comic_reader_app/services/spread_pairing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const p = Size(650, 1000);
  const l = Size(1300, 1000);

  test('cover alone then pairs', () {
    expect(pairPages([p, p, p, p, p]), [[0], [1, 2], [3, 4]]);
  });
  test('spread alone', () {
    expect(pairPages([p, p, p, l, p, p]), [[0], [1, 2], [3], [4, 5]]);
  });
  test('portrait page before a spread stays alone', () {
    expect(pairPages([p, p, l, p]), [[0], [1], [2], [3]]);
  });
  test('unknown sizes count as portrait', () {
    expect(pairPages([null, null, null]), [[0], [1, 2]]);
  });
  test('odd tail, empty, unitOf', () {
    expect(pairPages([p, p, p, p]), [[0], [1, 2], [3]]);
    expect(pairPages([]), <List<int>>[]);
    expect(unitOf([[0], [1, 2], [3]], 2), 1);
  });
}
