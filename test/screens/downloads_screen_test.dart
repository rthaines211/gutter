import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic_reader_app/models/download_item.dart';
import 'package:comic_reader_app/providers/accent_provider.dart';
import 'package:comic_reader_app/providers/cache_providers.dart';
import 'package:comic_reader_app/providers/download_provider.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/screens/downloads_screen.dart';
import 'package:comic_reader_app/screens/reader_screen.dart'
    show autoCleanupDeletes;
import 'package:comic_reader_app/services/download_manager.dart';

class _Active extends ActiveSourceNotifier {
  @override
  String build() => 'a';
}

class _Accent extends AccentNotifier {
  @override
  Future<Color> build() async => Colors.blue;
}

class _NoCleanup extends AutoCleanupNotifier {
  @override
  bool build() => false;
}

DownloadItem _item(String source, String comic, String name) => DownloadItem(
      comicId: comic,
      sourceId: source,
      seriesId: 's1',
      seriesName: 'Series $source',
      comicName: name,
      totalBytes: 1,
      downloadedBytes: 1,
      status: DownloadStatus.completed,
      addedAt: DateTime(2026),
    );

Future<void> _pump(WidgetTester tester, {required bool local}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      activeSourceIdProvider.overrideWith(_Active.new),
      isLocalSourceProvider.overrideWithValue(local),
      accentProvider.overrideWith(_Accent.new),
      autoCleanupDownloadsProvider.overrideWith(_NoCleanup.new),
      downloadManagerProvider.overrideWithValue(null),
      docsDirProvider.overrideWith((ref) async => Directory.systemTemp.path),
      seriesDetailProvider.overrideWith((ref, id) => const Stream.empty()),
      downloadStateProvider.overrideWith((ref) => Stream.value(
            DownloadManagerState(completed: [
              _item('a', '1', 'Mine 1.cbz'),
              _item('b', '1', 'Other server 1.cbz'),
            ]),
          )),
    ],
    child: const MaterialApp(home: DownloadsScreen()),
  ));
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(() {
    // downloadedStorageBytes asks path_provider for the documents dir.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => Directory.systemTemp.path);
  });

  testWidgets('lists only the active source\'s downloads', (tester) async {
    await _pump(tester, local: false);
    expect(find.text('Mine 1'), findsOneWidget);
    expect(find.text('Other server 1'), findsNothing);
  });

  testWidgets('a swipe on an imported comic asks first', (tester) async {
    await _pump(tester, local: true);
    await tester.drag(find.text('Mine 1'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Remove Mine 1?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Mine 1'), findsOneWidget);
  });

  testWidgets('Remove all is a button to VoiceOver', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, local: false);
    expect(tester.getSemantics(find.text('Remove all')),
        isSemantics(isButton: true));
    handle.dispose();
  });

  test('auto-cleanup never deletes an imported comic', () {
    expect(
        autoCleanupDeletes(
            enabled: true, isLocal: false, pageCount: 10, currentPage: 9),
        isTrue);
    expect(
        autoCleanupDeletes(
            enabled: true, isLocal: true, pageCount: 10, currentPage: 9),
        isFalse);
    expect(
        autoCleanupDeletes(
            enabled: true, isLocal: false, pageCount: 10, currentPage: 5),
        isFalse);
  });
}
