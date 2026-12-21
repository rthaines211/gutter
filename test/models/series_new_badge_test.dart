import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/models/series.dart';

Series _series(String id, {required bool fresh, int readCount = 0}) => Series(
      id: id,
      name: 'Series $id',
      folderPath: '/$id',
      issueCount: 4,
      readCount: readCount,
      coverUrl: '',
      // Pre-existing series carry an epoch created_at from the backfill.
      createdAt: fresh ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt: DateTime.now(),
    );

void main() {
  test('a library that is all new shows no NEW badges', () {
    final shown = [for (var i = 0; i < 5; i++) _series('$i', fresh: true)];
    expect(Series.newBadgesUseful(shown), isFalse);
  });

  test('a few new series among older ones keep their badges', () {
    final shown = [
      _series('a', fresh: true),
      _series('b', fresh: false),
      _series('c', fresh: false),
    ];
    expect(Series.newBadgesUseful(shown), isTrue);
  });

  test('exactly half new still shows badges', () {
    final shown = [_series('a', fresh: true), _series('b', fresh: false)];
    expect(Series.newBadgesUseful(shown), isTrue);
  });

  test('a new series already started is not counted as new', () {
    final started = _series('a', fresh: true, readCount: 1);
    expect(started.isNew, isFalse);
    expect(Series.newBadgesUseful([started]), isTrue);
  });

  test('an empty shelf shows badges (there are none to show)', () {
    expect(Series.newBadgesUseful(const []), isTrue);
  });
}
