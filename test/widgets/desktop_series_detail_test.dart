import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/review_item.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/mac_library_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/queue_provider.dart';
import 'package:comic_reader_app/providers/review_provider.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/screens/reader_screen.dart';
import 'package:comic_reader_app/widgets/desktop_series_detail.dart';
import 'package:comic_reader_app/widgets/issues_table.dart';

SeriesIssue issue(String n,
        {String status = 'unread',
        int? page,
        String? date,
        String? name,
        String? writeback}) =>
    SeriesIssue(
      id: 'c$n',
      name: name ?? 'Saga ${n.padLeft(3, '0')}.cbz',
      number: n,
      coverUrl: '',
      status: status,
      currentPage: page,
      totalPages: 20,
      coverDate: date,
      writebackStatus: writeback,
    );

SeriesDetail series(List<SeriesIssue> issues,
        {int read = 0, String folder = '/lib/Saga'}) =>
    SeriesDetail(
      id: 's1',
      name: 'Saga',
      folderPath: folder,
      issueCount: issues.length,
      readCount: read,
      coverUrl: '',
      writer: 'Tom King',
      publisher: 'DC',
      startYear: 2016,
      issues: issues,
    );

final threeIssues = [
  issue('1', date: '2016-03-01'),
  issue('2', status: 'in_progress', page: 4, date: '2018-01-01'),
  issue('3', date: '2020-07-01'),
];

class _Queue extends ReviewQueueNotifier {
  _Queue(this.ids);
  final List<String> ids;
  @override
  Future<ReviewQueueState> build() async => ReviewQueueState(items: [
        for (final id in ids)
          ReviewItem(
            seriesId: id,
            name: 'x',
            state: 'unmatched',
            localCoverUrl: '',
            guessVolumeId: '',
            guessSource: '',
            guessName: '',
            guessPublisher: '',
            guessYear: '',
            guessIssueCount: 0,
            guessCoverUrl: '',
          )
      ]);
}

class _Reveals extends MacServer {
  final revealed = <String>[];
  @override
  Future<void> revealInFinder(String path) async => revealed.add(path);
}

class _MacStatus extends MacServerNotifier {
  _MacStatus(this.matchingData);
  final String? matchingData;
  @override
  MacServerStatus? build() => MacServerStatus.fromMap(
      {'state': 'running', 'matchingData': matchingData});
}

const macSource = ServerSource(
  id: 'mac',
  name: 'This Mac',
  type: SourceType.custom,
  baseUrl: 'http://127.0.0.1:18081',
  authType: AuthType.basic,
);

/// Overrides every desktop detail test needs; [extra] adds more.
Future<List<Object>> detailOverrides(SeriesDetail d,
    {List<String> review = const [],
    ServerSource source = macSource,
    List<Object> extra = const []}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return [
    sharedPrefsProvider.overrideWithValue(prefs),
    seriesDetailProvider.overrideWith((ref, id) => Stream.value(d)),
    reviewQueueProvider.overrideWith(() => _Queue(review)),
    libraryFeaturesProvider.overrideWithValue(true),
    activeSourceProvider.overrideWithValue(source),
    issueCoverPathsProvider.overrideWith((ref) => Stream.value(const {})),
    coversDirProvider.overrideWithValue(null),
    queuesProvider.overrideWith((ref) => Stream.value(const [])),
    ...extra,
  ];
}

Future<ProviderContainer> pumpDetail(WidgetTester t, SeriesDetail d,
    {List<String> review = const [],
    ServerSource source = macSource,
    VoidCallback? onBack,
    String? matchingData = '/cv.db',
    List<Object> extra = const []}) async {
  t.view.physicalSize = const Size(1280, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final overrides = await detailOverrides(d, review: review, source: source, extra: [
    macServerProvider.overrideWith(() => _MacStatus(matchingData)),
    ...extra,
  ]);
  await t.pumpWidget(ProviderScope(
    overrides: overrides.cast(),
    child: MaterialApp(
      home: Scaffold(
        body: DesktopSeriesDetail(seriesId: 's1', onBack: onBack ?? () {}),
      ),
    ),
  ));
  await t.pump();
  await t.pump();
  return ProviderScope.containerOf(t.element(find.byType(DesktopSeriesDetail)));
}

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  testWidgets('header shows publisher, years, creators, progress', (t) async {
    await pumpDetail(t, series(threeIssues));
    expect(find.text('Saga'), findsOneWidget);
    expect(find.text('DC, 2016–2020'), findsOneWidget);
    expect(find.text('Tom King'), findsOneWidget);
    expect(find.text('0 of 3 read'), findsOneWidget);
  });

  testWidgets('Read says which issue; Show in Finder opens the folder',
      (t) async {
    final mac = _Reveals();
    await pumpDetail(t, series(threeIssues),
        extra: [macServerClientProvider.overrideWithValue(mac)]);
    expect(find.text('Read #2'), findsOneWidget); // the one in progress
    expect(find.textContaining('Continue'), findsNothing);
    await t.tap(find.text('Show in Finder'));
    expect(mac.revealed, ['/lib/Saga']);
  });

  testWidgets('a server elsewhere has no Show in Finder', (t) async {
    await pumpDetail(t, series(threeIssues),
        source: const ServerSource(
            id: 'x', name: 'x', type: SourceType.custom,
            baseUrl: 'https://lcs.example', authType: AuthType.basic));
    expect(find.text('Show in Finder'), findsNothing);
  });

  testWidgets('issues stand on shelves with their status', (t) async {
    await pumpDetail(
        t, series([issue('1', status: 'completed'), ...threeIssues.skip(1)]));
    for (final s in ['#1', 'Read', '#2', 'Page 5 of 20', '#3', 'Unread']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    expect(find.byType(IssuesTable), findsNothing);
  });

  testWidgets('right-clicking a cover marks that issue', (t) async {
    await pumpDetail(t, series(threeIssues));
    await t.tap(find.text('#3'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Mark as Read'), findsOneWidget);
    expect(find.text('Mark as Unread'), findsOneWidget);
  });

  testWidgets('clicking a cover opens that issue', (t) async {
    await pumpDetail(t, series(threeIssues));
    await t.tap(find.text('#3'));
    await t.pump();
    expect(
        t
            .widget<ReaderScreen>(find.byType(ReaderScreen, skipOffstage: false))
            .comicId,
        'c3');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('Files stays chosen for the next series', (t) async {
    final c = await pumpDetail(t, series(threeIssues));
    await t.tap(find.byTooltip('Files'));
    await t.pump();
    expect(find.byType(IssuesTable), findsOneWidget);
    expect(c.read(seriesFilesProvider), isTrue);
  });

  testWidgets('Read opens the in-progress issue', (t) async {
    await pumpDetail(t, series(threeIssues));
    await t.tap(find.text('Read #2'));
    await t.pump();
    final route = t.widget<ReaderScreen>(
        find.byType(ReaderScreen, skipOffstage: false));
    expect((route.comicId, route.initialPage), ('c2', 4));
    // The real reader leaves timers behind; let them lapse.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });

  test('Read falls back to the first unread, then the first issue', () {
    expect(resumeIssueOf(series([issue('1', status: 'completed'), issue('2')]))!.id,
        'c2');
    expect(
        resumeIssueOf(series([
          issue('1', status: 'completed'),
          issue('2', status: 'completed')
        ]))!
            .id,
        'c1');
    expect(resumeIssueOf(series([])), isNull);
  });

  testWidgets('banner when unmatched', (t) async {
    final c = await pumpDetail(t, series(threeIssues), review: ['s1']);
    expect(find.text('Not matched yet.'), findsOneWidget);
    await t.tap(find.text('Review'));
    await t.pump();
    expect(c.read(navigationProvider), NavDestination.review);
  });

  testWidgets('no banner while matching is off', (t) async {
    await pumpDetail(t, series(threeIssues), review: ['s1'], matchingData: null);
    expect(find.text('Not matched yet.'), findsNothing);
  });

  testWidgets('no banner when matched', (t) async {
    await pumpDetail(t, series(threeIssues), review: ['other']);
    expect(find.text('Not matched yet.'), findsNothing);
  });

  testWidgets('esc goes back', (t) async {
    var back = 0;
    await pumpDetail(t, series(threeIssues), onBack: () => back++);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(back, 1);
    await t.tap(find.text('Series'));
    expect(back, 2);
  });

  group('files tab', () {
    Future<void> openFiles(WidgetTester t, SeriesDetail d) async {
      await pumpDetail(t, d);
      await t.tap(find.byTooltip('Files'));
      await t.pump();
    }

    testWidgets('files tab shows path and files', (t) async {
      await openFiles(t, series(threeIssues));
      expect(find.text('/lib/Saga'), findsOneWidget);
      expect(find.text('Saga 001.cbz'), findsOneWidget);
    });

    testWidgets('copy puts the path on the clipboard', (t) async {
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await openFiles(t, series(threeIssues));
      await t.tap(find.text('Copy'));
      await t.pump();
      expect(copied, '/lib/Saga');
    });

    testWidgets('writeback badge only when status set', (t) async {
      await openFiles(t, series([
        issue('1', writeback: 'error'),
        issue('2'),
      ]));
      expect(find.byIcon(Icons.sync_problem), findsOneWidget);
    });

    testWidgets('empty path explains', (t) async {
      await openFiles(t, series(threeIssues, folder: ''));
      expect(find.text("This source doesn't share file locations."), findsOneWidget);
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Saga 001.cbz'), findsOneWidget);
    });
  });

  test('meta line drops missing parts', () {
    expect(seriesMetaLine(series([issue('1', date: '2016-01-01')])), 'DC, 2016');
  });

  test("a year of 0 means the server doesn't know it", () {
    final d = SeriesDetail.fromJson(
        {'id': 's1', 'name': 'Saga', 'publisher': 'Test Press', 'year': 0, 'start_year': 0});
    expect(seriesMetaLine(d), 'Test Press');
  });
}
