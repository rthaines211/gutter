import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

/// True on Android. Read this, not `Platform.isAndroid`, so tests can flip it
/// (like `isStore`; only tests assign it). `flutter test` runs on the host,
/// so the suite sees false: the iOS behaviour.
bool isAndroid = !kIsWeb && Platform.isAndroid;

/// True on macOS. Read this, not `Platform.isMacOS`, so tests can flip it;
/// `flutter_test_config.dart` sets it false so the suite stays iOS.
bool isMac = !kIsWeb && Platform.isMacOS;

/// Whether panels can be found on the device (the Core ML model behind the
/// `app.comic_reader/panels` channel, iOS only). Off on Android until the
/// model is ported, and on the Mac until `mac-reader` ports the bridge;
/// sources without server sidecars then offer no Panels zoom.
bool get onDevicePanels => !isAndroid && !isMac;

/// The store the Pro unlock is bought from, for user-facing copy.
String get storeName => isAndroid ? 'Google Play' : 'the App Store';
