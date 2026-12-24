import 'package:flutter/material.dart';

/// The LCS mark, a comic house, drawn on `tools/make_lcs_icons.py`'s 120 grid.
/// Change both together.
class LcsMark extends StatelessWidget {
  final double size;
  final Color color;
  final Color door;
  const LcsMark({
    super.key,
    required this.size,
    this.color = const Color(0xFFF8F0DD),
    this.door = const Color(0xFF0A84FF),
  });

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(
            size: Size.square(size), painter: _HousePainter(color, door)),
      );
}

class _HousePainter extends CustomPainter {
  final Color color, door;
  const _HousePainter(this.color, this.door);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 120);
    Paint line(double width, [double opacity = 1]) => Paint()
      ..color = color.withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void comic(double x, double y, double w, double h, double r, Color c) =>
        canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
            Paint()..color = c);

    canvas.drawPath(
        Path()
          ..moveTo(18, 56)
          ..lineTo(60, 20)
          ..lineTo(102, 56),
        line(4.5));
    canvas.drawPath(
        Path()
          ..moveTo(28, 48)
          ..lineTo(28, 102)
          ..lineTo(92, 102)
          ..lineTo(92, 48),
        line(4.5));
    comic(36, 64, 9, 24, 1.5, color.withValues(alpha: 0.5));
    comic(75, 64, 9, 24, 1.5, color.withValues(alpha: 0.5));
    comic(49, 58, 22, 30, 2.2, door);
    canvas.drawLine(const Offset(36, 94), const Offset(84, 94), line(3, 0.35));
    canvas.drawCircle(const Offset(60, 42), 4, Paint()..color = color);
    canvas.drawPath(
        Path()
          ..moveTo(52, 34)
          ..arcToPoint(const Offset(68, 34), radius: const Radius.circular(11)),
        line(3, 0.5));
  }

  @override
  bool shouldRepaint(_HousePainter old) =>
      old.color != color || old.door != door;
}
