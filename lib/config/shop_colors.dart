import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/accent_provider.dart';
import 'app_theme.dart';
import 'scheme.dart';

/// Colours of the Mac app's comic-shop look: an ink sidebar, a paper page, the
/// server's hanging sign and wooden shelves. Only LCS uses them; the page's own
/// background is `Scheme.bg` in both themes. See
/// `docs/superpowers/specs/2026-12-23-lcs-comic-shop-design.md`.
@immutable
class ShopColors {
  /// The sidebar, ink in both themes, and what sits on it.
  final Color side;
  static const onSide = Color(0xFFF8F0DD);
  static const onSideDim = Color(0xFFC9BFB2);
  final Color sideSelected;

  /// The accent on the ink sidebar.
  final Color sideAccent;

  final Color bg, card, tx, t2, hair, well;
  final Color button, buttonBorder, field;

  /// Shelf edge labels and the shelf itself.
  final Color strip, stripBorder, plank, plankEdge;

  /// The open sign, a selected Settings tab and primary buttons in light. The
  /// closed sign is ink.
  final Color sign, closedSign;
  static const onSign = Color(0xFFFFF8E8);

  /// Second line on a sign, over [sign] or [closedSign].
  static const onSignDim = Color(0xFFDCE9F8);

  /// The accent as text, a bar or a button on [card], and what goes on it.
  final Color accent, onAccent;

  const ShopColors._({
    required this.side,
    required this.sideSelected,
    required this.sideAccent,
    required this.bg,
    required this.card,
    required this.tx,
    required this.t2,
    required this.hair,
    required this.well,
    required this.button,
    required this.buttonBorder,
    required this.field,
    required this.strip,
    required this.stripBorder,
    required this.plank,
    required this.plankEdge,
    required this.sign,
    required this.closedSign,
    required this.accent,
    required this.onAccent,
  });

  factory ShopColors.of(Scheme scheme, Color accent) {
    final sideAccent = _readable(accent, onDark: const Color(0xFF3A3243), min: 5);
    if (scheme.dark) {
      const card = Color(0xFF2A2530);
      final lit = _readable(accent, onDark: card, min: 6.5);
      return ShopColors._(
        side: const Color(0xFF100D14),
        sideSelected: const Color(0xFF2E2735),
        sideAccent: sideAccent,
        bg: scheme.bg,
        card: card,
        tx: const Color(0xFFF4ECDC),
        t2: const Color(0xFFC6BCAE),
        hair: const Color(0xFF3C3543),
        well: const Color(0xFF322C38),
        button: const Color(0xFF3B3543),
        buttonBorder: const Color(0xFF524A5C),
        field: card,
        strip: const Color(0xFF322C38),
        stripBorder: const Color(0xFF463E4F),
        plank: const Color(0xFF6E5233),
        plankEdge: const Color(0xFF4C3820),
        sign: _board(accent, min: 7.4),
        closedSign: const Color(0xFF3B3543),
        accent: lit,
        onAccent: Scheme.onAccent(lit),
      );
    }
    final board = _board(accent, min: 5.7);
    return ShopColors._(
      side: const Color(0xFF1B1720),
      sideSelected: const Color(0xFF3A3243),
      sideAccent: sideAccent,
      bg: scheme.bg,
      card: const Color(0xFFFAF3E2),
      tx: const Color(0xFF2A2116),
      t2: const Color(0xFF584C39),
      hair: const Color(0xFFD6C8A6),
      well: const Color(0xFFDFD2B3),
      button: const Color(0xFFFFFBF0),
      buttonBorder: const Color(0xFFC6B690),
      field: const Color(0xFFFFFBF0),
      strip: const Color(0xFFFFFBF0),
      stripBorder: const Color(0xFFD6C8A6),
      plank: const Color(0xFFC9A66B),
      plankEdge: const Color(0xFFA98549),
      sign: board,
      closedSign: const Color(0xFF3A3243),
      accent: board,
      onAccent: Colors.white,
    );
  }

  static ShopColors watch(WidgetRef ref, BuildContext context) => ShopColors.of(
      context.scheme, ref.watch(accentProvider).value ?? AppTheme.accent);

  /// [accent] darkened until cream lettering reads on it at [min]:1.
  static Color _board(Color accent, {required double min}) => _walk(
      accent, -0.01, (c) => Scheme.contrast(onSign, c) >= min);

  /// [accent] lightened until it reads on [onDark] at [min]:1.
  static Color _readable(Color accent,
          {required Color onDark, required double min}) =>
      _walk(accent, 0.01, (c) => Scheme.contrast(c, onDark) >= min);

  static Color _walk(Color from, double step, bool Function(Color) ok) {
    var c = HSLColor.fromColor(from);
    while (!ok(c.toColor()) && c.lightness > 0 && c.lightness < 1) {
      c = c.withLightness((c.lightness + step).clamp(0.0, 1.0));
    }
    return c.toColor();
  }
}
