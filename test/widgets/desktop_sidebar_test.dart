import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comic_reader_app/providers/connectivity_provider.dart';
import 'package:comic_reader_app/services/app_logger.dart';
import 'package:comic_reader_app/widgets/app_shell.dart';
import 'package:comic_reader_app/screens/library_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/collection.dart';
import 'package:comic_reader_app/models/series.dart';
import 'package:comic_reader_app/models/smart_filter.dart';
import 'package:comic_reader_app/providers/collection_provider.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/mirror_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/review_provider.dart';
import 'package:comic_reader_app/providers/smart_filter_provider.dart';
import 'package:comic_reader_app/screens/servers_screen.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/widgets/desktop_sidebar.dart';
import 'package:comic_reader_app/widgets/icon_rail.dart';

class _FakeMac extends MacServerNotifier {
  @override
  MacServerStatus? build() => const MacServerStatus(
        state: 'running',
        detail: '',
        port: 8081,
        password: '',
        urls: [],
        folders: [],
        scanned: 0,
        total: 0,
        launchAtLogin: false,
        suggestedPort: null,
      );
}

class _Nav extends NavigationNotifier {
  final NavDestination initial;
  _Nav(this.initial);
  @override
  NavDestination build() => initial;
}

Series _series(String id) => Series.fromJson({
      'id': id,
      'name': 'S$id',
      'cover_url': '',
    });

final _now = DateTime(2026);

/// The real AppShell with the sidebar's data faked.
Widget _host(SharedPreferences prefs,
    {bool custom = true,
    bool online = true,
    NavDestination nav = NavDestination.read}) {
  return ProviderScope(
    overrides: [
      connectivityProvider.overrideWith(() => _Online(online)),
      sharedPrefsProvider.overrideWithValue(prefs),
      issueCoverPathsProvider.overrideWith((ref) => Stream.value(const {})),
      isCustomSourceProvider.overrideWithValue(custom),
      macServerProvider.overrideWith(_FakeMac.new),
      libraryProvider.overrideWith(
          (ref) => Stream.value([_series('1'), _series('2'), _series('3')])),
      reviewCountProvider.overrideWithValue(12),
      navigationProvider.overrideWith(() => _Nav(nav)),
      collectionsProvider.overrideWith(() => _Collections()),
      smartFilterListProvider.overrideWith((ref) async => [
            SmartFilter(
              id: 4,
              name: 'Unread Marvel',
              icon: 'x',
              color: '#FF0000',
              conditions: const [],
              position: 0,
              createdAt: _now,
              updatedAt: _now,
            )
          ]),
    ],
    child: const MaterialApp(home: AppShell()),
  );
}

class _Online extends ConnectivityNotifier {
  final bool online;
  _Online(this.online);
  @override
  bool build() => online;
}

class _Collections extends CollectionsNotifier {
  @override
  Future<List<Collection>> build() async => [
        Collection(id: 7, name: 'Favourites', createdAt: _now, updatedAt: _now)
      ];
}

/// Runs [body], then unmounts the shell and drains its timers inside the
/// test body: the real screens schedule connection-check and shimmer timers,
/// and the pending-timer check runs before tearDown.
void shellTest(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, (t) async {
      await body(t);
      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
      await t.pump();
      await t.pump(const Duration(seconds: 31));
    });

void main() {
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  Future<void> pump(WidgetTester t,
      {bool custom = true,
      bool online = true,
      NavDestination nav = NavDestination.read}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await AppLogger.init(logDirFactory: () async => null);
    final tmp = (await t.runAsync(
        () => Directory.systemTemp.createTemp('sidebar_test_')))!;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => call.method == 'readAll' ? <String, String>{} : null,
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'), null);
      messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null);
    });
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await t.pumpWidget(_host(prefs, custom: custom, nav: nav, online: online));
    await t.pump();
    await t.pump();
  }

  shellTest('shows sidebar rows', (t) async {
    await pump(t);
    for (final s in [
      'Home',
      'Inbox',
      'Series',
      'Arcs',
      'Creators',
      'Queues',
      'Favourites',
      'Unread Marvel',
      '12',
      'Running · 3 series',
    ]) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
  });

  shellTest('komga source hides LCS rows', (t) async {
    await pump(t, custom: false);
    for (final s in ['Inbox', 'Arcs', 'Creators']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.text('Series'), findsOneWidget);
  });

  shellTest('tapping a collection opens Series filtered', (t) async {
    await pump(t);
    final c = ProviderScope.containerOf(t.element(find.byType(DesktopSidebar)));
    c.read(librarySmartFilterProvider.notifier).select(4);
    await t.tap(find.text('Favourites'));
    await t.pump();
    expect(c.read(navigationProvider), NavDestination.library);
    expect(c.read(activeCollectionProvider), 7);
    expect(c.read(librarySmartFilterProvider), 'all');
  });

  shellTest('footer opens Servers', (t) async {
    await pump(t);
    await t.tap(find.text('This Mac'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(ServersScreen), findsOneWidget);
  });

  shellTest('resizing keeps destination', (t) async {
    await pump(t, nav: NavDestination.arcs);
    expect(find.byType(DesktopSidebar), findsOneWidget);
    t.view.physicalSize = const Size(800, 800);
    await t.pump();
    expect(find.byType(IconRail), findsOneWidget);
    expect(find.byType(DesktopSidebar), findsNothing);
    final c = ProviderScope.containerOf(t.element(find.byType(IconRail)));
    expect(c.read(navigationProvider), NavDestination.arcs);
    t.view.physicalSize = const Size(1280, 800);
    await t.pump();
    expect(find.byType(DesktopSidebar), findsOneWidget);
    expect(c.read(navigationProvider), NavDestination.arcs);
  });

  shellTest('toggle hides the sidebar and keeps the destination', (t) async {
    await pump(t, nav: NavDestination.arcs);
    final c = ProviderScope.containerOf(t.element(find.byType(DesktopSidebar)));
    expect(c.read(sidebarVisibleProvider), isTrue);
    c.read(sidebarVisibleProvider.notifier).toggle();
    await t.pump();
    expect(find.byType(DesktopSidebar), findsNothing);
    expect(c.read(navigationProvider), NavDestination.arcs);
  });

  shellTest('screens keep their state across a resize with the sidebar hidden',
      (t) async {
    await pump(t);
    final c = ProviderScope.containerOf(t.element(find.byType(DesktopSidebar)));
    c.read(sidebarVisibleProvider.notifier).toggle();
    await t.pump();
    final before = t.element(find.byType(IndexedStack).first);
    final screenBefore = t.state(find.byType(LibraryScreen, skipOffstage: false));
    t.view.physicalSize = const Size(800, 800);
    await t.pump();
    expect(find.byType(IconRail), findsOneWidget);
    expect(t.element(find.byType(IndexedStack).first), same(before));
    expect(t.state(find.byType(LibraryScreen, skipOffstage: false)),
        same(screenBefore));
    t.view.physicalSize = const Size(1280, 800);
    await t.pump();
    expect(t.element(find.byType(IndexedStack).first), same(before));
  });

  shellTest('offline hides the online-only rows', (t) async {
    await pump(t, online: false);
    for (final s in ['Inbox', 'Creators']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.text('Series'), findsOneWidget);
  });

  shellTest('no Downloads, Stats or Settings rows', (t) async {
    await pump(t);
    for (final s in ['Downloads', 'Stats', 'Settings']) {
      expect(find.text(s), findsNothing, reason: s);
    }
  });
}
