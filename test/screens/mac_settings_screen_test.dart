import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/reader_settings.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/scheme_provider.dart';
import 'package:comic_reader_app/providers/settings_provider.dart';
import 'package:comic_reader_app/screens/mac_settings_screen.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/widgets/reader_settings_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records calls instead of reaching Swift; [fail] makes the next one throw.
class _Mac extends MacServer {
  final calls = <String>[];
  PlatformException? fail;
  bool hasKey = false;

  Future<void> _call(String c) async {
    calls.add(c);
    if (fail case final e?) throw e;
  }

  @override
  Future<void> setPort(int port) => _call('setPort $port');
  @override
  Future<void> setPassword(String password) => _call('setPassword $password');
  @override
  Future<void> setLaunchAtLogin(bool on) => _call('launch $on');
  @override
  Future<void> chooseMatchingData() => _call('choose');
  @override
  Future<void> clearMatchingData() => _call('clear');
  @override
  Future<void> showLogs() => _call('logs');
  @override
  Future<void> copyDiagnostics() => _call('diagnostics');
  @override
  Future<bool> hasComicVineKey() async => hasKey;
  @override
  Future<void> setComicVineKey(String key) async {
    await _call('key $key');
    hasKey = key.isNotEmpty;
  }
}

class _Status extends MacServerNotifier {
  _Status(this.value);
  final MacServerStatus value;
  @override
  MacServerStatus? build() => value;
}

class _Api extends ApiClient {
  _Api() : super(baseUrl: 'http://t', deviceId: 'd');
  final requests = <String>[];
  String interval = '1h0m0s';
  bool fail = false;

  @override
  Future<dynamic> requestJson(String method, String path,
      {Object? body, Duration timeout = const Duration(seconds: 60)}) async {
    requests.add('$method $path${body == null ? '' : ' $body'}');
    if (fail) throw ApiException(500, 'no');
    if (body is Map) {
      interval = body['interval'] == 'off' ? '' : body['interval'] as String;
    }
    return {'interval': interval};
  }
}

class _Settings extends SettingsNotifier {
  static final saved = <ReaderSettings>[];
  @override
  Future<ReaderSettings> build() async =>
      const ReaderSettings(zoomMode: 'panels', thumbHand: 'left');
  @override
  Future<void> save(ReaderSettings settings) async {
    saved.add(settings);
    state = AsyncData(settings);
  }
}

void main() {
  setUp(() {
    isMac = true;
    _Settings.saved.clear();
  });
  tearDown(() => isMac = false);

  Future<(_Mac, _Api, ProviderContainer)> pump(WidgetTester t,
      {String state = 'running',
      String? matchingData,
      bool hasKey = false,
      _Api? api}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final mac = _Mac()..hasKey = hasKey;
    api ??= _Api();
    t.view.physicalSize = const Size(1000, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        apiClientProvider.overrideWithValue(api),
        settingsProvider.overrideWith(_Settings.new),
        macServerClientProvider.overrideWithValue(mac),
        macServerProvider.overrideWith(() => _Status(MacServerStatus.fromMap({
              'state': state,
              'port': 18081,
              'password': 'old-pw',
              'matchingData': matchingData,
            }))),
      ],
      child: const MaterialApp(home: MacSettingsScreen()),
    ));
    await t.pumpAndSettle();
    return (mac, api,
        ProviderScope.containerOf(t.element(find.byType(MacSettingsScreen))));
  }

  Finder inRow(String label, Finder what) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
      matching: what);

  Future<void> choose(WidgetTester t, String label, String option) async {
    await t.tap(inRow(label, find.byWidgetPredicate((w) => w is DropdownButton)));
    await t.pumpAndSettle();
    await t.tap(find.text(option).last);
    await t.pumpAndSettle();
  }

  testWidgets('has exactly the five Mac sections', (t) async {
    await pump(t);
    expect(
        t.widgetList<SettingsGroup>(find.byType(SettingsGroup))
            .map((g) => g.title),
        ['General', 'Server', 'Metadata', 'Reader', 'Advanced']);
    for (final s in [
      'Servers', 'Download', 'Sleep', 'Pro', 'Offline', 'offline', 'Rename',
      'Grid Density', 'API Key', 'About', 'Privacy',
    ]) {
      expect(find.textContaining(s), findsNothing, reason: s);
    }
  });

  testWidgets('general: launch at login, theme and accent', (t) async {
    final h = t.ensureSemantics();
    final (mac, _, c) = await pump(t);
    await t.tap(find.byType(Switch));
    expect(mac.calls, ['launch true']);
    await choose(t, 'Theme', 'OLED Black');
    expect(c.read(schemeProvider), SchemeId.oledBlack);
    expect(find.bySemanticsLabel('comic red accent'), findsOneWidget);
    h.dispose();
  });

  testWidgets('macOS refusing the login item shows why', (t) async {
    final (mac, _, _) = await pump(t);
    mac.fail = PlatformException(code: 'x', message: 'Not allowed.');
    await t.tap(find.byType(Switch));
    await t.pump();
    expect(find.text('Not allowed.'), findsOneWidget);
  });

  testWidgets('password: warns first, rejects empty, then saves', (t) async {
    final (mac, _, _) = await pump(t);
    expect(find.textContaining('old-pw'), findsNothing);
    await t.tap(inRow('Password', find.text('Change…')));
    await t.pumpAndSettle();
    expect(find.textContaining('Every connected device'), findsOneWidget);
    await t.enterText(find.byType(TextField), '  ');
    await t.tap(find.text('Change Password'));
    await t.pump();
    expect(find.text('Enter a password.'), findsOneWidget);
    expect(mac.calls, isEmpty);
    await t.enterText(find.byType(TextField), 'new-pw');
    await t.tap(find.text('Change Password'));
    await t.pumpAndSettle();
    expect(mac.calls, ['setPassword new-pw']);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('port: warns first, rejects bad ones, then saves', (t) async {
    final (mac, _, _) = await pump(t);
    expect(find.text('18081'), findsOneWidget);
    await t.tap(inRow('Port', find.text('Change…')));
    await t.pumpAndSettle();
    expect(find.textContaining('Every connected device'), findsOneWidget);
    for (final bad in ['', '0', '65536', '-1', 'abc', '80.5']) {
      await t.enterText(find.byType(TextField), bad);
      await t.tap(find.text('Change Port'));
      await t.pump();
      expect(find.text('Enter a port from 1 to 65535.'), findsOneWidget,
          reason: bad);
    }
    expect(mac.calls, isEmpty);
    await t.enterText(find.byType(TextField), '65535');
    await t.tap(find.text('Change Port'));
    await t.pumpAndSettle();
    expect(mac.calls, ['setPort 65535']);
  });

  testWidgets('the same port, or Cancel, restarts nothing', (t) async {
    final (mac, _, _) = await pump(t);
    await t.tap(inRow('Port', find.text('Change…')));
    await t.pumpAndSettle();
    await t.tap(find.text('Change Port'));
    await t.pumpAndSettle();
    await t.tap(inRow('Port', find.text('Change…')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '9000');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(mac.calls, isEmpty);
  });

  testWidgets('ComicVine key: set, then remove', (t) async {
    final (mac, _, _) = await pump(t);
    expect(inRow('ComicVine API key', find.text('Not set')), findsOneWidget);
    await t.tap(inRow('ComicVine API key', find.text('Change…')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), ' abc ');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(mac.calls, ['key abc']);
    expect(inRow('ComicVine API key', find.text('Set')), findsOneWidget);
    await t.tap(inRow('ComicVine API key', find.text('Remove')));
    await t.pumpAndSettle();
    expect(mac.calls.last, 'key ');
    expect(inRow('ComicVine API key', find.text('Not set')), findsOneWidget);
  });

  testWidgets('matching data off: choose; a bad file says so', (t) async {
    final (mac, _, _) = await pump(t);
    expect(inRow('Matching data', find.text('Remove')), findsNothing);
    await t.tap(find.text('Choose…'));
    await t.pump();
    expect(mac.calls, ['choose']);
    expect(find.byType(SnackBar), findsNothing); // cancelled: silence
    mac.fail = PlatformException(
        code: 'matchingData', message: "That file isn't a matching data file.");
    await t.tap(find.text('Choose…'));
    await t.pump();
    expect(find.text("That file isn't a matching data file."), findsOneWidget);
  });

  testWidgets('matching data on: shows the file, and removes it', (t) async {
    final (mac, _, _) = await pump(t, matchingData: '/Users/me/localcv.db');
    expect(find.text('/Users/me/localcv.db'), findsOneWidget);
    mac.fail = PlatformException(code: 'matchingData', message: 'Disk full.');
    await t.tap(inRow('Matching data', find.text('Remove')));
    await t.pump();
    expect(mac.calls, ['clear']);
    expect(find.text('Disk full.'), findsOneWidget);
  });

  testWidgets('scan schedule reads and writes the server', (t) async {
    final (_, api, _) = await pump(t);
    expect(find.text('Every hour'), findsOneWidget);
    await choose(t, 'Scan for new comics', 'Only when I ask');
    expect(api.requests, contains('PUT /admin/scan/schedule {interval: off}'));
    expect(find.text('Only when I ask'), findsOneWidget);
    api.fail = true;
    await choose(t, 'Scan for new comics', 'Every day');
    expect(find.text("Couldn't change the scan schedule."), findsOneWidget);
    expect(find.text('Only when I ask'), findsOneWidget);
  });

  testWidgets('an interval written by hand still shows', (t) async {
    await pump(t, api: _Api()..interval = '2h0m0s');
    expect(find.text('2h0m0s'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a schedule that fails to load can be retried', (t) async {
    final api = _Api()..fail = true;
    await pump(t, api: api);
    api.fail = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text('Every hour'), findsOneWidget);
  });

  for (final state in ['stopped', 'offline', 'starting']) {
    testWidgets('$state: the schedule says why it is off, asks nothing',
        (t) async {
      final (_, api, _) = await pump(t, state: state);
      expect(find.text('Available while the server is running.'), findsOneWidget);
      expect(api.requests, isEmpty);
    });
  }

  testWidgets('reader: layout and direction keep the other settings', (t) async {
    await pump(t);
    await choose(t, 'Page layout', 'Continuous');
    expect(_Settings.saved.last.readingMode, 'scroll');
    expect(_Settings.saved.last.zoomMode, 'panels');
    await choose(t, 'Page layout', 'Two Pages');
    final two = _Settings.saved.last;
    // Two Pages has no zoom steps, as in the reader.
    expect((two.readingMode, two.pageLayout, two.zoomMode, two.thumbHand),
        ('page', 'double', 'off', 'left'));
    await choose(t, 'Reading direction', 'Right to left');
    expect(_Settings.saved.last.readingDirection, 'rtl');
    expect(_Settings.saved.last.pageLayout, 'double');
  });

  testWidgets('advanced: logs and diagnostics', (t) async {
    final (mac, _, _) = await pump(t);
    await t.tap(find.text('Show Logs'));
    await t.tap(find.text('Copy Diagnostics'));
    await t.pump();
    expect(mac.calls, ['logs', 'diagnostics']);
    expect(find.text('Diagnostics copied.'), findsOneWidget);
  });
}
