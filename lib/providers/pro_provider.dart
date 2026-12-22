import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/flavor.dart';
import '../config/platform.dart';
import '../services/pro_store.dart';
import 'providers.dart';

const _unlockedKey = 'pro_unlocked';

/// How many issues guided zoom works in without Pro.
const zoomTrialIssues = 3;

/// The trial issues' ids, oldest first.
const zoomTrialKey = 'zoom_trial_comics';

/// 1.0.6 and earlier kept the one free issue here; it counts as the first.
const _legacyZoomTrialKey = 'zoom_trial_comic';

List<String> zoomTrialComics(SharedPreferences prefs) {
  final list = prefs.getStringList(zoomTrialKey);
  if (list != null) return list;
  final legacy = prefs.getString(_legacyZoomTrialKey);
  return legacy == null ? const [] : [legacy];
}

void _addZoomTrialComic(SharedPreferences prefs, String comicId) =>
    prefs.setStringList(zoomTrialKey, [...zoomTrialComics(prefs), comicId]);

/// True when [comicId] is one of the free guided-zoom issues. Claims nothing.
bool inZoomTrial(SharedPreferences prefs, String comicId) =>
    zoomTrialComics(prefs).contains(comicId);

/// Guided zoom without Pro: it works in [zoomTrialIssues] issues, the first
/// ones it is on in. True when [comicId] is one of them; claims it when
/// there is room.
// ponytail: kept in prefs, so a reinstall gives the free issues again.
bool zoomTrialCovers(SharedPreferences prefs, String comicId) {
  final trial = zoomTrialComics(prefs);
  if (trial.contains(comicId)) return true;
  if (trial.length >= zoomTrialIssues) return false;
  _addZoomTrialComic(prefs, comicId);
  return true;
}

/// Without Pro, the first issue opened starts with guided zoom on, so the
/// trial is felt, not hidden in Aa. True when this call claims the trial
/// for [comicId]; false once any issue has it (the setting then stays as
/// the reader left it, so turning zoom off is respected).
bool claimZoomTrial(SharedPreferences prefs, String comicId) {
  if (zoomTrialComics(prefs).isNotEmpty) return false;
  _addZoomTrialComic(prefs, comicId);
  return true;
}

/// True when [comicId] is the last free guided-zoom issue: leaving it
/// finished is the moment to offer Pro.
bool isLastZoomTrialIssue(SharedPreferences prefs, String comicId) {
  final trial = zoomTrialComics(prefs);
  return trial.length >= zoomTrialIssues && trial.last == comicId;
}

/// The note shown when guided zoom is on in a free issue.
String zoomTrialNote(SharedPreferences prefs, String comicId) {
  final n = zoomTrialComics(prefs).indexOf(comicId) + 1;
  return 'Guided zoom is free for this issue ($n of $zoomTrialIssues). '
      'It is part of Pro.';
}

const zoomTrialOver =
    'Guided zoom was free for $zoomTrialIssues issues. It is part of Pro.';

/// The paywall line when the last free issue is finished.
const zoomTrialLast =
    'That was your last free issue of guided zoom. Pro keeps it on in every comic.';

const _trialOfferKey = 'zoom_trial_offer_shown';

/// True the first time the zoom trial ends (the last free issue finished,
/// or else the next issue opened): show the paywall that once, a short note
/// after that.
bool takeZoomTrialOffer(SharedPreferences prefs) {
  if (prefs.getBool(_trialOfferKey) ?? false) return false;
  prefs.setBool(_trialOfferKey, true);
  return true;
}

/// Page curl without Pro works in this many issues.
const curlTrialIssues = 1;
const curlTrialKey = 'curl_trial_comics';

List<String> _curlTrialComics(SharedPreferences prefs) =>
    prefs.getStringList(curlTrialKey) ?? const [];

/// True if [comicId] is one of the free curl issues. Claims nothing.
bool inCurlTrial(SharedPreferences prefs, String comicId) =>
    _curlTrialComics(prefs).contains(comicId);

/// Page curl without Pro: true for a free issue, and claims one if there is room.
bool curlTrialCovers(SharedPreferences prefs, String comicId) {
  final trial = _curlTrialComics(prefs);
  if (trial.contains(comicId)) return true;
  if (trial.length >= curlTrialIssues) return false;
  prefs.setStringList(curlTrialKey, [...trial, comicId]);
  return true;
}

bool isLastCurlTrialIssue(SharedPreferences prefs, String comicId) {
  final trial = _curlTrialComics(prefs);
  return trial.length >= curlTrialIssues && trial.last == comicId;
}

const curlTrialNote = 'Page curl is free for this issue. It is part of Pro.';
const curlTrialOver = 'Page curl was free for one issue. It is part of Pro.';
const curlTrialLast =
    'That was your free issue of page curl. Pro keeps it in every comic.';

/// True once: the first time the curl trial ends.
bool takeCurlTrialOffer(SharedPreferences prefs) {
  const key = 'curl_trial_offer_shown';
  if (prefs.getBool(key) ?? false) return false;
  prefs.setBool(key, true);
  return true;
}

/// The trial offer for leaving finished issue [comicId], or null. One per
/// exit: the zoom offer first, then curl; the one not shown waits.
String? trialExitOffer(SharedPreferences prefs, String comicId,
    {required bool zoomOn, required bool curlOn}) {
  if (zoomOn && isLastZoomTrialIssue(prefs, comicId) && takeZoomTrialOffer(prefs)) {
    return zoomTrialLast;
  }
  if (curlOn && isLastCurlTrialIssue(prefs, comicId) && takeCurlTrialOffer(prefs)) {
    return curlTrialLast;
  }
  return null;
}

/// How many server downloads work without Pro.
const freeDownloads = 3;

/// The free downloads' keys (source id + comic id), so retrying a failed
/// one doesn't use another.
const freeDownloadsKey = 'free_downloads';

int freeDownloadsLeft(SharedPreferences prefs) =>
    (freeDownloads - (prefs.getStringList(freeDownloadsKey)?.length ?? 0))
        .clamp(0, freeDownloads);

/// Without Pro: what happens to a download of [keys].
enum FreeDownload {
  /// Allowed; [freeDownloadsLeft] says how many are left.
  allowed,

  /// Allowed, and that used the last free download.
  last,

  /// Not allowed: more than are left (or none are left).
  over,
}

/// Uses free downloads for [keys] when there are enough left. Keys that
/// already had one (a retry) are free again.
// ponytail: kept in prefs, so a reinstall gives the free downloads again.
FreeDownload useFreeDownloads(SharedPreferences prefs, Iterable<String> keys) {
  final used = prefs.getStringList(freeDownloadsKey) ?? const <String>[];
  final fresh = keys.where((k) => !used.contains(k)).toSet();
  if (fresh.isEmpty) return FreeDownload.allowed;
  if (fresh.length > freeDownloads - used.length) return FreeDownload.over;
  final now = [...used, ...fresh];
  prefs.setStringList(freeDownloadsKey, now);
  return now.length >= freeDownloads ? FreeDownload.last : FreeDownload.allowed;
}

final proStoreProvider = Provider<ProStore>((ref) => InAppPurchaseProStore());

/// Whether Pro is unlocked. The personal build always is. The store build
/// starts from the cached flag (so Pro works offline) and listens to
/// StoreKit for purchases and restores.
// ponytail: refunds aren't detected; add receipt checks if they matter.
class ProNotifier extends Notifier<bool> {
  @override
  bool build() {
    // The Mac app has no IAP: it is always Pro.
    if (!isStore || isMac) return true;
    final store = ref.read(proStoreProvider);
    final sub = store.purchases.listen(_onPurchases);
    ref.onDispose(sub.cancel);
    // Play Billing doesn't re-deliver at launch the way StoreKit does: ask for
    // owned purchases (no UI) so one finished while the app was closed unlocks,
    // and an unacknowledged one is acknowledged before Play refunds it (3 days).
    if (isAndroid) store.restore().catchError((_) {});
    return ref.read(sharedPrefsProvider).getBool(_unlockedKey) ?? false;
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    final store = ref.read(proStoreProvider);
    for (final p in purchases) {
      if (p.productID == proProductId &&
          (p.status == PurchaseStatus.purchased ||
              p.status == PurchaseStatus.restored)) {
        state = true;
        await ref.read(sharedPrefsProvider).setBool(_unlockedKey, true);
      }
      // StoreKit re-delivers every uncompleted transaction on launch; on
      // Play, completing acknowledges. Play can't acknowledge a pending
      // (cash, slow card) purchase: it comes again as purchased.
      if (p.pendingCompletePurchase && p.status != PurchaseStatus.pending) {
        await store.complete(p);
      }
    }
  }

  /// The Pro product (for its localized price), or null when the store
  /// can't be reached.
  Future<ProductDetails?> get product => ref.read(proStoreProvider).product();

  Future<void> buy() async {
    final store = ref.read(proStoreProvider);
    final p = await store.product();
    if (p != null) await store.buy(p);
  }

  Future<void> restore() => ref.read(proStoreProvider).restore();
}

final proProvider = NotifierProvider<ProNotifier, bool>(ProNotifier.new);
