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

  test('fromMap reads writable and hasComics', () {
    final s = MacServerStatus.fromMap({
      'folders': [
        {'path': '/a', 'online': true},
        {'path': '/b', 'online': true, 'writable': false, 'hasComics': true},
        {'path': '/c', 'online': true, 'hasComics': false},
      ],
    });
    expect(s.folders[0].writable, isTrue);
    expect(s.folders[0].hasComics, isNull);
    expect(s.folders[1].writable, isFalse);
    expect(s.folders[1].hasComics, isTrue);
    expect(s.folders[2].hasComics, isFalse);
  });

  test('problem and matchingData are null until the Mac sends them', () {
    final old = MacServerStatus.fromMap(statusMap());
    expect((old.problem, old.matchingData), (null, null));
    final s = MacServerStatus.fromMap(
        {...statusMap(), 'problem': 'port', 'matchingData': '/x/localcv.db'});
    expect((s.problem, s.matchingData), ('port', '/x/localcv.db'));
  });

  test('qrCode returns bytes', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'qrCode');
      expect(call.arguments, {'text': 'http://192.168.1.5:18081'});
      return Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
    });
    expect(await MacServer().qrCode('http://192.168.1.5:18081'),
        [0x89, 0x50, 0x4E, 0x47]);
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
