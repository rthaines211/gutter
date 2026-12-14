import 'package:comic_reader_app/services/page_sound.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.comic_reader/files');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('play sends pageSound with the asset key', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return null;
    });
    await PageSound.play();
    expect(calls.single.method, 'pageSound');
    expect(calls.single.arguments, 'assets/sounds/page_turn.wav');
  });

  test('play with no handler completes without throwing', () async {
    await PageSound.play();
  });

  test('play swallows a platform error', () async {
    messenger.setMockMethodCallHandler(channel, (c) async => throw PlatformException(code: 'x'));
    await PageSound.play();
  });
}
