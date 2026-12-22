import 'package:comic_reader_app/config/server_url.dart';
import 'package:comic_reader_app/config/source_urls.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/app_logger.dart';
import 'package:comic_reader_app/services/download_manager.dart'
    show wholeFileMarker;
import 'package:comic_reader_app/services/opds_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Catalogs that serve whole files and no page streaming, written after the
// feeds BookOrbit (server/src/modules/opds/opds.service.ts) and Calibre-Web
// (cps/templates/index.xml, feed.xml) generate.

const _o = 'https://books.example.com';

String _feed(String title, String body, {String next = ''}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<feed xmlns="http://www.w3.org/2005/Atom" '
    'xmlns:dc="http://purl.org/dc/terms/"><title>$title</title><id>f</id>'
    '<updated>2026-12-20T10:00:00Z</updated>'
    '${next.isEmpty ? '' : '<link rel="next" href="$next" type="application/atom+xml;profile=opds-catalog;kind=acquisition"/>'}'
    '$body</feed>';

String _boNav(String id, String title, String href) =>
    '<entry><title>$title</title><id>urn:bookorbit:$id</id>'
    '<updated>2026-12-20T10:00:00Z</updated><content type="text"/>'
    '<link rel="subsection" href="${href.replaceAll('&', '&amp;')}" '
    'type="application/atom+xml;profile=opds-catalog;kind=acquisition"/></entry>';

/// A BookOrbit book: series link "Name #n", cover with the image token, and
/// one acquisition link per file.
String _boBook(int id, String title,
        {String? series, List<(int, String, String)> files = const []}) =>
    '<entry><title>$title</title><id>urn:bookorbit:book:$id</id>'
    '<updated>2026-12-0${id % 9 + 1}T08:00:00.000Z</updated>'
    '<author><name>Someone</name></author><content type="text"/>'
    '${series == null ? '' : '<link rel="http://opds-spec.org/sort/series" href="/api/v1/opds/catalog?seriesId=7" title="$series"/>'}'
    '<link rel="http://opds-spec.org/image" href="/api/v1/opds/$id/cover?t=1.abc" type="image/jpeg"/>'
    '<link rel="http://opds-spec.org/image/thumbnail" href="/api/v1/opds/$id/thumbnail?t=1.abc" type="image/jpeg"/>'
    '${[for (final f in files) '<link rel="http://opds-spec.org/acquisition" href="/api/v1/opds/$id/download?fileId=${f.$1}" type="${f.$2}" title="${f.$3}"/>'].join()}'
    '</entry>';

const _cbz = 'application/vnd.comicbook+zip';
const _cbr = 'application/vnd.comicbook-rar';

Map<String, String> bookOrbit() => {
      '$_o/api/v1/opds': _feed('bookorbit OPDS Catalog', [
        _boNav('all', 'All Books', '/api/v1/opds/catalog'),
        _boNav('recent', 'Recent Books', '/api/v1/opds/recent'),
        _boNav('surprise', 'Random Books', '/api/v1/opds/surprise'),
        _boNav('authors', 'Authors', '/api/v1/opds/authors'),
        _boNav('smartScopes', 'SmartScopes', '/api/v1/opds/smart-scopes'),
        _boNav('series', 'Series', '/api/v1/opds/series'),
      ].join()),
      // Newest first, as BookOrbit's default sort, over two pages.
      '$_o/api/v1/opds/catalog': _feed(
          'Catalog',
          [
            _boBook(3, 'Saga #3', series: 'Saga #3', files: [(30, _cbz, 'CBZ')]),
            _boBook(1, 'Saga #1', series: 'Saga #1', files: [(10, _cbz, 'CBZ')]),
            // A CBR and a CBZ of the same book: the CBZ.
            _boBook(2, 'Saga #2',
                series: 'Saga #2', files: [(20, _cbr, 'CBR'), (21, _cbz, 'CBZ')]),
          ].join(),
          next: '/api/v1/opds/catalog?page=2&size=50'),
      '$_o/api/v1/opds/catalog?page=2&size=50': _feed('Catalog', [
        _boBook(4, 'Rat Queens 001', files: [(40, _cbz, 'CBZ')]),
        _boBook(5, 'Only a CBR', series: 'Rat Queens #2', files: [(50, _cbr, 'CBR')]),
        _boBook(6, 'A Novel', files: [(60, 'application/epub+zip', 'EPUB')]),
      ].join()),
      '$_o/api/v1/opds/series': _feed('Series',
          _boNav('series:7', 'Saga', '/api/v1/opds/catalog?seriesId=7')),
      '$_o/api/v1/opds/catalog?seriesId=7': _feed('Catalog',
          _boBook(1, 'Saga #1', series: 'Saga #1', files: [(10, _cbz, 'CBZ')])),
    };

String _cwNav(String title, String href) =>
    '<entry><title>$title</title><link href="$href" '
    'type="application/atom+xml;profile=opds-catalog"/><id>$href</id></entry>';

String _cwBook(int id, String title, {String? series}) =>
    '<entry><title>$title</title><id>urn:uuid:$id</id>'
    '<updated>2026-11-0${id}T08:00:00+00:00</updated>'
    '<content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">'
    '${series == null ? '' : 'SERIES: $series<br/>'}</div></content>'
    '<link type="image/jpeg" href="/opds/cover/$id" rel="http://opds-spec.org/image"/>'
    '<link type="image/jpeg" href="/opds/cover/$id" rel="http://opds-spec.org/image/thumbnail"/>'
    '<link rel="http://opds-spec.org/acquisition" href="/opds/download/$id/cbz/" '
    'length="1000" title="CBZ" mtime="x" type="application/x-cbz"/>'
    '</entry>';

Map<String, String> calibreWeb() => {
      '$_o/opds': _feed('Calibre-Web', [
        _cwNav('Alphabetical Books', '/opds/books'),
        _cwNav('Hot Books', '/opds/hot'),
        _cwNav('Top Rated Books', '/opds/rated'),
        _cwNav('Recently added Books', '/opds/new'),
        _cwNav('Random Books', '/opds/discover'),
        _cwNav('Read Books', '/opds/readbooks'),
        _cwNav('Unread Books', '/opds/unreadbooks'),
        _cwNav('Authors', '/opds/author'),
        _cwNav('Categories', '/opds/category'),
        _cwNav('Series', '/opds/series'),
        _cwNav('Languages', '/opds/language'),
        _cwNav('File formats', '/opds/formats'),
        _cwNav('Shelves', '/opds/shelfindex'),
      ].join()),
      '$_o/opds/books': _feed('Books', _cwNav('M', '/opds/books/letter/m')),
      '$_o/opds/books/letter/m': _feed('M', [
        _cwBook(2, 'Monstress Vol. 2', series: 'Monstress [2.00]'),
        _cwBook(1, 'Monstress Vol. 1', series: 'Monstress [1.00]'),
        _cwBook(3, 'Maus 001'),
      ].join()),
      '$_o/opds/series': _feed('Series', _cwNav('M', '/opds/series/letter/m')),
      '$_o/opds/series/letter/m':
          _feed('M', _cwNav('Monstress', '/opds/series/4')),
      '$_o/opds/series/4': _feed('Monstress', [
        _cwBook(1, 'Monstress Vol. 1', series: 'Monstress [1.00]'),
        _cwBook(2, 'Monstress Vol. 2', series: 'Monstress [2.00]'),
      ].join()),
    };

OpdsClient client(Map<String, String> feeds, String catalogPath,
        List<http.Request> requests) =>
    OpdsClient(
      baseUrl: _o,
      catalogPath: catalogPath,
      deviceId: 'd',
      authHeaders: const {'Authorization': 'Basic dTpw'},
      httpClient: MockClient((req) async {
        requests.add(req);
        final body = feeds[req.url.toString()];
        return body == null ? http.Response('nope', 404) : http.Response(body, 200);
      }),
    );

List<Map<String, dynamic>> issuesOf(Map<String, dynamic> series) =>
    (series['issues'] as List).cast<Map<String, dynamic>>();

void main() {
  setUp(() => AppLogger.init(logDirFactory: () async => null));
  tearDown(AppLogger.resetForTest);

  group('parsing', () {
    test('a CBZ link is found by type, extension or format title', () {
      bool cbz(String type, String href, [String title = '']) =>
          OpdsLink('http://opds-spec.org/acquisition', href, type, null, title)
              .isCbz;
      expect(cbz('application/vnd.comicbook+zip', '/d/1'), isTrue);
      expect(cbz('application/x-cbz', '/d/1'), isTrue);
      expect(cbz('', '/files/Saga 001.cbz'), isTrue);
      expect(cbz('application/zip', '/d/1', 'CBZ'), isTrue);
      expect(cbz('application/octet-stream', '/d/x.CBZ?token=1'), isTrue);
      expect(cbz('application/vnd.comicbook-rar', '/d/1.cbz'), isFalse);
      expect(cbz('application/pdf', '/d/1'), isFalse);
      expect(cbz('', '/d/1.cbr'), isFalse);
    });

    test('series hints: BookOrbit link title, Calibre-Web content', () {
      final bo = parseOpdsFeed(_feed('x', _boBook(1, 'Saga #12', series: 'Saga #12')))
          .entries
          .single;
      expect(bo.seriesHint, (name: 'Saga', number: '12'));
      final cw = parseOpdsFeed(_feed('x', _cwBook(1, 'M', series: 'Monstress [2.50]')))
          .entries
          .single;
      expect(cw.seriesHint, (name: 'Monstress', number: '2.5'));
      final none = parseOpdsFeed(_feed('x', _cwBook(1, 'Maus 001'))).entries.single;
      expect(none.seriesHint, isNull);
    });
  });

  group('BookOrbit', () {
    test('books are grouped by their series, in number order, CBZ only',
        () async {
      final requests = <http.Request>[];
      final sync = await client(bookOrbit(), '/api/v1/opds', requests)
          .fetchSync(since: 0);
      final names = [for (final s in sync.series) s['name']];
      expect(names, unorderedEquals(['Saga', 'Rat Queens']));

      final saga = sync.series.firstWhere((s) => s['name'] == 'Saga');
      final issues = issuesOf(saga);
      expect([for (final i in issues) i['name']], ['Saga #1', 'Saga #2', 'Saga #3']);
      expect([for (final i in issues) i['number']], ['1', '2', '3']);
      // The page count comes with the file.
      expect(issues.every((i) => !i.containsKey('total_pages')), isTrue);
      expect(issues.first['cover_url'], '/api/v1/opds/1/thumbnail?t=1.abc');
      expect(saga['cover_url'], startsWith('/api/v1/opds/'));
      expect(issues.every((i) => isOpdsFileComic(i['id'] as String)), isTrue);
      expect(saga['updated_at'], isNotNull);

      // No series named: the file name's series and number.
      final rq = issuesOf(sync.series.firstWhere((s) => s['name'] == 'Rat Queens'));
      expect([for (final i in rq) (i['name'], i['number'])], [('Rat Queens 001', '1')]);

      // Recent, Random, Authors and SmartScopes are views: never read.
      final paths = [for (final r in requests) r.url.toString()];
      expect(paths.where((p) => RegExp('recent|surprise|authors|smart').hasMatch(p)),
          isEmpty);
      expect(paths.toSet(), hasLength(paths.length));
      expect(sync.progressIds, hasLength(4));
      expect(sync.seriesIds, [for (final s in sync.series) s['id']]);
    });

    test("the CBZ's own download link, on the source's origin", () async {
      final c = client(bookOrbit(), '/api/v1/opds', []);
      final sync = await c.fetchSync(since: 0);
      final saga2 = issuesOf(sync.series.firstWhere((s) => s['name'] == 'Saga'))[1];
      final id = saga2['id'] as String;
      const source = ServerSource(
          id: 's',
          name: 'BookOrbit',
          type: SourceType.opds,
          baseUrl: _o,
          authType: AuthType.basic,
          username: 'u',
          password: 'p',
          catalogPath: '/api/v1/opds');
      expect(source.comicDownload(id),
          '$_o/api/v1/opds/2/download?fileId=21$wholeFileMarker');
      // No pages to stream: the reader reads it from the device.
      expect(c.pageUrl(id, 0), '');
      expect(source.page(id, 0), '');
      await expectLater(c.getComicInfo(id), throwsA(isA<ApiException>()));
    });

    test('a named series opens from the last crawl', () async {
      final requests = <http.Request>[];
      final c = client(bookOrbit(), '/api/v1/opds', requests);
      final sync = await c.fetchSync(since: 0);
      final id = sync.series.firstWhere((s) => s['name'] == 'Saga')['id'] as String;
      final before = requests.length;
      final detail = await c.fetchSeriesDetail(id);
      expect(detail.issues.map((i) => i.name), ['Saga #1', 'Saga #2', 'Saga #3']);
      expect(requests, hasLength(before));
      // A fresh client crawls once to find it.
      final fresh = client(bookOrbit(), '/api/v1/opds', []);
      expect((await fresh.fetchSeriesDetail(id)).issues, hasLength(3));
      await expectLater(
          fresh.fetchSeriesDetail(opdsNamedSeriesId('nope')),
          throwsA(isA<ApiException>()));
    });
  });

  group('Calibre-Web', () {
    test('series from the content, views skipped, each book once', () async {
      final requests = <http.Request>[];
      final sync =
          await client(calibreWeb(), '/opds', requests).fetchSync(since: 0);
      expect([for (final s in sync.series) s['name']],
          unorderedEquals(['Monstress', 'Maus']));
      final monstress = issuesOf(sync.series.firstWhere((s) => s['name'] == 'Monstress'));
      expect([for (final i in monstress) (i['name'], i['number'])],
          [('Monstress Vol. 1', '1'), ('Monstress Vol. 2', '2')]);
      final paths = [for (final r in requests) r.url.path];
      for (final view in [
        'hot', 'rated', 'new', 'discover', 'readbooks', 'unreadbooks',
        'author', 'category', 'language', 'formats', 'shelfindex'
      ]) {
        expect(paths, isNot(contains('/opds/$view')), reason: view);
      }
      expect(paths, containsAll(['/opds/books', '/opds/series/4']));
      expect(requests.every((r) => r.headers['Authorization'] == 'Basic dTpw'),
          isTrue);
    });
  });

  test('opdsCatalogCandidates: a bare address tries the known catalog paths',
      () {
    expect(opdsCatalogCandidates('https://books.example.com'), [
      'https://books.example.com',
      'https://books.example.com/api/v1/opds',
      'https://books.example.com/opds',
      'https://books.example.com/opds/v1.2/catalog',
    ]);
    expect(opdsCatalogCandidates('http://nas.local:8083/opds'),
        ['http://nas.local:8083/opds']);
  });
}
