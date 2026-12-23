import 'dart:io' show Directory, Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';

/// True on Android. Read this, not `Platform.isAndroid`, so tests can flip it
/// (like `isStore`; only tests assign it). `flutter test` runs on the host,
/// so the suite sees false: the iOS behaviour.
bool isAndroid = !kIsWeb && Platform.isAndroid;

/// True on macOS. Read this, not `Platform.isMacOS`, so tests can flip it;
/// `flutter_test_config.dart` sets it false so the suite stays iOS.
bool isMac = !kIsWeb && Platform.isMacOS;

/// Where the app keeps its data (mirror, covers, downloads, logs). The Mac
/// app isn't sandboxed, so its documents directory is the user's real
/// ~/Documents (a TCC prompt, and clutter): it uses Application Support.
Future<Directory> appDataDirectory() =>
    isMac ? getApplicationSupportDirectory() : getApplicationDocumentsDirectory();

/// Whether panels can be found on the device (the Core ML model behind the
/// `app.comic_reader/panels` channel: iOS, and the Mac, which compiles the
/// same `ios/Runner/PanelBridge.swift` and model). Off on Android until the
/// model is ported; sources without server sidecars then offer no Panels zoom.
bool get onDevicePanels => !isAndroid;

/// The store the Pro unlock is bought from, for user-facing copy.
String get storeName => isAndroid ? 'Google Play' : 'the App Store';

/// Where a shared card points people. The Google Play page only opens once
/// the app is public there, so Android sends them to the site.
// ponytail: switch Android to the Play link after launch.
String get shareLink => isAndroid
    ? 'https://getgutter.app'
    : 'https://apps.apple.com/app/id6831270255';
