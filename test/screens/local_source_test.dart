import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/creator_profile.dart';
import 'package:comic_reader_app/models/download_item.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/cache_providers.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/download_provider.dart';
import 'package:comic_reader_app/providers/local_import_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/screens/library_screen.dart';
import 'package:comic_reader_app/services/app_logger.dart';
import 'package:comic_reader_app/services/download_manager.dart';
import 'package:comic_reader_app/services/local_client.dart';
import 'package:comic_reader_app/services/local_import.dart';
import 'package:comic_reader_app/services/mirror/mirror_database.dart';
import 'package:comic_reader_app/widgets/connectivity_overlay.dart';
import 'package:comic_reader_app/widgets/download_button.dart';
import 'package:comic_reader_app/widgets/issue_list_view.dart';
import 'package:comic_reader_app/widgets/local_import_button.dart';
import 'package:comic_reader_app/widgets/pro_sheet.dart';
import 'package:comic_reader_app/widgets/series_detail_header.dart';

import '../providers/pro_provider_test.dart' show FakeProStore;
import '../services/local_import_test.dart' show writeZip;

/// A real 1×1 PNG, so cover tiles decode it.
final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');

const local = ServerSource.local(id: 'loc', isDefault: true);

class _Online extends ConnectivityNotifier {
  @override
  bool build() => true;
}

late Directory tmp;

Future<ProviderContainer> container(
    {Future<List<String>> Function()? picker,
    List<String> picked = const [],
    bool realConnectivity = false,
    ServerSource start = local}) async {
  SharedPreferences.setMockInitialValues({
    'server_sources': jsonEncode([start.toJson()]),
    'active_source_id': start.id,
  });
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final manager = DownloadManager(baseDir: tmp.path);
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(prefs),
    proStoreProvider.overrideWithValue(FakeProStore()),
    if (!realConnectivity) connectivityProvider.overrideWith(_Online.new),
    docsDirProvider.overrideWith((_) async => tmp.path),
    mirrorDbProvider.overrideWith((ref) {
      final db = MirrorDatabase(NativeDatabase.memory());
      ref.onDispose(db.close);
      return db;
    }),
    downloadManagerProvider.overrideWithValue(manager),
    comicFilePickerProvider.overrideWithValue(picker ?? () async => picked),
  ]);
  addTearDown(c.dispose);
  addTearDown(manager.dispose);
  return c;
}

/// Real file and isolate work only moves on the real event loop.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 25)));
    await t.pump();
  }
}

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  setUp(() async {
    await AppLogger.init(logDirFactory: () async => null);
    tmp = Directory.systemTemp.createTempSync('local_source');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the local source is always online and is not a Gutter server', () async {
    final c = await container();
    await c.read(docsDirProvider.future);
    expect(c.read(apiClientProvider), isA<LocalClient>());
    expect(c.read(isLocalSourceProvider), true);
    expect(c.read(isCustomSourceProvider), false);
    expect(c.read(gutterFeaturesProvider), false);
  });

  test('pickAndImport: the series is in the mirror and in Downloads at once',
      () async {
    final good = writeZip(tmp, 'Saga 001.cbz', {'1.png': png, '2.png': png});
    final bad = p.join(tmp.path, 'Bad.cbz');
    File(bad).writeAsStringSync('not a zip');
    final c = await container(picked: [good, bad, good]);
    await c.read(docsDirProvider.future);
    final seen = <({int done, int total})?>[];
    c.listen(localImportProvider, (_, next) => seen.add(next));

    final outcomes = await c.read(localImportProvider.notifier).pickAndImport();

    expect(outcomes, [
      (fileName: 'Saga 001.cbz', problem: null),
      (fileName: 'Bad.cbz', problem: 'Not a CBZ file.'),
      (fileName: 'Saga 001.cbz', problem: 'Already imported.'),
    ]);
    expect(seen.first, (done: 0, total: 3));
    expect(seen.last, isNull);
    final series = await c.read(mirrorDbProvider).watchLibrary().first;
    expect(series.map((s) => s.series.name), ['Saga']);
    final done = c.read(downloadManagerProvider)!.currentState.completed;
    expect(done.map((i) => i.seriesName), ['Saga']);
    expect(done.single.sourceId, 'loc');
  });

  test('pickAndImport(intoLocal): opens the Library, and a cancel does nothing',
      () async {
    final good = writeZip(tmp, 'Saga 001.cbz', {'1.png': png});
    var picked = <String>[];
    final c = await container(picker: () async => picked);
    await c.read(docsDirProvider.future);
    c.read(navigationProvider.notifier).go(NavDestination.downloads);
    final import = c.read(localImportProvider.notifier);

    expect(await import.pickAndImport(intoLocal: true), isEmpty);
    expect(c.read(navigationProvider), NavDestination.downloads);

    picked = [good];
    expect((await import.pickAndImport(intoLocal: true)).single.problem, isNull);
    expect(c.read(navigationProvider), NavDestination.library);
    expect(c.read(activeSourceProvider).id, 'loc');
    // The readers look pages up by the download names (001, 002…).
    final comicId = c.read(downloadManagerProvider)!.currentState.completed.single.comicId;
    expect(File(p.join(tmp.path, 'downloads', 'loc', comicId, 'pages', '001.png')).existsSync(), true);
  });

  test('importSample: Pepper&Carrot #1 in the local source, once', () async {
    final c = await container();
    await c.read(docsDirProvider.future);
    final import = c.read(localImportProvider.notifier);

    await import.importSample();
    await import.importSample();

    expect(c.read(navigationProvider), NavDestination.library);
    final done = c.read(downloadManagerProvider)!.currentState.completed;
    expect(done.map((i) => (i.seriesName, i.sourceId)), [('Pepper&Carrot', 'loc')]);
    final meta = jsonDecode(File(p.join(tmp.path, 'downloads', 'loc',
            done.single.comicId, 'metadata.json'))
        .readAsStringSync());
    expect(meta['number'], '1');
    final series = await c.read(mirrorDbProvider).watchLibrary().first;
    expect(series.map((s) => s.series.name), ['Pepper&Carrot']);
  });

  test('every import problem has its own message', () {
    expect({for (final e in LocalImportError.values) importProblem(e)}.length,
        LocalImportError.values.length);
  });

  group('Library', () {
    Future<ProviderContainer> pumpLibrary(WidgetTester t,
        {List<String> picked = const [], Size size = const Size(1024, 1366)}) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = await container(picked: picked);
      // The launch sync, so the library is "empty", not "loading".
      await t.runAsync(() async {
        await c.read(docsDirProvider.future);
        await c.read(syncEngineProvider)!.sync(force: true);
      });
      await t.pumpWidget(UncontrolledProviderScope(
          container: c, child: const MaterialApp(home: LibraryScreen())));
      await settle(t);
      return c;
    }

    for (final size in const [Size(1024, 1366), Size(600, 900)]) {
      testWidgets('empty local library offers Import comics at $size', (t) async {
        await pumpLibrary(t, size: size);
        expect(t.takeException(), isNull);
        expect(find.textContaining('Import CBZ files'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Import comics'), findsOneWidget);
        // And the header button.
        expect(find.byTooltip('Import comics'), findsOneWidget);
        expect(find.textContaining('Offline'), findsNothing);
      });
    }

    testWidgets('Android: import controls, but no free shelf yet', (t) async {
      isAndroid = true;
      addTearDown(() => isAndroid = false);
      await pumpLibrary(t);
      // The empty library's button and the header's.
      expect(find.byType(LocalImportButton), findsNWidgets(2));
      expect(find.text('Try a sample comic'), findsOneWidget);
      expect(find.text('Browse free classics'), findsNothing);
    });

    testWidgets('import: the series appears, and each bad file is named',
        (t) async {
      final good = writeZip(tmp, 'Saga 001.cbz', {'1.png': png});
      final empty = writeZip(tmp, 'Notes.cbz', {'readme.txt': [1]});
      final c = await pumpLibrary(t, picked: [good, empty]);

      await t.tap(find.widgetWithText(FilledButton, 'Import comics'));
      await settle(t);

      expect(find.text('Imported 1 of 2'), findsOneWidget);
      expect(find.text('Notes.cbz: No pages found in it.'), findsOneWidget);
      await t.tap(find.text('OK'));
      await settle(t);
      expect(find.text('Saga'), findsOneWidget);
      expect(find.textContaining('Import CBZ files'), findsNothing);
      // Free: the Pro sheet never opened.
      expect(find.byType(ProSheet), findsNothing);
      expect(c.read(downloadManagerProvider)!.currentState.completed.length, 1);
    });

    testWidgets('a clean import says so in a snackbar', (t) async {
      final good = writeZip(tmp, 'Saga 001.cbz', {'1.png': png});
      await pumpLibrary(t, picked: [good]);
      await t.tap(find.byTooltip('Import comics'));
      await settle(t);
      expect(find.text('Imported 1 comic'), findsOneWidget);
    });

  });

  testWidgets('from onboarding, a bad file is still reported after the home '
      'swaps to the shell', (t) async {
    final empty = writeZip(tmp, 'Notes.cbz', {'readme.txt': [1]});
    final c = await container(
        picked: [empty],
        start: const ServerSource(
            id: 'blank',
            name: 'My Server',
            type: SourceType.custom,
            baseUrl: '',
            authType: AuthType.none,
            isDefault: true));
    // As app.dart: onboarding until the active source has an address.
    await t.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
            home: Consumer(
                builder: (_, ref, _) =>
                    ref.watch(activeSourceProvider).baseUrl.isEmpty
                        ? const Scaffold(
                            body: LocalImportButton(intoLocal: true))
                        : const Scaffold(body: Text('shell'))))));
    await t.tap(find.text('Import comics from Files'));
    await settle(t);
    expect(find.text('shell'), findsOneWidget);
    expect(find.text('Notes.cbz: No pages found in it.'), findsOneWidget);
  });

  group('file picker channel', () {
    const channel = MethodChannel('app.comic_reader/files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    testWidgets('pickComics gives the picked paths; cancel gives none', (t) async {
      Object? answer = ['/tmp/a.cbz', '/tmp/b.cbz'];
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return answer;
      });
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(await c.read(comicFilePickerProvider)(), ['/tmp/a.cbz', '/tmp/b.cbz']);
      answer = <String>[];
      expect(await c.read(comicFilePickerProvider)(), isEmpty);
      answer = null;
      expect(await c.read(comicFilePickerProvider)(), isEmpty);
      expect(calls, ['pickComics', 'pickComics', 'pickComics']);
    });

    testWidgets('no picker on this platform: a message, not a crash', (t) async {
      // No handler, as on Android.
      final c = await container(
          picker: () => throw MissingPluginException('pickComics'));
      await t.pumpWidget(UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: Scaffold(body: LocalImportButton()))));
      await t.tap(find.text('Import comics'));
      await t.pump();
      expect(find.text('Could not open the file picker.'), findsOneWidget);
    });
  });

  test('the picker\'s copies are deleted, imported or not', () async {
    final good = writeZip(tmp, 'Saga 001.cbz', {'1.png': png});
    final bad = p.join(tmp.path, 'Bad.cbz');
    File(bad).writeAsStringSync('not a zip');
    final c = await container(picked: [good, bad]);
    await c.read(docsDirProvider.future);
    final outcomes = await c.read(localImportProvider.notifier).pickAndImport();
    expect(outcomes.map((o) => o.problem), [null, 'Not a CBZ file.']);
    expect(File(good).existsSync(), false);
    expect(File(bad).existsSync(), false);
    // The comic itself is in the library.
    expect(c.read(downloadManagerProvider)!.currentState.completed.length, 1);
  });

  group('iCloud backup flags', () {
    const channel = MethodChannel('app.comic_reader/files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const server = ServerSource(
        id: 'srv',
        name: 'Komga',
        type: SourceType.komga,
        baseUrl: 'https://k.example',
        authType: AuthType.none);

    testWidgets('servers are excluded, the local source is not, and the '
        'shared parent is cleared last', (t) async {
      final calls = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'excludeFromBackup');
        calls.add(call.arguments);
        return null;
      });
      final root = p.join(tmp.path, 'downloads');
      await t.runAsync(() => applyBackupFlags(tmp.path, const [server, local]));
      expect(calls, [
        {'path': p.join(root, 'srv'), 'exclude': true},
        {'path': p.join(root, 'loc'), 'exclude': false},
        {'path': root, 'exclude': false},
      ]);
      // The flag lives on the directory, so each one exists.
      expect(Directory(p.join(root, 'srv')).existsSync(), true);
      expect(Directory(p.join(root, 'loc')).existsSync(), true);
    });

    testWidgets('a server directory that cannot be flagged keeps the parent '
        'excluded', (t) async {
      final calls = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.arguments);
        throw PlatformException(code: 'io');
      });
      await t.runAsync(() => applyBackupFlags(tmp.path, const [server, local]));
      expect(calls.length, 1);
    });
  });

  test('a local series\' cover goes with its last issue', () {
    final cover = File(p.join(tmp.path, 'covers', 'loc', 's1.jpg'))
      ..createSync(recursive: true);
    DownloadItem item(String series) => DownloadItem(
        comicId: 'c',
        sourceId: 'loc',
        seriesId: series,
        seriesName: '',
        comicName: '',
        totalBytes: 0,
        downloadedBytes: 0,
        status: DownloadStatus.completed,
        addedAt: DateTime(2026));
    removeOrphanLocalCover(tmp.path, 'loc', 's1', [item('s1')]);
    expect(cover.existsSync(), true);
    removeOrphanLocalCover(tmp.path, 'loc', '', const []);
    expect(cover.existsSync(), true);
    removeOrphanLocalCover(tmp.path, 'loc', 's1', [item('s2')]);
    expect(cover.existsSync(), false);
    // Already gone: no throw.
    removeOrphanLocalCover(tmp.path, 'loc', 's1', const []);
  });

  testWidgets('real connectivity: the local source never shows the Offline '
      'strip', (t) async {
    final c = await container(realConnectivity: true);
    await t.runAsync(() => c.read(docsDirProvider.future));
    await t.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
            home: ConnectivityOverlay(child: SizedBox.expand()))));
    await settle(t);
    // A health check, a sync, and a call the local client has no answer for.
    await t.runAsync(() async {
      await c.read(connectivityProvider.notifier).check();
      await c.read(syncEngineProvider)!.sync(force: true);
      await c.read(apiClientProvider).fetchCreators().catchError((_) => <CreatorSummary>[]);
    });
    await settle(t);

    expect(c.read(connectivityProvider), true);
    expect(t.widget<AnimatedSlide>(find.byType(AnimatedSlide)).offset,
        const Offset(0, -1));
    expect(await t.runAsync(() => c.read(mirrorDbProvider).getSyncState('last_server_time')),
        isNotNull);
    // The real notifier's timers end with the container.
    await t.pumpWidget(const SizedBox());
    c.dispose();
  });

  group('download controls', () {
    const issue = SeriesIssue(
        id: 'c1', name: 'Saga 001.cbz', number: '1', coverUrl: '', status: 'unread');

    Future<ProviderContainer> pumpRow(WidgetTester t, {required bool isLocal}) async {
      final c = await container();
      await t.pumpWidget(UncontrolledProviderScope(
          container: c,
          child: ProviderScope(
            overrides: [
              isLocalSourceProvider.overrideWithValue(isLocal),
              issueCoverPathsProvider.overrideWith((_) => Stream.value(const {})),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: IssueListRow(
                  issue: issue,
                  serverUrl: '',
                  seriesId: 's1',
                  seriesName: 'Saga',
                  accent: Colors.blue,
                  onTap: () {},
                  onLongPress: () {},
                ),
              ),
            ),
          )));
      await t.pump();
      return c;
    }

    testWidgets('a server issue keeps its download button', (t) async {
      await pumpRow(t, isLocal: false);
      expect(find.byType(DownloadButton), findsOneWidget);
      expect(find.byTooltip('Delete'), findsNothing);
    });

    testWidgets('an imported issue has Delete instead, and it deletes the files',
        (t) async {
      final dir = Directory(p.join(tmp.path, 'downloads', 'loc', 'c1', 'pages'))
        ..createSync(recursive: true);
      File(p.join(dir.parent.path, 'metadata.json')).writeAsStringSync('{}');
      final c = await pumpRow(t, isLocal: true);
      await t.runAsync(() => c.read(downloadManagerProvider)!.adopt('c1', 'loc'));
      expect(find.byType(DownloadButton), findsNothing);

      await t.tap(find.byTooltip('Delete'));
      await t.pump();
      expect(find.text('Delete Saga 001?'), findsOneWidget);
      await t.tap(find.widgetWithText(TextButton, 'Delete'));
      await settle(t);
      expect(dir.parent.existsSync(), false);
      expect(c.read(downloadManagerProvider)!.currentState.completed, isEmpty);
    });

    testWidgets('the series header can leave out the Download action',
        (t) async {
      final c = await container();
      Widget header(bool showDownload) => UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SeriesDetailHeader(
                  detail: const SeriesDetail(
                      id: 's1',
                      name: 'Saga',
                      folderPath: '',
                      issueCount: 1,
                      readCount: 0,
                      coverUrl: '',
                      issues: []),
                  coverImageUrl: null,
                  isPanel: true,
                  accent: Colors.blue,
                  seriesId: 's1',
                  resumeButtonContent: const Text('Read'),
                  progress: 0,
                  showDownload: showDownload,
                ),
              ),
            ),
          ));
      await t.pumpWidget(header(false));
      await t.pump();
      expect(find.text('Download'), findsNothing);
      expect(find.text('Mark Read'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(header(true));
      await t.pump();
      expect(find.text('Download'), findsOneWidget);
    });
  });
}
