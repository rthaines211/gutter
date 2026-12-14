import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../services/app_logger.dart';
import '../services/curl_geometry.dart';

/// Loads `shaders/page_curl.frag` once. Null when it can't load; never throws.
class PageCurlShader {
  @visibleForTesting
  static bool debugForceNull = false;

  // The program, not a Future of it: a completed Future from another zone
  // (a previous widget test's fake clock) never delivers.
  static ui.FragmentProgram? _program;
  static bool _failed = false;

  static Future<ui.FragmentProgram?> load() async {
    if (debugForceNull || _failed) return null;
    // ponytail: two first calls at once both load; fromAsset caches anyway.
    final p = _program ??= await _load();
    _failed = p == null;
    return p;
  }

  static Future<ui.FragmentProgram?> _load() async {
    try {
      return await ui.FragmentProgram.fromAsset('shaders/page_curl.frag');
    } catch (e) {
      AppLogger.instanceOrNull?.reader(
        level: LogLevel.warn,
        message: 'page curl shader failed to load',
        context: {'error': e.toString()},
      );
      return null;
    }
  }
}

/// Paints [sheet] (the page being turned) curled at [progress] (0 = flat,
/// 1 = gone). Transparent where the sheet has lifted off. [shader] comes from
/// [PageCurlShader.load]; the caller owns it (one per curl) and disposes it.
class PageCurlPainter extends CustomPainter {
  PageCurlPainter({
    required this.shader,
    required this.sheet,
    required this.geometry,
    required this.progress,
    required this.dy,
    required this.paper,
  });

  final ui.FragmentShader shader;
  final ui.Image sheet;
  final CurlGeometry geometry;
  final double progress;
  final double dy;
  final Color paper;

  // The fold starts at the right edge for LTR forward and RTL back.
  bool get _startsRight =>
      (geometry.direction == CurlDirection.forward) != geometry.rtl;

  @override
  void paint(Canvas canvas, Size size) {
    assert(size == geometry.size, 'geometry must be built for the paint size');
    final p = progress.clamp(0.0, 1.0);
    final fold = geometry.foldPoint(p, dy: dy);
    // Tilt eases in from the flat start and out with the radius near the end,
    // so progress 0 is the plain sheet and 1 is nothing.
    // ponytail: 10 and 4 are feel constants; tune on device.
    final ease = math.min(1.0, math.min(10 * p, 4 * (1 - p)));
    final radius =
        geometry.size.width * curlRadiusFraction * math.min(1.0, 4 * (1 - p));
    // The shader mirrors x for a left-edge fold, which mirrors the tilt too,
    // so the angle goes in unchanged (foldAngle's sign comes from dy only).
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, fold.dx)
      ..setFloat(3, fold.dy)
      ..setFloat(4, geometry.foldAngle(p, dy: dy) * ease)
      ..setFloat(5, radius)
      ..setFloat(6, _startsRight ? 1 : -1)
      ..setFloat(7, paper.r)
      ..setFloat(8, paper.g)
      ..setFloat(9, paper.b)
      ..setImageSampler(0, sheet);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(PageCurlPainter old) =>
      old.progress != progress ||
      old.dy != dy ||
      old.sheet != sheet ||
      old.shader != shader ||
      old.paper != paper ||
      old.geometry.size != geometry.size ||
      old.geometry.rtl != geometry.rtl ||
      old.geometry.direction != geometry.direction;
}
