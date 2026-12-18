import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_theme.dart';
import '../config/flavor.dart';
import '../config/platform.dart';
import '../config/scheme.dart';
import '../providers/accent_provider.dart';
import '../providers/pro_provider.dart';
import '../providers/providers.dart';
import '../services/review_prompt.dart';
import 'guided_zoom_preview.dart';

/// The picture shows panel by panel, which needs the on-device panel model
/// (Gutter servers aside); Android has none yet.
bool get _showsZoom => onDevicePanels;

/// What a free trial has used, read from this device's prefs: free
/// downloads, guided-zoom issues and the page-curl issue.
class ProTrialUse {
  final int downloads;
  final int zoomIssues;
  final int curlIssues;
  const ProTrialUse(
      {required this.downloads, required this.zoomIssues, required this.curlIssues});

  factory ProTrialUse.of(SharedPreferences prefs) => ProTrialUse(
        downloads: freeDownloads - freeDownloadsLeft(prefs),
        zoomIssues: zoomTrialComics(prefs).length.clamp(0, zoomTrialIssues),
        curlIssues: (prefs.getStringList(curlTrialKey)?.length ?? 0)
            .clamp(0, curlTrialIssues),
      );
}

/// In Pro beside the trial meters.
const _alsoInPro = ['Reading stats', 'More than one server'];

/// True when Pro is unlocked; otherwise opens the paywall and returns false.
bool requirePro(BuildContext context, WidgetRef ref, {required String reason}) {
  if (ref.read(proProvider)) return true;
  showProSheet(context, reason: reason);
  return false;
}

const freeDownloadsUsed =
    "You've used your $freeDownloads free downloads.";

/// Downloads without Pro: [freeDownloads] are free, then the paywall. True
/// when the download of [keys] (source id + comic id each) may go ahead.
/// The last free one opens the paywall right after it starts; the others
/// say how many are left.
bool requireProDownloads(
    BuildContext context, WidgetRef ref, Iterable<String> keys) {
  if (ref.read(proProvider)) return true;
  final prefs = ref.read(sharedPrefsProvider);
  final left = freeDownloadsLeft(prefs);
  switch (useFreeDownloads(prefs, keys)) {
    case FreeDownload.over:
      showProSheet(context,
          reason: left == 0
              ? freeDownloadsUsed
              // More than [left] (1 or more), so always plural "issues".
              : 'This download has ${keys.length} issues, and you have $left '
                  'free download${left == 1 ? '' : 's'} left. Get Pro to '
                  'download them all, or download issues one at a time from '
                  'the list.');
      return false;
    case FreeDownload.last:
      showProSheet(context,
          reason: 'That was your last free download. Pro downloads as many as you like.');
      return true;
    case FreeDownload.allowed:
      final now = freeDownloadsLeft(prefs);
      if (now < left) {
        // Replace, not queue: quick taps should read the current count.
        ScaffoldMessenger.maybeOf(context)
          ?..removeCurrentSnackBar()
          ..showSnackBar(SnackBar(
          content: Text('Downloading. $now free download${now == 1 ? '' : 's'} left.'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ));
      }
      return true;
  }
}

const _finishOfferKey = 'pro_offer_after_finish_shown';

/// Once, without Pro: true on a finished-issue exit from the 3rd finish on,
/// when the rating prompt didn't just show. Marks the offer as shown.
bool takeFinishOffer(SharedPreferences prefs, {required bool pro}) {
  if (!isStore || pro) return false;
  if (prefs.getBool(_finishOfferKey) ?? false) return false;
  if (ReviewPrompt.finishedCount(prefs) < ReviewPrompt.threshold) return false;
  prefs.setBool(_finishOfferKey, true);
  return true;
}

Future<void> showProSheet(BuildContext context,
        {String? reason, bool useRootNavigator = false}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: useRootNavigator,
      isScrollControlled: true,
      backgroundColor: context.scheme.s2,
      builder: (_) => ProSheet(reason: reason),
    );

/// The one-time Pro unlock: features, price, Buy and Restore Purchases.
/// Closes itself once Pro unlocks.
class ProSheet extends ConsumerStatefulWidget {
  final String? reason;
  const ProSheet({super.key, this.reason});

  @override
  ConsumerState<ProSheet> createState() => _ProSheetState();
}

class _ProSheetState extends ConsumerState<ProSheet> {
  late final Future<ProductDetails?> _product =
      ref.read(proProvider.notifier).product;

  void _say(ScaffoldMessengerState messenger, String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _buy() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(proProvider.notifier).buy();
    } catch (_) {
      _say(messenger, "Couldn't start the purchase. Try Restore Purchases.");
    }
  }

  /// StoreKit sends nothing when there's nothing to restore, so give it a
  /// few seconds and say so.
  Future<void> _restore() async {
    final messenger = ScaffoldMessenger.of(context);
    // The sheet may close (unlocked) before the wait ends.
    final container = ProviderScope.containerOf(context);
    try {
      await container.read(proProvider.notifier).restore();
    } catch (_) {
      _say(messenger, "Couldn't reach $storeName. Try again later.");
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 5));
    if (container.read(proProvider)) return;
    _say(messenger, 'No purchase to restore.');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(proProvider, (_, pro) {
      if (pro && mounted) Navigator.of(context).pop();
    });
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
    final trial = ProTrialUse.of(ref.watch(sharedPrefsProvider));
    return SafeArea(
      // Scrolls when large Dynamic Type makes it taller than the screen.
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('SpinRack Pro', style: Theme.of(context).textTheme.titleLarge),
            if (widget.reason != null) ...[
              const SizedBox(height: 6),
              Text(widget.reason!, style: TextStyle(color: context.scheme.t2)),
            ],
            // Guided zoom is the feature people can't picture from its name;
            // once they've tried it, the meters say enough.
            if (_showsZoom && trial.zoomIssues == 0) ...[
              const SizedBox(height: 16),
              GuidedZoomPreview(accent: accent),
            ],
            const SizedBox(height: 16),
            _TrialMeters(trial: trial, accent: accent),
            const SizedBox(height: 14),
            Text('Also in Pro', style: TextStyle(fontSize: 13, color: context.scheme.t2)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final label in _alsoInPro)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppTheme.pill),
                      border: Border.all(color: context.scheme.t3),
                    ),
                    child: Text(label,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FutureBuilder(
              future: _product,
              builder: (context, snap) {
                final product = snap.data;
                final pro = ref.watch(proProvider);
                return FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: accent),
                  onPressed: pro || product == null
                      ? null
                      : _buy,
                  child: Text(pro
                      ? 'Unlocked'
                      : product != null
                          ? 'Unlock for ${product.price}'
                          : snap.connectionState == ConnectionState.done
                              ? 'Unavailable'
                              : 'Loading…'),
                );
              },
            ),
            const SizedBox(height: 8),
            Text('One purchase, every future version. No subscription.',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.scheme.t2)),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _restore,
                  child: const Text('Restore Purchases'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('Not now', style: TextStyle(color: context.scheme.t2)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "YOUR FREE TRIAL": one meter per trial, a box per free use.
class _TrialMeters extends StatelessWidget {
  final ProTrialUse trial;
  final Color accent;
  const _TrialMeters({required this.trial, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: context.scheme.s1,
        borderRadius: BorderRadius.circular(AppTheme.r14),
        border: Border.all(color: context.scheme.borderFaint),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('YOUR FREE TRIAL',
              style: context.monoCaption.copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          _meter(context, 'Offline downloads', trial.downloads, freeDownloads,
              '${trial.downloads} OF $freeDownloads USED'),
          const SizedBox(height: 12),
          _meter(context, 'Guided zoom', trial.zoomIssues, zoomTrialIssues,
              trial.zoomIssues == 0
                  ? 'NOT TRIED'
                  : '${trial.zoomIssues} OF $zoomTrialIssues ISSUES'),
          const SizedBox(height: 12),
          _meter(context, 'Page curl', trial.curlIssues, curlTrialIssues,
              trial.curlIssues == 0
                  ? 'NOT TRIED'
                  : '${trial.curlIssues} OF $curlTrialIssues '
                      '${curlTrialIssues == 1 ? 'ISSUE' : 'ISSUES'}'),
        ],
      ),
    );
  }

  Widget _meter(BuildContext context, String label, int used, int of, String count) {
    return Semantics(
      label: '$label: ${count.toLowerCase()}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 8),
              Text(count,
                  style: context.monoCaption.copyWith(
                      fontSize: 12, fontWeight: FontWeight.w700, color: context.scheme.t2)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var i = 0; i < of; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: Container(
                    height: 8,
                    decoration: BoxDecoration(
                      color: i < used ? accent : null,
                      borderRadius: BorderRadius.circular(2),
                      border: Border.all(
                          color: i < used ? accent : context.scheme.t3, width: 1.5),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
