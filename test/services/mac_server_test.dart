import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/services/mac_server.dart';

const channel = MethodChannel('app.spinrack/server');

Map<String, Object?> statusMap({String state = 'running', int port = 18081}) => {
      'state': state,
      'detail': '',
      'port': port,
      'activePort': port,
      'password': 'pw',
      'urls': ['http://192.168.1.5:$port'],
      'folders': [
        {'path': '/Volumes/Comics', 'online': false},
      ],
      'scanned': 3,
      'total': 10,
      'launchAtLogin': true,
      'suggestedPort': null,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('status() parses the full map', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'status');
      return statusMap();
    });
    final s = await MacServer().status();
    expect(s.state, 'running');
    expect(s.port, 18081);
    expect(s.password, 'pw');
    expect(s.urls, ['http://192.168.1.5:18081']);
    expect(s.folders.single.path, '/Volumes/Comics');
    expect(s.folders.single.online, isFalse);
    expect((s.scanned, s.total), (3, 10));
    expect(s.launchAtLogin, isTrue);
    expect(s.suggestedPort, isNull);
    expect(s.localUrl, 'http://127.0.0.1:18081');
    expect(s.isUp, isTrue);
  });

  test('addFolder() returns null when the panel is cancelled', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    expect(await MacServer().addFolder(), isNull);
  });

  test('a Swift-side status call reaches changes', () async {
    final server = MacServer();
    final next = server.changes.first;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
          MethodCall('status', statusMap(state: 'scanning'))),
      (_) {},
    );
    expect((await next).state, 'scanning');
  });
}
