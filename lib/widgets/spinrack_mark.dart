import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The SpinRack mark: a wire spinner rack seen from the front, three curved
/// shelves around a pole, with the accent comic facing out on the middle shelf.
///
/// Drawn rather than shipped as a raster so it stays crisp at any size and
/// picks up the live accent colour. The same geometry generates the iOS and
/// Android app icons (`assets/brand/spinrack-mark.svg`,
/// `tool/make_spinrack_icons.py`), so the two never drift.
///
/// Geometry is authored on a 120×120 grid and scaled to [size].
class SpinRackMark extends StatelessWidget {
  /// Edge length of the (square) mark.
  final double size;

  /// Colour of the comic facing out on the middle shelf. Defaults to the app
  /// accent at the call site.
  final Color accent;

  /// Colour of the rack (pole, shelves, base) and the other comics.
  final Color rackColor;

  /// Tile background. Null draws the mark with no ground, for placing on an
  /// existing surface.
  final Color? background;

  /// Corner radius of the tile. Ignored when [background] is null.
  final double radius;

  const SpinRackMark({
    super.key,
    required this.size,
    required this.accent,
    this.rackColor = const Color(0xFFF8F0DD),
    this.background,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    final mark = CustomPaint(
      size: Size(size, size),
      painter: SpinRackPainter(accent: accent, rack: rackColor),
    );
    if (background == null) return SizedBox.square(dimension: size, child: mark);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: mark,
    );
  }
}

/// Paints the SpinRack mark, optionally part-built and turned, so the start-up
/// animation and the static mark share one drawing and end on the same frame.
///
/// With the defaults (everything built, [spin] 0) it paints the app icon.
class SpinRackPainter extends CustomPainter {
  final Color accent;
  final Color rack;

  /// How far the rack has turned, in whole turns. 0 (or any whole number) is
  /// the resting pose, with the accent comic facing out.
  final double spin;

  /// Pole and base, 0 (none) to 1 (drawn).
  final double pole;

  /// Each shelf, top to bottom, 0 (closed) to 1 (open).
  final List<double> shelves;

  /// Opacity of the comics, 0 to 1.
  final double comics;

  /// Real covers to put on the rack in place of the drawn comics, most
  /// relevant first: the first faces out on the middle shelf, then the front
  /// of the other shelves, then outwards round the rack ([coverSlots]). Slots
  /// past the end keep their drawn comic. Empty paints the plain mark.
  final List<ui.Image> covers;

  /// How far the covers have faded in over the drawn comics, 0 to 1.
  final double coverFade;

  const SpinRackPainter({
    required this.accent,
    required this.rack,
    this.spin = 0,
    this.pole = 1,
    this.shelves = const [1, 1, 1],
    this.comics = 1,
    this.covers = const [],
    this.coverFade = 1,
  });

  /// The order covers fill the rack, as (shelf, slot): the middle shelf's
  /// front slot (where the accent comic sits), the other shelves' front slots,
  /// then each ring of slots outwards from the front, alternating sides, so
  /// the first covers are the ones facing out when the rack stops.
  static final List<(int, int)> coverSlots = [
    for (final slot in const [0, 1, 9, 2, 8, 3, 7, 4, 6, 5])
      for (final shelf in const [accentShelf, 0, 2]) (shelf, slot),
  ];

  /// Aspect (width / height) of a comic facing out.
  static const _frontAspect = 20 / 27;

  /// The grid the geometry is authored on.
  static const grid = 120.0;

  /// Comics per shelf, evenly spaced round the pole. The resting pose shows
  /// five on each shelf: the front one, two half-turned, two nearly edge-on.
  static const perShelf = 10;

  /// How far down each shelf sits from the top one.
  static const shelfOffsets = [0.0, 29.0, 58.0];

  /// Which shelf holds the accent comic (in its front slot).
  static const accentShelf = 1;

  // A comic's look by how far round the rack it faces, in degrees from the
  // front. The 0°, 36° and 72° rows are the resting pose exactly; past 90° a
  // comic is behind the rack and not drawn. Linear in between.
  static const _keys = [0.0, 36.0, 72.0, 90.0];
  static const _offset = [0.0, 18.5, 29.975, 33.0];
  static const _width = [20.0, 9.0, 4.95, 1.0];
  static const _height = [27.0, 24.0, 22.0, 21.0];
  static const _top = [12.0, 14.0, 16.0, 16.5];
  static const _alpha = [1.0, 0.5, 0.22, 0.0];
  static const _radius = [2.0, 1.5, 1.5, 1.0];

  static double _lerpKeys(List<double> values, double deg) {
    for (var i = 1; i < _keys.length; i++) {
      if (deg <= _keys[i]) {
        final t = (deg - _keys[i - 1]) / (_keys[i] - _keys[i - 1]);
        return values[i - 1] + (values[i] - values[i - 1]) * t;
      }
    }
    return values.last;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / grid;
    final coverAt = <(int, int), ui.Image>{
      for (var i = 0; i < covers.length && i < coverSlots.length; i++)
        coverSlots[i]: covers[i],
    };
    final wire = Paint()
      ..color = rack
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Pole, grown up from the base, then the ball on top.
    if (pole > 0) {
      canvas.drawLine(
        Offset(60 * k, 104 * k),
        Offset(60 * k, (104 - 98 * pole) * k),
        wire..strokeWidth = 4.5 * k,
      );
      if (pole >= 1) {
        canvas.drawCircle(Offset(60 * k, 6 * k), 3.5 * k, Paint()..color = rack);
      }
    }

    for (var s = 0; s < shelfOffsets.length; s++) {
      final dy = shelfOffsets[s];
      final open = shelves[s];

      // Where each comic on this shelf faces, nearest the back first so the
      // front ones overlap them.
      final faces = <({int slot, double deg})>[];
      for (var slot = 0; slot < perShelf; slot++) {
        var deg = (slot * 360 / perShelf + spin * 360) % 360;
        if (deg > 180) deg -= 360;
        if (deg.abs() < 90) faces.add((slot: slot, deg: deg));
      }
      faces.sort((a, b) => b.deg.abs().compareTo(a.deg.abs()));

      void comic(({int slot, double deg}) f) {
        final a = f.deg.abs();
        final alpha = _lerpKeys(_alpha, a) * comics;
        if (alpha <= 0) return;
        final w = _lerpKeys(_width, a);
        final cx = 60 + _lerpKeys(_offset, a) * (f.deg < 0 ? -1 : 1);
        final isAccent = s == accentShelf && f.slot == 0;
        final box = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            (cx - w / 2) * k,
            (_lerpKeys(_top, a) + dy) * k,
            w * k,
            _lerpKeys(_height, a) * k,
          ),
          Radius.circular(_lerpKeys(_radius, a) * k),
        );
        final cover = coverAt[(s, f.slot)];
        final fade = cover == null ? 0.0 : coverFade.clamp(0.0, 1.0);
        if (fade < 1) {
          canvas.drawRRect(
            box,
            Paint()
              ..color = (isAccent ? accent : rack)
                  .withValues(alpha: alpha * (1 - fade)),
          );
        }
        if (cover != null && fade > 0) _drawCover(canvas, box, cover, alpha * fade);
      }

      // The far half of the shelf sits behind every comic but the one
      // facing out; the near half sits in front of them all.
      final shelfRect = Rect.fromCenter(
        center: Offset(60 * k, (32.98 + dy) * k),
        width: 72 * open * k,
        height: 10 * k,
      );
      for (final f in faces.where((f) => f.deg.abs() >= 18)) {
        comic(f);
      }
      if (open > 0) {
        canvas.drawArc(shelfRect, math.pi, math.pi, false,
            wire
              ..strokeWidth = 3 * k
              ..color = rack.withValues(alpha: 0.35 * open.clamp(0.0, 1.0)));
      }
      for (final f in faces.where((f) => f.deg.abs() < 18)) {
        comic(f);
      }
      if (open > 0) {
        canvas.drawArc(shelfRect, 0, math.pi, false,
            wire
              ..strokeWidth = 3 * k
              ..color = rack.withValues(alpha: open.clamp(0.0, 1.0)));
      }
    }

    // Base, grown out from the pole.
    if (pole > 0) {
      canvas.drawLine(
        Offset((60 - 18 * pole) * k, 104 * k),
        Offset((60 + 18 * pole) * k, 104 * k),
        wire
          ..strokeWidth = 6 * k
          ..color = rack,
      );
    }
  }

  /// Paints [cover] into a comic's box. The cover is cropped to a front-facing
  /// comic's shape (top kept, where the title is) and squeezed into narrower
  /// boxes, so a turned comic reads as a cover seen at an angle.
  static void _drawCover(Canvas canvas, RRect box, ui.Image cover, double alpha) {
    final iw = cover.width.toDouble();
    final ih = cover.height.toDouble();
    final Rect src;
    if (iw / ih > _frontAspect) {
      final w = ih * _frontAspect;
      src = Rect.fromLTWH((iw - w) / 2, 0, w, ih);
    } else {
      src = Rect.fromLTWH(0, 0, iw, iw / _frontAspect);
    }
    canvas.save();
    canvas.clipRRect(box);
    canvas.drawImageRect(
      cover,
      src,
      box.outerRect,
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, alpha)
        ..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(SpinRackPainter old) =>
      old.accent != accent ||
      old.rack != rack ||
      old.spin != spin ||
      old.pole != pole ||
      old.comics != comics ||
      old.coverFade != coverFade ||
      !identical(old.covers, covers) ||
      !_sameList(old.shelves, shelves);

  static bool _sameList(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
