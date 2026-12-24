import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/scan_status.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/services/api_client.dart';

const channel = MethodChannel('app.spinrack/server');

Map<String, Object?> statusMap(
        {String state = 'running',
        int port = 18081,
        String password = 'pw',
        List<String> folders = const []}) =>
    {
      'state': state,
      'detail': '',
      'port': port,
      'activePort': port,
      'password': password,
      'urls': <String>[],
      'folders': <Object?>[
        for (final f in folders) {'path': f, 'online': true},
      ],
      'scanned': 0,
      'total': 0,
      'launchAtLogin': false,
      'suggestedPort': null,
    };

/// A container whose default source is [defaultSource] (empty URL when null)
/// and whose Swift side answers `status` with [status].
Future<ProviderContainer> _container(Map<String, Object?> status,
    {ServerSource? defaultSource,
    ApiClient? api,
    Map<String, Object> saved = const {}}) async {
  SharedPreferences.setMockInitialValues(saved);
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => status);
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(prefs),
    if (api != null) apiClientProvider.overrideWithValue(api),
  ]);
  addTearDown(c.dispose);
  if (defaultSource != null) {
    c.read(sourceListProvider.notifier).setDefaultServer(defaultSource);
  } else {
    c.read(sourceListProvider.notifier).setDefaultServer(
        ServerSource.createDefault(url: ''));
  }
  return c;
}

Future<void> _settle(ProviderContainer c) async {
  c.read(macServerProvider);
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// The Swift side pushing a status.
Future<void> _push(ProviderContainer c, Map<String, Object?> status) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(MethodCall('status', status)), (_) {});
  await _settle(c);
}

ServerSource _local(int port, String password) => ServerSource(
      id: 'default',
      name: 'My Server',
      type: SourceType.custom,
      baseUrl: 'http://127.0.0.1:$port',
      authType: AuthType.basic,
      username: 'spinrack',
      password: password,
      isDefault: true,
    );

class _Api extends ApiClient {
  _Api() : super(baseUrl: 'http://t', deviceId: 'd');
  var scans = 0;
  bool fail = false;

  @override
  Future<bool> refreshLibrary() async {
    if (fail) throw ApiException(500, 'no');
    scans++;
    return true;
  }

  @override
  Future<ScanStatus> getScanStatus() async => const ScanStatus();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => isMac = true);
  tearDown(() {
    isMac = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('adopts the local server when no server is set up', () async {
    final c = await _container(statusMap());
    await _settle(c);
    final src = c.read(activeSourceProvider);
    expect(src.baseUrl, 'http://127.0.0.1:18081');
    expect(src.type, SourceType.custom);
    expect(src.authType, AuthType.basic);
    expect(src.username, 'spinrack');
    expect(src.password, 'pw');
    expect(c.read(macServerProvider)?.state, 'running');
  });

  test('an update that beats the first answer is not overwritten by it',
      () async {
    final c = await _container(statusMap());
    final answer = Completer<Object?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) => answer.future);
    c.read(macServerProvider);
    await _push(c, statusMap());
    answer.complete(statusMap(state: 'starting'));
    await _settle(c);
    expect(c.read(macServerProvider)?.state, 'running');
    expect(c.read(activeSourceProvider).password, 'pw');
  });

  group('a change of comics folders', () {
    test('scans once the server is back, and once', () async {
      final api = _Api();
      final c = await _container(statusMap(folders: ['/A', '/B']), api: api);
      await _settle(c);
      expect(api.scans, 0); // nothing changed since the last launch we know of
      // Remove…: the helper restarts without the folder.
      await _push(c, statusMap(state: 'starting', folders: ['/A']));
      expect(api.scans, 0);
      await _push(c, statusMap(folders: ['/A']));
      expect(api.scans, 1);
      await _push(c, statusMap(folders: ['/A']));
      expect(api.scans, 1);
      // Add Folder… to a library that isn't empty: the server won't scan it.
      await _push(c, statusMap(folders: ['/C', '/A']));
      expect(api.scans, 2);
      // The same folders in another order are the same folders.
      await _push(c, statusMap(folders: ['/A', '/C']));
      expect(api.scans, 2);
    });

    test('made while the server was off scans at the next launch', () async {
      final api = _Api();
      final c = await _container(statusMap(folders: ['/A']), api: api, saved: {
        macScannedFoldersPref: ['/A', '/B'],
      });
      await _settle(c);
      expect(api.scans, 1);
    });

    test('tries again when the scan would not start', () async {
      final api = _Api()..fail = true;
      final c = await _container(statusMap(folders: ['/A']), api: api, saved: {
        macScannedFoldersPref: ['/A', '/B'],
      });
      await _settle(c);
      api.fail = false;
      await _push(c, statusMap(folders: ['/A']));
      expect(api.scans, 1);
    });
  });

  test('while the server is down its source carries no login', () async {
    final c = await _container(statusMap());
    await _settle(c);
    expect(c.read(activeSourceProvider).password, 'pw');
    // Another app can take the port now; it must not be sent the password.
    for (final state in ['stopped', 'offline', 'starting']) {
      await _push(c, statusMap(state: state));
      final s = c.read(activeSourceProvider);
      expect(s.authHeaders, isEmpty, reason: state);
      expect((s.username, s.password), (null, null), reason: state);
      expect(s.baseUrl, 'http://127.0.0.1:18081', reason: state);
      await _push(c, statusMap());
      expect(c.read(activeSourceProvider).password, 'pw', reason: state);
    }
  });

  test('a saved login is not used at launch before the first status', () async {
    final first = await _container(statusMap());
    await _settle(first);
    final id = first.read(activeSourceProvider).id;
    final relaunched = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(first.read(sharedPrefsProvider)),
      sourceCredentialsProvider.overrideWithValue(
          {id: (password: 'pw', apiKey: null, catalogPath: null)}),
    ]);
    addTearDown(relaunched.dispose);
    expect(relaunched.read(activeSourceProvider).id, id);
    expect(relaunched.read(activeSourceProvider).authHeaders, isEmpty);
    await _settle(relaunched);
    expect(relaunched.read(activeSourceProvider).password, 'pw');
  });

  group('with another server saved', () {
    const komga = ServerSource(
      id: 'default',
      name: 'Komga',
      type: SourceType.komga,
      baseUrl: 'https://komga.example',
      authType: AuthType.basic,
      username: 'me',
      password: 'theirs',
      isDefault: true,
    );
    ServerSource saved(ProviderContainer c) =>
        c.read(sourceListProvider).singleWhere((s) => s.id == 'default');

    test('LCS shows its own server and leaves the other one alone', () async {
      final c = await _container(statusMap(), defaultSource: komga);
      await _settle(c);
      expect(c.read(activeSourceProvider).baseUrl, 'http://127.0.0.1:18081');
      expect(c.read(activeSourceProvider).password, 'pw');
      expect(saved(c).type, SourceType.komga);
      expect(saved(c).baseUrl, 'https://komga.example');
      expect((saved(c).username, saved(c).password), ('me', 'theirs'));
    });

    test('later statuses update that source in place', () async {
      final c = await _container(statusMap(), defaultSource: komga);
      await _settle(c);
      final id = c.read(activeSourceProvider).id;
      await _push(c, statusMap(port: 18083, password: 'later'));
      expect(c.read(sourceListProvider), hasLength(2));
      expect(c.read(activeSourceProvider).id, id);
      expect(c.read(activeSourceProvider).baseUrl, 'http://127.0.0.1:18083');
      expect(c.read(activeSourceProvider).password, 'later');
      expect(saved(c).baseUrl, 'https://komga.example');
    });

    test('a stopped server still replaces it, with no address yet', () async {
      final c = await _container(statusMap(state: 'stopped'),
          defaultSource: komga);
      await _settle(c);
      expect(c.read(activeSourceProvider).baseUrl, '');
      await _push(c, statusMap());
      expect(c.read(sourceListProvider), hasLength(2));
      expect(c.read(activeSourceProvider).baseUrl, 'http://127.0.0.1:18081');
    });

    test('another Gutter server on this Mac is not taken over', () async {
      final c = await _container(statusMap(), defaultSource: komga);
      c.read(sourceListProvider.notifier).add(const ServerSource(
            id: 'other',
            name: 'Other',
            type: SourceType.custom,
            baseUrl: 'http://127.0.0.1:9000',
            authType: AuthType.none,
          ));
      await _settle(c);
      expect(
          c.read(sourceListProvider).singleWhere((s) => s.id == 'other').baseUrl,
          'http://127.0.0.1:9000');
      expect(c.read(activeSourceProvider).baseUrl, 'http://127.0.0.1:18081');
    });
  });

  test('follows port and password changes', () async {
    final c = await _container(statusMap(port: 18082, password: 'new'),
        defaultSource: _local(18081, 'old'));
    await _settle(c);
    final src = c.read(activeSourceProvider);
    expect(src.baseUrl, 'http://127.0.0.1:18082');
    expect(src.password, 'new');
    expect(src.username, 'spinrack');
  });

  test('ignores a stopped server', () async {
    final c = await _container(statusMap(state: 'stopped'));
    final before = c.read(sourceListProvider);
    await _settle(c);
    expect(c.read(sourceListProvider), same(before));
    expect(c.read(activeSourceProvider).baseUrl, '');
  });

  test('a second consumer of the client does not steal updates', () async {
    final c = await _container(statusMap(), defaultSource: _local(18081, 'old'));
    await _settle(c);
    expect(c.read(macServerClientProvider),
        same(c.read(macServerClientProvider)));
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
          MethodCall('status', statusMap(port: 18083, password: 'later'))),
      (_) {},
    );
    await _settle(c);
    expect(c.read(macServerProvider)?.port, 18083);
    expect(c.read(activeSourceProvider).password, 'later');
  });

  test('is null off macOS', () async {
    isMac = false;
    final c = await _container(statusMap());
    await _settle(c);
    expect(c.read(macServerProvider), isNull);
    expect(c.read(activeSourceProvider).baseUrl, '');
  });
}
