import 'package:flutter/material.dart';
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

  test('off the Mac it never shows', () async {
    isMac = false;
    final (c, _) = await gate();
    expect(c.read(macFirstRunProvider), isFalse);
  });

  group('folders step', () {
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

    testWidgets('remove calls the server', (t) async {
      final fake = await pump(t, [_empty]);
      await t.tap(find.byTooltip('Remove'));
      await t.pump();
      expect(fake.removed, ['/tmp/empty']);
      expect(find.text('/tmp/empty'), findsNothing);
    });
  });
}
