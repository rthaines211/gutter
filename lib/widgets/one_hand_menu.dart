import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/scheme.dart';
import '../providers/providers.dart';
import '../services/local_pages.dart';
import 'shimmer_box.dart';

/// One-handed reading's controls: a long press on the page (Thumb tap
/// layout) dims it and fans these buttons out beside the press point, on the
/// screen side of the thumb. Letting go does nothing: the finger that held
/// was down before this existed, so its release never reaches a button. A
/// button acts only on a deliberate tap, and a tap anywhere else closes it.
///
/// Pages swaps the buttons for a column of page thumbnails along the held
/// edge (the side the press was on): flick to scroll, tap one to jump.
class OneHandMenu extends StatefulWidget {
  const OneHandMenu({
    super.key,
    required this.anchor,
    required this.currentPage,
    required this.totalPages,
    required this.pageUrlBuilder,
    required this.accent,
    required this.onBack,
    required this.onSettings,
    required this.onClose,
    required this.onJump,
    required this.onDismiss,
    this.localPagesPath,
    this.panelsOn,
    this.onPanels,
  });

  /// Where the thumb pressed, in this widget's coordinates.
  final Offset anchor;
  final int currentPage;
  final int totalPages;
  final String Function(int page) pageUrlBuilder;
  final String? localPagesPath;
  final Color accent;

  /// Guided zoom's state, lit when on; null hides Panels (no panel data for
  /// this source, or scroll mode).
  final bool? panelsOn;
  final VoidCallback? onPanels;
  final VoidCallback onBack;
  final VoidCallback onSettings;
  final VoidCallback onClose;
  final ValueChanged<int> onJump;
  final VoidCallback onDismiss;

  /// Gap between the thumb and the nearest button, so the thumb never
  /// covers one.
  static const thumbGap = 44.0;
  static const buttonHeight = 44.0;
  static const buttonSpacing = 8.0;
  static const columnWidth = 96.0;
  static const pageExtent = 128.0;

  @override
  State<OneHandMenu> createState() => _OneHandMenuState();
}

class _OneHandMenuState extends State<OneHandMenu> {
  bool _pages = false;
  ScrollController? _column;

  @override
  void dispose() {
    _column?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    HapticFeedback.mediumImpact();
  }

  void _act(VoidCallback f) {
    HapticFeedback.selectionClick();
    f();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      // The press was on the right half: the thumb comes from the right edge.
      final rightSide = widget.anchor.dx >= size.width / 2;
      return Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const Key('oneHand.scrim'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onDismiss,
              child: const ColoredBox(color: Color(0x59000000)),
            ),
          ),
          if (_pages)
            _pageColumn(context, size, rightSide)
          else
            _buttons(context, size, rightSide),
        ],
      );
    });
  }

  Widget _buttons(BuildContext context, Size size, bool rightSide) {
    final items = <(Key, IconData, String, VoidCallback, bool)>[
      (const Key('oneHand.back'), Icons.undo_rounded, 'Back', widget.onBack, false),
      if (widget.panelsOn != null && widget.onPanels != null)
        (const Key('oneHand.panels'), Icons.grid_view_rounded, 'Panels', widget.onPanels!, widget.panelsOn!),
      (const Key('oneHand.pages'), Icons.photo_library_outlined, 'Pages', () => setState(() => _pages = true), false),
      (const Key('oneHand.settings'), Icons.text_fields_rounded, 'Settings', widget.onSettings, false),
      (const Key('oneHand.close'), Icons.close_rounded, 'Close', widget.onClose, false),
    ];
    final pad = MediaQuery.paddingOf(context);
    const step = OneHandMenu.buttonHeight + OneHandMenu.buttonSpacing;
    final height = items.length * step - OneHandMenu.buttonSpacing;
    final top = (widget.anchor.dy - height / 2)
        .clamp(pad.top + 12, math.max(pad.top + 12, size.height - pad.bottom - 12 - height))
        .toDouble();
    // Beside the thumb, toward the middle of the screen; never off it.
    final inset = rightSide
        ? size.width - widget.anchor.dx + OneHandMenu.thumbGap
        : widget.anchor.dx + OneHandMenu.thumbGap;
    final edge = math.max(12.0, math.min(inset, size.width - 180));
    final mid = (items.length - 1) / 2;
    return Positioned(
      top: top,
      right: rightSide ? edge : null,
      left: rightSide ? null : edge,
      child: Column(
        crossAxisAlignment: rightSide ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          for (final (i, (key, icon, label, onTap, lit)) in items.indexed) ...[
            if (i > 0) const SizedBox(height: OneHandMenu.buttonSpacing),
            Padding(
              // A gentle arc around the thumb: the middle buttons sit a
              // little farther out than the top and bottom ones.
              padding: EdgeInsets.only(
                right: rightSide ? 14 * (1 - (i - mid).abs() / math.max(mid, 1)) : 0,
                left: rightSide ? 0 : 14 * (1 - (i - mid).abs() / math.max(mid, 1)),
              ),
              child: _MenuButton(
                key: key,
                icon: icon,
                label: label,
                lit: lit,
                accent: widget.accent,
                onTap: () => _act(onTap),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _pageColumn(BuildContext context, Size size, bool rightSide) {
    final pad = MediaQuery.paddingOf(context);
    final top = pad.top + 16, bottom = pad.bottom + 16;
    final viewport = math.max(0.0, size.height - top - bottom - 16);
    // Open with the current page in the middle of the column.
    final offset = math.max(
        0.0, widget.currentPage * OneHandMenu.pageExtent - (viewport - OneHandMenu.pageExtent) / 2);
    final side = 12 + (rightSide ? pad.right : pad.left);
    return Positioned(
      key: const Key('oneHand.pageColumn'),
      top: top,
      bottom: bottom,
      right: rightSide ? side : null,
      left: rightSide ? null : side,
      width: OneHandMenu.columnWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.scheme.s1,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.scheme.hairStrong, width: 0.5),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: ListView.builder(
            controller: _column ??= ScrollController(initialScrollOffset: offset),
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemExtent: OneHandMenu.pageExtent,
            itemCount: widget.totalPages,
            itemBuilder: (context, page) => _pageTile(context, page),
          ),
        ),
      ),
    );
  }

  Widget _pageTile(BuildContext context, int page) {
    final current = page == widget.currentPage;
    final dir = widget.localPagesPath;
    final file = dir == null ? null : localPageFile(dir, page);
    final cacheWidth = (72 * MediaQuery.devicePixelRatioOf(context)).round();
    final url = widget.pageUrlBuilder(page);
    return Semantics(
      button: true,
      selected: current,
      label: 'Page ${page + 1}',
      child: GestureDetector(
        key: Key('oneHand.page.$page'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _act(() => widget.onJump(page)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 100,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: current ? widget.accent : context.scheme.hairStrong,
                  width: current ? 2.5 : 0.5,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: file != null
                    ? Image.file(file,
                        fit: BoxFit.cover,
                        cacheWidth: cacheWidth,
                        errorBuilder: (_, _, _) => ColoredBox(color: context.scheme.s2))
                    : CachedNetworkImage(
                        imageUrl: url,
                        httpHeaders: imageHeadersOf(context, url),
                        fit: BoxFit.cover,
                        // Thumb size: full pages would evict the reader's own.
                        memCacheWidth: cacheWidth,
                        placeholder: (_, _) => const ShimmerBox(
                            width: double.infinity, height: double.infinity, radius: 3),
                        errorWidget: (_, _, _) => ColoredBox(color: context.scheme.s2),
                      ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${page + 1}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                color: current ? widget.accent : context.scheme.t2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuButton extends StatelessWidget {
  const _MenuButton({
    super.key,
    required this.icon,
    required this.label,
    required this.lit,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool lit;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = lit ? accent : context.scheme.tx;
    return Semantics(
      button: true,
      toggled: label == 'Panels' ? lit : null,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: OneHandMenu.buttonHeight,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: context.scheme.s1,
            borderRadius: BorderRadius.circular(OneHandMenu.buttonHeight / 2),
            border: Border.all(
              color: lit ? accent : context.scheme.hairStrong,
              width: lit ? 1.5 : 0.5,
            ),
            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 2))],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 8),
              Text(label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
