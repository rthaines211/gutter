import 'dart:async';

import 'package:flutter/material.dart';
import 'providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'config/app_theme.dart';
import 'config/flavor.dart';
import 'config/platform.dart';
import 'widgets/mac_menus.dart';
import 'providers/app_breadcrumbs.dart';
import 'providers/reading_pace_provider.dart';
import 'providers/mac_first_run_provider.dart';
import 'screens/mac_first_run_screen.dart';
import 'providers/scheme_provider.dart';
import 'providers/source_provider.dart';
import 'screens/onboarding_screen.dart';
import 'services/breadcrumb_route_observer.dart';
import 'widgets/app_shell.dart';
import 'widgets/connectivity_overlay.dart';
import 'widgets/reduce_motion.dart';
import 'widgets/spinrack_splash.dart';

/// Lets code outside the widget tree (notification taps) push routes.
final navigatorKey = GlobalKey<NavigatorState>();

class ComicReaderApp extends ConsumerWidget {
  const ComicReaderApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sourceAuthSyncProvider);
    ref.watch(readingPaceLearnerProvider);
    final breadcrumbs = ref.read(appBreadcrumbsProvider.notifier);
    final scheme = ref.watch(schemeProvider).scheme;
    final needsServer =
        ref.watch(activeSourceProvider.select((s) => s.baseUrl.isEmpty));
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      title: isMac ? macAppFullName : appName,
      theme: AppTheme.themeData(scheme),
      navigatorObservers: [
        // The Navigator reports its initial route while it is first built
        // (from runApp's root attach, outside any frame), and Riverpod
        // asserts on provider writes mid-build: a red screen at launch in
        // debug builds. A microtask runs once that build has unwound.
        BreadcrumbRouteObserver(
          onRoute: (route) => scheduleMicrotask(() => breadcrumbs.setRoute(route)),
        ),
        RootRouteObserver(),
      ],
      // No server yet (every fresh store install) reads as offline: skip the
      // offline strip while onboarding.
      builder: (context, child) {
        final splash = SpinRackSplash(child: child ?? const SizedBox.shrink());
        final app = needsServer ? splash : ConnectivityOverlay(child: splash);
        // Above the Navigator, so the menus and ⌘F work on every route.
        return ReduceMotion(child: isMac ? MacMenus(child: app) : app);
      },
      // Saving a URL in onboarding rebuilds this into the shell.
      home: switch (isMac ? ref.watch(macFirstRunProvider) : false) {
        null => const Scaffold(),
        true => const MacFirstRunScreen(),
        false => needsServer ? const OnboardingScreen() : const AppShell(),
      },
    );
  }
}
