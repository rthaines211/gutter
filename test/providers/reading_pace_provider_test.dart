import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/reading_estimate.dart';
import 'package:comic_reader_app/models/reading_session.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/cache_providers.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/reading_pace_provider.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/local_session_store.dart';

const _komga = ServerSource(
    id: 'k', name: 'Komga', type: SourceType.komga,
    baseUrl: 'https://k.example', authType: AuthType.none);

/// A Gutter server whose history is [sessions].
class _HistoryClient extends ApiClient {
  final List<ReadingSession> sessions;
  int? askedLimit;
  _HistoryClient(this.sessions) : super(baseUrl: 'http://x', deviceId: 'd');

  @override
  Future<({List<ReadingSession> sessions, int total})> fetchStatsHistory(
      {int page = 1, int limit = 20}) async {
    askedLimit = limit;
    return (sessions: sessions, total: sessions.length);
  }
}

ReadingSession _session(int i, int pages, int seconds) => ReadingSession(
    id: i, comicId: 'c$i', seriesId: 's', seriesName: '', comicName: '',
    coverUrl: '', startedAt: DateTime(2026, 12, 1 + i),
    pagesRead: pages, durationS: seconds);

Future<double> _settle(ProviderContainer c) async {
  c.read(readingPaceLearnerProvider);
  // Let the learning microtask and its file/HTTP reads finish.
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return c.read(readingPaceProvider);
}

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pace_');
  });
  tearDown(() => dir.delete(recursive: true));

  Future<LocalSessionStore> store(List<(int, int)> sessions) async {
    final s = LocalSessionStore('${dir.path}/sessions.json');
    var day = 1;
    for (final (pages, seconds) in sessions) {
      await s.append(LocalSession(
          comicId: 'c$day', seriesId: 's', startedAt: DateTime(2026, 12, day++),
          pagesRead: pages, durationS: seconds));
    }
    return s;
  }

  test('starts at 30 s a page with no saved pace and too few sessions', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      activeSourceProvider.overrideWithValue(_komga),
      isCustomSourceProvider.overrideWithValue(false),
      localSessionStoreProvider.overrideWithValue(await store([(20, 400)])),
    ]);
    addTearDown(c.dispose);
    expect(await _settle(c), kDefaultSecondsPerPage);
    expect(prefs.getDouble(kReadingPacePref), isNull);
  });

  test('learns the pace from on-device sessions and saves it', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      activeSourceProvider.overrideWithValue(_komga),
      isCustomSourceProvider.overrideWithValue(false),
      localSessionStoreProvider.overrideWithValue(
          await store([for (var i = 0; i < 5; i++) (24, 480)])), // 20 s
    ]);
    addTearDown(c.dispose);
    expect(await _settle(c), 20);
    expect(prefs.getDouble(kReadingPacePref), 20);
  });

  test('a saved pace is used until new data says otherwise', () async {
    SharedPreferences.setMockInitialValues({kReadingPacePref: 18.0});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      activeSourceProvider.overrideWithValue(_komga),
      isCustomSourceProvider.overrideWithValue(false),
      localSessionStoreProvider.overrideWithValue(await store(const [])),
    ]);
    addTearDown(c.dispose);
    expect(c.read(readingPaceProvider), 18);
    expect(await _settle(c), 18);
  });

  test('a Gutter server learns from its newest sessions', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = _HistoryClient([for (var i = 0; i < 6; i++) _session(i, 20, 800)]);
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      activeSourceProvider.overrideWithValue(_komga),
      isCustomSourceProvider.overrideWithValue(true),
      apiClientProvider.overrideWithValue(client),
    ]);
    addTearDown(c.dispose);
    expect(await _settle(c), 40);
    expect(client.askedLimit, 50);
  });

  test('a server error keeps the current pace', () async {
    SharedPreferences.setMockInitialValues({kReadingPacePref: 25.0});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      activeSourceProvider.overrideWithValue(_komga),
      isCustomSourceProvider.overrideWithValue(true),
      apiClientProvider.overrideWith((_) => throw StateError('offline')),
    ]);
    addTearDown(c.dispose);
    expect(await _settle(c), 25);
  });
}
