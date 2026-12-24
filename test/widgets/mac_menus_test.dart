import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/app.dart' show navigatorKey;
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/library_provider.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/screens/mac_settings_screen.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/services/reader_intents.dart';
import 'package:comic_reader_app/widgets/mac_menus.dart';
import 'package:comic_reader_app/widgets/privacy_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoStatus extends MacServerNotifier {
  @override
  MacServerStatus? build() => null;
}

List<NavDestination> _went = [];
int _settings = 0;
List<String> _opened = [];

MacMenuActions _actions({Set<NavDestination> hidden = const {}}) =>
    MacMenuActions(
      settings: () => _settings++,
      privacy: () => _opened.add('privacy'),
      licenses: () => _opened.add('licenses'),
      addFolder: () {},
      closeWindow: () {},
      toggleSidebar: () {},
      go: _went.add,
      hidden: hidden,
    );

/// Every item in [items], submenus and groups flattened.
Iterable<PlatformMenuItem> _all(List<PlatformMenuItem> items) sync* {
  for (final i in items) {
    yield i;
    if (i is PlatformMenu) yield* _all(i.menus);
    if (i is PlatformMenuItemGroup) yield* _all(i.members);
  }
}

PlatformMenuItem _item(String label, [Set<NavDestination> hidden = const {}]) =>
    _all(macMenus(_actions(hidden: hidden))).firstWhere((i) => i.label == label);

void main() {
  setUp(() {
    _went = [];
    _settings = 0;
    _opened = [];
  });

  test('menus have the expected titles', () {
    isMac = true;
    addTearDown(() => isMac = false);
    expect(macMenus(_actions()).map((m) => m.label),
        ['LCS', 'File', 'Edit', 'View', 'Go', 'Window']);
  });

  test('settings is cmd-comma', () {
    final s = _item('Settings…');
    expect(s.shortcut, const SingleActivator(LogicalKeyboardKey.comma, meta: true));
    s.onSelected!();
    expect(_settings, 1);
  });

  test('Privacy and Licenses are in the app menu', () {
    final app = _all([macMenus(_actions()).first]);
    for (final l in ['Privacy…', 'Licenses…']) {
      app.firstWhere((i) => i.label == l).onSelected!();
    }
    expect(_opened, ['privacy', 'licenses']);
  });

  test('without Inbox, Series keeps its shortcut', () {
    final s = _item('Series', {NavDestination.review}).shortcut!
        as SingleActivator;
    expect((s.trigger, s.meta, s.alt), (LogicalKeyboardKey.digit3, true, true));
  });

  test('go items call go', () {
    _item('Series').onSelected!();
    expect(_went, [NavDestination.library]);
    final s = _item('Server').shortcut! as SingleActivator;
    expect((s.trigger, s.meta, s.alt, s.control, s.shift),
        (LogicalKeyboardKey.digit1, true, true, false, false));
    final go = macMenus(_actions()).firstWhere((m) => m.label == 'Go');
    expect(_all([go]).skip(1).map((i) => i.label), ['Server', 'Inbox', 'Series']);
  });

  test('go items for hidden destinations are left out', () {
    final labels = _all(macMenus(_actions(
            hidden: {NavDestination.review})))
        .map((i) => i.label);
    expect(labels, isNot(contains('Inbox')));
    expect(labels, contains('Series'));
  });

  test('add folder is shift-cmd-O', () {
    expect(_item('Add Folder…').shortcut,
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true, shift: true));
  });

  test('New Smart List… is dimmed without a server', () {
    expect(_item('New Smart List…').onSelected, isNull);
  });

  test('close window is cmd-W', () {
    expect(_item('Close Window').shortcut,
        const SingleActivator(LogicalKeyboardKey.keyW, meta: true));
  });

  test('toggle sidebar is ctrl-cmd-S', () {
    expect(_item('Toggle Sidebar').shortcut,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true, control: true));
  });

  test('view menu has the reader items as intents', () {
    final layout = _item('Two Pages');
    expect(layout.shortcut,
        const SingleActivator(LogicalKeyboardKey.digit2, meta: true));
    expect((layout.onSelectedIntent! as ReaderLayoutIntent).layout, 'double');
    expect((_item('Single Page').onSelectedIntent! as ReaderLayoutIntent).layout,
        'single');
    expect((_item('Continuous').onSelectedIntent! as ReaderLayoutIntent).layout,
        'scroll');
    final go = _item('Go to Page…');
    expect(go.shortcut, const SingleActivator(LogicalKeyboardKey.keyG, meta: true));
    expect(go.onSelectedIntent, isA<GoToPageIntent>());
    final view = macMenus(_actions()).firstWhere((m) => m.label == 'View');
    expect(_all([view]).map((i) => i.label),
        containsAll(['Single Page', 'Two Pages', 'Continuous', 'Go to Page…']));
  });

  group('desktop', () {
    setUp(() => isMac = true);
    tearDown(() => isMac = false);

    testWidgets('cmd-F focuses library search', (t) async {
      t.view.physicalSize = const Size(1280, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(ProviderScope(
        overrides: [isCustomSourceProvider.overrideWithValue(true)],
        child: MaterialApp(
          builder: (context, child) =>
              MacMenus(useMenuBar: false, child: child!),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextField(focusNode: ref.watch(librarySearchFocusProvider)),
            ),
          ),
        ),
      ));
      await t.pump();
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pump();
      final c = ProviderScope.containerOf(t.element(find.byType(TextField)));
      expect(c.read(navigationProvider), NavDestination.library);
      expect(c.read(librarySearchFocusProvider).hasFocus, isTrue);
    });

    testWidgets('the app menu opens Settings once, Privacy and Licenses',
        (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      late MacMenuActions actions;
      await t.pumpWidget(ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          macServerProvider.overrideWith(_NoStatus.new),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          builder: (context, child) => Consumer(builder: (_, ref, _) {
            actions = macMenuActions(ref);
            return child!;
          }),
          home: const Scaffold(),
        ),
      ));
      actions.settings();
      await t.pumpAndSettle();
      actions.settings();
      await t.pumpAndSettle();
      expect(find.byType(MacSettingsScreen, skipOffstage: false), findsOneWidget);
      actions.closeWindow(); // ⌘W closes Settings, not the window behind it
      await t.pumpAndSettle();
      expect(find.byType(MacSettingsScreen), findsNothing);
      actions.privacy();
      await t.pumpAndSettle();
      expect(find.byType(PrivacySheet), findsOneWidget);
      navigatorKey.currentState!.pop();
      await t.pumpAndSettle();
      actions.licenses();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(LicensePage), findsOneWidget);
    });

    testWidgets('cmd-F does nothing over a pushed route', (t) async {
      await t.pumpWidget(ProviderScope(
        overrides: [isCustomSourceProvider.overrideWithValue(true)],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          builder: (context, child) =>
              MacMenus(useMenuBar: false, child: child!),
          home: const Scaffold(),
        ),
      ));
      navigatorKey.currentState!.push(MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('reader'))));
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pump();
      final c = ProviderScope.containerOf(t.element(find.text('reader')));
      expect(c.read(navigationProvider), isNot(NavDestination.library));
    });
  });
}
