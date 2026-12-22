import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:comic_reader_app/models/download_item.dart';
import 'package:comic_reader_app/services/download_manager.dart';
import 'package:comic_reader_app/services/page_fetcher.dart'
    show DownloadCancelled, wholeFileName;

// Catalogs that serve whole files (Calibre-Web, BookOrbit): the CBZ is
// fetched once, unpacked into pages/, and read like any download.

List<int> cbz(Map<String, List<int>> entries) {
  final archive = Archive();
  entries.forEach((n, bytes) => archive.addFile(ArchiveFile.bytes(n, bytes)));
  return ZipEncoder().encodeBytes(archive);
}

const fileUrl = 'http://books.local/opds/download/7/cbz/';

/// Serves [body] at [fileUrl]; [requests] logs URLs and auth.
http.Client fileClient(List<int> body,
        {List<String>? requests, int status = 200, Completer<void>? gate}) =>
    MockClient((req) async {
      requests?.add('${req.url} ${req.headers['Authorization']}');
      if (req.url.toString() != fileUrl) return http.Response('nope', 404);
      await gate?.future;
      return http.Response.bytes(body, status);
    });

Future<void> pumpUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('pumpUntil timed out');
    await Future.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory tempDir;
  String comicDir(String id) => p.join(tempDir.path, 'downloads', 'src1', id);
  Map<String, dynamic> metadata(String id) =>
      jsonDecode(File(p.join(comicDir(id), 'metadata.json')).readAsStringSync())
          as Map<String, dynamic>;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('wholefile_test_');
  });
  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  final threePages = cbz({
    'Saga 001/page10.jpg': [10],
    'Saga 001/page2.jpg': [2],
    'Saga 001/page1.png': [1],
    '__MACOSX/._page1.png': [0],
    'ComicInfo.xml': utf8.encode('<ComicInfo/>'),
  });

  void enqueue(DownloadManager m, {String id = 'c1'}) => m.enqueue(
        comicId: id,
        sourceId: 'src1',
        seriesId: 's1',
        seriesName: 'Saga',
        comicName: 'Saga #1',
        comicUrl: '$fileUrl$wholeFileMarker',
        headers: const {},
      );

  Future<void> fetch(DownloadManager m, {String id = 'c1'}) => m.fetchToRead(
        comicId: id,
        sourceId: 'src1',
        seriesId: 's1',
        seriesName: 'Saga',
        comicName: 'Saga #1',
        comicUrl: '$fileUrl$wholeFileMarker',
        headers: const {},
      );

  test('a download fetches the file once and unpacks its pages in order',
      () async {
    final requests = <String>[];
    final m = DownloadManager(
      baseDir: tempDir.path,
      httpClient: fileClient(threePages, requests: requests),
      authFor: (_) => {'Authorization': 'Basic dTpw'},
    );
    enqueue(m);
    await pumpUntil(() => m.isDownloaded('c1', 'src1'));

    expect(requests, ['$fileUrl Basic dTpw']);
    final pages = Directory(p.join(comicDir('c1'), 'pages'))
        .listSync()
        .map((f) => p.basename(f.path))
        .toList()
      ..sort();
    expect(pages, ['001.png', '002.jpg', '003.jpg']);
    expect(File(p.join(comicDir('c1'), 'pages', '003.jpg')).readAsBytesSync(), [10]);
    expect(File(p.join(comicDir('c1'), wholeFileName)).existsSync(), isFalse);
    expect(metadata('c1')['page_count'], 3);
    expect(metadata('c1').containsKey('temporary'), isFalse);
    m.dispose();
  });

  test('a file that is not a CBZ fails with words, and leaves nothing',
      () async {
    final m = DownloadManager(
        baseDir: tempDir.path, httpClient: fileClient(utf8.encode('Rar!...')));
    enqueue(m);
    await pumpUntil(() => m.currentState.completed.isNotEmpty);
    final item = m.currentState.completed.single;
    expect(item.status, DownloadStatus.failed);
    expect(item.error, "This file isn't a CBZ comic");
    expect(Directory(comicDir('c1')).existsSync(), isFalse);
    m.dispose();
  });

  group('fetchToRead', () {
    test('gets the comic for the reader without listing it as a download',
        () async {
      final m = DownloadManager(
          baseDir: tempDir.path, httpClient: fileClient(threePages));
      await fetch(m);
      expect(File(p.join(comicDir('c1'), 'metadata.json')).existsSync(), isTrue);
      expect(metadata('c1')['temporary'], isTrue);
      expect(m.isDownloaded('c1', 'src1'), isFalse);
      expect(m.currentState.all, isEmpty);

      await m.discardTemporary('c1', 'src1');
      expect(Directory(comicDir('c1')).existsSync(), isFalse);
      m.dispose();
    });

    test('a Download tap while reading keeps it', () async {
      final m = DownloadManager(
          baseDir: tempDir.path, httpClient: fileClient(threePages));
      await fetch(m);
      enqueue(m);
      expect(m.isDownloaded('c1', 'src1'), isTrue);
      expect(metadata('c1').containsKey('temporary'), isFalse);
      await m.discardTemporary('c1', 'src1');
      expect(Directory(comicDir('c1')).existsSync(), isTrue);
      m.dispose();
    });

    test('a Download tap while it is still coming keeps it', () async {
      final gate = Completer<void>();
      final m = DownloadManager(
          baseDir: tempDir.path,
          httpClient: fileClient(threePages, gate: gate));
      final read = fetch(m);
      await pumpUntil(() => m.currentState.queue.isNotEmpty);
      enqueue(m);
      gate.complete();
      await read;
      expect(m.isDownloaded('c1', 'src1'), isTrue);
      expect(metadata('c1').containsKey('temporary'), isFalse);
      m.dispose();
    });

    test('goes ahead of downloads already waiting', () async {
      final gate = Completer<void>();
      final order = <String>[];
      final m = DownloadManager(
        baseDir: tempDir.path,
        httpClient: MockClient((req) async {
          order.add(req.url.path);
          await gate.future;
          return http.Response.bytes(threePages, 200);
        }),
      );
      for (final id in ['a', 'b']) {
        m.enqueue(
            comicId: id,
            sourceId: 'src1',
            seriesId: 's1',
            seriesName: 'Saga',
            comicName: id,
            comicUrl: 'http://books.local/$id.cbz$wholeFileMarker',
            headers: const {});
      }
      final read = m.fetchToRead(
          comicId: 'r',
          sourceId: 'src1',
          seriesId: 's1',
          seriesName: 'Saga',
          comicName: 'r',
          comicUrl: 'http://books.local/r.cbz$wholeFileMarker',
          headers: const {});
      expect(m.currentState.queue.map((i) => i.comicId), ['a', 'r', 'b']);
      gate.complete();
      await read;
      // b downloads next: let it land before tearDown deletes tempDir.
      await pumpUntil(() => m.currentState.queue.isEmpty);
      m.dispose();
    });

    test('a failure reaches the reader, and Downloads lists nothing', () async {
      final m = DownloadManager(
          baseDir: tempDir.path,
          httpClient: fileClient(const [], status: 500));
      await expectLater(fetch(m), throwsA(isA<Exception>()));
      expect(m.currentState.all, isEmpty);
      expect(Directory(comicDir('c1')).existsSync(), isFalse);
      m.dispose();
    });

    test('closing the reader while it comes cancels it', () async {
      final gate = Completer<void>();
      final m = DownloadManager(
          baseDir: tempDir.path,
          httpClient: fileClient(threePages, gate: gate));
      // Something else downloading, so the read waits in the queue.
      m.enqueue(
          comicId: 'other',
          sourceId: 'src1',
          seriesId: 's1',
          seriesName: 'Saga',
          comicName: 'other',
          comicUrl: '$fileUrl$wholeFileMarker',
          headers: const {});
      await pumpUntil(() => m.currentState.active != null);
      final read = expectLater(fetch(m), throwsA(isA<DownloadCancelled>()));
      await m.discardTemporary('c1', 'src1');
      await read;
      expect(m.currentState.queue.map((i) => i.comicId), ['other']);
      gate.complete();
      await pumpUntil(() => m.currentState.queue.isEmpty);
      m.dispose();
    });

    test('a copy left by a reader that never closed is gone next launch',
        () async {
      final a = DownloadManager(
          baseDir: tempDir.path, httpClient: fileClient(threePages));
      await fetch(a);
      a.dispose();
      final b = DownloadManager(
          baseDir: tempDir.path, httpClient: fileClient(threePages));
      await b.init();
      expect(Directory(comicDir('c1')).existsSync(), isFalse);
      expect(b.currentState.all, isEmpty);
      b.dispose();
    });

    test('one still coming when the app closed is not resumed', () async {
      final a = DownloadManager(
          baseDir: tempDir.path,
          httpClient: MockClient((_) => Completer<http.Response>().future));
      fetch(a).ignore();
      await pumpUntil(() => a.currentState.queue.isNotEmpty);
      final requests = <String>[];
      final b = DownloadManager(
          baseDir: tempDir.path,
          httpClient: fileClient(threePages, requests: requests));
      await b.init();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(b.currentState.all, isEmpty);
      expect(requests, isEmpty);
      expect(Directory(comicDir('c1')).existsSync(), isFalse);
      b.dispose();
    });

    test('a comic already downloaded opens at once', () async {
      final requests = <String>[];
      final m = DownloadManager(
          baseDir: tempDir.path,
          httpClient: fileClient(threePages, requests: requests));
      enqueue(m);
      await pumpUntil(() => m.isDownloaded('c1', 'src1'));
      await fetch(m);
      expect(requests, hasLength(1));
      await m.discardTemporary('c1', 'src1');
      expect(m.isDownloaded('c1', 'src1'), isTrue);
      m.dispose();
    });
  });
}
