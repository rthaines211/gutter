import 'dart:async';

import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';

/// `flutter test` passes no FLAVOR, which means store. Run the suite as the
/// personal app; store tests set `isStore = true` and reset it in tearDown.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  isStore = false;
  isMac = false;
  await testMain();
}
