import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/models/sync_response.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';

MirrorDatabase _memDb() => MirrorDatabase(NativeDatabase.memory());

Map<String, dynamic> _r(String id, int stars, int at) =>
    {'comic_id': id, 'stars': stars, 'rated_at': at, 'updated_at': 'x'};

SyncResponse _resp(List<Map<String, dynamic>>? ratings,
        {List<String> progressIds = const []}) =>
    SyncResponse(
      serverTime: 1,
      series: const [],
      progress: const [],
      seriesIds: const [],
      progressIds: progressIds,
      ratings: ratings,
    );

void main() {
  test('applySync upserts and tombstones', () async {
    final db = _memDb();
    addTearDown(db.close);
    await db.applySync(_resp([_r('c1', 4, 1000), _r('c2', 3, 1000)]));
    expect(await db.watchRatings().first, {'c1': 4, 'c2': 3});
    await db.applySync(_resp([_r('c1', 0, 2000)]));
    expect(await db.watchRatings().first, {'c2': 3});
  });

  test('applySync keeps newer local', () async {
    final db = _memDb();
    addTearDown(db.close);
    await db.setRatingLocal(
        'c1', 5, DateTime.fromMillisecondsSinceEpoch(3000, isUtc: true));
    await db.applySync(_resp([_r('c1', 2, 1000)]));
    expect(await db.watchRatings().first, {'c1': 5});
  });

  test('applySync skips protected rating', () async {
    final db = _memDb();
    addTearDown(db.close);
    await db.setRatingLocal(
        'c1', 5, DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true));
    await db.applySync(_resp([_r('c1', 1, 9000)]),
        protectedRatingIds: {'c1'});
    expect(await db.watchRatings().first, {'c1': 5});
  });

  test('null ratings leaves local rows; survives progress prune', () async {
    final db = _memDb();
    addTearDown(db.close);
    await db.setRatingLocal(
        'c1', 4, DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true));
    await db.applySync(_resp(null));
    await db.applySync(_resp([], progressIds: ['other']));
    expect(await db.watchRatings().first, {'c1': 4});
    final all = await db.allRatings();
    expect(all.single.ratedAt.millisecondsSinceEpoch, 1000);
  });

  test('ratingsSupported flag', () async {
    final db = _memDb();
    addTearDown(db.close);
    expect(await db.ratingsSupported(), false);
    await db.setRatingsSupported(true);
    expect(await db.ratingsSupported(), true);
  });

  test('SyncResponse.fromJson ratings', () {
    expect(SyncResponse.fromJson({}).ratings, isNull);
    expect(SyncResponse.fromJson({'ratings': []}).ratings, isEmpty);
  });
}
