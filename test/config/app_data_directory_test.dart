import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // Answers each lookup with its method name, so the path says which was asked.
  setUp(() => messenger.setMockMethodCallHandler(
      channel, (call) async => '/${call.method}'));
  tearDown(() {
    isMac = false;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('iOS and Android keep the documents directory', () async {
    expect((await appDataDirectory()).path, '/getApplicationDocumentsDirectory');
  });

  test('the Mac uses Application Support, not ~/Documents', () async {
    isMac = true;
    expect((await appDataDirectory()).path, '/getApplicationSupportDirectory');
  });
}
