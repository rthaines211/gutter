import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/series.dart';
import 'collection_provider.dart';
import 'library_provider.dart';
import 'mac_server_provider.dart';
import 'mirror_provider.dart';
import 'navigation_provider.dart';
import 'providers.dart';
import 'scan_status_provider.dart';

/// The series open over the Mac's Series shelves; null shows the shelves.
class DesktopSeriesNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void open(String seriesId) => state = seriesId;
  void close() => state = null;
}

final desktopSeriesProvider =
    NotifierProvider<DesktopSeriesNotifier, String?>(DesktopSeriesNotifier.new);

/// Whether a series page lists its issues as covers or as files; kept while
/// LCS runs.
class SeriesFilesNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void show(bool files) => state = files;
}

final seriesFilesProvider =
    NotifierProvider<SeriesFilesNotifier, bool>(SeriesFilesNotifier.new);

/// Every series in the library, whatever Series is filtered to.
final allSeriesProvider = Provider<List<Series>>((ref) => [
      for (final m in ref.watch(mirrorLibraryProvider).value ?? const [])
        m.series,
    ]);

/// Newest first, without the ones already there when the server started
/// recording when a series was added (1970).
final justInProvider = Provider<List<Series>>((ref) => [
      for (final s in ref.watch(allSeriesProvider))
        if (s.createdAt.year > 2000) s,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt)));

/// Opens Series on one of its views, closing an open series: all of it, a
/// reading [status], a [collection] or a [smartList].
void showSeries(WidgetRef ref,
    {String status = 'all', int? collection, int? smartList}) {
  ref.read(navigationProvider.notifier).go(NavDestination.library);
  ref.read(desktopSeriesProvider.notifier).close();
  ref.read(libraryFilterProvider.notifier).setStatus(status);
  ref.read(activeCollectionProvider.notifier).select(collection);
  final smart = ref.read(librarySmartFilterProvider.notifier);
  smartList == null ? smart.clear() : smart.select(smartList);
}

/// The last scan the server told of, in ms: it forgets when it restarts.
const _lastScanKey = 'mac_last_scan';

/// When the server last finished a scan; null while it isn't running, hasn't
/// scanned yet, or can't say.
final lastScanProvider = FutureProvider.autoDispose<DateTime?>((ref) async {
  final running =
      ref.watch(macServerProvider.select((s) => s?.state == 'running'));
  // Again once a scan started from here is done.
  ref.watch(scanStatusProvider.select((s) => s.phase));
  final api = ref.watch(apiClientProvider);
  final prefs = ref.watch(sharedPrefsProvider);
  if (!running) return null;
  try {
    final at = (await api.getScanStatus()).lastScanAt;
    // Go's zero time means not since it started.
    if (at == null || at.year < 2000) {
      final saved = prefs.getInt(_lastScanKey);
      return saved == null ? null : DateTime.fromMillisecondsSinceEpoch(saved);
    }
    await prefs.setInt(_lastScanKey, at.millisecondsSinceEpoch);
    return at.toLocal();
  } catch (_) {
    return null;
  }
});
