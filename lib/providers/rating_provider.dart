import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/mirror/mirror_database.dart';
import '../services/mirror/sync_engine.dart';
import '../services/sync_queue.dart';
import 'cache_providers.dart';
import 'mirror_provider.dart';
import 'providers.dart';

/// comicId -> stars (1-5), from the mirror.
final ratingsProvider = StreamProvider<Map<String, int>>((ref) {
  return ref.watch(mirrorDbProvider).watchRatings();
});

typedef RatingSummary = ({
  int count,
  double average,
  List<int> distribution,
  List<({String name, double avg, int n})> topSeries,
});

/// Stats card numbers. Comics missing from [comicToSeries] still count in
/// count/average/distribution but not in topSeries.
RatingSummary summarizeRatings(Map<String, int> ratings,
    Map<String, String> comicToSeries, Map<String, String> seriesNames) {
  final dist = List.filled(5, 0);
  final bySeries = <String, List<int>>{};
  for (final e in ratings.entries) {
    dist[e.value - 1]++;
    final sid = comicToSeries[e.key];
    if (sid != null) bySeries.putIfAbsent(sid, () => []).add(e.value);
  }
  final top = [
    for (final e in bySeries.entries)
      if (e.value.length >= 2)
        (
          name: seriesNames[e.key] ?? '',
          avg: e.value.reduce((a, b) => a + b) / e.value.length,
          n: e.value.length,
        )
  ]..sort((a, b) {
      final c = b.avg.compareTo(a.avg);
      if (c != 0) return c;
      final n = b.n.compareTo(a.n);
      return n != 0 ? n : a.name.compareTo(b.name);
    });
  final count = ratings.length;
  return (
    count: count,
    average: count == 0 ? 0 : ratings.values.reduce((a, b) => a + b) / count,
    distribution: dist,
    topSeries: top.take(5).toList(),
  );
}

final ratedSeriesProvider = StreamProvider((ref) {
  return ref.watch(mirrorDbProvider).watchRatedSeries();
});

final ratingSummaryProvider = Provider<RatingSummary?>((ref) {
  final ratings = ref.watch(ratingsProvider).value;
  if (ratings == null) return null;
  final series = ref.watch(ratedSeriesProvider).value;
  return summarizeRatings(
      ratings, series?.comicToSeries ?? {}, series?.names ?? {});
});

/// Header label for a series: average and count of its rated issues.
String? seriesRatingLabel(Iterable<int> stars) {
  if (stars.isEmpty) return null;
  final avg = stars.reduce((a, b) => a + b) / stars.length;
  return '★ ${avg.toStringAsFixed(1)} · ${stars.length} rated';
}

final ratingActionsProvider = Provider<RatingActions>((ref) {
  return RatingActions(
    db: ref.watch(mirrorDbProvider),
    outbox: ref.watch(syncQueueProvider),
    syncEngine: ref.watch(syncEngineProvider),
    isGutter: ref.watch(isCustomSourceProvider),
  );
});

/// Local-first rating writes. The mirror always updates; the server only hears
/// about it on a Gutter server that has announced rating support (otherwise
/// the first `ratings` key in /sync backfills everything).
class RatingActions {
  final MirrorDatabase db;
  final SyncQueue? outbox;
  final SyncEngine? syncEngine;
  final bool isGutter;

  RatingActions({
    required this.db,
    required this.outbox,
    required this.syncEngine,
    required this.isGutter,
  });

  Future<void> rate(String comicId, int stars) async {
    final now = DateTime.now();
    await db.setRatingLocal(comicId, stars, now);
    if (!isGutter || !await db.ratingsSupported()) return;
    await outbox?.enqueue({
      'type': 'rating',
      'payload': {
        'comic_id': comicId,
        'stars': stars,
        'rated_at': now.millisecondsSinceEpoch,
      },
    });
    unawaited(syncEngine?.sync().catchError((_) {}));
  }

  Future<void> clear(String comicId) => rate(comicId, 0);
}

/// "Rate issues when finished": shows stars on the end card.
final ratingPromptProvider =
    NotifierProvider<RatingPromptNotifier, bool>(RatingPromptNotifier.new);

class RatingPromptNotifier extends Notifier<bool> {
  static const _key = 'rating_prompt';

  @override
  bool build() => ref.watch(sharedPrefsProvider).getBool(_key) ?? true;

  Future<void> set(bool on) async {
    state = on;
    await ref.read(sharedPrefsProvider).setBool(_key, on);
  }
}
