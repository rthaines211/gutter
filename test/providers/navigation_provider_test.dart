import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/providers/review_provider.dart';
import 'package:comic_reader_app/screens/creators_screen.dart';
import 'package:comic_reader_app/screens/mac_server_screen.dart';
import 'package:comic_reader_app/screens/review_screen.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:comic_reader_app/widgets/app_shell.dart';

/// This Mac's status; [value] null = none has arrived yet.
class _Mac extends MacServerNotifier {
  _Mac(this.value);
  final MacServerStatus? value;
  @override
  MacServerStatus? build() => value;
}

MacServerStatus _status([String? matchingData]) => MacServerStatus.fromMap(
    {'state': 'running', 'matchingData': matchingData});

class _CountingQueue extends ReviewQueueNotifier {
  static int fetches = 0;
  @override
  Future<ReviewQueueState> build() async {
    fetches++;
    return const ReviewQueueState();
  }
}

void main() {
  test('on a source that is not a Gutter server, Creators/Review/Arcs land on Read', () {
    final c = ProviderContainer(overrides: [
      gutterFeaturesProvider.overrideWithValue(false),
    ]);
    addTearDown(c.dispose);
    final n = c.read(navigationProvider.notifier);
    for (final d in storeHiddenDestinations) {
      n.go(d);
      expect(c.read(navigationProvider), NavDestination.read, reason: '$d');
    }
    n.go(NavDestination.stats);
    expect(c.read(navigationProvider), NavDestination.stats);
  });

  test('phone tab 3 is review, downloads maps to More (4)', () {
    final c = ProviderContainer(overrides: [
      gutterFeaturesProvider.overrideWithValue(true),
    ]);
    addTearDown(c.dispose);
    final n = c.read(navigationProvider.notifier);
    n.setTabIndex(3);
    expect(c.read(navigationProvider), NavDestination.review);
    expect(n.tabIndex, 3);
    n.go(NavDestination.downloads);
    expect(n.tabIndex, 4);
    n.setTabIndex(4); // already under More: stay put
    expect(c.read(navigationProvider), NavDestination.downloads);
    n.setTabIndex(0);
    n.setTabIndex(4);
    expect(c.read(navigationProvider), NavDestination.downloads);
  });

  test('tab 2 is creators', () {
    final c = ProviderContainer(overrides: [
      gutterFeaturesProvider.overrideWithValue(true),
    ]);
    addTearDown(c.dispose);
    final n = c.read(navigationProvider.notifier);
    n.setTabIndex(2);
    expect(c.read(navigationProvider), NavDestination.creators);
    expect(n.tabIndex, 2);
  });

  test('server is appended last and every destination has a screen', () {
    expect(NavDestination.values.last, NavDestination.server);
    expect(AppShell.tabletScreens[NavDestination.server.index],
        isA<MacServerScreen>());
    expect(AppShell.tabletScreens.length, NavDestination.values.length);
    expect(AppShell.tabletScreens[NavDestination.review.index],
        isA<ReviewScreen>());
    expect(AppShell.tabletScreens[NavDestination.creators.index],
        isA<CreatorsScreen>());
  });

  test('off the Mac, Server lands on Read', () {
    final c = ProviderContainer(
        overrides: [gutterFeaturesProvider.overrideWithValue(true)]);
    addTearDown(c.dispose);
    expect(c.read(navigationProvider), NavDestination.read);
    c.read(navigationProvider.notifier).go(NavDestination.server);
    expect(c.read(navigationProvider), NavDestination.read);
  });

  group('on the Mac', () {
    setUp(() => isMac = true);
    tearDown(() => isMac = false);

    test('starts on Server, and removed pages land there', () {
      final c = ProviderContainer(overrides: [
        libraryFeaturesProvider.overrideWithValue(true),
        macServerProvider.overrideWith(() => _Mac(_status('/cv.db'))),
      ]);
      addTearDown(c.dispose);
      expect(c.read(navigationProvider), NavDestination.server);
      final n = c.read(navigationProvider.notifier);
      const kept = {
        NavDestination.server,
        NavDestination.review,
        NavDestination.library,
      };
      for (final d in NavDestination.values) {
        n.go(NavDestination.library);
        n.go(d);
        expect(c.read(navigationProvider),
            kept.contains(d) ? d : NavDestination.server,
            reason: '$d');
      }
    });

    test('Inbox needs an LCS source', () {
      final c = ProviderContainer(overrides: [
        libraryFeaturesProvider.overrideWithValue(false),
        macServerProvider.overrideWith(() => _Mac(_status('/cv.db'))),
      ]);
      addTearDown(c.dispose);
      c.read(navigationProvider.notifier).go(NavDestination.review);
      expect(c.read(navigationProvider), NavDestination.server);
    });

    for (final (name, status, shown) in [
      ('before the first status', null, false),
      ('without matching data', _status(), false),
      ('with matching data', _status('/cv.db'), true),
    ]) {
      test('Inbox $name: ${shown ? 'shown' : 'hidden, nothing fetched'}', () {
        _CountingQueue.fetches = 0;
        final c = ProviderContainer(overrides: [
          libraryFeaturesProvider.overrideWithValue(true),
          macServerProvider.overrideWith(() => _Mac(status)),
          reviewQueueProvider.overrideWith(_CountingQueue.new),
        ]);
        addTearDown(c.dispose);
        expect(c.read(hiddenDestinationsProvider).contains(NavDestination.review),
            !shown);
        c.read(navigationProvider.notifier).go(NavDestination.review);
        expect(c.read(navigationProvider),
            shown ? NavDestination.review : NavDestination.server);
        expect(c.read(reviewCountProvider), 0);
        expect(_CountingQueue.fetches, shown ? 1 : 0);
      });
    }
  });

  test('off the Mac, Review ignores the Mac server', () {
    final c = ProviderContainer(overrides: [
      gutterFeaturesProvider.overrideWithValue(true),
      macServerProvider.overrideWith(() => _Mac(_status())),
    ]);
    addTearDown(c.dispose);
    c.read(navigationProvider.notifier).go(NavDestination.review);
    expect(c.read(navigationProvider), NavDestination.review);
  });

  test('store: going to a hidden destination lands on Read', () {
    isStore = true;
    addTearDown(() => isStore = false);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final n = c.read(navigationProvider.notifier);
    n.go(NavDestination.library);
    n.go(NavDestination.review);
    expect(c.read(navigationProvider), NavDestination.read);
    n.go(NavDestination.library);
    n.setTabIndex(2);
    expect(c.read(navigationProvider), NavDestination.read);
    n.go(NavDestination.arcs);
    expect(c.read(navigationProvider), NavDestination.read);
  });
}
