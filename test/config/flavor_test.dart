import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';

void main() {
  tearDown(() => isStore = false);

  test('tests run as the personal app by default', () {
    // flutter_test_config.dart pins it; otherwise `flutter test` (no FLAVOR)
    // would run the whole suite as the store app.
    expect(isStore, isFalse);
  });

  test('both builds are called SpinRack', () {
    expect(appName, 'SpinRack');
    expect(wordmarkText, 'SpinRack');
    isStore = true;
    expect(appName, 'SpinRack');
    expect(wordmarkText, 'SpinRack');
  });

  test('the Mac app is LCS: Local Comic Server', () {
    isMac = true;
    addTearDown(() => isMac = false);
    expect(appName, 'LCS');
    expect(wordmarkText, 'LCS');
    expect(macAppFullName, 'LCS: Local Comic Server');
  });
}
