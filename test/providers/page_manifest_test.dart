import 'dart:ui';

import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/reader_provider.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/app_logger.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../reader/fake_comic_server.dart';

void main() {
  late FakeComicServer server;
  setUp(() async {
    await AppLogger.init(logDirFactory: () async => null);
    server = FakeComicServer();
    await server.start();
  });
  tearDown(() => server.stop());

  ProviderContainer container(SourceType type) {
    final c = ProviderContainer(overrides: [
      activeSourceProvider.overrideWithValue(ServerSource(
          id: 's', name: 'S', type: type, baseUrl: server.url,
          authType: AuthType.none)),
      apiClientProvider.overrideWithValue(ApiClient(baseUrl: server.url, deviceId: 'd')),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  test('fetches and maps zero entries to null', () async {
    server.manifest = const [Size(650, 1000), Size(0, 0)];
    final c = container(SourceType.custom);
    expect(await c.read(pageManifestProvider('c1').future),
        [const Size(650, 1000), null]);
  });

  test('komga source never asks for the manifest', () async {
    server.manifest = const [Size(650, 1000)];
    final c = container(SourceType.komga);
    expect(await c.read(pageManifestProvider('c1').future), isNull);
    expect(server.requestsWhere((r) => r.path.endsWith('/manifest')), isEmpty);
  });
}
