import 'dart:math';

/// Finder-style row selection by index: click selects one, ⌘-click
/// ([toggle]) flips one, ⇧-click ([extend]) selects from the anchor, replacing
/// the range the previous ⇧-click made.
class TableSelection {
  final _selected = <int>{};
  int? _anchor;
  Set<int> _range = {};

  Set<int> get selected => Set.unmodifiable(_selected);

  void click(int i) {
    _selected
      ..clear()
      ..add(i);
    _anchor = i;
    _range = {};
  }

  void toggle(int i) {
    if (!_selected.remove(i)) _selected.add(i);
    _anchor = i;
    _range = {};
  }

  void extend(int i) {
    final a = _anchor ??= i;
    _selected.removeAll(_range);
    // Only rows this ⇧-click adds, so the next one keeps ⌘-clicked rows.
    _range = {
      for (var k = min(a, i); k <= max(a, i); k++)
        if (!_selected.contains(k)) k
    };
    _selected.addAll(_range);
  }

  void all(int count) {
    _selected
      ..clear()
      ..addAll(List.generate(count, (k) => k));
    _range = {};
  }

  void clear() {
    _selected.clear();
    _anchor = null;
    _range = {};
  }
}
