import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/shop_colors.dart';
import '../providers/providers.dart';
import '../services/mirror/cover_syncer.dart';

/// A heading in the wordmark's face, on the Mac's pages and cards.
class ShopHeading extends ConsumerWidget {
  final String text;
  final double size;
  const ShopHeading(this.text, {super.key, this.size = 17});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
        header: true,
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'Sora',
            fontSize: size,
            fontWeight: FontWeight.w600,
            height: 1.15,
            color: ShopColors.watch(ref, context).tx,
          ),
        ),
      );
}

/// A paper card on the page.
class ShopCard extends ConsumerWidget {
  final Widget child;
  final EdgeInsets padding;
  const ShopCard(
      {super.key, required this.child, this.padding = const EdgeInsets.all(18)});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    // Material, so buttons inside show their hover above it.
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c.hair),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// A small Mac-sized button; [primary] fills it with the accent. A null
/// [onPressed] dims it.
class ShopButton extends ConsumerWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final double height;
  const ShopButton(this.label,
      {super.key, required this.onPressed, this.primary = false, this.height = 28});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    return ShopBareButton(
      label: label,
      onPressed: onPressed,
      height: height,
      fill: primary ? c.accent : c.button,
      ink: primary ? c.onAccent : c.tx,
      border: primary ? null : c.buttonBorder,
      focus: primary ? c.tx : c.accent,
    );
  }
}

/// [ShopButton]'s shape in given colours, for one on a sign.
class ShopBareButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final double height, borderWidth;
  final Color fill, ink, focus;
  final Color? border;
  const ShopBareButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.fill,
    required this.ink,
    required this.focus,
    this.border,
    this.height = 28,
    this.borderWidth = 1,
  });

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: TextButton(
          onPressed: onPressed,
          style: ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size(0, height)),
            maximumSize: WidgetStatePropertyAll(Size(double.infinity, height)),
            padding:
                const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: WidgetStatePropertyAll(fill),
            foregroundColor: WidgetStatePropertyAll(ink),
            overlayColor: WidgetStatePropertyAll(ink.withValues(alpha: 0.08)),
            textStyle: WidgetStatePropertyAll(Theme.of(context)
                .textTheme
                .labelLarge!
                .copyWith(
                    fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0)),
            shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(height >= 30 ? 8 : 7))),
            side: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.focused)
                    ? BorderSide(color: focus, width: 2)
                    : border == null
                        ? BorderSide.none
                        : BorderSide(color: border!, width: borderWidth)),
          ),
          child: Text(label, maxLines: 1, softWrap: false),
        ),
      );
}

/// One line of a [ShopPopup] or [showShopMenu].
class ShopMenuItem<T> {
  final T value;
  final String label;

  /// A rule above it.
  final bool divided;
  const ShopMenuItem(this.value, this.label, {this.divided = false});
}

/// A pop-up button: shows [label] and lists [items], [checked] ones ticked.
class ShopPopup<T> extends ConsumerWidget {
  final String label;

  /// What it sets, for VoiceOver ("Sort by").
  final String semanticLabel;
  final List<ShopMenuItem<T>> items;
  final Set<T> checked;
  final ValueChanged<T> onSelected;
  const ShopPopup({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.items,
    required this.checked,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    return MenuAnchor(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.button),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 5)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: c.buttonBorder))),
      ),
      menuChildren: [
        for (final i in items) ...[
          if (i.divided) Divider(height: 9, thickness: 1, color: c.hair),
          MenuItemButton(
            onPressed: () => onSelected(i.value),
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(150, 26)),
              padding: const WidgetStatePropertyAll(
                  EdgeInsets.only(left: 8, right: 16)),
              foregroundColor: WidgetStatePropertyAll(c.tx),
              textStyle: WidgetStatePropertyAll(Theme.of(context)
                  .textTheme
                  .labelLarge!
                  .copyWith(
                      fontSize: 13, fontWeight: FontWeight.w400, letterSpacing: 0)),
            ),
            leadingIcon: SizedBox(
              width: 16,
              child: checked.contains(i.value)
                  ? Icon(Icons.check_rounded, size: 15, color: c.tx)
                  : null,
            ),
            child: Semantics(
                selected: checked.contains(i.value), child: Text(i.label)),
          ),
        ],
      ],
      builder: (context, menu, _) => Semantics(
        button: true,
        label: semanticLabel,
        value: label,
        excludeSemantics: true,
        onTap: () => menu.isOpen ? menu.close() : menu.open(),
        child: Material(
          color: c.button,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(7),
            side: BorderSide(color: c.buttonBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            focusColor: c.accent.withValues(alpha: 0.25),
            onTap: () => menu.isOpen ? menu.close() : menu.open(),
            child: SizedBox(
              height: 28,
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 7),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: TextStyle(fontSize: 13, color: c.tx)),
                  const SizedBox(width: 8),
                  Icon(Icons.unfold_more_rounded, size: 15, color: c.t2),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A right-click menu at [at] (global); null when dismissed.
Future<T?> showShopMenu<T>(
    BuildContext context, Offset at, List<ShopMenuItem<T>> items) {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  return showMenu<T>(
    context: context,
    position:
        RelativeRect.fromRect(at & Size.zero, Offset.zero & overlay.size),
    items: [
      for (final i in items) ...[
        if (i.divided) const PopupMenuDivider(height: 9),
        PopupMenuItem(
          value: i.value,
          height: 30,
          child: Text(i.label, style: const TextStyle(fontSize: 13)),
        ),
      ],
    ],
  );
}

/// How many covers about [target] wide fit side by side in [width], and the
/// width that makes them fill it.
({int count, double cover}) shelfFit(double width,
    {double target = 118, double gap = 22}) {
  final count = ((width + gap) / (target + gap)).floor().clamp(1, 1000);
  final fill = (width - (count - 1) * gap) / count;
  return (count: count, cover: fill > target * 1.35 ? target : fill);
}

/// Height of a cover slot: a US comic's 0.65 proportion.
double shelfCoverHeight(double width) => width / 0.65;

/// The wooden shelf: covers stand on it, labels hang from its edge.
class ShelfPlank extends ConsumerWidget {
  static const height = 12.0;
  const ShelfPlank({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: c.plankEdge,
        borderRadius: BorderRadius.circular(2),
      ),
      alignment: Alignment.topCenter,
      child: Container(
        height: 9,
        decoration: BoxDecoration(
          color: c.plank,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
        ),
      ),
    );
  }
}

/// How far a shelf reaches past its first and last cover.
const shelfInset = 18.0;

/// One shelf of [items], each [cover] wide.
class Shelf extends StatelessWidget {
  final double cover;
  final double gap;
  final List<Widget> items;
  const Shelf(
      {super.key, required this.cover, this.gap = 22, required this.items});

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned(
          left: 0,
          right: 0,
          top: shelfCoverHeight(cover),
          child: const ShelfPlank(),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: shelfInset),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, item) in items.indexed) ...[
                if (i > 0) SizedBox(width: gap),
                SizedBox(width: cover, child: item),
              ],
            ],
          ),
        ),
      ]);
}

/// A comic on a [Shelf]: its cover, and a label with [title] and [line] on the
/// shelf's edge ([title] null: no label). Click or Return opens it; a
/// right-click asks for its menu.
class ShelfItem extends ConsumerStatefulWidget {
  final double width;
  final Widget cover;
  final String? title, line;
  final String semanticLabel;
  final VoidCallback onOpen;
  final void Function(Offset at)? onMenu;
  final FocusNode? focusNode;
  const ShelfItem({
    super.key,
    this.focusNode,
    required this.width,
    required this.cover,
    required this.semanticLabel,
    required this.onOpen,
    this.title,
    this.line,
    this.onMenu,
  });

  @override
  ConsumerState<ShelfItem> createState() => _ShelfItemState();
}

class _ShelfItemState extends ConsumerState<ShelfItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final c = ShopColors.watch(ref, context);
    final w = widget;
    final ring = _focused ? c.accent : null;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: ring == null ? null : Border.all(color: ring, width: 3),
            borderRadius: BorderRadius.circular(3),
          ),
          child: SizedBox(height: shelfCoverHeight(w.width), child: w.cover),
        ),
        if (w.title case final title?) ...[
          const SizedBox(height: 7),
          Container(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 5),
            decoration: BoxDecoration(
              color: c.strip,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: ring ?? c.stripBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11.5,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: c.tx)),
                Text(w.line ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, height: 1.3, color: c.t2)),
              ],
            ),
          ),
        ] else
          const SizedBox(height: ShelfPlank.height),
      ],
    );
    return Semantics(
      button: true,
      label: w.semanticLabel,
      onTap: w.onOpen,
      excludeSemantics: true,
      child: Tooltip(
        message: w.title ?? w.semanticLabel,
        waitDuration: const Duration(milliseconds: 700),
        excludeFromSemantics: true,
        child: FocusableActionDetector(
          focusNode: w.focusNode,
          mouseCursor: SystemMouseCursors.click,
          onShowFocusHighlight: (on) => setState(() => _focused = on),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) => w.onOpen()),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: w.onOpen,
            onSecondaryTapUp: w.onMenu == null
                ? null
                : (TapUpDetails d) => w.onMenu!(d.globalPosition),
            child: body,
          ),
        ),
      ),
    );
  }
}

/// A whole cover, standing on the bottom of its slot: never cropped. Shows
/// [file] when it's there, else [url].
class ShelfCover extends ConsumerWidget {
  final double width;
  final ImageProvider? file;
  final String url;
  const ShelfCover({super.key, required this.width, this.file, required this.url});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ShopColors.watch(ref, context);
    final blank = Container(
      width: width,
      height: shelfCoverHeight(width),
      decoration: BoxDecoration(
        color: c.well,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: c.hair),
      ),
      child: Icon(Icons.auto_stories_rounded, size: width / 4, color: c.t2),
    );
    Widget image(ImageProvider provider, Widget fallback) => Image(
          // The same decode width as elsewhere, so CoverSyncer's eviction of a
          // replaced cover reaches this one too.
          image: ResizeImage.resizeIfNeeded(coverDecodeWidth, null, provider),
          width: width,
          fit: BoxFit.contain,
          alignment: Alignment.bottomCenter,
          gaplessPlayback: true,
          frameBuilder: (_, child, frame, sync) => frame == null && !sync
              ? blank
              : DecoratedBox(
                  decoration: const BoxDecoration(boxShadow: [
                    BoxShadow(
                        color: Color(0x610A0500),
                        offset: Offset(0, 2),
                        blurRadius: 5),
                  ]),
                  child: ClipRRect(
                      borderRadius: BorderRadius.circular(2), child: child),
                ),
          errorBuilder: (_, _, _) => fallback,
        );
    final network = url.isEmpty
        ? blank
        : image(
            CachedNetworkImageProvider(url, headers: imageHeadersOf(context, url)),
            blank);
    return Align(
      alignment: Alignment.bottomCenter,
      child: file == null ? network : image(file!, network),
    );
  }
}
