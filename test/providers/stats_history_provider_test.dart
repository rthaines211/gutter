import 'dart:async';

import 'package:comic_reader_app/models/reading_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/providers/cache_providers.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/stats_provider.dart';
import 'package:comic_reader_app/services/api_client.dart';

void main() {
  // Regression: build() used to call _loadPage synchronously, which writes
  // state before build() returns -> "uninitialized provider" crash on first read.
  test('reading statsHistoryProvider does not throw during build', () {
    // build() watches the source's client and session store (history
    // follows source switches); stub them so no platform plugins load.
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(ApiClient(baseUrl: 'http://x', deviceId: 'd')),
      localSessionStoreProvider.overrideWithValue(null),
      isCustomSourceProvider.overrideWithValue(true),
      mirrorLibraryProvider.overrideWith((_) => Stream.value(const [])),
    ]);
    addTearDown(container.dispose);

    expect(() => container.read(statsHistoryProvider), returnsNormally);
    expect(container.read(statsHistoryProvider).sessions, isEmpty);
  });

  test('a load that a refresh replaced does not add its rows', () async {
    final client = _SlowClient();
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(client),
      localSessionStoreProvider.overrideWithValue(null),
      isCustomSourceProvider.overrideWithValue(true),
      mirrorLibraryProvider.overrideWith((_) => Stream.value(const [])),
    ]);
    addTearDown(container.dispose);
    final sub = container.listen(statsHistoryProvider, (_, _) {});
    addTearDown(sub.close);

    await Future.microtask(() {}); // the build() load starts and waits
    final refresh = container.read(statsHistoryProvider.notifier).refresh();
    for (final c in client.calls) {
      c.complete((sessions: [_session()], total: 1));
    }
    await refresh;
    expect(container.read(statsHistoryProvider).sessions, hasLength(1));
  });
}

ReadingSession _session() => ReadingSession(
    id: 1, comicId: 'c', seriesId: 's', seriesName: 'S', comicName: '',
    coverUrl: '', startedAt: DateTime(2026), pagesRead: 5, durationS: 60);

class _SlowClient extends ApiClient {
  _SlowClient() : super(baseUrl: 'http://x', deviceId: 'd');
  final calls = <Completer<({List<ReadingSession> sessions, int total})>>[];

  @override
  Future<({List<ReadingSession> sessions, int total})> fetchStatsHistory(
      {int page = 1, int limit = 20}) {
    final c = Completer<({List<ReadingSession> sessions, int total})>();
    calls.add(c);
    return c.future;
  }
}
