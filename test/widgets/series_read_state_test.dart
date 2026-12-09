import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/cache_providers.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';
import 'package:comic_reader_app/widgets/series_action_sheet.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Like LocalClient/OpdsClient: the server keeps no progress.
class _NoProgressClient extends ApiClient {
  _NoProgressClient() : super(baseUrl: 'local:', deviceId: 't');
  @override
  Future<void> batchUpdateProgress(List<Map<String, dynamic>> items) async {}
  @override
  Future<void> batchDeleteProgress(List<String> comicIds) async {}
}

SeriesIssue _issue(String id, String status) => SeriesIssue(
    id: id, name: '$id.cbz', coverUrl: '', status: status, totalPages: 20);

void main() {
  test('series read state is written to the mirror, not only the server',
      () async {
    final db = MirrorDatabase(NativeDatabase.memory());
    final c = ProviderContainer(overrides: [
      mirrorDbProvider.overrideWithValue(db),
      apiClientProvider.overrideWithValue(_NoProgressClient()),
      syncQueueProvider.overrideWithValue(null),
    ]);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    final detail = SeriesDetail(
      id: 's',
      name: 'S',
      folderPath: 's',
      issueCount: 2,
      readCount: 0,
      coverUrl: '',
      issues: [_issue('a', 'unread'), _issue('b', 'in_progress')],
    );

    await setSeriesReadState(c.read, detail, read: true);
    var rows = await db.select(db.progressRows).get();
    expect({for (final r in rows) r.comicId: r.currentPage},
        {'a': 20, 'b': 20});

    final done = SeriesDetail(
      id: 's',
      name: 'S',
      folderPath: 's',
      issueCount: 2,
      readCount: 2,
      coverUrl: '',
      issues: [_issue('a', 'completed'), _issue('b', 'completed')],
    );
    await setSeriesReadState(c.read, done, read: false);
    rows = await db.select(db.progressRows).get();
    expect(rows, isEmpty);
  });
}
