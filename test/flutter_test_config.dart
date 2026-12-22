import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';

/// `flutter test` passes no FLAVOR, which means store. Run the suite as the
/// personal app; store tests set `isStore = true` and reset it in tearDown.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // No keychain under test: saving a source would throw MissingPluginException.
  FlutterSecureStorage.setMockInitialValues({});
  isStore = false;
  isMac = false;
  await testMain();
}
