import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/widgets/page_reader.dart';

import 'fake_comic_server.dart';
import 'harness.dart';

/// The Mac's two-finger double tap (smart magnify) arrives on
/// `app.spinrack/reader` as `smartZoom {x, y}` and toggles fit and 100%.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()..comics['c1'] = List.filled(3, portraitPage),
    (s) => server = s,
    () => server,
  );
  setUp(() => isMac = true);
  tearDown(() => isMac = false);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await settleImages(tester, rounds: 10);
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> smartZoom(WidgetTester tester, Offset p) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      'app.spinrack/reader',
      const StandardMethodCodec().encodeMethodCall(
          MethodCall('smartZoom', {'x': p.dx, 'y': p.dy})),
      (_) {},
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('smart zoom toggles', (tester) async {
    // dpr 1: a 1000×1500 page contained at 400×600 is 100% at scale 2.5.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    server.settings = {'page_fit': 'fitHeight'};
    await pumpReader(tester, server: server, tempDir: env);
    await settle(tester);

    final c = tester.widget<PageReader>(find.byType(PageReader)).transformationController!;
    expect(c.value.entry(0, 0), closeTo(1, 0.01));
    const tap = Offset(350, 250);
    final before = c.toScene(tap);

    await smartZoom(tester, tap);
    expect(c.value.entry(0, 0), closeTo(2.5, 0.01));
    final after = c.toScene(tap);
    expect((after - before).distance, lessThan(0.5));

    await smartZoom(tester, tap);
    expect(c.value.entry(0, 0), closeTo(1, 0.01));
    await disposeReader(tester);
  });
}
