import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/services/table_selection.dart';

void main() {
  test('click selects one', () {
    final s = TableSelection()
      ..click(1)
      ..click(3);
    expect(s.selected, {3});
  });

  test('toggle adds and removes', () {
    final s = TableSelection()
      ..click(1)
      ..toggle(4);
    expect(s.selected, {1, 4});
    s.toggle(1);
    expect(s.selected, {4});
  });

  test('extend selects range from anchor', () {
    final s = TableSelection()
      ..click(2)
      ..extend(5);
    expect(s.selected, {2, 3, 4, 5});
    s.extend(0);
    expect(s.selected, {0, 1, 2});
  });

  test('extend keeps toggled rows outside the range', () {
    final s = TableSelection()
      ..click(0)
      ..toggle(6)
      ..extend(8);
    expect(s.selected, {0, 6, 7, 8});
  });

  test('a cmd-clicked row inside a range survives the next extend', () {
    final s = TableSelection()
      ..click(0)
      ..toggle(3)
      ..click(0); // anchor back at 0, selection {0}
    s
      ..toggle(4)
      ..extend(6); // anchor 4: {0, 4, 5, 6}
    s.toggle(2); // anchor 2: {0, 2, 4, 5, 6}
    s.extend(3);
    expect(s.selected, {0, 2, 3, 4, 5, 6});
    s.extend(2);
    expect(s.selected, {0, 2, 4, 5, 6});
  });

  test('all selects count', () {
    final s = TableSelection()..all(4);
    expect(s.selected, {0, 1, 2, 3});
    s.clear();
    expect(s.selected, isEmpty);
  });
}
