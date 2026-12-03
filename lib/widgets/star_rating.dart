import 'package:flutter/material.dart';

/// Row of 5 tappable stars. Tapping the current star clears (onChanged(0)).
class StarRating extends StatelessWidget {
  final int stars;
  final ValueChanged<int> onChanged;
  final double size;
  final Color? color;
  final Color? emptyColor;

  const StarRating({
    super.key,
    required this.stars,
    required this.onChanged,
    this.size = 28,
    this.color,
    this.emptyColor,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var n = 1; n <= 5; n++)
          Semantics(
            label: '$n stars',
            button: true,
            child: GestureDetector(
              key: Key('star_$n'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(n == stars ? 0 : n),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                child: Icon(
                  n <= stars ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: size,
                  color: n <= stars ? c : emptyColor ?? c.withValues(alpha: 0.45),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
