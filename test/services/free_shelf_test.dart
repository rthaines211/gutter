import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:comic_reader_app/models/free_shelf.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/cache_providers.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/download_provider.dart';
import 'package:comic_reader_app/providers/free_shelf_provider.dart';
import 'package:comic_reader_app/providers/local_import_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/services/app_logger.dart';
import 'package:comic_reader_app/services/download_manager.dart';
import 'package:comic_reader_app/services/local_client.dart';
import 'package:comic_reader_app/services/local_import.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';

import '../providers/pro_provider_test.dart' show FakeProStore;

/// A real 1×1 PNG.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

List<int> _cbz() {
  final archive = Archive()
    ..addFile(ArchiveFile.bytes('1.png', _png))
    ..addFile(ArchiveFile.bytes('2.png', _png));
  return ZipEncoder().encodeBytes(archive);
}

Map<String, dynamic> _book(String id,
        {String series = 'Young Romance',
        String? number = '1',
        String download = 'https://getgutter.app/free/x.cbz',
        bool active = true}) =>
    {
      'id': id,
      'series': series,
      'number': number,
      'year': 1947,
      'publisher': 'Prize',
      'download': download,
      'credits': [
        {'role': 'scan', 'name': 'Rangerhouse'},
        {'role': 'edits', 'name': 'Yoc'},
      ],
      'source': {
        'name': 'Digital Comic Museum',
        'url': 'https://digitalcomicmuseum.com/index.php?dlid=26096'
      },
      'active': active,
    };

Map<String, dynamic> _feed(List<Map<String, dynamic>> items,
        {int schema = 1, List<Map<String, dynamic>>? sections}) =>
    {
      'schema': schema,
      'title': 'Free classics',
      'sections': sections ??
          [
            {'id': 'all', 'title': 'All', 'items': [for (final i in items) i['id']]}
          ],
      'items': items,
    };

const _local = ServerSource.local(id: 'loc', isDefault: true);

class _Online extends ConnectivityNotifier {
  @override
  bool build() => true;
}

void main() {
  group('FreeShelfFeed', () {
    test('the bundled feed: 37 books in 6 sections, each with a credit', () {
      final feed = FreeShelfFeed.fromJson(jsonDecode(
              File('assets/free_shelf/free-classics.json').readAsStringSync())
          as Map<String, dynamic>);
      expect(feed.sections.map((s) => s.title),
          ['Horror', 'Crime', 'Sci-fi', 'Adventure', 'Romance', 'Humor']);
      expect(feed.books.length, 37);
      expect(feed.books.map((b) => b.id).toSet().length, 37);
      for (final b in feed.books) {
        expect(b.credits, isNotEmpty, reason: b.id);
        expect(b.sourceName, 'Digital Comic Museum', reason: b.id);
        expect(Uri.parse(b.download).scheme, 'https', reason: b.id);
      }
    });

    test('every bundled book lands in the Library under its own series and '
        'number', () {
      final feed = FreeShelfFeed.fromJson(jsonDecode(
              File('assets/free_shelf/free-classics.json').readAsStringSync())
          as Map<String, dynamic>);
      for (final b in feed.books) {
        final parsed = parseComicFileName(b.fileName);
        expect((parsed.series, parsed.number), (b.series, b.number),
            reason: b.fileName);
      }
    });

    test('inactive books, non-https downloads and empty sections are hidden',
        () {
      final feed = FreeShelfFeed.fromJson(_feed([
        _book('a'),
        _book('b', active: false),
        _book('c', download: 'http://getgutter.app/c.cbz'),
        _book('d', download: ''),
      ], sections: [
        {'id': 'one', 'title': 'One', 'items': ['a', 'b', 'missing']},
        {'id': 'two', 'title': 'Two', 'items': ['c', 'd']},
      ]));
      expect(feed.sections.map((s) => s.title), ['One']);
      expect(feed.books.map((b) => b.id), ['a']);
    });

    test('a malformed book hides that book, not the shelf', () {
      final feed = FreeShelfFeed.fromJson(_feed([
        _book('a'),
        {'id': 'broken'},
      ]));
      expect(feed.books.map((b) => b.id), ['a']);
    });

    test('a newer schema is refused', () {
      expect(() => FreeShelfFeed.fromJson(_feed([_book('a')], schema: 2)),
          throwsFormatException);
    });

    test('title, credit line and what the import keeps', () {
      final b = FreeBook.fromJson(_book('a'));
      expect(b.title, 'Young Romance #1');
      expect(b.subtitle, 'Prize · 1947');
      expect(b.creditLine,
          'Scan: Rangerhouse · Edits: Yoc · via Digital Comic Museum');
      expect(b.importMetadata['publisher'], 'Prize');
      expect(b.importMetadata['credits'], [
        {'role': 'scan', 'name': 'Rangerhouse'},
        {'role': 'edits', 'name': 'Yoc'},
        {'role': 'source', 'name': 'Digital Comic Museum'},
      ]);
      final oneShot =
          FreeBook.fromJson(_book('b', series: 'Rocket to the Moon', number: null));
      expect(oneShot.title, 'Rocket to the Moon');
      expect(oneShot.fileName, 'Rocket to the Moon.cbz');
    });
  });

  test('the shelf stays hidden until its books are hosted', () {
    expect(freeShelfAvailable, isFalse);
    freeShelfReady = true;
    addTearDown(() => freeShelfReady = false);
    expect(freeShelfAvailable, isTrue);
  });

  group('freeShelfProvider', () {
    late Directory tmp;
    setUp(() async {
      await AppLogger.init(logDirFactory: () async => null);
      tmp = Directory.systemTemp.createTempSync('free_shelf_feed');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    ProviderContainer feedContainer(
        Future<http.Response> Function(http.Request) handler) {
      final c = ProviderContainer(overrides: [
        docsDirProvider.overrideWith((_) async => tmp.path),
        freeShelfHttpProvider.overrideWithValue(MockClient(handler)),
        freeShelfBundledProvider.overrideWithValue(() async =>
            jsonEncode(_feed([_book('bundled')]))),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    File cache() => File(p.join(tmp.path, 'free_shelf', 'feed.json'));

    test('a fetched feed is shown and cached', () async {
      var fetches = 0;
      final c = feedContainer((req) async {
        fetches++;
        expect(req.url.toString(), freeShelfFeedUrl);
        return http.Response(jsonEncode(_feed([_book('live')])), 200);
      });
      final feed = await c.read(freeShelfProvider.future);
      expect(feed.books.map((b) => b.id), ['live']);
      expect(cache().existsSync(), true);

      // Fresh cache: no second fetch.
      c.invalidate(freeShelfProvider);
      expect((await c.read(freeShelfProvider.future)).books.single.id, 'live');
      expect(fetches, 1);
    });

    test('offline with nothing cached: the bundled copy', () async {
      final c = feedContainer((_) async => throw const SocketException('off'));
      final feed = await c.read(freeShelfProvider.future);
      expect(feed.books.map((b) => b.id), ['bundled']);
    });

    test('offline with a stale cache: the cache', () async {
      cache().parent.createSync(recursive: true);
      cache().writeAsStringSync(jsonEncode(_feed([_book('old')])));
      cache().setLastModifiedSync(DateTime.now().subtract(const Duration(days: 3)));
      final c = feedContainer((_) async => http.Response('nope', 500));
      final feed = await c.read(freeShelfProvider.future);
      expect(feed.books.map((b) => b.id), ['old']);
    });

    test('a live feed from a newer app version falls back, uncached', () async {
      final c = feedContainer((_) async =>
          http.Response(jsonEncode(_feed([_book('future')], schema: 99)), 200));
      final feed = await c.read(freeShelfProvider.future);
      expect(feed.books.map((b) => b.id), ['bundled']);
      expect(cache().existsSync(), false);
    });
  });

  group('importFree', () {
    late Directory tmp;
    setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
    setUp(() async {
      await AppLogger.init(logDirFactory: () async => null);
      tmp = Directory.systemTemp.createTempSync('free_shelf_import');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<ProviderContainer> container(
        {required Future<http.Response> Function(http.Request) handler,
        ServerSource source = _local}) async {
      SharedPreferences.setMockInitialValues({
        'server_sources': jsonEncode([source.toJson()]),
        'active_source_id': source.id,
      });
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final manager = DownloadManager(baseDir: tmp.path);
      final c = ProviderContainer(overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        proStoreProvider.overrideWithValue(FakeProStore()),
        connectivityProvider.overrideWith(_Online.new),
        docsDirProvider.overrideWith((_) async => tmp.path),
        mirrorDbProvider.overrideWith((ref) {
          final db = MirrorDatabase(NativeDatabase.memory());
          ref.onDispose(db.close);
          return db;
        }),
        downloadManagerProvider.overrideWithValue(manager),
        freeShelfHttpProvider.overrideWithValue(MockClient(handler)),
      ]);
      addTearDown(c.dispose);
      addTearDown(manager.dispose);
      await c.read(docsDirProvider.future);
      return c;
    }

    test('downloads the book into the local library with its credits',
        () async {
      final c = await container(
          handler: (req) async => http.Response.bytes(_cbz(), 200));
      final book = FreeBook.fromJson(_book('young-romance-1'));

      final outcomes =
          await c.read(localImportProvider.notifier).importFree(book);

      expect(outcomes.single.problem, isNull);
      expect(c.read(navigationProvider), NavDestination.library);
      final done = c.read(downloadManagerProvider)!.currentState.completed;
      expect(done.map((i) => (i.seriesName, i.sourceId)),
          [('Young Romance', 'loc')]);
      final client = c.read(apiClientProvider) as LocalClient;
      final credits = await client.fetchIssueCredits(done.single.comicId);
      expect(credits!.map((x) => '${x.role}: ${x.name}'), [
        'scan: Rangerhouse',
        'edits: Yoc',
        'source: Digital Comic Museum',
      ]);
      final info = await client.getComicInfo(done.single.comicId);
      expect((info.series, info.number, info.publisher),
          ('Young Romance', '1', 'Prize'));
      expect(c.read(localImportProvider), isNull);
    });

    test('a second tap says it is already there and still opens the Library',
        () async {
      final c = await container(
          handler: (req) async => http.Response.bytes(_cbz(), 200));
      final book = FreeBook.fromJson(_book('young-romance-1'));
      final import = c.read(localImportProvider.notifier);
      await import.importFree(book);
      c.read(navigationProvider.notifier).go(NavDestination.downloads);

      final again = await import.importFree(book);

      expect(again.single.problem,
          importProblem(LocalImportError.alreadyImported));
      expect(c.read(navigationProvider), NavDestination.library);
    });

    test('from the first launch: the blank default becomes the local source',
        () async {
      const blank = ServerSource(
          id: 'blank',
          name: 'My Server',
          type: SourceType.custom,
          baseUrl: '',
          authType: AuthType.none,
          isDefault: true);
      final c = await container(
          source: blank,
          handler: (req) async => http.Response.bytes(_cbz(), 200));

      await c
          .read(localImportProvider.notifier)
          .importFree(FreeBook.fromJson(_book('young-romance-1')));

      final s = c.read(activeSourceProvider);
      expect((s.id, s.type, s.baseUrl.isNotEmpty), ('blank', SourceType.local, true));
    });

    test('a failed download throws, imports nothing and leaves no busy state',
        () async {
      final c = await container(handler: (req) async => http.Response('', 404));
      final import = c.read(localImportProvider.notifier);

      await expectLater(
          import.importFree(FreeBook.fromJson(_book('young-romance-1'))),
          throwsA(isA<FreeShelfDownloadException>()));

      expect(c.read(localImportProvider), isNull);
      expect(c.read(downloadManagerProvider)!.currentState.completed, isEmpty);
      expect(Directory(p.join(tmp.path, 'downloads')).existsSync() &&
              Directory(p.join(tmp.path, 'downloads')).listSync().isNotEmpty,
          false);
    });

    test('a page that is not a CBZ is refused by the import', () async {
      final c = await container(
          handler: (req) async => http.Response('<html>not found</html>', 200));
      final outcomes = await c
          .read(localImportProvider.notifier)
          .importFree(FreeBook.fromJson(_book('young-romance-1')));
      expect(outcomes.single.problem, importProblem(LocalImportError.notAZip));
    });
  });
}
