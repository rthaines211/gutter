import 'dart:io';
import 'providers/pro_provider.dart';
import 'providers/mac_server_provider.dart';
import 'services/source_auth_client.dart';
import 'package:cached_network_image/cached_network_image.dart';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'app.dart';
import 'providers/app_breadcrumbs.dart';
import 'providers/connectivity_provider.dart';
import 'providers/providers.dart';
import 'providers/source_provider.dart';
import 'services/app_logger.dart';
import 'services/bundled_licenses.dart';
import 'services/crash_detector.dart';
import 'services/error_capture.dart';
import 'services/heartbeat_writer.dart';
import 'services/memory_pressure_watcher.dart';
import 'config/flavor.dart';
import 'config/platform.dart';
import 'services/purchase_intent_service.dart';
import 'services/push_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The bundled sample comic is CC BY: credit it in the licenses list.
  LicenseRegistry.addLicense(() => Stream.value(const LicenseEntryWithLineBreaks(
      ['Pepper&Carrot (sample comic)'],
      'Pepper&Carrot by David Revoy, www.peppercarrot.com. '
      'Licensed under Creative Commons Attribution 4.0 (CC BY 4.0), '
      'https://creativecommons.org/licenses/by/4.0/')));
  // The SpinRack wordmark font is SIL OFL: its license ships with it.
  LicenseRegistry.addLicense(() async* {
    final ofl = await rootBundle.loadString('assets/fonts/Sora-OFL.txt');
    yield LicenseEntryWithLineBreaks(['Sora (font)'], ofl);
  });
  if (isMac) {
    LicenseRegistry.addLicense(() => bundledLicenses(bundledLicensesFile()));
  }

  // Android 15 forces edge-to-edge; draw under transparent bars everywhere
  // and let SafeArea/MediaQuery padding keep content clear (as on iOS).
  if (isAndroid) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
    ));
  }

  // Tuned for iPad memory budget. Prefetcher only holds ~5-8 pages ahead;
  // the rest is LRU-cached recently-viewed pages which can be evicted safely.
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 256 * 1024 * 1024; // 256 MB
  // Every CachedNetworkImage fetches through the source's credentials.
  CachedNetworkImageProvider.defaultCacheManager = SourceImageCacheManager();

  await AppLogger.init(
    logDirFactory: () async => appDataDirectory(),
  );

  final docsDir = await appDataDirectory();
  final heartbeatFile = File('${docsDir.path}/heartbeat.json');

  await CrashDetector.runOnce(heartbeatFile: heartbeatFile);

  installErrorCapture();

  MemoryPressureWatcher().init();

  final prefs = await SharedPreferences.getInstance();
  final credentials = await readSourceCredentials(prefs);
  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      sourceCredentialsProvider.overrideWithValue(credentials),
    ],
  );
  // Listen to StoreKit from launch: purchases approved while the app was
  // closed (Ask to Buy, a kill mid-purchase) arrive now, not at a paywall.
  container.read(proProvider);
  // The app's own server (started by AppDelegate) becomes the default
  // source once it's up, so a fresh Mac install skips onboarding.
  if (isMac) container.read(macServerProvider);

  HeartbeatWriter(
    heartbeatFile: heartbeatFile,
    snapshot: () {
      final s = container.read(appBreadcrumbsProvider);
      final c = PaintingBinding.instance.imageCache;
      return (
        route: s.route,
        comicId: s.comicId,
        page: s.page,
        totalPages: s.totalPages,
        lastAction: s.lastAction,
        cacheCount: c.currentSize,
        cacheBytes: c.currentSizeBytes,
      );
    },
  ).init();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const ComicReaderApp(),
    ),
  );

  // Instantiate connectivity so launch sync + queue draining run even before
  // any screen watches it.
  container.read(connectivityProvider);

  // Pro bought from the App Store page (promoted in-app purchase). The
  // personal build is always Pro and has no IAP; Android and the Mac have no
  // purchase intents.
  if (isStore && !isAndroid && !isMac) {
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => PurchaseIntentService(container).start());
  }

  // After the first frame so a cold-start tap can push onto a live navigator.
  // Push is personal-only: the store app has no aps-environment entitlement.
  // APNs only: no Android push.
  if (!isStore && !isAndroid && !isMac) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final push = PushService(
      channel: const MethodChannel('app.comic_reader/push'),
      client: http.Client(),
      source: () => container.read(activeSourceProvider),
      onTap: (screen) => routePushTap(container, screen),
    );
    container.listen(activeSourceProvider, (prev, next) {
      if (prev?.baseUrl != next.baseUrl || prev?.apiKey != next.apiKey) {
        push.sourceChanged();
      }
    });
    push.start();
  });
  }
}
