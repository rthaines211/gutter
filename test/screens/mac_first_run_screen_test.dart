import 'dart:async';

import 'package:flutter/material.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/services/mirror/sync_engine.dart';
import 'package:comic_reader_app/widgets/series_grid_tile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/mac_first_run_provider.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/mac_first_run_screen.dart';
import 'package:comic_reader_app/services/mac_server.dart';

import 'mac_first_run_fakes.dart';

class _FakeSync implements SyncEngine {
  int calls = 0;
  @override
  Future<void> sync({bool force = false}) async => calls++;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Series _series(String id) => Series.fromJson({
      'id': id,
      'name': 'S$id',
      'cover_url': '',
      'created_at': '2026-01-0${id}T00:00:00Z',
    });

/// Its first status arrives only when [first] completes.
class _SlowMacServer extends FakeMacServer {
  final Future<MacServerStatus> first;
  _SlowMacServer(super.current, this.first);
  @override
  Future<MacServerStatus> status() => first;
}

const _comics = MacFolder(path: '/tmp/lib', online: true, hasComics: true);
const _empty = MacFolder(path: '/tmp/empty', online: true, hasComics: false);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  Future<(ProviderContainer, FakeMacServer)> gate(
      {List<MacFolder> folders = const [], bool done = false}) async {
    SharedPreferences.setMockInitialValues(
        done ? {macFirstRunDonePref: true} : {});
    final prefs = await SharedPreferences.getInstance();
    final fake = FakeMacServer(macStatus(folders: folders));
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      macServerClientProvider.overrideWithValue(fake),
    ]);
    addTearDown(c.dispose);
    c.listen(macFirstRunProvider, (_, _) {});
    c.listen(macServerProvider, (_, _) {});
    await pumpEventQueue();
    return (c, fake);
  }

  test('shows first run with no folders and no pref', () async {
    final (c, _) = await gate();
    expect(c.read(macFirstRunProvider), isTrue);
  });

  test('skips first run when folders exist at launch', () async {
    final (c, _) = await gate(folders: [_comics]);
    expect(c.read(macFirstRunProvider), isFalse);
  });

  test('skips first run when the pref is set', () async {
    final (c, _) = await gate(done: true);
    expect(c.read(macFirstRunProvider), isFalse);
  });

  test('stays on first run after a folder is added', () async {
    final (c, fake) = await gate();
    fake.push(macStatus(folders: [_comics]));
    await pumpEventQueue();
    expect(c.read(macFirstRunProvider), isTrue);
    c.read(macFirstRunProvider.notifier).finish();
    expect(c.read(macFirstRunProvider), isFalse);
    expect(c.read(sharedPrefsProvider).getBool(macFirstRunDonePref), isTrue);
  });

  testWidgets('a first status after the 3 s fallback still decides', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = Completer<MacServerStatus>();
    final fake = _SlowMacServer(macStatus(), first.future);
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      macServerClientProvider.overrideWithValue(fake),
    ]);
    addTearDown(c.dispose);
    c.listen(macFirstRunProvider, (_, _) {});
    c.listen(macServerProvider, (_, _) {});
    await t.pump(const Duration(seconds: 4));
    expect(c.read(macFirstRunProvider), isFalse);
    first.complete(macStatus());
    await t.pump();
    expect(c.read(macFirstRunProvider), isTrue);
  });

  test('off the Mac it never shows', () async {
    isMac = false;
    final (c, _) = await gate();
    expect(c.read(macFirstRunProvider), isFalse);
  });

  group('steps', () {
    late StreamController<List<Series>> library;
    late _FakeSync sync;
    var urls = <String>[];
    setUp(() {
      library = StreamController<List<Series>>.broadcast();
      sync = _FakeSync();
      urls = [];
    });
    tearDown(() => library.close());

    Future<FakeMacServer> pump(WidgetTester t, List<MacFolder> folders) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fake = FakeMacServer(macStatus(folders: folders));
      t.view.physicalSize = const Size(1280, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          macServerClientProvider.overrideWithValue(fake),
          libraryProvider.overrideWith((ref) => library.stream),
          syncEngineProvider.overrideWithValue(sync),
          issueCoverPathsProvider.overrideWith((ref) => Stream.value(const {})),
          activeSourceProvider.overrideWithValue(const ServerSource(
            id: 'mac',
            name: 'This Mac',
            type: SourceType.custom,
            baseUrl: 'http://127.0.0.1:18081',
            authType: AuthType.basic,
          )),
        ],
        child: const MaterialApp(home: MacFirstRunScreen()),
      ));
      await t.pump();
      await t.pump();
      return fake;
    }

    FilledButton continueButton(WidgetTester t) =>
        t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'));

    testWidgets('read-only pill and checking state', (t) async {
      await pump(t, [
        const MacFolder(path: '/Volumes/Comics', online: true, writable: false),
      ]);
      expect(find.text('Choose your comics folders'), findsOneWidget);
      expect(find.text('Comics'), findsOneWidget);
      expect(find.text('/Volumes/Comics'), findsOneWidget);
      expect(find.text('read-only'), findsOneWidget);
      expect(find.text('Checking…'), findsOneWidget);
      expect(continueButton(t).onPressed, isNull);
    });

    testWidgets('continue needs a folder with comics', (t) async {
      final fake = await pump(t, [_empty]);
      expect(continueButton(t).onPressed, isNull);
      expect(find.text('No comics found in this folder or its subfolders'),
          findsOneWidget);
      expect(
          find.text(
              'None of these folders has comics yet. Add another folder to continue.'),
          findsOneWidget);

      fake.nextFolder = _comics;
      await t.tap(find.text('Add Folder…'));
      await t.pump();
      expect(continueButton(t).onPressed, isNotNull);
      expect(find.textContaining('None of these folders'), findsNothing);
    });

    testWidgets('scan step counts and grows the grid', (t) async {
      final fake = await pump(t, [_comics]);
      await t.tap(find.text('Continue'));
      await t.pump();
      expect(find.text('Scanning your library'), findsOneWidget);
      expect(find.text('Starting the server…'), findsOneWidget);
      fake.push(macStatus(
          state: 'scanning', folders: [_comics], scanned: 312, total: 1700));
      await t.pump();
      expect(find.text('Found 312 of ~1,700 series'), findsOneWidget);
      fake.push(macStatus(
          state: 'running', folders: [_comics], scanned: 8, total: 8));
      await t.pump();
      await t.pump();
      expect(find.text('Found 8 series'), findsOneWidget);
      expect(find.byType(SeriesGridTile), findsNothing);
      library.add([_series('1'), _series('2'), _series('3')]);
      await t.pump();
      await t.pump();
      expect(find.byType(SeriesGridTile), findsNWidgets(3));
    });

    testWidgets('scan step syncs at most every 5 seconds', (t) async {
      final fake = await pump(t, [_comics]);
      await t.tap(find.text('Continue'));
      await t.pump();
      for (var i = 0; i < 3; i++) {
        fake.push(macStatus(
            state: 'scanning', folders: [_comics], scanned: i, total: 10));
        await t.pump();
      }
      expect(sync.calls, 1);
    });

    Future<void> toIpad(WidgetTester t, FakeMacServer fake) async {
      fake.push(macStatus(state: 'running', folders: [_comics], urls: urls));
      await t.tap(find.text('Continue'));
      await t.pump();
      await t.tap(find.text('Continue'));
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
    }

    testWidgets('ipad step shows LAN address, QR and hidden password', (t) async {
      urls = ['http://127.0.0.1:18081', 'http://192.168.1.20:18081'];
      final fake = await pump(t, [_comics]);
      await toIpad(t, fake);
      expect(find.text('Read on your iPad'), findsOneWidget);
      expect(find.text('http://192.168.1.20:18081'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('secret-pw'), findsNothing);
      await t.tap(find.text('Show'));
      await t.pump();
      expect(find.text('secret-pw'), findsOneWidget);
    });

    testWidgets('ipad step without LAN', (t) async {
      urls = ['http://127.0.0.1:18081'];
      final fake = await pump(t, [_comics]);
      await toIpad(t, fake);
      expect(
          find.text(
              "This Mac isn't on a network right now. Connect it to Wi-Fi to read on your iPad."),
          findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    Future<ProviderContainer> toMetadata(WidgetTester t) async {
      final fake = await pump(t, [_comics]);
      await toIpad(t, fake);
      await t.tap(find.text('Continue'));
      await t.pump();
      expect(find.text('Metadata (optional)'), findsOneWidget);
      return ProviderScope.containerOf(t.element(find.byType(MacFirstRunScreen)));
    }

    testWidgets('save key finishes', (t) async {
      final c = await toMetadata(t);
      c.listen(macFirstRunProvider, (_, _) {});
      await t.enterText(find.byType(TextField), 'abc');
      await t.pump();
      await t.tap(find.text('Save'));
      await t.pump();
      expect(c.read(macServerClientProvider), isA<FakeMacServer>());
      expect((c.read(macServerClientProvider) as FakeMacServer).keys, ['abc']);
      expect(c.read(macFirstRunProvider), isFalse);
    });

    testWidgets('skip finishes without a key', (t) async {
      final c = await toMetadata(t);
      c.listen(macFirstRunProvider, (_, _) {});
      await t.tap(find.text('Skip'));
      await t.pump();
      expect((c.read(macServerClientProvider) as FakeMacServer).keys, isEmpty);
      expect(c.read(macFirstRunProvider), isFalse);
    });

    for (final button in ['Save', 'Skip']) {
      for (final on in [true, false]) {
        testWidgets('$button sets launch at login to $on', (t) async {
          final c = await toMetadata(t);
          c.listen(macFirstRunProvider, (_, _) {});
          final fake = c.read(macServerClientProvider) as FakeMacServer;
          final box = find.widgetWithText(CheckboxListTile, 'Start LCS when I log in');
          expect(t.widget<CheckboxListTile>(box).value, isTrue);
          if (!on) {
            await t.tap(box);
            await t.pump();
          }
          await t.enterText(find.byType(TextField), 'abc');
          await t.pump();
          await t.tap(find.text(button));
          await t.pump();
          expect(fake.launchAtLogin, [on]);
          expect(c.read(macFirstRunProvider), isFalse);
        });
      }

      testWidgets('$button finishes when the login item is refused', (t) async {
        final c = await toMetadata(t);
        c.listen(macFirstRunProvider, (_, _) {});
        (c.read(macServerClientProvider) as FakeMacServer).refuseLogin = true;
        await t.enterText(find.byType(TextField), 'abc');
        await t.pump();
        await t.tap(find.text(button));
        await t.pump();
        expect(c.read(macFirstRunProvider), isFalse);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('remove calls the server', (t) async {
      final fake = await pump(t, [_empty]);
      await t.tap(find.byTooltip('Remove'));
      await t.pump();
      expect(fake.removed, ['/tmp/empty']);
      expect(find.text('/tmp/empty'), findsNothing);
    });
  });
}
