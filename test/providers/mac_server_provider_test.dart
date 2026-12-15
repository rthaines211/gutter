import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/server_source.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/source_provider.dart';
import 'package:comic_reader_app/services/mac_server.dart';

const channel = MethodChannel('app.spinrack/server');

Map<String, Object?> statusMap(
        {String state = 'running', int port = 18081, String password = 'pw'}) =>
    {
      'state': state,
      'detail': '',
      'port': port,
      'activePort': port,
      'password': password,
      'urls': <String>[],
      'folders': <Object?>[],
      'scanned': 0,
      'total': 0,
      'launchAtLogin': false,
      'suggestedPort': null,
    };

/// A container whose default source is [defaultSource] (empty URL when null)
/// and whose Swift side answers `status` with [status].
Future<ProviderContainer> _container(Map<String, Object?> status,
    {ServerSource? defaultSource}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => status);
  final c = ProviderContainer(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs)]);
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

  test('keeps a user-typed default source', () async {
    final typed = ServerSource.createDefault(url: 'https://komga.example');
    expect(
        adoptLocalServer(typed, MacServerStatus.fromMap(statusMap())), isNull);
    final c = await _container(statusMap(), defaultSource: typed);
    await _settle(c);
    expect(c.read(activeSourceProvider).baseUrl, 'https://komga.example');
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
