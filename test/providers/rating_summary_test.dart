import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/providers/rating_provider.dart';

void main() {
  test('summarizeRatings', () {
    final s = summarizeRatings(
      {'a1': 5, 'a2': 4, 'b1': 2, 'b2': 2, 'c1': 5, 'x': 3},
      {'a1': 'A', 'a2': 'A', 'b1': 'B', 'b2': 'B', 'c1': 'C'},
      {'A': 'Alpha', 'B': 'Beta', 'C': 'Gamma'},
    );
    expect(s.count, 6);
    expect(s.average, closeTo(3.5, 1e-9));
    expect(s.distribution, [0, 2, 1, 1, 2]);
    expect(s.topSeries.map((e) => (e.name, e.avg, e.n)).toList(),
        [('Alpha', 4.5, 2), ('Beta', 2.0, 2)]);
  });

  test('empty', () {
    final s = summarizeRatings({}, {}, {});
    expect(s.count, 0);
    expect(s.average, 0);
  });
}
