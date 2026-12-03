import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:comic_reader_app/providers/rating_provider.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/app_logger.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';
import 'package:comic_reader_app/services/mirror/sync_engine.dart';
import 'package:comic_reader_app/services/sync_queue.dart';

void main() {
  late MirrorDatabase db;
  late Directory dir;
  late SyncQueue outbox;

  setUp(() async {
    await AppLogger.init(logDirFactory: () async => null);
    db = MirrorDatabase(NativeDatabase.memory());
    dir = Directory.systemTemp.createTempSync('rate');
    outbox = SyncQueue(queuePath: '${dir.path}/q.json');
  });
  tearDown(() async {
    AppLogger.resetForTest();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  RatingActions actions({bool custom = true}) =>
      RatingActions(db: db, outbox: outbox, syncEngine: null, isGutter: custom);

  test('rate writes mirror and enqueues when supported', () async {
    await db.setRatingsSupported(true);
    await actions().rate('c1', 4);
    expect((await db.watchRatings().first)['c1'], 4);
    final q = await outbox.readAll();
    expect(q.single['type'], 'rating');
    expect(q.single['payload']['stars'], 4);
    expect(q.single['payload']['comic_id'], 'c1');
  });

  test('rate stays local when unsupported', () async {
    await actions().rate('c1', 4);
    expect((await db.watchRatings().first)['c1'], 4);
    expect(await outbox.readAll(), isEmpty);
  });

  test('rate stays local on non-Gutter source', () async {
    await db.setRatingsSupported(true);
    await actions(custom: false).rate('c1', 4);
    expect((await db.watchRatings().first)['c1'], 4);
    expect(await outbox.readAll(), isEmpty);
  });

  test('clear enqueues stars 0', () async {
    await db.setRatingsSupported(true);
    await actions().rate('c1', 4);
    await actions().clear('c1');
    expect((await db.watchRatings().first).containsKey('c1'), false);
    expect((await outbox.readAll()).last['payload']['stars'], 0);
  });

  test('first ratings key backfills once', () async {
    await db.setRatingLocal('c1', 4, DateTime.fromMillisecondsSinceEpoch(1000));
    await db.setRatingLocal('c2', 2, DateTime.fromMillisecondsSinceEpoch(2000));
    final puts = <String>[];
    var syncs = 0;
    final client = ApiClient(
      baseUrl: 'http://t',
      deviceId: 'd',
      httpClient: MockClient((req) async {
        if (req.url.path == '/sync') {
          syncs++;
          return http.Response(
            jsonEncode({
              'server_time': 5000,
              'series': [],
              'progress': [],
              'series_ids': [],
              'progress_ids': [],
              'ratings': [],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.method == 'PUT' && req.url.path.startsWith('/ratings/')) {
          puts.add('${req.url.pathSegments.last}:${req.body}');
          return http.Response('{}', 200);
        }
        return http.Response('nf', 404);
      }),
    );
    final engine = SyncEngine(db: db, client: client, queue: outbox);
    await engine.sync();
    // Follow-up pass pushes the backfill.
    while (engine.inFlightForTesting != null) {
      await engine.inFlightForTesting;
    }
    expect(await db.ratingsSupported(), true);
    expect(puts.length, 2);
    expect(puts.any((p) => p.startsWith('c1:') && p.contains('1000')), true);
    expect(await outbox.readAll(), isEmpty);
    final before = syncs;
    await engine.sync();
    while (engine.inFlightForTesting != null) {
      await engine.inFlightForTesting;
    }
    expect(puts.length, 2);
    expect(syncs, before + 1);
  });
}
