import 'dart:ui';

enum CurlDirection { forward, back }

/// Cylinder radius as a share of page width (tune on device).
const curlRadiusFraction = 0.08;

/// Fling speed (px/s) that decides a turn regardless of progress.
const curlFlingVelocity = 700.0;

const _maxAngle = 0.35;

class CurlGeometry {
  const CurlGeometry({
    required this.size,
    required this.rtl,
    required this.direction,
  });

  final Size size;
  final bool rtl;
  final CurlDirection direction;

  // The fold starts at the right edge (LTR forward, RTL back) or the left.
  bool get _startsRight => (direction == CurlDirection.forward) != rtl;

  /// Drag sign that grows progress: -1 (leftward) when starting at the right.
  double get _sign => _startsRight ? -1 : 1;

  double progressForDrag(double dragDx) =>
      (_sign * dragDx / size.width).clamp(0.0, 1.0);

  Offset foldPoint(double progress, {double dy = 0}) {
    final p = progress.clamp(0.0, 1.0);
    final x = size.width * (_startsRight ? 1 - p : p);
    return Offset(x, (size.height / 2 + dy).clamp(0.0, size.height));
  }

  double foldAngle(double progress, {double dy = 0}) =>
      (dy / size.height * 2 * _maxAngle).clamp(-_maxAngle, _maxAngle);

  bool shouldComplete(double progress, double velocityPxPerS) {
    final v = _sign * velocityPxPerS;
    if (v >= curlFlingVelocity) return true;
    if (v <= -curlFlingVelocity) return false;
    return progress >= 0.5;
  }
}
