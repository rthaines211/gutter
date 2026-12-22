import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/scan_status.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/library_screen.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/widgets/desktop_series_detail.dart';
import 'package:comic_reader_app/widgets/series_detail_panel.dart';
import 'package:comic_reader_app/widgets/series_grid_tile.dart';
import 'package:flutter/material.dart';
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
      {String state = 'running', bool online = true}) async {
    t.view.physicalSize = const Size(1280, 800);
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
      expect(find.byType(SeriesGridTile), findsOneWidget);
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
      await t.tap(find.byType(SeriesGridTile));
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
      expect(find.text('Unread'), findsOneWidget);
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
    await t.tap(find.byType(SeriesGridTile));
    await t.pump();
    await t.pump();
    expect(find.byType(DesktopSeriesDetail), findsOneWidget);
    expect(find.byType(SeriesDetailPanel), findsNothing);
    // The grid stays mounted (offstage) so Back keeps its scroll position.
    expect(find.byType(SeriesGridTile, skipOffstage: false), findsOneWidget);

    await t.tap(find.text('Back'));
    await t.pump();
    expect(find.byType(DesktopSeriesDetail), findsNothing);
    expect(find.byType(SeriesGridTile), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
