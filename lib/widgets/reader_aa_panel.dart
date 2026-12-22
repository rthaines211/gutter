import 'package:flutter/material.dart';
import '../providers/pro_provider.dart';
import '../providers/providers.dart';
import 'pro_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:screen_brightness/screen_brightness.dart';
import '../config/app_theme.dart';
import '../config/scheme.dart';
import '../models/reader_settings.dart';
import '../providers/accent_provider.dart';
import '../providers/rail_side_provider.dart';
import '../providers/zone_peek_provider.dart';
import '../config/layout_breakpoint.dart';
import '../config/platform.dart';
import '../services/page_transform_calculator.dart' show macFit;
import 'focus_tap.dart';
import 'menu_pop.dart';
import 'reader_settings_form.dart';

/// The "Aa" reader settings: a column of cards that the reader's [MenuPop]
/// pops out of the Aa button. The host supplies placement and scrolling.
class ReaderAaPanel extends ConsumerStatefulWidget {
  const ReaderAaPanel({
    super.key,
    required this.settings,
    required this.onChanged,
    this.comicId,
    this.setBrightness,
    this.readBrightness,
  });

  final ReaderSettings settings;
  final ValueChanged<ReaderSettings> onChanged;

  /// The issue being read: without Pro, guided zoom works in one issue.
  final String? comicId;

  /// Injectable for tests; default to the `screen_brightness` plugin.
  final Future<void> Function(double)? setBrightness;
  final Future<double> Function()? readBrightness;

  @override
  ConsumerState<ReaderAaPanel> createState() => _ReaderAaPanelState();
}

class _ReaderAaPanelState extends ConsumerState<ReaderAaPanel> {
  // Local copy, so an edit shows before the save comes back.
  late ReaderSettings _s = widget.settings;

  /// Pro, or this is the free issue; otherwise opens the paywall.
  bool _zoomAllowed() {
    if (ref.read(proProvider)) return true;
    final id = widget.comicId;
    if (id != null && zoomTrialCovers(ref.read(sharedPrefsProvider), id)) {
      return true;
    }
    showProSheet(context,
        reason: id == null ? 'Guided zoom is part of Pro.' : zoomTrialOver);
    return false;
  }

  /// Page curl: Pro, or this is the free curl issue; otherwise the paywall.
  bool _curlAllowed() {
    if (ref.read(proProvider)) return true;
    final id = widget.comicId;
    final prefs = ref.read(sharedPrefsProvider);
    // No curl runs in scroll mode: allow it while a free issue is left and
    // claim nothing; the reader claims one when page mode is used.
    if (id != null && _s.readingMode != 'page') {
      if (inCurlTrial(prefs, id) ||
          curlTrialIssues - (prefs.getStringList(curlTrialKey)?.length ?? 0) > 0) {
        return true;
      }
    } else if (id != null && curlTrialCovers(prefs, id)) {
      return true;
    }
    showProSheet(context, reason: curlTrialOver);
    return false;
  }

  double _brightness = 0.5;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _loadBrightness();
  }

  @override
  void didUpdateWidget(ReaderAaPanel old) {
    super.didUpdateWidget(old);
    // Only a new object is news: a rebuild before the save lands must not
    // wipe edits made since. ReaderSettings has no ==, hence identical.
    if (!identical(widget.settings, old.settings)) _s = widget.settings;
  }

  Future<void> _loadBrightness() async {
    try {
      final read =
          widget.readBrightness ?? () => ScreenBrightness.instance.current;
      final b = await read();
      if (mounted) setState(() => _brightness = b);
    } catch (_) {}
  }

  Future<void> _setBrightness(double v) async {
    setState(() => _brightness = v);
    try {
      await (widget.setBrightness ??
          ScreenBrightness.instance.setScreenBrightness)(v);
    } catch (_) {}
  }

  void _update(ReaderSettings next) {
    setState(() => _s = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final gutter = ref.watch(isCustomSourceProvider);

    Widget section(String title, Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.sectionHeader),
        const SizedBox(height: 8),
        child,
      ],
    );

    Widget seg(
      String title,
      List<String> labels,
      List<String> values,
      String selected,
      ReaderSettings? Function(String) apply,
    ) => section(
      title,
      SettingsSegControl(
        options: labels,
        values: values,
        selected: selected,
        accent: accent,
        onChanged: (v) {
          final next = apply(v);
          if (next != null) _update(next);
        },
      ),
    );

    const gap = SizedBox(height: 18);

    Widget card(List<Widget> children) => MenuPopCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
    const between = SizedBox(height: 8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        card([
          Text(
            'Reading',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: context.scheme.tx,
            ),
          ),
          const SizedBox(height: 12),
          seg(
            'FIT',
            isMac ? const ['Height', 'Width', 'Original'] : const ['Screen', 'Width', 'Height'],
            isMac
                ? const ['fitHeight', 'fitWidth', 'original']
                : const ['fitScreen', 'fitWidth', 'fitHeight'],
            // The fit in force: the Mac reads fitScreen as Height; elsewhere
            // a synced 'original' reads as Screen.
            macFit(_s.pageFit),
            (v) => _s.copyWith(pageFit: v),
          ),
          // Balloon data comes only from a Gutter server; panels are found on
          // the device for other sources (not on Android yet: no row there).
          if (gutter || onDevicePanels) ...[
            gap,
            seg(
              'ZOOM',
              ['Off', 'Panels', if (gutter) 'Bubbles'],
              ['off', 'panels', if (gutter) 'bubbles'],
              _s.zoomMode,
              (v) => v == 'off' || _zoomAllowed()
                  ? _s.copyWith(zoomMode: v)
                  : null,
            ),
          ],
        ]),
        between,
        card([
          section(
            'BACKGROUND',
            SettingsSwatchRow(
              swatches: kThemeSwatches,
              selected: _s.theme == 'paper' ? 'white' : _s.theme, // legacy
              accent: accent,
              onChanged: (v) => _update(_s.copyWith(theme: v)),
            ),
          ),
          gap,
          section(
            'BRIGHTNESS',
            SettingsSliderRow(
              icon: Icons.wb_sunny_outlined,
              label: 'Brightness',
              value: _brightness,
              accent: accent,
              onChanged: _setBrightness,
            ),
          ),
        ]),
        between,
        card([
          Row(
            children: [
              Expanded(
                child: seg(
                  'MODE',
                  const ['Pages', 'Scroll'],
                  const ['page', 'scroll'],
                  _s.readingMode,
                  (v) => _s.copyWith(readingMode: v),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: seg(
                  'DIRECTION',
                  const ['LTR', 'RTL'],
                  const ['ltr', 'rtl'],
                  _s.readingDirection,
                  (v) => _s.copyWith(readingDirection: v),
                ),
              ),
            ],
          ),
          // Two pages side by side: the Mac only (its window is wide).
          if (isMac && _s.readingMode == 'page') ...[
            gap,
            seg(
              'PAGES',
              const ['Single', 'Two Pages'],
              const ['single', 'double'],
              _s.pageLayout,
              (v) => _s.copyWith(pageLayout: v),
            ),
          ],
        ]),
        between,
        card([
          _MoreRow(open: _more, onTap: () => setState(() => _more = !_more)),
          if (_more) ...[
            ControlsGroup(settings: _s, onChanged: _update, accent: accent),
            if (_s.tapZoneLayout != 'disabled')
              SettingsGroup(
                title: 'Tap zones',
                accent: accent,
                children: [
                  SettingsToggleRow(
                    label: 'Show on open',
                    sub: 'Flash the zones when a comic opens',
                    value: ref.watch(zonePeekProvider),
                    onChanged: ref.read(zonePeekProvider.notifier).set,
                  ),
                ],
              ),
            // Device-local, not a ReaderSettings field: it's about this
            // iPad's grip, not the comic.
            if (LayoutBreakpoint.isTablet(context))
              SettingsGroup(
                title: 'Rail',
                accent: accent,
                children: [
                  SettingsSegRow(
                    label: 'Side',
                    options: const ['Left', 'Right'],
                    values: const ['left', 'right'],
                    selected: ref.watch(railSideProvider).name,
                    accent: accent,
                    onChanged: (v) => ref
                        .read(railSideProvider.notifier)
                        .select(RailSide.values.byName(v)),
                  ),
                ],
              ),
            SettingsGroup(
              title: 'Pages',
              accent: accent,
              children: [
                SettingsSegRow(
                  label: 'Page turn',
                  options: const ['Slide', 'Curl', 'Fade', 'None'],
                  values: const ['slide', 'curl', 'fade', 'none'],
                  selected: _s.pageAnimation,
                  accent: accent,
                  onChanged: (v) {
                    if (v == 'curl' && !_curlAllowed()) return;
                    _update(_s.copyWith(pageAnimation: v));
                  },
                ),
                if (_s.pageAnimation == 'curl')
                  SettingsToggleRow(
                    label: 'Page sound',
                    value: _s.pageSound,
                    onChanged: (v) => _update(_s.copyWith(pageSound: v)),
                  ),
              ],
            ),
          ],
        ]),
      ],
    );
  }
}

class _MoreRow extends StatelessWidget {
  const _MoreRow({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FocusTap(
      ring: context.scheme.tx,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Flexible(
              flex: 3,
              child: Text(
                'More reader settings',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, color: context.scheme.tx),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Text(
                'Tap zones, controls, page turn…',
                textAlign: TextAlign.end,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: context.scheme.t3),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              open ? Icons.expand_less : Icons.chevron_right,
              size: 16,
              color: context.scheme.t2,
            ),
          ],
        ),
      ),
    );
  }
}
