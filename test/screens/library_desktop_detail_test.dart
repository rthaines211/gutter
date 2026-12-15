import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/scan_status.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/library_screen.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/widgets/desktop_series_detail.dart';
import 'package:comic_reader_app/widgets/series_detail_panel.dart';
import 'package:comic_reader_app/widgets/series_grid_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../widgets/desktop_series_detail_test.dart' as d;

class _Online extends ConnectivityNotifier {
  @override
  bool build() => true;
}

class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'http://t', deviceId: 'd');
  @override
  Future<ScanStatus> getScanStatus() async => const ScanStatus();
}

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  testWidgets('desktop tap opens full detail, not split', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final overrides = await d.detailOverrides(d.series(d.threeIssues), extra: [
      connectivityProvider.overrideWith(_Online.new),
      isCustomSourceProvider.overrideWithValue(true),
      apiClientProvider.overrideWithValue(_FakeApi()),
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
