import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A tap target the keyboard can use too: Tab reaches it (with a ring), Space
/// or Return presses it. A press that slides off or is taken by a scroll is
/// cancelled: it springs back and [onTap] never runs.
class FocusTap extends StatefulWidget {
  const FocusTap({
    super.key,
    required this.onTap,
    required this.child,
    required this.ring,
    this.radius = 9,
    this.pressedScale = 1,
  });

  final VoidCallback onTap;
  final Widget child;

  /// Focus ring color; [radius] is its corner.
  final Color ring;
  final double radius;

  /// Size while held down. Reduce Motion ignores it.
  final double pressedScale;

  /// Bound here, not left to the app's defaults: the Mac reader's own Space
  /// (next page) sits between the two and would win.
  static const activateKeys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): ActivateIntent(),
    // A held key presses once: its repeats end here, or the app's own
    // bindings would press again.
    SingleActivator(LogicalKeyboardKey.space): DoNothingIntent(),
    SingleActivator(LogicalKeyboardKey.enter): DoNothingIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): DoNothingIntent(),
  };

  @override
  State<FocusTap> createState() => _FocusTapState();
}

class _FocusTapState extends State<FocusTap> {
  bool _down = false;
  bool _focused = false;

  void _press(bool down) {
    if (widget.pressedScale != 1) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return FocusableActionDetector(
      shortcuts: FocusTap.activateKeys,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap();
          return null;
        }),
      },
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down && !still ? widget.pressedScale : 1,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: _focused
                  ? Border.all(
                      color: widget.ring,
                      width: 2,
                      strokeAlign: BorderSide.strokeAlignOutside)
                  : null,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
