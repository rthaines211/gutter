import 'dart:io';

import 'package:comic_reader_app/app.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/providers/mac_first_run_provider.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/mac_server_screen.dart';
import 'package:comic_reader_app/screens/onboarding_screen.dart';
import 'package:comic_reader_app/services/app_logger.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Offline extends ConnectivityNotifier {
  @override
  bool build() => false;
}

class _NoFirstRun extends MacFirstRunNotifier {
  @override
  bool? build() => false;
}

class _Stopped extends MacServerNotifier {
  @override
  MacServerStatus? build() => MacServerStatus.fromMap({'state': 'stopped'});
}

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  testWidgets('a stopped server with no address opens on Server, not onboarding',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await AppLogger.init(logDirFactory: () async => null);
    final tmp =
        (await t.runAsync(() => Directory.systemTemp.createTemp('app_mac_')))!;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => tmp.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    await t.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        connectivityProvider.overrideWith(_Offline.new),
        macFirstRunProvider.overrideWith(_NoFirstRun.new),
        macServerProvider.overrideWith(_Stopped.new),
      ],
      child: const ComicReaderApp(),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));

    expect(find.byType(MacServerScreen), findsOneWidget);
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(find.textContaining('nothing downloaded'), findsNothing);

    // The real screens leave timers behind; drain them inside the test.
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await t.pump(const Duration(seconds: 31));
  });
}
