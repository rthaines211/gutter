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

  testWidgets('no auto-enable', (tester) async {
    server.settings = {'page_fit': 'fitHeight', 'page_animation': 'slide'};
    final h = await open(tester, {});
    await settleImages(tester);
    expect(animOf(tester, h), 'slide');
    expect((await SharedPreferences.getInstance()).getStringList(curlTrialKey), isNull);
    await disposeReader(tester);
  });
}
