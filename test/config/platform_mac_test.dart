import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';

import '../providers/pro_provider_test.dart' show FakeProStore;

void main() {
  tearDown(() {
    isStore = false;
    isMac = false;
    isAndroid = false;
  });

  test('mac has on device panels', () {
    isMac = true;
    expect(onDevicePanels, isTrue);
    isAndroid = true;
    expect(onDevicePanels, isFalse);
    isAndroid = false;
  });

  test('Mac build counts as Pro', () async {
    isStore = true;
    isMac = true;
    SharedPreferences.setMockInitialValues({});
    final p = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [
      sharedPrefsProvider.overrideWithValue(p),
      proStoreProvider.overrideWithValue(FakeProStore()),
    ]);
    addTearDown(c.dispose);
    expect(c.read(proProvider), isTrue);
  });
}
