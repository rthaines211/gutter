import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app.dart' show navigatorKey;
import '../config/flavor.dart';
import '../config/scheme.dart';
import '../providers/connectivity_provider.dart';
import '../providers/library_provider.dart';
import '../providers/mac_library_provider.dart';
import '../providers/mac_server_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/providers.dart';
import '../screens/mac_settings_screen.dart';
import '../services/reader_intents.dart';
import 'desktop_sidebar.dart';
import 'privacy_sheet.dart';

/// What the Mac menus do; [macMenus] only lays them out.
class MacMenuActions {
  final VoidCallback settings, privacy, licenses;
  final VoidCallback addFolder, closeWindow, toggleSidebar;
  final void Function(NavDestination) go;

  /// Null dims it: smart lists live on the server.
  final VoidCallback? newSmartList;

  /// Go items for these are left out.
  final Set<NavDestination> hidden;

  const MacMenuActions({
    required this.settings,
    required this.privacy,
    required this.licenses,
    required this.addFolder,
    required this.closeWindow,
    required this.toggleSidebar,
    required this.go,
    this.newSmartList,
    this.hidden = const {},
  });
}

/// ⌘1–⌘3 stay free for the reader's layouts and ⌘K for the palette.
const _goItems = [
  (dest: NavDestination.server, label: 'Server', key: LogicalKeyboardKey.digit1),
  (dest: NavDestination.review, label: 'Inbox', key: LogicalKeyboardKey.digit2),
  (dest: NavDestination.library, label: 'Series', key: LogicalKeyboardKey.digit3),
];

/// The Mac menu bar: LCS (the app menu), File, Edit, View, Go, Window.
List<PlatformMenuItem> macMenus(MacMenuActions a) {
  List<PlatformMenuItem> provided(List<PlatformProvidedMenuItemType> types) => [
        for (final t in types)
          if (PlatformProvidedMenuItem.hasMenu(t)) PlatformProvidedMenuItem(type: t),
      ];
  List<PlatformMenuItem> group(List<PlatformMenuItem> members) =>
      members.isEmpty ? const [] : [PlatformMenuItemGroup(members: members)];

  return [
    PlatformMenu(label: appName, menus: [
      PlatformMenuItemGroup(members: [
        ...provided([PlatformProvidedMenuItemType.about]),
        PlatformMenuItem(label: 'Privacy…', onSelected: a.privacy),
        PlatformMenuItem(label: 'Licenses…', onSelected: a.licenses),
      ]),
      PlatformMenuItemGroup(members: [
        PlatformMenuItem(
          label: 'Settings…',
          shortcut: const SingleActivator(LogicalKeyboardKey.comma, meta: true),
          onSelected: a.settings,
        ),
      ]),
      ...group(provided([PlatformProvidedMenuItemType.servicesSubmenu])),
      ...group(provided([
        PlatformProvidedMenuItemType.hide,
        PlatformProvidedMenuItemType.hideOtherApplications,
        PlatformProvidedMenuItemType.showAllApplications,
      ])),
      ...group(provided([PlatformProvidedMenuItemType.quit])),
    ]),
    PlatformMenu(label: 'File', menus: [
      PlatformMenuItem(
        label: 'Add Folder…',
        shortcut: const SingleActivator(LogicalKeyboardKey.keyO, meta: true, shift: true),
        onSelected: a.addFolder,
      ),
      PlatformMenuItem(label: 'New Smart List…', onSelected: a.newSmartList),
      PlatformMenuItem(
        label: 'Close Window',
        shortcut: const SingleActivator(LogicalKeyboardKey.keyW, meta: true),
        onSelected: a.closeWindow,
      ),
    ]),
    // The menu bar replaces the default one, Edit menu included; these send
    // the text-editing intents to whatever has focus.
    const PlatformMenu(label: 'Edit', menus: [
      PlatformMenuItem(
        label: 'Cut',
        shortcut: SingleActivator(LogicalKeyboardKey.keyX, meta: true),
        onSelectedIntent: CopySelectionTextIntent.cut(SelectionChangedCause.keyboard),
      ),
      PlatformMenuItem(
        label: 'Copy',
        shortcut: SingleActivator(LogicalKeyboardKey.keyC, meta: true),
        onSelectedIntent: CopySelectionTextIntent.copy,
      ),
      PlatformMenuItem(
        label: 'Paste',
        shortcut: SingleActivator(LogicalKeyboardKey.keyV, meta: true),
        onSelectedIntent: PasteTextIntent(SelectionChangedCause.keyboard),
      ),
      PlatformMenuItem(
        label: 'Select All',
        shortcut: SingleActivator(LogicalKeyboardKey.keyA, meta: true),
        onSelectedIntent: SelectAllTextIntent(SelectionChangedCause.keyboard),
      ),
    ]),
    PlatformMenu(label: 'View', menus: [
      PlatformMenuItem(
        label: 'Toggle Sidebar',
        shortcut: const SingleActivator(LogicalKeyboardKey.keyS, meta: true, control: true),
        onSelected: a.toggleSidebar,
      ),
      // Sent to whatever has focus: only the reader handles them.
      PlatformMenuItemGroup(members: [
        for (final r in readerMenuItems)
          PlatformMenuItem(
              label: r.label, shortcut: r.key, onSelectedIntent: r.intent),
      ]),
      ...group(provided([PlatformProvidedMenuItemType.toggleFullScreen])),
    ]),
    PlatformMenu(label: 'Go', menus: [
      for (final g in _goItems)
        if (!a.hidden.contains(g.dest))
          PlatformMenuItem(
            label: g.label,
            shortcut: SingleActivator(g.key, meta: true, alt: true),
            onSelected: () => a.go(g.dest),
          ),
    ]),
    PlatformMenu(label: 'Window', menus: [
      ...provided([
        PlatformProvidedMenuItemType.minimizeWindow,
        PlatformProvidedMenuItemType.zoomWindow,
      ]),
      ...group(provided([PlatformProvidedMenuItemType.arrangeWindowsInFront])),
    ]),
  ];
}

// Only from the root screens: switching the stack under a pushed route
// (the reader, Settings) would steal that route's keyboard focus.
bool _atRoot() => navigatorKey.currentState?.canPop() != true;

/// Whether Settings is in front.
bool _inSettings() {
  String? front;
  navigatorKey.currentState?.popUntil((r) {
    front = r.settings.name;
    return true; // only looks: pops nothing
  });
  return front == macSettingsRouteName;
}

/// Opens Settings, unless it's already in front.
void _openSettings() {
  if (!_inSettings()) navigatorKey.currentState?.push(macSettingsRoute());
}

/// Opens the editor for a new smart list.
void _newSmartList() {
  final context = navigatorKey.currentContext;
  if (context != null && _atRoot()) editSmartList(context);
}

void _openPrivacy() {
  final context = navigatorKey.currentContext;
  if (context == null) return;
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.scheme.s2,
    builder: (_) => const PrivacySheet(),
  );
}

void _openLicenses() {
  final context = navigatorKey.currentContext;
  if (context == null) return;
  showLicensePage(context: context, applicationName: macAppFullName);
}

/// The menus' real actions.
MacMenuActions macMenuActions(WidgetRef ref) => MacMenuActions(
      settings: _openSettings,
      privacy: _openPrivacy,
      licenses: _openLicenses,
      addFolder: () => ref.read(macServerClientProvider).addFolder(),
      newSmartList:
          ref.watch(libraryFeaturesProvider) && ref.watch(connectivityProvider)
              ? _newSmartList
              : null,
      // Settings looks like a window of its own, so ⌘W closes it first.
      closeWindow: () => _inSettings()
          ? navigatorKey.currentState?.pop()
          : ref.read(macServerClientProvider).closeWindow(),
      toggleSidebar: () => ref.read(sidebarVisibleProvider.notifier).toggle(),
      go: (d) {
        if (_atRoot()) {
          // Series itself, not the series left open in it.
          if (d == NavDestination.library) {
            ref.read(desktopSeriesProvider.notifier).close();
          }
          ref.read(navigationProvider.notifier).go(d);
        }
      },
      hidden: ref.watch(hiddenDestinationsProvider),
    );

/// Puts [macMenus] in the menu bar and handles ⌘F (open Series, focus its
/// search) for whatever is on screen.
class MacMenus extends ConsumerWidget {
  final Widget child;

  /// Off under test, so no platform channel is touched.
  final bool useMenuBar;

  const MacMenus({super.key, required this.child, this.useMenuBar = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = macMenuActions(ref);

    void find() {
      if (!_atRoot()) return;
      actions.go(NavDestination.library);
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => ref.read(librarySearchFocusProvider).requestFocus());
      // Already on Series, go() rebuilds nothing: make sure a frame comes.
      WidgetsBinding.instance.ensureVisualUpdate();
    }

    final shortcuts = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): find,
      },
      child: Focus(autofocus: true, child: child),
    );
    return useMenuBar
        ? PlatformMenuBar(menus: macMenus(actions), child: shortcuts)
        : shortcuts;
  }
}
