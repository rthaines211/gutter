import 'dart:async';

import 'package:flutter/material.dart';

import '../config/scheme.dart';

/// A drawn picture of guided zoom for the Pro sheet: a page whose frame
/// steps panel by panel, and the screen showing that panel big. Still when
/// the system asks for reduced motion.
class GuidedZoomPreview extends StatefulWidget {
  final Color accent;
  const GuidedZoomPreview({super.key, required this.accent});

  @override
  State<GuidedZoomPreview> createState() => _GuidedZoomPreviewState();
}

/// The page's panels, in reading order, as fractions of the page.
const _panels = [
  Rect.fromLTWH(0.07, 0.05, 0.86, 0.27),
  Rect.fromLTWH(0.07, 0.36, 0.41, 0.28),
  Rect.fromLTWH(0.52, 0.36, 0.41, 0.28),
  Rect.fromLTWH(0.07, 0.68, 0.86, 0.27),
];

const _pageSize = Size(92, 132);
const _screenSize = Size(150, 104);

class _GuidedZoomPreviewState extends State<GuidedZoomPreview> {
  int _step = 0;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(const Duration(milliseconds: 1600), (_) {
        if (mounted) setState(() => _step = (_step + 1) % _panels.length);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final panel = _panels[_step];
    const motion = Duration(milliseconds: 350);
    return Semantics(
      label: 'Guided zoom: the reader steps through a page panel by panel.',
      child: ExcludeSemantics(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // The page, with the current panel framed.
            Container(
              width: _pageSize.width,
              height: _pageSize.height,
              decoration: BoxDecoration(
                color: scheme.s3,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Stack(
                children: [
                  for (var i = 0; i < _panels.length; i++)
                    Positioned.fromRect(
                      rect: _scale(_panels[i], _pageSize),
                      child: AnimatedOpacity(
                        duration: motion,
                        opacity: i == _step ? 1 : 0.35,
                        child: _PanelArt(index: i, accent: widget.accent),
                      ),
                    ),
                  AnimatedPositioned.fromRect(
                    duration: motion,
                    curve: Curves.easeInOut,
                    rect: _scale(panel, _pageSize).inflate(2),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: widget.accent, width: 2),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Icon(Icons.arrow_forward_rounded, color: scheme.t3),
            ),
            // The screen: the current panel, as big as it fits.
            Container(
              width: _screenSize.width,
              height: _screenSize.height,
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: scheme.bg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.hairStrong, width: 2),
              ),
              child: Center(
                child: AnimatedSwitcher(
                  duration: motion,
                  child: AspectRatio(
                    key: ValueKey(_step),
                    aspectRatio: (panel.width * _pageSize.width) /
                        (panel.height * _pageSize.height),
                    child: _PanelArt(index: _step, accent: widget.accent),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Rect _scale(Rect r, Size s) =>
      Rect.fromLTWH(r.left * s.width, r.top * s.height, r.width * s.width,
          r.height * s.height);
}

/// One panel's drawing: a sky, a figure, and a balloon in some.
class _PanelArt extends StatelessWidget {
  final int index;
  final Color accent;
  const _PanelArt({required this.index, required this.accent});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: CustomPaint(
          painter: _PanelPainter(index, accent, context.scheme),
          child: const SizedBox.expand(),
        ),
      );
}

class _PanelPainter extends CustomPainter {
  final int index;
  final Color accent;
  final Scheme scheme;
  _PanelPainter(this.index, this.accent, this.scheme);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final sky = Color.lerp(scheme.s1, accent, 0.12 + 0.08 * index)!;
    canvas.drawRect(Offset.zero & size, Paint()..color = sky);
    // Ground.
    canvas.drawRect(Rect.fromLTWH(0, h * 0.78, w, h * 0.22),
        Paint()..color = Color.lerp(scheme.s2, accent, 0.25)!);
    // A figure: head and body, placed differently per panel.
    final x = w * const [0.3, 0.5, 0.45, 0.7][index];
    final r = h * 0.11;
    final ink = Paint()..color = scheme.t2;
    canvas.drawCircle(Offset(x, h * 0.42), r, ink);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: Offset(x, h * 0.66), width: r * 2.2, height: h * 0.26),
            Radius.circular(r * 0.6)),
        ink);
    // A balloon in panels 1 and 4.
    if (index == 0 || index == 3) {
      final balloon = Rect.fromLTWH(
          index == 0 ? w * 0.5 : w * 0.12, h * 0.1, w * 0.34, h * 0.24);
      canvas.drawOval(balloon, Paint()..color = Colors.white.withValues(alpha: 0.92));
    }
  }

  @override
  bool shouldRepaint(_PanelPainter old) =>
      old.index != index || old.accent != accent || old.scheme != scheme;
}
