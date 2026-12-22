import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../config/scheme.dart';
import 'focus_tap.dart';

/// A menu of separate cards ([MenuPopCard]) that pops out of a button and
/// sinks back into it. Fills its parent; [top]/[left]/[right]/[width] place
/// the column of cards.
///
/// The card farthest from the button leads and the nearest follows; closing
/// is the same timeline backwards. One spring drives everything, so a close
/// in the middle of opening (or the reverse) turns around from where it is,
/// at the speed it had. Reduce Motion gets a plain fade.
///
/// Tap outside, Esc or system back call [onDismiss]; the owner sets [open].
/// While closing it takes no input.
class MenuPop extends StatefulWidget {
  const MenuPop({
    super.key,
    required this.open,
    required this.anchor,
    required this.onDismiss,
    required this.top,
    required this.width,
    required this.child,
    this.left,
    this.right,
  });

  final bool open;

  /// The button's center on screen; null (button gone) keeps the last one.
  final Offset? Function() anchor;
  final VoidCallback onDismiss;
  final double top;
  final double? left;
  final double? right;
  final double width;
  final Widget child;

  /// Room inside the scroll view for the cards' shadows.
  static const shadowRoom = 12.0;

  @override
  State<MenuPop> createState() => _MenuPopState();
}

class _MenuPopState extends State<MenuPop> with SingleTickerProviderStateMixin {
  /// 0 closed, 1 open; past 1 while the spring overshoots.
  late final AnimationController _c;
  final _scope = FocusScopeNode(debugLabel: 'MenuPop');
  final _column = GlobalKey();
  FocusNode? _focusBefore;
  Offset? _anchor;
  bool _shown = false;
  bool _fadeOnly = false;

  static final _openSpring = SpringDescription.withDurationAndBounce(
      duration: const Duration(milliseconds: 340), bounce: 0.18);
  static final _closeSpring = SpringDescription.withDurationAndBounce(
      duration: const Duration(milliseconds: 240));

  @override
  void initState() {
    super.initState();
    // Not lazily: a menu never opened would first make it in dispose.
    _c = AnimationController.unbounded(vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fadeOnly = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.open && !_shown) _run();
  }

  @override
  void didUpdateWidget(MenuPop old) {
    super.didUpdateWidget(old);
    if (widget.open != old.open) _run();
  }

  void _run() {
    final open = widget.open;
    _anchor = widget.anchor() ?? _anchor;
    if (open) {
      _shown = true;
      _focusBefore ??= FocusManager.instance.primaryFocus;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.open) _scope.requestFocus();
      });
    } else {
      _returnFocus();
    }
    final target = open ? 1.0 : 0.0;
    final run = _fadeOnly
        ? _c.animateTo(target, duration: const Duration(milliseconds: 120))
        : _c.animateWith(SpringSimulation(
            open ? _openSpring : _closeSpring,
            _c.value,
            target,
            _c.velocity,
            snapToEnd: true,
            tolerance: const Tolerance(distance: 0.004, velocity: 0.05),
          ));
    // Never completes when a turnaround replaces it.
    run.then((_) {
      if (mounted) setState(() => _shown = widget.open);
    });
  }

  /// Back to what had it, unless focus already moved on elsewhere.
  void _returnFocus() {
    final before = _focusBefore;
    _focusBefore = null;
    if (!_scope.hasFocus) return;
    // A scope would hand focus to its last child: this menu.
    if (before?.context != null && before is! FocusScopeNode) {
      before!.requestFocus();
    } else {
      _scope.unfocus();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    const room = MenuPop.shadowRoom;
    final screen = MediaQuery.sizeOf(context);
    final bottom = math.max(20.0, MediaQuery.paddingOf(context).bottom);
    return PopScope(
      canPop: !widget.open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.open) widget.onDismiss();
      },
      child: IgnorePointer(
        ignoring: !widget.open,
        child: ExcludeSemantics(
          excluding: !widget.open,
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (_, child) =>
                      Opacity(opacity: _c.value.clamp(0.0, 1.0), child: child),
                  child: ModalBarrier(
                    key: const Key('menuPop.barrier'),
                    color: context.scheme.scrim,
                    onDismiss: widget.onDismiss,
                    semanticsLabel: 'Close menu',
                  ),
                ),
              ),
              Positioned(
                top: widget.top - room,
                left: widget.left == null ? null : widget.left! - room,
                right: widget.right == null ? null : widget.right! - room,
                width: widget.width + room * 2,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        math.max(0, screen.height - widget.top - bottom + room * 2),
                  ),
                  child: Shortcuts(
                    shortcuts: const {
                      ...FocusTap.activateKeys,
                      SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
                      // Arrows move in the menu, never the page behind it.
                      SingleActivator(LogicalKeyboardKey.arrowUp):
                          DirectionalFocusIntent(TraversalDirection.up),
                      SingleActivator(LogicalKeyboardKey.arrowDown):
                          DirectionalFocusIntent(TraversalDirection.down),
                      SingleActivator(LogicalKeyboardKey.arrowLeft):
                          DirectionalFocusIntent(TraversalDirection.left),
                      SingleActivator(LogicalKeyboardKey.arrowRight):
                          DirectionalFocusIntent(TraversalDirection.right),
                    },
                    child: Actions(
                      actions: {
                        DismissIntent: CallbackAction<DismissIntent>(
                            onInvoke: (_) => widget.onDismiss()),
                      },
                      child: FocusScope(
                        node: _scope,
                        canRequestFocus: widget.open,
                        child: Material(
                          type: MaterialType.transparency,
                          child: SingleChildScrollView(
                            // Moving cards leave the column on their way to
                            // the button; at rest it must clip its scroll.
                            clipBehavior:
                                _c.isAnimating ? Clip.none : Clip.hardEdge,
                            padding: const EdgeInsets.all(room),
                            child: _PopScope(
                              progress: _c,
                              anchor: _anchor,
                              fadeOnly: _fadeOnly,
                              column: _column,
                              child: KeyedSubtree(key: _column, child: widget.child),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PopScope extends InheritedWidget {
  const _PopScope({
    required this.progress,
    required this.anchor,
    required this.fadeOnly,
    required this.column,
    required super.child,
  });

  final Animation<double> progress;
  final Offset? anchor;
  final bool fadeOnly;

  /// All the cards: its far end is the farthest a card can be.
  final GlobalKey column;

  @override
  bool updateShouldNotify(_PopScope old) =>
      progress != old.progress ||
      anchor != old.anchor ||
      fadeOnly != old.fadeOnly;
}

/// One card of a [MenuPop]. Anywhere else it is just the card.
class MenuPopCard extends StatefulWidget {
  const MenuPopCard({super.key, required this.child});

  final Widget child;

  @override
  State<MenuPopCard> createState() => _MenuPopCardState();
}

class _MenuPopCardState extends State<MenuPopCard> {
  _PopScope? _pop;

  /// From this card's middle to the button, and the side it grows from.
  Offset _toButton = Offset.zero;
  Alignment _origin = Alignment.center;

  /// 0 at the button, 1 at the far end of the menu.
  double _farness = 1;

  /// How much of the timeline the nearest card waits for the farthest.
  static const _stagger = 0.45;
  static const _travel = 0.4;
  static const _smallest = 0.78;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pop = context.dependOnInheritedWidgetOfExactType<_PopScope>();
    if (pop?.progress != _pop?.progress) {
      _pop?.progress.removeListener(_tick);
      pop?.progress.addListener(_tick);
    }
    _pop = pop;
  }

  // Ticks run before build, so this reads last frame's layout: right even
  // after a scroll or an opened "More" section.
  void _tick() {
    final box = context.findRenderObject() as RenderBox?;
    final anchor = _pop?.anchor;
    if (box != null && box.hasSize && anchor != null) {
      final at = box.localToGlobal(Offset.zero) & box.size;
      final x = anchor.dx.clamp(at.left, at.right);
      _toButton = Offset(anchor.dx - x, anchor.dy - at.center.dy);
      final all = _pop!.column.currentContext!.findRenderObject()! as RenderBox;
      final top = all.localToGlobal(Offset.zero).dy;
      final reach = math.max((anchor.dy - top).abs(),
          (top + all.size.height - anchor.dy).abs());
      _farness = (_toButton.dy.abs() / math.max(reach, 1)).clamp(0.0, 1.0);
      _origin = Alignment((x - at.left) / math.max(at.width, 1) * 2 - 1, 0);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _pop?.progress.removeListener(_tick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pop = _pop;
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: context.scheme.s1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.scheme.hairStrong, width: 0.5),
        boxShadow: const [
          BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 2)),
        ],
      ),
      child: Padding(padding: const EdgeInsets.all(12), child: widget.child),
    );
    if (pop == null) return card;

    final v = pop.progress.value;
    // Nearer the button = later in, sooner out.
    final wait = pop.fadeOnly ? 0.0 : _stagger * (1 - _farness);
    final p = pop.fadeOnly
        ? v
        : ((v - wait) / (1 - wait)).clamp(0.0, 1.0) + math.max(0.0, v - 1);
    final away = pop.fadeOnly ? 0.0 : 1 - p;
    return IgnorePointer(
      ignoring: p < 0.5,
      child: Opacity(
        opacity: p.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: _toButton * _travel * away,
          child: Transform.scale(
            scale: 1 - (1 - _smallest) * away,
            alignment: _origin,
            child: card,
          ),
        ),
      ),
    );
  }
}
