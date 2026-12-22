import 'package:flutter/material.dart';

/// Makes iOS's Reduce Motion read as [MediaQueryData.disableAnimations], the
/// flag every animation here checks. Flutter only sets that one on Android and
/// reports iOS's setting as `AccessibilityFeatures.reduceMotion`, which
/// MediaQuery leaves out.
class ReduceMotion extends StatefulWidget {
  final Widget child;

  const ReduceMotion({super.key, required this.child});

  @override
  State<ReduceMotion> createState() => _ReduceMotionState();
}

class _ReduceMotionState extends State<ReduceMotion>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // MediaQuery's own data doesn't change with reduceMotion, so it won't rebuild us.
  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduce =
        View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;
    return MediaQuery(
      data: media.copyWith(disableAnimations: media.disableAnimations || reduce),
      child: widget.child,
    );
  }
}
