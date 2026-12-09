import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/widgets/page_reader.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// RTL keeps reading order (page 0 → 1 → …); only the PageView is reversed,
/// so the next page sits on the left. Taps must agree with swipes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()..comics['c1'] = List.filled(10, portraitPage),
    (s) => server = s,
    () => server,
  );

  Future<void> tapAt(WidgetTester tester, double x) async {
    await tester.tapAt(Offset(x, 300));
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump(const Duration(milliseconds: 350));
  }

  testWidgets('RTL: left tap reads on, right tap goes back', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'rtl'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);

    await tapAt(tester, 40); // left = next in RTL
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 1);

    await tapAt(tester, 700); // right = previous in RTL
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 0);
    await disposeReader(tester);
  });

  testWidgets('RTL: swipe right reads on (matches the left tap)',
      (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'reading_direction': 'rtl'};
    final h = await pumpReader(tester, server: server, tempDir: env);
    await settleImages(tester);

    await tester.fling(find.byType(PageReader), const Offset(400, 0), 1000);
    await tester.pump(const Duration(milliseconds: 500));
    await settleImages(tester, rounds: 5);
    expect(h.stateOf(tester).currentPage, 1);
    await disposeReader(tester);
  });
}
