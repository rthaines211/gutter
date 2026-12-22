import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/flavor.dart';
import '../config/comic_style.dart';
import '../config/scheme.dart';
import '../providers/accent_provider.dart';
import '../providers/splash_covers_provider.dart';
import 'spinrack_mark.dart';

/// Cold-launch splash built from the SpinRack mark.
///
/// The pole and base draw in, the three shelves open, then the rack turns
/// once with its comics on and eases to a stop. The wordmark follows and the
/// overlay fades out.
///
/// The comics are the reader's own covers when the device has some saved
/// ([splashCoversProvider]): series being read first, so the rack stops with
/// the most recent one facing out on the middle shelf, and it ends on those
/// covers. With none saved yet (first launch, no server) it shows the drawn
/// comics and ends on the exact app icon, accent comic facing out (both paint
/// with [SpinRackPainter]). Covers that load after the comics appear fade in
/// over the drawn ones.
///
/// The app is built underneath from the first frame, so this never delays
/// launch sync or the first screen. Taps on the overlay skip to the fade and
/// never reach the hidden app. Skipped entirely when the OS asks for reduced
/// motion.
class SpinRackSplash extends ConsumerStatefulWidget {
  final Widget child;

  /// Total run, including the 465ms fade-out at the end.
  static const duration = Duration(milliseconds: 3100);

  const SpinRackSplash({super.key, required this.child});

  @override
  ConsumerState<SpinRackSplash> createState() => _SpinRackSplashState();
}

class _SpinRackSplashState extends ConsumerState<SpinRackSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: SpinRackSplash.duration)
      // A status listener, not forward()'s future: a skip's forward(from:)
      // cancels that future.
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() => _done = true);
        }
      });
  }

  /// Where the fade-out begins; a tap jumps here.
  static const _fadeStart = 0.85;

  bool _done = false;
  bool _started = false;

  /// Where the run was ([_c] value) when the covers arrived.
  double? _coversAt;

  /// When the comics start to fade in.
  static const _comicsStart = 0.18;

  /// How long late covers take to fade in over the drawn comics, in run.
  static const _coverFadeLength = 0.08;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _done = true;
      return;
    }
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// The rack's turn at [t], in turns: one full turn that speeds up, then
  /// eases just past the front and settles back, so it stops on the icon.
  static double _spinAt(double t) {
    const overshoot = 0.02; // about 7 degrees
    if (t < 0.18) return -1;
    if (t < 0.60) {
      final a = Curves.easeInOutCubic.transform((t - 0.18) / 0.42);
      return -1 + (1 + overshoot) * a;
    }
    if (t < 0.70) {
      return overshoot * (1 - Curves.easeOutCubic.transform((t - 0.60) / 0.10));
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    // Always a Stack with the child first: swapping the Stack out when the
    // splash ends would remount the Navigator below and drop its routes.
    if (_done) {
      return Stack(
        textDirection: TextDirection.ltr,
        fit: StackFit.expand,
        children: [widget.child],
      );
    }
    final covers = ref.watch(splashCoversProvider).value ?? const [];
    if (covers.isNotEmpty) _coversAt ??= _c.value;
    final scheme = context.scheme;
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final comic = ComicTokens.watch(ref, context, accent);
    final rack = scheme.dark ? const Color(0xFFF8F0DD) : scheme.tx;
    // Big on iPad. Shortest side, not LayoutBreakpoint.isTablet: a landscape
    // iPhone is wider than 768 but too short for a 400pt mark.
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final markSize = tablet ? 400.0 : 132.0;
    final wordSize = tablet ? 79.0 : 26.0;

    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final t = _c.value;
              double iv(double a, double b, [Curve curve = Curves.linear]) =>
                  curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

              final word = iv(0.66, 0.80, Curves.easeOut);
              // Covers in by the time the comics appear come in with them;
              // later ones fade in over the drawn comics.
              final coversAt = _coversAt;
              final coverFade = coversAt == null || coversAt <= _comicsStart
                  ? 1.0
                  : ((t - coversAt) / _coverFadeLength).clamp(0.0, 1.0);
              // Whatever is on screen owns the taps: the splash swallows them
              // (a tap skips to the fade) until the fade starts.
              return IgnorePointer(
                ignoring: t >= _fadeStart,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _c.forward(from: _fadeStart),
                  child: Opacity(
                    opacity: 1 - iv(_fadeStart, 1.0, Curves.easeIn),
                    child: ColoredBox(
                      color: scheme.bg,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CustomPaint(
                              size: Size.square(markSize),
                              painter: SpinRackPainter(
                                pole: iv(0.0, 0.16, Curves.easeOutCubic),
                                shelves: [
                                  iv(0.08, 0.26, Curves.easeOutBack),
                                  iv(0.11, 0.29, Curves.easeOutBack),
                                  iv(0.14, 0.32, Curves.easeOutBack),
                                ],
                                comics: iv(_comicsStart, 0.34, Curves.easeOut),
                                spin: _spinAt(t),
                                accent: accent,
                                rack: rack,
                                covers: covers,
                                coverFade: coverFade,
                              ),
                            ),
                            SizedBox(height: tablet ? 0 : 18),
                            Opacity(
                              opacity: word,
                              child: Transform.translate(
                                offset: Offset(0, 6 * (1 - word)),
                                child: Text(
                                  wordmarkText,
                                  textDirection: TextDirection.ltr,
                                  style: AppTheme.wordmarkStyle(comic, fontSize: wordSize)
                                      .copyWith(
                                    color: scheme.tx,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
