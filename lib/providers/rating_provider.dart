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
