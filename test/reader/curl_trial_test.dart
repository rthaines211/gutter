import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/settings_provider.dart';

import '../providers/pro_provider_test.dart' show FakeProStore;
import 'fake_comic_server.dart';
import 'harness.dart';

/// A free user gets page curl in one issue: the first one opened with Curl
/// on. Nothing turns Curl on for them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory env;
  late FakeComicServer server;

  setUpAll(() async => env = await initReaderTestEnv());
  useComicServer(
    () => FakeComicServer()
      ..comics['c1'] = List.filled(4, portraitPage)
      ..settings = {'page_fit': 'fitHeight', 'page_animation': 'curl'},
    (s) => server = s,
    () => server,
  );
  setUp(() => isStore = true);
  tearDown(() => isStore = false);

  String animOf(WidgetTester tester, ReaderHarness h) =>
      h.containerOf(tester).read(settingsProvider).value!.pageAnimation;

  // Zoom trial used up and offered, so it stays out of the way.
  const noZoom = {
    'zoom_trial_comics': ['x', 'y', 'z'],
    'zoom_trial_offer_shown': true,
  };

  Future<ReaderHarness> open(WidgetTester tester, Map<String, Object> prefs) =>
      pumpReader(tester,
          server: server,
          tempDir: env,
          extraPrefs: {...noZoom, ...prefs},
          extraOverrides: [proStoreProvider.overrideWithValue(FakeProStore())]);

  testWidgets('curl works in the first issue and says so', (tester) async {
    final h = await open(tester, {});
    await settleImages(tester);
    expect(animOf(tester, h), 'curl');
    expect((await SharedPreferences.getInstance()).getStringList(curlTrialKey), ['c1']);
    expect(find.text(curlTrialNote), findsOneWidget);
    await disposeReader(tester);
  });

  testWidgets('second issue falls back to slide with the offer once', (tester) async {
    final h = await open(tester, {curlTrialKey: ['a']});
    await settleImages(tester);
    expect(animOf(tester, h), 'slide');
    expect(find.text('SpinRack Pro'), findsOneWidget);
    expect(find.textContaining(curlTrialOver), findsOneWidget);
    await disposeReader(tester);
  });

  testWidgets('offer already shown: only the note', (tester) async {
    final h = await open(tester, {curlTrialKey: ['a'], 'curl_trial_offer_shown': true});
    await settleImages(tester);
    expect(animOf(tester, h), 'slide');
    expect(find.text('SpinRack Pro'), findsNothing);
    expect(find.text(curlTrialOver), findsOneWidget);
    await disposeReader(tester);
  });

  testWidgets('Pro keeps curl', (tester) async {
    final h = await open(tester, {curlTrialKey: ['a'], 'pro_unlocked': true});
    await settleImages(tester);
    expect(animOf(tester, h), 'curl');
    expect((await SharedPreferences.getInstance()).getStringList(curlTrialKey), ['a']);
    await disposeReader(tester);
  });

  testWidgets('Pro with fresh prefs claims no trial', (tester) async {
    final h = await open(tester, {'pro_unlocked': true});
    await settleImages(tester);
    expect(animOf(tester, h), 'curl');
    expect((await SharedPreferences.getInstance()).getStringList(curlTrialKey), isNull);
    await disposeReader(tester);
  });

  testWidgets('scroll mode claims no issue; page mode then does', (tester) async {
    server.settings = {
      'page_fit': 'fitHeight',
      'page_animation': 'curl',
      'reading_mode': 'scroll',
    };
    final h = await open(tester, {});
    await settleImages(tester);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(curlTrialKey), isNull, reason: 'no curl runs in scroll mode');

    final c = h.containerOf(tester);
    // Not awaited: save() PUTs /settings, which only completes inside runAsync.
    c.read(settingsProvider.notifier)
        .save(c.read(settingsProvider).value!.copyWith(readingMode: 'page'));
    await settleImages(tester);
    expect(prefs.getStringList(curlTrialKey), ['c1']);
    expect(animOf(tester, h), 'curl');
    await disposeReader(tester);
  });

  testWidgets('zoom and curl trials end on the same open: one sheet', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'curl', 'zoom_mode': 'panels'};
    final h = await pumpReader(tester,
        server: server,
        tempDir: env,
        extraPrefs: {
          'zoom_trial_comics': ['x', 'y', 'z'],
          curlTrialKey: ['a'],
        },
        extraOverrides: [proStoreProvider.overrideWithValue(FakeProStore())]);
    await settleImages(tester);
    expect(animOf(tester, h), 'slide');
    expect(find.text('SpinRack Pro'), findsOneWidget, reason: 'the zoom sheet only');
    expect(find.textContaining(zoomTrialOver), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('curl_trial_offer_shown'), isNot(true),
        reason: 'the curl offer is still due');
    await disposeReader(tester);
  });

  testWidgets('no auto-enable', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'slide'};
    final h = await open(tester, {});
    await settleImages(tester);
    expect(animOf(tester, h), 'slide');
    expect((await SharedPreferences.getInstance()).getStringList(curlTrialKey), isNull);
    await disposeReader(tester);
  });
}
