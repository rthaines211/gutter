import 'package:in_app_review/in_app_review.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/flavor.dart';
import '../config/platform.dart';

/// Asks for an App Store rating after the reader has finished [threshold]
/// issues, then at most once per app version, after [threshold] more.
/// Apple's dialog caps itself at 3 a year and may not show at all when
/// asked, so a later version asks again rather than never.
class ReviewPrompt {
  // 3, not 10: few new readers finish 10 issues in their first weeks.
  static const threshold = 3;
  static const _countKey = 'review_finished_count';
  // 1.0.7 and earlier: asked once ever. Read only, to carry that ask over.
  static const _askedKey = 'review_prompt_asked';
  static const _askedVersionKey = 'review_asked_version';
  static const _askedAtCountKey = 'review_asked_at_count';
  static const _finishedIdsKey = 'review_finished_ids';

  /// Counts [issueKey] (source id + comic id) as finished, once: a re-read
  /// doesn't count again. Counts from older versions are kept.
  // ponytail: one prefs entry per finished issue; fine for thousands.
  static Future<void> recordFinish(String issueKey) async {
    final p = await SharedPreferences.getInstance();
    final ids = p.getStringList(_finishedIdsKey) ?? const <String>[];
    if (ids.contains(issueKey)) return;
    await p.setStringList(_finishedIdsKey, [...ids, issueKey]);
    await p.setInt(_countKey, (p.getInt(_countKey) ?? 0) + 1);
  }

  static int finishedCount(SharedPreferences p) => p.getInt(_countKey) ?? 0;

  /// Shows the rating dialog when it's due. Call it when the reader leaves a
  /// finished issue (Close, Back to series or Next issue), never mid-page.
  /// True when it asked. [request] and [version] are for tests.
  static Future<bool> maybeAsk(
      {Future<void> Function()? request, String? version}) async {
    if (!isStore) return false; // the personal build isn't on the App Store
    if (isMac) return false; // nor is the Mac app
    final p = await SharedPreferences.getInstance();
    final count = finishedCount(p);
    var askedVersion = p.getString(_askedVersionKey);
    var askedAt = p.getInt(_askedAtCountKey) ?? 0;
    if (askedVersion == null && (p.getBool(_askedKey) ?? false)) {
      // Asked by 1.0.7 or earlier, at a count it didn't keep: count from now.
      askedVersion = '';
      askedAt = count;
      await p.setString(_askedVersionKey, askedVersion);
      await p.setInt(_askedAtCountKey, askedAt);
    }
    final due = askedVersion == null ? threshold : askedAt + threshold;
    if (count < due) return false;
    final current = version ?? await _appVersion();
    if (askedVersion == current) return false;
    await p.setString(_askedVersionKey, current);
    await p.setInt(_askedAtCountKey, count);
    if (request != null) {
      await request();
      return true;
    }
    final review = InAppReview.instance;
    if (await review.isAvailable()) await review.requestReview();
    return true;
  }

  static Future<String> _appVersion() async {
    try {
      return (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      return ''; // no plugin (tests): treated as one unchanging version
    }
  }
}
