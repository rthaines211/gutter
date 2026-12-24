import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/scan_status.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/collection_provider.dart';
import 'package:comic_reader_app/providers/mac_library_provider.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/library_screen.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/widgets/desktop_series_detail.dart';
import 'package:comic_reader_app/widgets/facet_picker_sheet.dart';
import 'package:comic_reader_app/widgets/series_detail_panel.dart';
import 'package:comic_reader_app/widgets/series_grid_tile.dart';
import 'package:comic_reader_app/widgets/series_shelves.dart';
import 'package:comic_reader_app/widgets/views_pill_row.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../widgets/desktop_series_detail_test.dart' as d;

class _Connectivity extends ConnectivityNotifier {
  _Connectivity(this.online);
  final bool online;
  @override
  bool build() => online;
}

class _Mac extends MacServerNotifier {
  _Mac(this.serverState);
  final String serverState;
  @override
  MacServerStatus? build() => MacServerStatus.fromMap({'state': serverState});
}

class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'http://t', deviceId: 'd');
  @override
  Future<ScanStatus> getScanStatus() async => const ScanStatus();
}

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  Future<void> pumpLibrary(WidgetTester t,
      {String state = 'running',
      bool online = true,
      int count = 1,
      Size size = const Size(1280, 800)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final overrides = await d.detailOverrides(d.series(d.threeIssues), extra: [
      connectivityProvider.overrideWith(() => _Connectivity(online)),
      isCustomSourceProvider.overrideWithValue(true),
      apiClientProvider.overrideWithValue(_FakeApi()),
      macServerProvider.overrideWith(() => _Mac(state)),
      syncEngineProvider.overrideWithValue(null),
      libraryProvider.overrideWith((ref) => Stream.value([
            Series.fromJson({'id': 's1', 'name': 'Saga', 'cover_url': ''}),
            for (var i = 2; i <= count; i++)
              Series.fromJson({'id': 's$i', 'name': 'Series $i', 'cover_url': ''}),
          ])),
    ]);
    await t.pumpWidget(ProviderScope(
      overrides: overrides.cast(),
      child: const MaterialApp(home: LibraryScreen()),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
  }

  for (final state in ['stopped', 'offline']) {
    testWidgets('$state: series still list, under a banner to Server', (t) async {
      await pumpLibrary(t, state: state);
      expect(find.byType(SeriesOnShelf), findsOneWidget);
      expect(find.text('The server is stopped.'), findsOneWidget);
      final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
      c.read(navigationProvider.notifier).go(NavDestination.library);
      await t.tap(find.text('Server'));
      expect(c.read(navigationProvider), NavDestination.server);
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final state in ['stopped', 'offline']) {
    testWidgets('$state: the one banner stays with a series open', (t) async {
      await pumpLibrary(t, state: state);
      await t.tap(find.byType(SeriesOnShelf));
      await t.pump();
      await t.pump();
      expect(find.byType(DesktopSeriesDetail), findsOneWidget);
      expect(find.text('The server is stopped.').hitTestable(), findsOneWidget);
      expect(find.text('The server is stopped.', skipOffstage: false),
          findsOneWidget);
      final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
      c.read(navigationProvider.notifier).go(NavDestination.library);
      await t.tap(find.text('Server'));
      expect(c.read(navigationProvider), NavDestination.server);
      await t.pumpWidget(const SizedBox());
    });
  }

  for (final mac in [true, false]) {
    testWidgets('${mac ? 'Mac: no' : 'iPad: an'} "On iPad" view, offline too',
        (t) async {
      isMac = mac;
      await pumpLibrary(t, state: 'stopped', online: false);
      // The Mac's views are in its sidebar.
      expect(find.byType(ViewsPillRow), mac ? findsNothing : findsOneWidget);
      expect(find.byIcon(Icons.download_done_rounded),
          mac ? findsNothing : findsOneWidget);
      final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
      expect(c.read(libraryFilterProvider).status, mac ? 'all' : 'on_device');
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('desktop tap opens full detail, not split', (t) async {
    await pumpLibrary(t);
    expect(find.text('The server is stopped.'), findsNothing);
    await t.tap(find.byType(SeriesOnShelf));
    await t.pump();
    await t.pump();
    expect(find.byType(DesktopSeriesDetail), findsOneWidget);
    expect(find.byType(SeriesDetailPanel), findsNothing);
    // The grid stays mounted (offstage) so Back keeps its scroll position.
    expect(find.byType(SeriesOnShelf, skipOffstage: false), findsOneWidget);

    await t.tap(find.text('Series').first); // the back link
    await t.pump();
    expect(find.byType(DesktopSeriesDetail), findsNothing);
    expect(find.byType(SeriesOnShelf), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('shelves: covers fill each one, and the last is left-aligned',
      (t) async {
    await pumpLibrary(t, count: 12, size: const Size(960, 800));
    final tops = [
      for (final e in find.byType(SeriesOnShelf).evaluate())
        t.getTopLeft(find.byWidget(e.widget)),
    ];
    // 960 without the sidebar: 6 to a shelf.
    expect(tops.where((o) => o.dy == tops.first.dy), hasLength(6));
    expect(tops[6].dx, tops.first.dx);
    expect(find.text('Series 7'), findsOneWidget);
    expect(find.byType(SeriesGridTile), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the header names the view the sidebar chose', (t) async {
    await pumpLibrary(t);
    final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
    expect(find.text('Series'), findsOneWidget);
    c.read(libraryFilterProvider.notifier).setStatus('in_progress');
    await t.pump();
    expect(find.text('In Progress'), findsOneWidget);
    c.read(libraryFilterProvider.notifier).setStatus('unread');
    await t.pump();
    expect(find.text('Unread'), findsOneWidget);
    c.read(activeCollectionProvider.notifier).select(99); // since deleted
    await t.pump();
    expect(find.text('Collection'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('sorting: a new one takes its own order, then turns around',
      (t) async {
    await pumpLibrary(t);
    final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
    Future<void> pick(String shown, String option) async {
      await t.tap(find.text(shown));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text(option).last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
    }

    await pick('Name', 'Recently Added');
    expect((c.read(libraryFilterProvider).sort, c.read(libraryFilterProvider).order),
        ('recent', 'desc'));
    await pick('Recently Added', 'Ascending');
    expect((c.read(libraryFilterProvider).sort, c.read(libraryFilterProvider).order),
        ('recent', 'asc'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('search filters; Esc clears it', (t) async {
    await pumpLibrary(t);
    final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
    await t.enterText(find.byType(TextField), 'sag');
    expect(c.read(libraryFilterProvider).query, 'sag');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(c.read(libraryFilterProvider).query, '');
    expect(find.byTooltip('Clear search'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Filter… opens a card on the page, not a phone sheet', (t) async {
    await pumpLibrary(t);
    await t.tap(find.text('Filter…'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(BottomSheet), findsNothing);
    expect(
        find.descendant(
            of: find.byType(Dialog), matching: find.byType(FacetPickerSheet)),
        findsOneWidget);
    expect(find.text('Publisher'), findsOneWidget);
    await t.tap(find.text('Done'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(FacetPickerSheet), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('leaving a series puts focus back on its cover', (t) async {
    await pumpLibrary(t, count: 3);
    final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
    final sidebar = FocusNode(debugLabel: 'sidebar row');
    final attachment = sidebar.attach(t.element(find.byType(LibraryScreen)));
    attachment.reparent();
    sidebar.requestFocus();
    await t.pump();
    Future<void> openAndLeave(String id) async {
      c.read(desktopSeriesProvider.notifier).open(id);
      await t.pump();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await t.pump();
      expect(c.read(desktopSeriesProvider), isNull);
    }

    await openAndLeave('s2');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'cover s2');
    // Not on a shelf: the shelves, not the sidebar.
    sidebar.requestFocus();
    await t.pump();
    await openAndLeave('gone');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'shelves');
    attachment.detach();
    sidebar.dispose();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the hidden grid takes no focus; ⌘F closes the series first',
      (t) async {
    await pumpLibrary(t);
    final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
    final search = c.read(librarySearchFocusProvider);
    c.read(desktopSeriesProvider.notifier).open('s1');
    await t.pump();
    await t.pump();
    expect(find.byType(DesktopSeriesDetail), findsOneWidget);
    search.requestFocus();
    await t.pump();
    expect(search.hasFocus, isFalse);
    // What ⌘F does (MacMenus: go(Series) closes it, focus after the frame).
    c.read(desktopSeriesProvider.notifier).close();
    await t.pump();
    search.requestFocus();
    await t.pump();
    expect(find.byType(DesktopSeriesDetail), findsNothing);
    expect(search.hasFocus, isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Return opens the focused series, a right-click its menu',
      (t) async {
    await pumpLibrary(t);
    final c = ProviderScope.containerOf(t.element(find.byType(LibraryScreen)));
    await t.tap(find.byType(SeriesOnShelf), buttons: kSecondaryButton);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Mark as Read'), findsOneWidget);
    expect(find.text('Mark as Unread'), findsNothing); // nothing read yet
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(c.read(desktopSeriesProvider), isNull);
    // Something outside the grid had focus before, as a sidebar row does.
    final outside = FocusNode(debugLabel: 'sidebar row');
    final attachment = outside.attach(t.element(find.byType(LibraryScreen)));
    attachment.reparent();
    outside.requestFocus();
    await t.pump();
    Focus.of(t.element(find.descendant(
            of: find.byType(SeriesOnShelf), matching: find.byType(GestureDetector))
        .first)).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(c.read(desktopSeriesProvider), 's1');
    // The hidden grid lets go of focus, so Esc reaches the series page.
    await t.pump();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(c.read(desktopSeriesProvider), isNull);
    attachment.detach();
    outside.dispose();
    await t.pumpWidget(const SizedBox());
  });

  test('a series label says how far along it is', () {
    Series s(int issues, int read) => Series.fromJson({
          'id': 'x', 'name': 'x', 'cover_url': '',
          'issue_count': issues, 'read_count': read,
        });
    expect(seriesShelfLine(s(1, 0)), '1 issue');
    expect(seriesShelfLine(s(15, 0)), '15 issues');
    expect(seriesShelfLine(s(14, 5)), '5 of 14 read');
    expect(seriesShelfLine(s(6, 6)), 'Read');
  });
}
