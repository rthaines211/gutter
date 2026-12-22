import 'dart:ui' show Size;

import 'spread_detector.dart';

/// Groups pages into reading units of 1-2 page indices: the cover alone, a
/// landscape page alone, the rest paired in order. A portrait page that would
/// pair across a landscape page stays alone. Unknown sizes count as portrait.
List<List<int>> pairPages(List<Size?> sizes) {
  bool wide(int i) {
    final s = sizes[i];
    return s != null && isSpread(s.width.round(), s.height.round());
  }

  final units = <List<int>>[];
  var i = 0;
  while (i < sizes.length) {
    if (i == 0 || wide(i) || i + 1 >= sizes.length || wide(i + 1)) {
      units.add([i]);
      i++;
    } else {
      units.add([i, i + 1]);
      i += 2;
    }
  }
  return units;
}

/// Index of the unit holding [page] (0 when none does).
int unitOf(List<List<int>> units, int page) {
  final i = units.indexWhere((u) => u.contains(page));
  return i < 0 ? 0 : i;
}
