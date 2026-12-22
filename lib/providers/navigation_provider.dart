import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config/platform.dart';
import 'mac_server_provider.dart';
import 'providers.dart';

/// Represents which screen is showing in the app shell.
/// Phone: 0=Read, 1=Library, 2=Creators, 3=Review, 4=More
/// iPad sidebar maps its rows to these same indices plus sub-screens.
enum NavDestination {
  read,       // index 0
  library,    // index 1
  downloads,  // (phone: under More; iPad: sidebar row)
  queues,     // (phone: under More; iPad: sidebar row)
  arcs,       // (phone: under More; iPad: sidebar row) — story arcs synced from Mylar
  stats,      // (phone: under More; iPad: sidebar row)
  settings,   // (phone: under More; iPad: sidebar gear)
  review,     // appended after settings so existing indices don't shift (phone: tab 3)
  creators,   // appended after review so existing indices don't shift (phone: tab 2)
  server,     // appended last; Mac only: the server this app runs
}

/// Where the app opens, and where a hidden destination lands.
NavDestination get homeDestination =>
    isMac ? NavDestination.server : NavDestination.read;

/// Personal-only destinations: hidden in the store app (backend-only Creators,
/// the match Review deck, Arcs synced from Mylar).
const storeHiddenDestinations = {
  NavDestination.creators,
  NavDestination.review,
  NavDestination.arcs,
};

/// LCS is server-first (docs/adr/0001): the Mac window has only Server, Inbox
/// and Series. Its Settings opens from the menu bar.
const macHiddenDestinations = {
  NavDestination.read,
  NavDestination.downloads,
  NavDestination.queues,
  NavDestination.arcs,
  NavDestination.stats,
  NavDestination.settings,
  NavDestination.creators,
};

/// Destinations hidden right now: the personal-only ones, in the store app or
/// on a source that isn't a Gutter server ([libraryFeaturesProvider]), and
/// the ones this platform doesn't have. LCS shows Inbox only while matching is
/// on, so also not before the server's first status.
final hiddenDestinationsProvider = Provider<Set<NavDestination>>((ref) => {
      if (isMac) ...macHiddenDestinations else NavDestination.server,
      if (!ref.watch(libraryFeaturesProvider)) ...storeHiddenDestinations,
      if (isMac &&
          ref.watch(macServerProvider.select((s) => s?.matchingData == null)))
        NavDestination.review,
    });

/// Destinations that need the server; hidden while offline.
const onlineOnlyDestinations = {
  NavDestination.creators,
  NavDestination.review,
  NavDestination.stats,
};

class NavigationNotifier extends Notifier<NavDestination> {
  @override
  NavDestination build() => homeDestination;

  /// Every navigation goes through here (rail, tabs, scan banner, push taps),
  /// so this is the one guard: a hidden destination (store app, or not a
  /// Gutter server) lands on [homeDestination] instead of an empty screen.
  void go(NavDestination dest) => state =
      ref.read(hiddenDestinationsProvider).contains(dest) ? homeDestination : dest;

  /// Map NavDestination to the phone tab bar index (0-4).
  int get tabIndex {
    switch (state) {
      case NavDestination.read:
        return 0;
      case NavDestination.library:
        return 1;
      case NavDestination.creators:
        return 2;
      case NavDestination.review:
        return 3;
      default:
        return 4; // everything else lives under More
    }
  }

  /// Set destination from phone tab bar index.
  void setTabIndex(int index) {
    switch (index) {
      case 0:
        state = NavDestination.read;
      case 1:
        state = NavDestination.library;
      case 2:
        go(NavDestination.creators);
      case 3:
        go(NavDestination.review);
      case 4:
        // Only switch to More if we're not already on a More sub-screen
        if (tabIndex != 4) state = NavDestination.downloads;
    }
  }
}

final navigationProvider =
    NotifierProvider<NavigationNotifier, NavDestination>(
  NavigationNotifier.new,
);
