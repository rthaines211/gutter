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
import '../services/pro_feedback.dart';
import '../services/review_prompt.dart';
import 'guided_zoom_preview.dart';

/// The picture shows panel by panel, which needs the on-device panel model
/// (Gutter servers aside); Android has none yet.
bool get _showsZoom => onDevicePanels;

List<(IconData, String)> get _features => [
  (Icons.download_for_offline_outlined, 'Offline downloads'),
  // Android has no on-device panel model yet: panels need a Gutter server.
  (Icons.center_focus_strong_outlined, onDevicePanels
      ? 'Guided zoom: panels and spreads'
      : 'Guided zoom: spreads, and panels on LCS'),
  (Icons.menu_book_outlined, 'Page curl'),
  (Icons.dns_outlined, 'More than one server'),
  (Icons.insights_outlined, 'Reading stats'),
];

/// True when Pro is unlocked; otherwise opens the paywall and returns false.
bool requirePro(BuildContext context, WidgetRef ref, {required String reason}) {
  if (ref.read(proProvider)) return true;
  showProSheet(context, reason: reason);
  return false;
}

const freeDownloadsUsed =
    'Your $freeDownloads free downloads are used. Downloads are part of Pro.';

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

  Future<void> _feedback() async {
    final messenger = ScaffoldMessenger.of(context);
    if (await sendProFeedback()) return;
    _say(messenger, 'No mail app is set up. You can write to $proFeedbackAddress.');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(proProvider, (_, pro) {
      if (pro && mounted) Navigator.of(context).pop();
    });
    final accent = ref.watch(accentProvider).value ?? AppTheme.accent;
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
            // Guided zoom is the feature people can't picture from its name.
            if (_showsZoom) ...[
              const SizedBox(height: 16),
              GuidedZoomPreview(accent: accent),
            ],
            const SizedBox(height: 16),
            for (final (icon, label) in _features)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(icon, color: accent),
                title: Text(label),
              ),
            const SizedBox(height: 8),
            Text('One purchase, every future version. No subscription.',
                style: TextStyle(color: context.scheme.t2)),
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
            TextButton(
              onPressed: _restore,
              child: const Text('Restore Purchases'),
            ),
            // Asked of people who haven't bought: the app has no analytics.
            if (showsProFeedback && !ref.watch(proProvider))
              TextButton(
                onPressed: _feedback,
                style: TextButton.styleFrom(foregroundColor: context.scheme.t2),
                child: const Text('What would make Pro worth it?'),
              ),
          ],
        ),
      ),
    );
  }
}
