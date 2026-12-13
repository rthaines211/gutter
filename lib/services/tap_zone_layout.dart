import 'dart:ui';

/// A tap on the reader maps to one of these actions. `left`/`right` are
/// PHYSICAL screen regions; the reader flips them for RTL downstream.
/// `back`/`forward` are LOGICAL and never flipped (one-handed thumb layout).
enum TapAction { left, right, back, forward, menu }

/// Explicit non-menu regions per layout, in normalized (0..1) coordinates.
/// `menu` is the implicit fallback for any point not inside a listed region,
/// so every layout is total. `disabled` lists nothing → menu everywhere.
const Map<String, List<(Rect, TapAction)>> _layouts = {
  'standard': [
    (Rect.fromLTRB(0, 0, 1 / 3, 1), TapAction.left),
    (Rect.fromLTRB(2 / 3, 0, 1, 1), TapAction.right),
  ],
  // Prev = left quarter, menu = center band (covers the middle so a
  // center tap opens the toolbar), next = the wider right portion.
  'edge': [
    (Rect.fromLTRB(0, 0, 0.25, 1), TapAction.left),
    (Rect.fromLTRB(0.25, 0, 0.55, 1), TapAction.menu),
    (Rect.fromLTRB(0.55, 0, 1, 1), TapAction.right),
  ],
  // 'thumb' is built per hand and form factor: see [_thumb].
  'disabled': [],
};

/// One-handed, held by the right hand (the left hand mirrors it). The
/// forward zone is a tall strip along the held edge, where the thumb rests;
/// a small back zone sits at its top. Reading direction never flips them.
///
/// iPad: the thumb reaches in from the side, so the strip is narrow and runs
/// the full height. Phone: the thumb sweeps the lower half from the held
/// side, so the strip is wider and starts below the top third.
List<(Rect, TapAction)> _thumb({required bool leftHand, required bool compact}) {
  final regions = compact
      ? const [
          (Rect.fromLTRB(0.45, 0.3, 1, 0.5), TapAction.back),
          (Rect.fromLTRB(0.45, 0.5, 1, 1), TapAction.forward),
        ]
      : const [
          (Rect.fromLTRB(0.72, 0, 1, 0.2), TapAction.back),
          (Rect.fromLTRB(0.72, 0.2, 1, 1), TapAction.forward),
        ];
  if (!leftHand) return regions;
  return [
    for (final (r, a) in regions) (Rect.fromLTRB(1 - r.right, r.top, 1 - r.left, r.bottom), a),
  ];
}

/// The regions [actionAt] checks for [layout], in order. [leftHand] and
/// [compact] (phone-sized) shape the 'thumb' layout only. Unknown layouts
/// fall back to `standard`.
List<(Rect, TapAction)> layoutRegions(
  String layout, {
  bool leftHand = false,
  bool compact = false,
}) {
  if (layout == 'thumb') return _thumb(leftHand: leftHand, compact: compact);
  return _layouts[layout] ?? _layouts['standard']!;
}

/// Resolves a normalized tap position to its action for [layout].
TapAction actionAt(
  String layout,
  Offset normalized, {
  bool leftHand = false,
  bool compact = false,
}) {
  for (final (rect, action) in layoutRegions(layout, leftHand: leftHand, compact: compact)) {
    if (rect.contains(normalized)) return action;
  }
  return TapAction.menu;
}
