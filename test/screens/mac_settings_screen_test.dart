import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/reader_settings.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/scheme_provider.dart';
import 'package:comic_reader_app/providers/settings_provider.dart';
import 'package:comic_reader_app/screens/mac_settings_screen.dart';
import 'package:comic_reader_app/services/api_client.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/widgets/shop_parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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

  MacReadingServer reading = const MacReadingServer();
  int readingReads = 0;
  Object? readingFails;

  /// Holds a save back.
  Completer<void>? saveGate;
  @override
  Future<MacReadingServer> readingServer() async {
    readingReads++;
    if (readingFails case final e?) throw e;
    return reading;
  }

  @override
  Future<void> setReadingServer(
      String url, String password, int issuesRead) async {
    try {
      await _call('reading $url $password $issuesRead');
    } catch (_) {
      // As the Mac side does when it can't read the new password back: the old
      // server stays, without a password.
      reading = MacReadingServer(
          url: reading.url,
          issuesRead: reading.issuesRead,
          passwordReadable: false);
      rethrow;
    }
    await saveGate?.future;
    reading = MacReadingServer(url: url, issuesRead: issuesRead);
  }

  @override
  Future<void> removeReadingServer() async {
    await _call('removeReading');
    reading = const MacReadingServer();
  }

  @override
  Future<void> setQueuesAllowed(bool on) async {
    await _call('queues $on');
    reading = MacReadingServer(
        url: reading.url,
        issuesRead: reading.issuesRead,
        queuesAllowed: on,
        matchesAllowed: reading.matchesAllowed);
  }

  @override
  Future<void> setMatchesAllowed(bool on) async {
    await _call('matches $on');
    reading = MacReadingServer(
        url: reading.url,
        issuesRead: reading.issuesRead,
        queuesAllowed: reading.queuesAllowed,
        matchesAllowed: on);
  }

  @override
  Future<void> connectClaude() => _call('connect');
  @override
  Future<void> openUrl(String url) => _call('open $url');
}

/// A reading server that answers from memory. [gate] holds `/sync` back.
class _Homelab {
  int finished = 2, syncStatus = 200;
  String health = 'ok\nversion: 1\n';
  bool down = false;
  Completer<void>? gate;
  int made = 0, closed = 0;
  final requests = <String>[];

  http.Client client() {
    made++;
    return _HomelabClient(this);
  }

  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add('${request.url}');
    if (down) throw http.ClientException('no route');
    http.StreamedResponse answer(int status, String body) =>
        http.StreamedResponse(Stream.value(utf8.encode(body)), status);
    if (request.url.path.endsWith('/healthz')) return answer(200, health);
    await gate?.future;
    return answer(
        syncStatus,
        jsonEncode({
          'server_time': 1,
          'progress': [
            for (var i = 0; i < finished; i++)
              {'current_page': 20, 'total_pages': 20},
            {'current_page': 3, 'total_pages': 20},
          ],
        }));
  }

}

class _HomelabClient extends http.BaseClient {
  _HomelabClient(this.homelab);
  final _Homelab homelab;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      homelab.send(request);
  @override
  void close() => homelab.closed++;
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

  Future<void> show(WidgetTester t, SettingsSection section) async {
    await t.tap(find.text(section.title).first); // the tab, not the heading
    await t.pumpAndSettle();
  }

  Future<(_Mac, _Api, ProviderContainer)> pump(WidgetTester t,
      {String state = 'running',
      String? matchingData,
      bool hasKey = false,
      MacReadingServer reading = const MacReadingServer(),
      _Homelab? homelab,
      double width = 1000,
      SettingsSection section = SettingsSection.general,
      _Api? api}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final mac = _Mac()
      ..hasKey = hasKey
      ..reading = reading;
    api ??= _Api();
    t.view.physicalSize = Size(width, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        apiClientProvider.overrideWithValue(api),
        settingsProvider.overrideWith(_Settings.new),
        macServerClientProvider.overrideWithValue(mac),
        readingHttpProvider.overrideWithValue(() {
          if (homelab == null) throw StateError('no request expected');
          return homelab.client();
        }),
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
    await show(t, section);
    return (mac, api,
        ProviderScope.containerOf(t.element(find.byType(MacSettingsScreen))));
  }

  Finder inRow(String label, Finder what) => find.descendant(
      of: find.ancestor(of: find.text('$label:'), matching: find.byType(Row)).first,
      matching: what);

  Future<void> choose(WidgetTester t, String label, String option) async {
    await t.tap(inRow(label, find.byWidgetPredicate((w) => w is ShopPopup)));
    await t.pumpAndSettle();
    await t.tap(find.text(option).last);
    await t.pumpAndSettle();
  }

  testWidgets('has exactly the six Mac sections, one shown at a time', (t) async {
    await pump(t);
    expect(SettingsSection.values.map((s) => s.title),
        ['General', 'Server', 'Metadata', 'Claude', 'Reader', 'Advanced']);
    for (final section in SettingsSection.values) {
      await show(t, section);
      // Its tab and its heading; the others only their tab.
      for (final other in SettingsSection.values) {
        expect(find.text(other.title),
            other == section ? findsNWidgets(2) : findsOneWidget);
      }
      for (final s in [
        'Servers', 'Download', 'Sleep', 'Pro', 'Offline', 'offline', 'Rename',
        'Grid Density', 'API Key', 'About', 'Privacy',
      ]) {
        expect(find.textContaining(s), findsNothing, reason: s);
      }
    }
  });

  testWidgets('the tabs stay put from one section to the next', (t) async {
    await pump(t);
    final at = t.getTopLeft(find.text('Advanced').first);
    for (final section in SettingsSection.values) {
      await show(t, section);
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.text('Advanced').first), at,
          reason: section.title);
    }
  });

  testWidgets('a click outside, or Close, closes it; a click inside does not',
      (t) async {
    await pump(t);
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    Future<void> open() async {
      nav.push(macSettingsRoute());
      await t.pumpAndSettle();
      expect(find.byType(MacSettingsScreen), findsNWidgets(2));
    }

    await open();
    await t.tap(find.text('Startup:').last);
    await t.pumpAndSettle();
    expect(find.byType(MacSettingsScreen), findsNWidgets(2));
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(find.byType(MacSettingsScreen), findsOneWidget);
    await open();
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(find.byType(MacSettingsScreen), findsOneWidget);
    await open();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(MacSettingsScreen), findsOneWidget);
  });

  testWidgets('general: launch at login, theme and accent', (t) async {
    final h = t.ensureSemantics();
    final (mac, _, c) = await pump(t);
    await t.tap(find.byType(Checkbox));
    expect(mac.calls, ['launch true']);
    await choose(t, 'Theme', 'Ink');
    expect(c.read(schemeProvider), SchemeId.oledBlack);
    expect(find.bySemanticsLabel('comic red accent'), findsOneWidget);
    h.dispose();
  });

  testWidgets('macOS refusing the login item shows why', (t) async {
    final (mac, _, _) = await pump(t);
    mac.fail = PlatformException(code: 'x', message: 'Not allowed.');
    await t.tap(find.byType(Checkbox));
    await t.pump();
    expect(find.text('Not allowed.'), findsOneWidget);
  });

  testWidgets('password: warns first, rejects empty, then saves', (t) async {
    final (mac, _, _) = await pump(t, section: SettingsSection.server);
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
    final (mac, _, _) = await pump(t, section: SettingsSection.server);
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
    final (mac, _, _) = await pump(t, section: SettingsSection.server);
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
    final (mac, _, _) = await pump(t, section: SettingsSection.metadata);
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
    final (mac, _, _) = await pump(t, section: SettingsSection.metadata);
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
    final (mac, _, _) = await pump(t, section: SettingsSection.metadata, matchingData: '/Users/me/localcv.db');
    expect(find.text('/Users/me/localcv.db'), findsOneWidget);
    mac.fail = PlatformException(code: 'matchingData', message: 'Disk full.');
    await t.tap(inRow('Matching data', find.text('Remove')));
    await t.pump();
    expect(mac.calls, ['clear']);
    expect(find.text('Disk full.'), findsOneWidget);
  });

  testWidgets('scan schedule reads and writes the server', (t) async {
    final (_, api, _) = await pump(t, section: SettingsSection.metadata);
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
    await pump(t, section: SettingsSection.metadata, api: _Api()..interval = '2h0m0s');
    expect(find.text('2h0m0s'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a schedule that fails to load can be retried', (t) async {
    final api = _Api()..fail = true;
    await pump(t, section: SettingsSection.metadata, api: api);
    api.fail = false;
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(find.text('Every hour'), findsOneWidget);
  });

  for (final state in ['stopped', 'offline', 'starting']) {
    testWidgets('$state: the schedule says why it is off, asks nothing',
        (t) async {
      final (_, api, _) = await pump(t, section: SettingsSection.metadata, state: state);
      expect(find.text('Available while the server is running.'), findsOneWidget);
      expect(api.requests, isEmpty);
    });
  }

  testWidgets('reader: layout and direction keep the other settings', (t) async {
    await pump(t, section: SettingsSection.reader);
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
    final (mac, _, _) = await pump(t, section: SettingsSection.advanced);
    await t.tap(find.text('Show Logs'));
    await t.tap(find.text('Copy Diagnostics'));
    await t.pump();
    expect(mac.calls, ['logs', 'diagnostics']);
    expect(find.text('Diagnostics copied.'), findsOneWidget);
  });

  group('Claude', () {
    const saved = MacReadingServer(url: 'http://homelab:8080', issuesRead: 412);
    const hint = 'Claude asks before it installs.';
    const unreadable = "LCS can't read the saved password. Save it again.";
    const httpNote = "The password isn't encrypted on the network.";
    final address = find.byType(TextField).first;
    final password = find.byType(TextField).last;
    final connect = find.widgetWithText(TextButton, 'Connect…');
    bool enabled(WidgetTester t) => t.widget<TextButton>(connect).enabled;
    bool focused(WidgetTester t, Finder field) => t
        .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)))
        .focusNode
        .hasFocus;

    Future<void> open(WidgetTester t) async {
      await t.tap(inRow('Reading server', find.text('Change…')));
      await t.pumpAndSettle();
    }

    /// Closes Settings, then opens it again.
    Future<void> reopen(WidgetTester t) async {
      final nav = t.state<NavigatorState>(find.byType(Navigator));
      for (final screen in [const SizedBox(), const MacSettingsScreen()]) {
        nav.pushReplacement(MaterialPageRoute<void>(builder: (_) => screen));
        await t.pumpAndSettle();
      }
      await show(t, SettingsSection.claude);
    }

    Future<void> fill(WidgetTester t, String url, String pw) async {
      await t.enterText(address, url);
      await t.enterText(password, pw);
      await t.pump();
    }

    Future<void> check(WidgetTester t, String url, String pw) async {
      await fill(t, url, pw);
      await t.tap(find.text('Check and Save'));
      await t.pumpAndSettle();
    }

    for (final (name, label, note) in [
      (
        'queues',
        'Let Claude add to your queues',
        'Claude asks you first, one series at a time.'
      ),
      (
        'matches',
        'Let Claude save matches',
        'Claude asks you first. Saving can also change your comic files.'
      ),
    ]) {
      group('the $name switch', () {
        final toggle = find.descendant(
            of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
            matching: find.byType(Checkbox));
        Checkbox read(WidgetTester t) => t.widget<Checkbox>(toggle);
        Future<void> press(WidgetTester t) async {
          await t.ensureVisible(toggle);
          await t.tap(toggle);
          await t.pumpAndSettle();
        }

        testWidgets('is off and locked with no server saved', (t) async {
          await pump(t, section: SettingsSection.claude);
          expect(read(t).value, isFalse);
          expect(read(t).onChanged, isNull);
        });

        testWidgets('turns on and off, and goes off with the server', (t) async {
          final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
          expect(read(t).value, isFalse);
          expect(find.text(note), findsOneWidget);
          await press(t);
          expect(read(t).value, isTrue);
          await press(t);
          expect(read(t).value, isFalse);
          expect(mac.calls, ['$name true', '$name false']);
          await press(t);
          await t.tap(inRow('Reading server', find.text('Remove')));
          await t.pumpAndSettle();
          expect(read(t).value, isFalse);
        });

        testWidgets('stays as it was when the change fails', (t) async {
          final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
          mac.fail = PlatformException(code: 'switch', message: 'x');
          await press(t);
          expect(read(t).value, isFalse);
          expect(find.text("Couldn't change that. Try again."), findsOneWidget);
        });
      });
    }

    testWidgets('nothing saved: Connect… is off', (t) async {
      await pump(t, section: SettingsSection.claude);
      expect(inRow('Reading server', find.text('Not set')), findsOneWidget);
      expect(inRow('Reading server', find.text('Remove')), findsNothing);
      expect(find.text('$hint\nNot used yet.'), findsOneWidget);
      expect(enabled(t), isFalse);
    });

    testWidgets('a good check saves the address, password and count',
        (t) async {
      final homelab = _Homelab();
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      expect(
          find.text('The comic server your iPad reads from. Claude will see '
              "your series, issues and reading history. They're sent to "
              'Anthropic when you ask Claude about them.'),
          findsOneWidget);
      expect(find.text(httpNote), findsNothing);
      await check(t, ' homelab:8080/ ', 'secret');
      expect(mac.calls, ['reading http://homelab:8080 secret 2']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('http://homelab:8080\nConnected. 2 issues read.'),
          findsOneWidget);
      expect(enabled(t), isTrue);
      expect(find.textContaining('secret'), findsNothing);
      expect((homelab.made, homelab.closed), (1, 1));
    });

    testWidgets('one issue read is singular', (t) async {
      await pump(t, section: SettingsSection.claude,
          reading: const MacReadingServer(url: 'https://a.b', issuesRead: 1));
      expect(find.text('https://a.b\nConnected. 1 issue read.'), findsOneWidget);
    });

    testWidgets('the http note follows what is typed', (t) async {
      await pump(t, section: SettingsSection.claude);
      await open(t);
      for (final (text, shown) in [
        ('homelab', true),
        ('https://homelab', false),
        ('http://homelab', true),
        ('', false),
      ]) {
        await t.enterText(address, text);
        await t.pump();
        expect(find.text(httpNote), shown ? findsOneWidget : findsNothing,
            reason: text);
      }
    });

    testWidgets('the form starts with the saved address, never the password',
        (t) async {
      await pump(t, section: SettingsSection.claude, reading: saved);
      await open(t);
      expect(t.widget<TextField>(address).controller!.text, saved.url);
      expect(find.text(httpNote), findsOneWidget);
      final field = t.widget<TextField>(password);
      expect(field.controller!.text, '');
      expect(field.obscureText, isTrue);
      expect(field.decoration!.hintText, isNull);
    });

    testWidgets('a bad address or no password asks nothing', (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude); // no homelab: a request would throw
      await open(t);
      await check(t, 'http://me:pw@homelab', 'x');
      expect(find.text('Enter an address like http://homelab:8080.'),
          findsOneWidget);
      expect(focused(t, address), isTrue);
      await check(t, 'homelab:8080', '');
      expect(find.text('Enter a password.'), findsOneWidget);
      expect(focused(t, password), isTrue);
      expect(mac.calls, isEmpty);
    });

    for (final (name, setUp, text) in <(String, void Function(_Homelab), String)>[
      (
        'wrong password',
        (h) => h.syncStatus = 401,
        'The reading server refused the password.'
      ),
      (
        'unreachable',
        (h) => h.down = true,
        "Can't reach your reading server at http://homelab:8080. Is the Mac "
            'on your home network or Tailscale?'
      ),
      (
        'not comics',
        (h) => h.health = '<html>',
        "http://homelab:8080 answered, but it isn't a comic server."
      ),
    ]) {
      testWidgets('$name: says so and saves nothing', (t) async {
        final homelab = _Homelab();
        setUp(homelab);
        final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
        await open(t);
        await check(t, 'homelab:8080', 'secret');
        expect(find.text(text), findsOneWidget);
        expect(find.text('Check and Save'), findsOneWidget);
        expect(mac.calls, isEmpty);
        expect(homelab.closed, 1);
        expect(focused(t, name == 'wrong password' ? password : address), isTrue);
        // Typing clears it.
        await t.enterText(password, 'other');
        await t.pump();
        expect(find.text(text), findsNothing);
      });
    }

    testWidgets('Cancel ends the check, and its late answer saves nothing',
        (t) async {
      final homelab = _Homelab()..gate = Completer();
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      await check(t, 'homelab:8080', 'secret');
      expect(find.text('Checking…'), findsOneWidget);
      expect(find.text('Check and Save'), findsNothing);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(homelab.closed, 1);
      expect(find.text('Check and Save'), findsOneWidget);
      homelab.gate!.complete();
      await t.pumpAndSettle();
      expect(mac.calls, isEmpty);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(t.widget<TextField>(address).controller!.text, 'homelab:8080');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a cancelled check never ends the next one', (t) async {
      final first = Completer<void>(), second = Completer<void>();
      final homelab = _Homelab()..gate = first;
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      await check(t, 'one', 'pw1');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      homelab.gate = second;
      await check(t, 'two', 'pw2');
      first.complete();
      await t.pumpAndSettle();
      expect(mac.calls, isEmpty);
      expect(find.text('Checking…'), findsOneWidget);
      second.complete();
      await t.pumpAndSettle();
      expect(mac.calls, ['reading http://two pw2 2']);
    });

    testWidgets('keyboard: Return moves on, then checks; Esc cancels, then '
        'closes', (t) async {
      final homelab = _Homelab()..gate = Completer();
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      expect(focused(t, address), isTrue);
      await t.enterText(address, 'homelab:8080');
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.pumpAndSettle();
      expect(focused(t, password), isTrue);
      expect(homelab.requests, isEmpty);
      await t.enterText(password, 'secret');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('Checking…'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.text('Check and Save'), findsOneWidget);
      expect(homelab.closed, 1);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      homelab.gate!.complete();
      await t.pumpAndSettle();
      expect(mac.calls, isEmpty);
    });

    testWidgets('leaving the screen during a check cancels it', (t) async {
      final homelab = _Homelab()..gate = Completer();
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      await check(t, 'homelab', 'secret');
      await t.pumpWidget(const SizedBox());
      expect(homelab.closed, 1);
      homelab.gate!.complete();
      await t.pumpAndSettle();
      expect(mac.calls, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('a menu command that closes the form cancels the check at once',
        (t) async {
      final homelab = _Homelab()..gate = Completer();
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      await check(t, 'homelab', 'secret');
      Navigator.of(t.element(address)).popUntil((r) => r.isFirst);
      homelab.gate!.complete(); // answers while the form is still fading out
      await t.pumpAndSettle();
      expect(homelab.closed, 1);
      expect(mac.calls, isEmpty);
      expect(find.byType(MacSettingsScreen), findsOneWidget);
    });

    testWidgets('a screen opened over the form stays; the saved form goes',
        (t) async {
      final homelab = _Homelab()..gate = Completer();
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      await check(t, 'homelab', 'secret');
      final nav = Navigator.of(t.element(address));
      nav.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Over'))));
      await t.pumpAndSettle();
      homelab.gate!.complete();
      await t.pumpAndSettle();
      expect(mac.calls, ['reading http://homelab secret 2']);
      expect(find.text('Over'), findsOneWidget);
      expect(find.byType(AlertDialog, skipOffstage: false), findsNothing);
      nav.pop();
      await t.pumpAndSettle();
      expect(find.text('http://homelab\nConnected. 2 issues read.'),
          findsOneWidget);
    });

    testWidgets('a problem found under another screen leaves its focus alone',
        (t) async {
      final homelab = _Homelab()
        ..gate = Completer()
        ..syncStatus = 401;
      await pump(t, section: SettingsSection.claude, homelab: homelab);
      await open(t);
      await check(t, 'homelab', 'secret');
      final nav = Navigator.of(t.element(address));
      nav.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(
              body: TextField(key: Key('over'), autofocus: true))));
      await t.pumpAndSettle();
      homelab.gate!.complete();
      await t.pumpAndSettle();
      expect(focused(t, find.byKey(const Key('over'))), isTrue);
      nav.pop();
      await t.pumpAndSettle();
      expect(find.text('The reading server refused the password.'),
          findsOneWidget);
    });

    testWidgets('a form closed during the save leaves Settings open',
        (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, homelab: _Homelab());
      mac.saveGate = Completer();
      await open(t);
      await check(t, 'homelab', 'secret');
      expect(mac.calls, hasLength(1));
      Navigator.of(t.element(address)).popUntil((r) => r.isFirst);
      mac.saveGate!.complete(); // answers while the form is still fading out
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(MacSettingsScreen), findsOneWidget);
      expect(find.text('http://homelab\nConnected. 2 issues read.'),
          findsOneWidget);
    });

    testWidgets('a saved server that fails to load is not "Not set"',
        (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
      mac.readingFails = PlatformException(code: 'x');
      await reopen(t);
      expect(find.text("Couldn't read the reading server."), findsOneWidget);
      expect(inRow('Reading server', find.text('Not set')), findsNothing);
      expect(find.textContaining('Not used yet.'), findsNothing);
      expect(enabled(t), isFalse);
      await open(t);
      expect(find.text('Check and Save'), findsOneWidget);
    });

    testWidgets('last used is read again when Settings opens again', (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
      expect(find.text('$hint\nNot used yet.'), findsOneWidget);
      mac.reading = MacReadingServer(
          url: saved.url, issuesRead: 412, lastUsed: DateTime(2025, 1, 2, 9));
      await reopen(t);
      expect(
          find.text(
              '$hint\nClaude last used this on Jan 2, 2025 at 9:00 AM.'),
          findsOneWidget);
    });

    testWidgets('a failed save keeps the form and reads the row again',
        (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved, homelab: _Homelab());
      mac.fail = PlatformException(code: 'keychain', message: 'could not');
      final before = mac.readingReads;
      await open(t);
      await check(t, 'other', 'secret');
      expect(find.text("Couldn't save the reading server. Try again."),
          findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(mac.readingReads, before + 1);
      expect(find.text('http://homelab:8080\n$unreadable'), findsOneWidget);
      expect(find.textContaining('Connected.'), findsNothing);
      expect(enabled(t), isFalse);
      mac.fail = null;
      await t.tap(find.text('Check and Save'));
      await t.pumpAndSettle();
      expect(mac.calls.last, 'reading http://other secret 2');
      expect(find.text('http://other\nConnected. 2 issues read.'), findsOneWidget);
      expect(enabled(t), isTrue);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('Remove clears the row; a failure says so and reads again',
        (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
      expect(find.text('http://homelab:8080\nConnected. 412 issues read.'),
          findsOneWidget);
      mac.fail = PlatformException(code: 'keychain', message: 'could not');
      final before = mac.readingReads;
      await t.tap(inRow('Reading server', find.text('Remove')));
      await t.pumpAndSettle();
      expect(find.text("Couldn't remove the reading server. Try again."),
          findsOneWidget);
      expect(mac.readingReads, before + 1);
      expect(enabled(t), isTrue);
      mac.fail = null;
      await t.tap(inRow('Reading server', find.text('Remove')));
      await t.pumpAndSettle();
      expect(mac.calls, ['removeReading', 'removeReading']);
      expect(inRow('Reading server', find.text('Not set')), findsOneWidget);
      expect(enabled(t), isFalse);
    });

    testWidgets('Connect… asks Claude, and claims nothing', (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
      await t.tap(connect);
      await t.pumpAndSettle();
      expect(mac.calls, ['connect']);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('Connected to Claude'), findsNothing);
      expect(find.text('$hint\nNot used yet.'), findsOneWidget);
    });

    testWidgets('no Claude: says so, and the button opens the download page',
        (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
      mac.fail = PlatformException(code: 'noClaude', message: 'x');
      await t.tap(connect);
      await t.pumpAndSettle();
      expect(find.text("Claude isn't installed on this Mac."), findsOneWidget);
      mac.fail = null;
      await t.tap(find.text('Get Claude'));
      await t.pumpAndSettle();
      expect(mac.calls, ['connect', 'open https://claude.ai/download']);
    });

    for (final (error, text) in <(PlatformException, String)>[
      (
        PlatformException(
            code: 'moveLCS',
            message: 'Move LCS to your Applications folder first.'),
        'Move LCS to your Applications folder first.'
      ),
      (
        PlatformException(code: 'extension', message: 'ditto: 1'),
        "Couldn't connect Claude. Try again."
      ),
    ]) {
      testWidgets('connect fails with ${error.code}', (t) async {
        final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
        mac.fail = error;
        await t.tap(connect);
        await t.pumpAndSettle();
        expect(find.text(text), findsOneWidget);
        expect(find.text('Get Claude'), findsNothing);
      });
    }

    for (final (used, text) in [
      (DateTime(2026, 12, 22, 14, 15), 'today at 2:15 PM'),
      (DateTime(2026, 12, 21, 23, 5), 'yesterday at 11:05 PM'),
      (DateTime(2026, 11, 3, 9), 'on Nov 3, 2026 at 9:00 AM'),
    ]) {
      testWidgets('last used $text', (t) async {
        await withClock(Clock.fixed(DateTime(2026, 12, 22, 18)), () async {
          await pump(t, section: SettingsSection.claude,
              reading: MacReadingServer(
                  url: 'http://a', issuesRead: 1, lastUsed: used));
          expect(find.text('$hint\nClaude last used this $text.'),
              findsOneWidget);
        });
      });
    }

    testWidgets('coming back to LCS reads the last use again', (t) async {
      final (mac, _, _) = await pump(t, section: SettingsSection.claude, reading: saved);
      expect(find.text('$hint\nNot used yet.'), findsOneWidget);
      mac.reading = MacReadingServer(
          url: saved.url, issuesRead: 412, lastUsed: DateTime(2025, 1, 2, 9));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.textContaining('Claude last used this'), findsOneWidget);
    });

    testWidgets('a long address fits the smallest window', (t) async {
      final long = 'http://${'averylonghostname' * 12}.example:8080';
      await pump(t, section: SettingsSection.claude,
          width: 960,
          homelab: _Homelab()..down = true,
          reading: MacReadingServer(url: long, issuesRead: 9));
      expect(t.takeException(), isNull);
      t.view.physicalSize = const Size(960, 640);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(connect, 100,
          scrollable: find.byType(Scrollable).first);
      await t.ensureVisible(inRow('Reading server', find.text('Change…')));
      await t.pumpAndSettle();
      await open(t);
      await t.enterText(password, 'x');
      await t.tap(find.text('Check and Save'));
      await t.pumpAndSettle();
      expect(find.textContaining("Can't reach your reading server"),
          findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
