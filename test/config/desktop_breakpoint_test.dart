import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/layout_breakpoint.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/mac_server_provider.dart';
import 'package:comic_reader_app/providers/navigation_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/services/mac_server.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<bool> _isDesktopAt(WidgetTester tester, double width) async {
  late bool result;
  await tester.pumpWidget(MediaQuery(
    data: MediaQueryData(size: Size(width, 800)),
    child: Builder(builder: (context) {
      result = LayoutBreakpoint.isDesktop(context);
      return const SizedBox();
    }),
  ));
  return result;
}

class _Matching extends MacServerNotifier {
  @override
  MacServerStatus? build() => MacServerStatus.fromMap(
      {'state': 'running', 'matchingData': '/cv.db'});
}

Set<NavDestination> _hidden({required bool custom}) {
  final c = ProviderContainer(overrides: [
    isCustomSourceProvider.overrideWithValue(custom),
    macServerProvider.overrideWith(_Matching.new),
  ]);
  addTearDown(c.dispose);
  return c.read(hiddenDestinationsProvider);
}

void main() {
  final wasStore = isStore;
  final wasMac = isMac;
  tearDown(() {
    isStore = wasStore;
    isMac = wasMac;
  });

  testWidgets('isDesktop is false off the Mac at 1400 wide', (tester) async {
    isMac = false;
    expect(await _isDesktopAt(tester, 1400), isFalse);
  });

  testWidgets('isDesktop is true on the Mac at 1000 and false at 800',
      (tester) async {
    isMac = true;
    expect(await _isDesktopAt(tester, 1000), isTrue);
    expect(await _isDesktopAt(tester, 800), isFalse);
  });

  test('store Mac build with a custom source shows Inbox', () {
    isStore = true;
    isMac = true;
    expect(_hidden(custom: true), macHiddenDestinations);
  });

  test('store Mac build with Komga hides it', () {
    isStore = true;
    isMac = true;
    expect(_hidden(custom: false), contains(NavDestination.review));
  });

  test('store iPad build unchanged', () {
    isStore = true;
    isMac = false;
    expect(_hidden(custom: true),
        {...storeHiddenDestinations, NavDestination.server});
  });
}
