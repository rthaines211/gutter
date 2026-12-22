import 'package:flutter/material.dart';

/// Cross-fades and scales between icons in one slot. [child] needs a key that
/// changes with the icon; a rebuild with the same key doesn't animate.
class IconSwap extends StatelessWidget {
  final Widget child;

  const IconSwap({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      switchInCurve: Curves.easeInOut,
      switchOutCurve: Curves.easeInOut,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: reduced
            ? child
            : ScaleTransition(
                scale: Tween(begin: 0.25, end: 1.0).animate(animation),
                child: child,
              ),
      ),
      child: child,
    );
  }
}
