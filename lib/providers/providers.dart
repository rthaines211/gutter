import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/local_session_store.dart';
import 'cache_providers.dart';
import '../services/source_auth_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/flavor.dart';
import '../config/platform.dart';
import '../config/server_config.dart';
import '../models/server_source.dart';
import '../services/api_client.dart';
import '../services/kavita_client.dart';
import '../services/komga_client.dart';
import '../services/label_client.dart';
import '../services/local_client.dart';
import '../services/opds_client.dart';
import 'connectivity_provider.dart';
import 'source_provider.dart';

final sharedPrefsProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('Must be overridden in main');
});

final serverConfigProvider = Provider<ServerConfig>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  return ServerConfig(prefs);
});

/// Client for the active source: [KomgaClient] for Komga, [KavitaClient] for
/// Kavita, [OpdsClient] for OPDS, else the Gutter server's [ApiClient].
/// Rebuilds when active source changes.
final apiClientProvider = Provider<ApiClient>((ref) {
  return clientFor(
    ref.watch(activeSourceProvider),
    deviceId: ref.watch(serverConfigProvider).deviceId,
    sessions: ref.watch(localSessionStoreProvider),
    docsDir: ref.watch(docsDirProvider).value,
    onRequestOutcome: (reachedServer) =>
        ref.read(connectivityProvider.notifier).reportOutcome(reachedServer),
  );
});

/// The client for [source]'s server type, carrying its credentials.
ApiClient clientFor(ServerSource source,
        {required String deviceId,
        RequestOutcomeCallback? onRequestOutcome,
        LocalSessionStore? sessions,
        String? docsDir}) =>
    switch (source.type) {
      SourceType.local => LocalClient(
          libraryDir:
              docsDir == null ? null : '$docsDir/downloads/${source.id}',
          deviceId: deviceId,
          onRequestOutcome: onRequestOutcome,
          sessions: sessions,
        ),
      SourceType.komga => KomgaClient(
          baseUrl: source.baseUrl,
          deviceId: deviceId,
          authHeaders: source.authHeaders,
          onRequestOutcome: onRequestOutcome,
          sessions: sessions,
        ),
      SourceType.kavita => KavitaClient(
          baseUrl: source.baseUrl,
          deviceId: deviceId,
          authHeaders: source.authHeaders,
          onRequestOutcome: onRequestOutcome,
          sessions: sessions,
        ),
      SourceType.opds => OpdsClient(
          baseUrl: source.baseUrl,
          catalogPath: source.catalogPath ?? '',
          deviceId: deviceId,
          authHeaders: source.authHeaders,
          onRequestOutcome: onRequestOutcome,
          sessions: sessions,
        ),
      SourceType.custom => ApiClient(
          baseUrl: source.baseUrl,
          deviceId: deviceId,
          authHeaders: source.authHeaders,
          onRequestOutcome: onRequestOutcome,
        ),
    };

/// Auth headers for an image at [url]: the active source's credentials when
/// [url] is on that source's server, nothing otherwise. Creator, review and
/// volume sheets show raw ComicVine/Metron image URLs, which must not get the
/// server password. The boundary check stops `https://my.server.evil.com`
/// passing as `https://my.server`.
Map<String, String> imageHeadersFor(ServerSource source, String url) {
  var base = source.baseUrl;
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  if (base.isEmpty) return const {};
  final sameOrigin = url == base ||
      url.startsWith('$base/') ||
      url.startsWith('$base?');
  return sameOrigin ? source.authHeaders : const {};
}

/// [imageHeadersFor] the active source, for widgets without a `ref` (read once
/// per build).
Map<String, String> imageHeadersOf(BuildContext context, String url) =>
    imageHeadersFor(
        ProviderScope.containerOf(context).read(activeSourceProvider), url);

/// Client for the panel label server, proxied at `<baseUrl>/labeller/`.
final labelClientProvider = Provider<LabelClient>((ref) {
  final api = ref.watch(apiClientProvider);
  return LabelClient(baseUrl: api.baseUrl, authHeaders: api.authHeaders);
});

/// Whether the active source is a Gutter server (vs Komga, Kavita, OPDS or
/// local files).
final isCustomSourceProvider = Provider<bool>((ref) {
  final source = ref.watch(activeSourceProvider);
  return source.type == SourceType.custom;
});

/// Whether the active source is "On this device": imported files, no server.
final isLocalSourceProvider = Provider<bool>(
    (ref) => ref.watch(activeSourceProvider).type == SourceType.local);

/// Whether the Gutter server's personal features run (Remote, push,
/// Creators, Review, Arcs): a personal build on a Gutter server. Komga and
/// Kavita answer those endpoints with their web app's HTML, OPDS with 404s.
final gutterFeaturesProvider = Provider<bool>(
    (ref) => !isStore && ref.watch(isCustomSourceProvider));

/// Inbox, Arcs and Creators: the personal features, plus the Mac store app
/// on a Gutter server (its bundled one).
final libraryFeaturesProvider = Provider<bool>((ref) =>
    ref.watch(gutterFeaturesProvider) ||
    (isMac && ref.watch(isCustomSourceProvider)));

/// Points [SourceAuthClient] (image loads, cover sync) at the active source
/// and its credentials. Watched by the app root.
final sourceAuthSyncProvider = Provider<void>((ref) {
  final source = ref.watch(activeSourceProvider);
  final docsDir = source.type == SourceType.local
      ? ref.watch(docsDirProvider).value
      : null;
  SourceAuthClient.use(source.baseUrl, source.authHeaders,
      localDir: docsDir == null ? null : '$docsDir/downloads/${source.id}');
});

