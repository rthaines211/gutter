import 'dart:async';

import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/review_provider.dart';
import 'package:comic_reader_app/screens/mac_server_screen.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _on = MacFolder(path: '/Users/me/Comics', online: true, hasComics: true);
const _off = MacFolder(path: '/Volumes/NAS/Comics', online: false);
const _lan = 'http://192.168.1.5:18081';

MacServerStatus _status({
  String state = 'running',
  String detail = '',
  List<MacFolder> folders = const [_on],
  List<String> urls = const [_lan],
  int scanned = 0,
  int total = 0,
  int? suggestedPort,
  String? problem,
}) =>
    MacServerStatus(
      state: state,
      detail: detail,
      port: 18081,
      password: 'secret-pw',
      urls: urls,
      folders: folders,
      scanned: scanned,
      total: total,
      launchAtLogin: false,
      suggestedPort: suggestedPort,
      problem: problem,
      matchingData: '/cv.db',
    );

/// Records calls instead of reaching Swift.
class _Mac extends MacServer {
  _Mac(this.current);
  MacServerStatus current;
  final calls = <String>[];
  final _ctrl = StreamController<MacServerStatus>.broadcast();

  @override
  Stream<MacServerStatus> get changes => _ctrl.stream;
  @override
  void dispose() => _ctrl.close();
  @override
  Future<MacServerStatus> status() async => current;
  @override
  Future<MacServerStatus?> addFolder() async {
    calls.add('addFolder');
    return null;
  }

  @override
  Future<void> start() async => calls.add('start');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> restart() async => calls.add('restart');
  @override
  Future<void> retry() async => calls.add('retry');
  @override
  Future<void> showLogs() async => calls.add('showLogs');
  @override
  Future<void> setPort(int port) async => calls.add('setPort $port');
  @override
  Future<void> removeFolder(String path) async => calls.add('remove $path');
  @override
  Future<Uint8List> qrCode(String text) async {
    calls.add('qr $text');
    return Uint8List.fromList(_png);
  }
}

class _FixedStatus extends MacServerNotifier {
  _FixedStatus(this.fixed);
  final MacServerStatus? fixed;
  @override
  MacServerStatus? build() => fixed;
}

Future<(_Mac, ProviderContainer)> _pump(WidgetTester t, MacServerStatus? s,
    {int review = 0}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final mac = _Mac(s ?? _status());
  t.view.physicalSize = const Size(1000, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      libraryFeaturesProvider.overrideWithValue(true),
      macServerClientProvider.overrideWithValue(mac),
      macServerProvider.overrideWith(() => _FixedStatus(s)),
      reviewCountProvider.overrideWithValue(review),
    ],
    child: const MaterialApp(home: MacServerScreen()),
  ));
  await t.pump();
  await t.pump();
  return (mac, ProviderScope.containerOf(t.element(find.byType(MacServerScreen))));
}

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  group('serverProblems', () {
    List<ServerProblemKind> kinds(MacServerStatus s, [int review = 0]) =>
        [for (final p in serverProblems(s, review)) p.kind];

    test('healthy has none', () => expect(kinds(_status()), isEmpty));

    test('one per offline folder', () {
      final p = serverProblems(
          _status(state: 'offline', detail: 'Waiting…', folders: const [
            _on,
            _off,
            MacFolder(path: '/Volumes/B', online: false),
          ]),
          0);
      expect([for (final x in p) x.kind],
          [ServerProblemKind.offline, ServerProblemKind.offline]);
      expect(p.first.title, contains('/Volumes/NAS/Comics'));
    });

    test('an offline folder says the others are still served', () {
      final p = serverProblems(
          _status(problem: 'offline', folders: const [_on, _off]), 0);
      expect(p.single.kind, ServerProblemKind.offline);
      expect(p.single.line, contains('other folders are still being served'));
    });

    test('an offline folder never hides why the server is stopped', () {
      final p = serverProblems(
          _status(
              state: 'stopped',
              detail: 'Helper missing from the app bundle.',
              problem: 'other',
              folders: const [_on, _off]),
          0);
      expect([for (final x in p) x.kind],
          [ServerProblemKind.offline, ServerProblemKind.other]);
    });

    test('port in use', () {
      final p = serverProblems(
          _status(
              state: 'stopped',
              detail: 'Port 18081 is in use by another app.',
              suggestedPort: 18082),
          0);
      expect(p.single.kind, ServerProblemKind.port);
      expect(p.single.suggestedPort, 18082);
    });

    test('crash', () {
      expect(
          kinds(_status(
              state: 'stopped', detail: 'Server exited (1)', problem: 'crash')),
          [ServerProblemKind.crash]);
    });

    test('any other stop with a reason shows the reason', () {
      final p = serverProblems(
          _status(
              state: 'stopped',
              detail: "Can't read the server password from the keychain."),
          0);
      expect(p.single.kind, ServerProblemKind.other);
      expect(p.single.title, contains('keychain'));
    });

    test('no folders is not a problem', () {
      expect(
          kinds(_status(
              state: 'stopped',
              folders: const [],
              detail: 'Add a comics folder to start the server.')),
          isEmpty);
    });

    test('series to review come last', () {
      final p = serverProblems(_status(state: 'offline', folders: [_off]), 3);
      expect(p.last.kind, ServerProblemKind.review);
      expect(p.last.title, '3 series need a look');
      expect(serverProblems(_status(), 1).single.title, '1 series needs a look');
    });
  });

  group('status', () {
    testWidgets('running offers Stop and Restart', (t) async {
      final (mac, _) = await _pump(t, _status());
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Start'), findsNothing);
      expect(find.text('Needs attention'), findsNothing);
      await t.tap(find.text('Restart'));
      await t.tap(find.text('Stop'));
      expect(mac.calls, containsAllInOrder(['restart', 'stop']));
    });

    testWidgets('stopped offers Start only', (t) async {
      final (mac, _) = await _pump(t, _status(state: 'stopped'));
      expect(find.text('Stopped'), findsOneWidget);
      expect(find.text('Stop'), findsNothing);
      expect(find.text('Restart'), findsNothing);
      await t.tap(find.text('Start'));
      expect(mac.calls, contains('start'));
    });

    testWidgets('with no folders Start is off and the page says why', (t) async {
      final (mac, _) = await _pump(
          t,
          _status(
              state: 'stopped',
              folders: const [],
              detail: 'Add a comics folder to start the server.'));
      expect(find.text('Add a comics folder to start the server.'),
          findsOneWidget);
      await t.tap(find.text('Start'));
      expect(mac.calls, isNot(contains('start')));
    });

    testWidgets('scanning shows progress', (t) async {
      await _pump(t, _status(state: 'scanning', scanned: 120, total: 400));
      expect(find.text('Scanning'), findsOneWidget);
      expect(find.textContaining('120 of 400'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('before the first status there is no Start button', (t) async {
      await _pump(t, null);
      expect(find.text('Start'), findsNothing);
      expect(find.text('Checking the server…'), findsOneWidget);
    });
  });

  group('needs attention', () {
    testWidgets('no folder online: Retry, and nothing is served',
        (t) async {
      final (mac, _) =
          await _pump(t, _status(state: 'offline', folders: const [_off]));
      expect(find.text('Needs attention'), findsOneWidget);
      expect(find.textContaining('No comics are being served'), findsOneWidget);
      await t.tap(find.text('Retry'));
      expect(mac.calls, contains('retry'));
    });

    testWidgets('port in use: use the suggested port, then start', (t) async {
      final (mac, _) = await _pump(
          t, _status(state: 'stopped', detail: 'x', suggestedPort: 8082));
      await t.tap(find.text('Use port 8082'));
      await t.pump();
      expect(mac.calls, containsAllInOrder(['setPort 8082', 'start']));
    });

    testWidgets('crash: Show Logs', (t) async {
      final (mac, _) = await _pump(
          t, _status(state: 'stopped', detail: 'x', problem: 'crash'));
      await t.tap(find.text('Show Logs'));
      expect(mac.calls, contains('showLogs'));
    });

    testWidgets('series to review: opens the Inbox', (t) async {
      final (_, c) = await _pump(t, _status(), review: 12);
      expect(find.text('12 series need a look'), findsOneWidget);
      await t.tap(find.text('Review'));
      expect(c.read(navigationProvider), NavDestination.review);
    });
  });

  group('connect a device', () {
    testWidgets('address, QR code and a hidden password', (t) async {
      final (mac, _) = await _pump(t, _status());
      expect(find.text(_lan), findsOneWidget);
      expect(mac.calls, contains('qr $_lan'));
      expect(find.text('secret-pw'), findsNothing);
      await t.tap(find.text('Show'));
      await t.pump();
      expect(find.text('secret-pw'), findsOneWidget);
      expect(find.textContaining('connected device'), findsNothing);
    });

    testWidgets('Copy copies the address and the password', (t) async {
      final copied = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await _pump(t, _status());
      await t.tap(find.text('Copy').at(0));
      await t.tap(find.text('Copy').at(1));
      expect(copied, [_lan, 'secret-pw']);
    });

    testWidgets('without a network there is no address or QR code', (t) async {
      final (mac, _) = await _pump(t, _status(urls: const []));
      expect(find.textContaining("isn't on a network"), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(mac.calls.where((c) => c.startsWith('qr')), isEmpty);
    });

    testWidgets('a stopped server gives no address to connect to', (t) async {
      await _pump(t, _status(state: 'stopped'));
      expect(find.text('Start the server to connect a device.'), findsOneWidget);
      expect(find.text(_lan), findsNothing);
    });
  });

  group('folders', () {
    testWidgets('lists each with its state', (t) async {
      await _pump(
          t,
          _status(state: 'offline', folders: const [
            _on,
            _off,
            MacFolder(
                path: '/Volumes/RO', online: true, writable: false, hasComics: true),
          ]));
      expect(find.text('/Users/me/Comics'), findsOneWidget);
      expect(find.text('Online'), findsNWidgets(2));
      expect(find.text('Offline'), findsNWidgets(2)); // status and folder
      expect(find.text('Read-only'), findsOneWidget);
    });

    testWidgets('Add Folder… opens the picker', (t) async {
      final (mac, _) = await _pump(t, _status());
      await t.tap(find.text('Add Folder…'));
      expect(mac.calls, contains('addFolder'));
    });

    testWidgets('Remove asks first', (t) async {
      final (mac, _) = await _pump(t, _status());
      await t.tap(find.byTooltip('Remove'));
      await t.pumpAndSettle();
      expect(find.textContaining("Your files aren't touched."), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(mac.calls.where((c) => c.startsWith('remove')), isEmpty);

      await t.tap(find.byTooltip('Remove'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Remove'));
      await t.pumpAndSettle();
      expect(mac.calls, contains('remove /Users/me/Comics'));
    });
  });
}

/// A 1×1 transparent PNG.
const _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];
