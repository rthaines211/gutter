import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/download_provider.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/services/download_manager.dart';
import 'package:comic_reader_app/services/opds_client.dart';
import 'package:comic_reader_app/widgets/page_reader.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

// A comic from a catalog that serves whole files (Calibre-Web, BookOrbit):
// opening it downloads the CBZ, reads the pages from the device, and drops
// the copy when the reader closes.

const _origin = 'https://books.example.com';
const _source = ServerSource(
  id: 'cw',
  name: 'Calibre-Web',
  type: SourceType.opds,
  baseUrl: _origin,
  authType: AuthType.basic,
  username: 'u',
  password: 'p',
  catalogPath: '/opds',
);

List<int> _cbz(int pages) {
  final page = img.encodePng(img.Image(width: 650, height: 1000), level: 1);
  final archive = Archive();
  for (var i = 1; i <= pages; i++) {
    archive.addFile(ArchiveFile.bytes('page$i.png', page));
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(FakeComicServer.new, (s) => server = s, () => server);

  testWidgets('opening a download-only comic gets the file and reads it',
      (tester) async {
    final id = opdsFileComicId('/opds/download/7/cbz/', '/opds');
    final requests = <String>[];
    final body = _cbz(4);
    final manager = DownloadManager(
      baseDir: env.path,
      httpClient: MockClient((req) async {
        requests.add('${req.url}');
        return http.Response.bytes(body, 200);
      }),
      authFor: (_) => _source.authHeaders,
    );
    addTearDown(manager.dispose);

    await pumpReader(tester,
        server: server,
        tempDir: env,
        comicId: id,
        comicPath: 'Saga #1',
        extraPrefs: {'page_fit': 'fitHeight'},
        extraOverrides: [
          activeSourceProvider.overrideWithValue(_source),
          downloadManagerProvider.overrideWithValue(manager),
        ]);
    await tester.pump();
    expect(find.text('Downloading this comic…'), findsOneWidget);

    await settleUntil(tester, () => pageReady(tester));
    expect(find.byType(PageReader), findsOneWidget);
    expect(requests, ['$_origin/opds/download/7/cbz/']);
    final dir = p.join(env.path, 'downloads', 'cw', id);
    expect(Directory(p.join(dir, 'pages')).listSync(), hasLength(4));
    // Read from the device: no page was asked of any server.
    expect(server.requestsWhere((r) => r.path.contains('/pages/')), isEmpty);
    // Not a download the person keeps.
    expect(manager.isDownloaded(id, 'cw'), isFalse);

    await disposeReader(tester);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    expect(Directory(dir).existsSync(), isFalse);
  });

  testWidgets('a file that is not a CBZ says so', (tester) async {
    final id = opdsFileComicId('/opds/download/8/cbr/', '/opds');
    final manager = DownloadManager(
      baseDir: env.path,
      httpClient: MockClient(
          (req) async => http.Response.bytes('Rar!'.codeUnits, 200)),
    );
    addTearDown(manager.dispose);
    await pumpReader(tester,
        server: server,
        tempDir: env,
        comicId: id,
        comicPath: 'Saga #2',
        extraOverrides: [
          activeSourceProvider.overrideWithValue(_source),
          downloadManagerProvider.overrideWithValue(manager),
        ]);
    await settleUntil(
        tester, () => find.textContaining("isn't a CBZ").evaluate().isNotEmpty);
    expect(find.text("Couldn't download this comic. This file isn't a CBZ comic"),
        findsOneWidget);
    expect(manager.currentState.all, isEmpty);
    await disposeReader(tester);
  });
}
