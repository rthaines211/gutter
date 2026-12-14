import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/reading_estimate.dart';
import 'cache_providers.dart';
import 'providers.dart';
import 'source_provider.dart';

/// Device-wide pref: the reader's last learned pace in seconds per page. It's
/// the person's pace, not a server's, so a new source or an offline launch
/// starts from it.
const kReadingPacePref = 'reading_pace_s_per_page';

/// How many recent sessions to ask a Gutter server for.
const _serverSessions = 50;

/// The reader's pace in seconds per page, for every reading-time estimate:
/// the saved pace, or [kDefaultSecondsPerPage] until one is learned.
/// [readingPaceLearnerProvider] updates it.
final readingPaceProvider =
    NotifierProvider<ReadingPaceNotifier, double>(ReadingPaceNotifier.new);

class ReadingPaceNotifier extends Notifier<double> {
  @override
  double build() =>
      ref.read(sharedPrefsProvider).getDouble(kReadingPacePref) ??
      kDefaultSecondsPerPage;

  Future<void> learned(double secondsPerPage) async {
    state = secondsPerPage;
    await ref.read(sharedPrefsProvider).setDouble(kReadingPacePref, secondsPerPage);
  }
}

/// Learns the reader's pace from the active source's recorded sessions, at
/// launch and on every source switch: on-device sessions for Komga, Kavita,
/// OPDS and local comics, the newest sessions from `/stats/history` for a
/// Gutter server. With too little data ([paceFromSessions] returns null), or
/// offline, the current pace stays. The app root watches this; screens only
/// read [readingPaceProvider], so tests that pump a screen make no requests.
final readingPaceLearnerProvider = Provider<void>((ref) {
  ref.watch(activeSourceProvider);
  // Learning writes another provider, so it can't run during this build.
  Future.microtask(() => _learn(ref));
});

Future<void> _learn(Ref ref) async {
  try {
    final pace = paceFromSessions(await _samples(ref));
    if (pace == null || !ref.mounted) return;
    await ref.read(readingPaceProvider.notifier).learned(pace);
  } catch (e) {
    // Offline, no sessions yet, or a server without stats: keep the pace.
    debugPrint('reading pace: $e');
  }
}

Future<List<PaceSample>> _samples(Ref ref) async {
  if (ref.read(isCustomSourceProvider)) {
    final history = await ref
        .read(apiClientProvider)
        .fetchStatsHistory(page: 1, limit: _serverSessions);
    return [
      for (final s in history.sessions)
        (startedAt: s.startedAt, pagesRead: s.pagesRead, durationS: s.durationS),
    ];
  }
  var store = ref.read(localSessionStoreProvider);
  if (store == null) {
    // The store needs the documents folder, which loads at launch.
    await ref.read(docsDirProvider.future);
    if (!ref.mounted) return const [];
    store = ref.read(localSessionStoreProvider);
  }
  return [
    for (final s in await store?.all() ?? const [])
      (startedAt: s.startedAt, pagesRead: s.pagesRead, durationS: s.durationS),
  ];
}
