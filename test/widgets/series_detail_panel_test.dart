import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/download_provider.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/widgets/series_detail_panel.dart';
import 'package:comic_reader_app/widgets/series_stat_tiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/pro_provider_test.dart' show FakeProStore;

class _Online extends ConnectivityNotifier {
  @override
  bool build() => true;
}

const _detail = SeriesDetail(
  id: 's1',
  name: 'Ghost Comics',
  folderPath: '/ghost',
  issueCount: 4,
  readCount: 1,
  coverUrl: '',
  issues: [
    SeriesIssue(id: 'c1', name: 'Ghost Comics 001.cbz', number: '1',
        coverUrl: '', status: 'completed', totalPages: 36),
    SeriesIssue(id: 'c2', name: 'Ghost Comics 002.cbz', number: '2',
        coverUrl: '', status: 'in_progress', currentPage: 13, totalPages: 36),
    SeriesIssue(id: 'c3', name: 'Ghost Comics 003.cbz', number: '3',
        coverUrl: '', status: 'unread', totalPages: 36),
    SeriesIssue(id: 'c4', name: 'Ghost Comics 004.cbz', number: '4',
        coverUrl: '', status: 'unread', totalPages: 36),
  ],
);

Future<void> _pump(WidgetTester t, {Map<String, Object> prefs = const {}}) async {
  t.view.physicalSize = const Size(600, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(sp),
      proStoreProvider.overrideWithValue(FakeProStore()),
      connectivityProvider.overrideWith(_Online.new),
      isCustomSourceProvider.overrideWithValue(false),
      isLocalSourceProvider.overrideWithValue(false),
      issueCoverPathsProvider.overrideWith((ref) => Stream.value(const {})),
      seriesDetailProvider.overrideWith((ref, id) => Stream.value(_detail)),
      downloadedComicIdsProvider.overrideWith((ref, id) async => <String>{}),
    ],
    child: const MaterialApp(home: SeriesDetailPanel(seriesId: 's1')),
  ));
  for (var k = 0; k < 4; k++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  tearDown(() => isStore = false);

  testWidgets('one Keep reading button, issues right under it', (t) async {
    await _pump(t);
    expect(find.text('Keep reading #2'), findsOneWidget);
    expect(find.text('P.14/36'), findsOneWidget);
    expect(find.text('Mark all read'), findsOneWidget);
    expect(find.text('Favorite'), findsNothing);
    expect(find.text('1 OF 4 READ'), findsOneWidget);
    // The Next up card and stat tiles said the same as the button.
    expect(find.byType(NextUpCard), findsNothing);
    expect(find.byType(SeriesStatTiles), findsNothing);
    // Personal build is Pro: a plain Download.
    expect(find.text('Download'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('store build without Pro shows free downloads left',
      (t) async {
    isStore = true;
    await _pump(t, prefs: {'free_downloads': ['a']});
    expect(find.text('Download · 2 free'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no free downloads left: plain Download', (t) async {
    isStore = true;
    await _pump(t, prefs: {'free_downloads': ['a', 'b', 'c']});
    expect(find.text('Download'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
