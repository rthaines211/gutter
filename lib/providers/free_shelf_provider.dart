import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../config/platform.dart';
import '../models/free_shelf.dart';
import '../services/app_logger.dart';
import 'cache_providers.dart';

/// Where the live feed is published (the site repo serves it).
const freeShelfFeedUrl = 'https://getgutter.app/free-classics.json';

/// The copy shipped in the app, for a first launch with no network.
const freeShelfAsset = 'assets/free_shelf/free-classics.json';

/// A fetched feed is reused for this long before the next fetch.
const freeShelfMaxAge = Duration(hours: 24);

/// Off until the books are checked and hosted (docs/free-shelf/feed.md): the
/// bundled feed's covers and downloads point at files that don't exist yet, and
/// a first launch would open on them. Off = the first launch, More and the empty
/// Library are as they were before the shelf. Mutable so tests can flip it.
bool freeShelfReady = false;

/// iOS only for now even then: turning it on for Android also means checking
/// Google's data safety answer (docs/app-store/play-console.md). The Mac has
/// no local source.
bool get freeShelfAvailable => freeShelfReady && !isAndroid && !isMac;

/// Plain HTTP for the feed and the downloads: no server credentials ever go
/// with these requests. Tests override it with a fake.
final freeShelfHttpProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// The bundled feed's text. Tests override it.
final freeShelfBundledProvider =
    Provider<Future<String> Function()>((ref) => () => rootBundle.loadString(freeShelfAsset));

/// The shelf: the cached feed while it is fresh, else a fetch (cached on
/// success), else the stale cache, else the bundled copy. `ref.invalidate`
/// after [refreshFreeShelf] to refetch.
final freeShelfProvider = FutureProvider<FreeShelfFeed>((ref) async {
  final docs = await ref.watch(docsDirProvider.future);
  final cache = File(p.join(docs, 'free_shelf', 'feed.json'));
  final client = ref.watch(freeShelfHttpProvider);

  FreeShelfFeed? parse(String text) {
    try {
      return FreeShelfFeed.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } catch (e) {
      AppLogger.instanceOrNull?.sync(
          level: LogLevel.warn,
          message: 'free shelf feed unreadable',
          context: {'error': e.toString()});
      return null;
    }
  }

  FreeShelfFeed? cached;
  var fresh = false;
  try {
    if (await cache.exists()) {
      cached = parse(await cache.readAsString());
      fresh = DateTime.now().difference(await cache.lastModified()) <
          freeShelfMaxAge;
    }
  } catch (_) {}
  if (cached != null && fresh) return cached;

  try {
    final res = await client
        .get(Uri.parse(freeShelfFeedUrl))
        .timeout(const Duration(seconds: 8));
    if (res.statusCode == 200) {
      final text = utf8.decode(res.bodyBytes);
      final feed = parse(text);
      if (feed != null) {
        try {
          await cache.parent.create(recursive: true);
          final tmp = File('${cache.path}.tmp');
          await tmp.writeAsString(text, flush: true);
          await tmp.rename(cache.path);
        } catch (_) {}
        return feed;
      }
    }
  } catch (_) {
    // Offline or slow: fall through to what's on the device.
  }
  if (cached != null) return cached;
  final bundled = parse(await ref.read(freeShelfBundledProvider)());
  return bundled ?? const FreeShelfFeed(schema: 1, title: 'Free classics', sections: []);
});

/// Pull to refresh: drops the cached feed's freshness so the next read
/// fetches, then reloads.
Future<void> refreshFreeShelf(WidgetRef ref) async {
  try {
    final docs = await ref.read(docsDirProvider.future);
    final cache = File(p.join(docs, 'free_shelf', 'feed.json'));
    if (await cache.exists()) {
      await cache.setLastModified(DateTime.fromMillisecondsSinceEpoch(0));
    }
  } catch (_) {}
  ref.invalidate(freeShelfProvider);
  await ref.read(freeShelfProvider.future);
}
