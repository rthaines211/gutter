import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/models/reader_settings.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart' show isCustomSourceProvider, sharedPrefsProvider;
import 'package:comic_reader_app/widgets/reader_aa_panel.dart';
import 'package:comic_reader_app/widgets/reader_settings_form.dart' show SettingsSegControl, SettingsSegRow, SettingsToggleRow;

import '../providers/pro_provider_test.dart' show FakeProStore;

void main() {
  late ReaderSettings? changed;
  late List<double> brightnessSet;

  Future<void> pump(
    WidgetTester t, {
    Size size = const Size(360, 700),
    ReaderSettings settings = const ReaderSettings(),
    bool gutterServer = true,
    String? comicId,
    Map<String, Object> prefsValues = const {},
  }) async {
    SharedPreferences.setMockInitialValues(prefsValues);
    final prefs = await SharedPreferences.getInstance();
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    changed = null;
    brightnessSet = [];
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          proStoreProvider.overrideWithValue(FakeProStore()),
          isCustomSourceProvider.overrideWithValue(gutterServer),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                    child: ReaderAaPanel(
                  comicId: comicId,
                  settings: settings,
                  onChanged: (s) => changed = s,
                  setBrightness: (v) async => brightnessSet.add(v),
                  readBrightness: () async => 0.5,
                )),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
  }

  testWidgets('Width sets pageFit to fitWidth', (t) async {
    await pump(t);
    await t.tap(find.text('Width'));
    expect(changed?.pageFit, 'fitWidth');
  });

  testWidgets('Up and Down leave the brightness slider; Left and Right set it',
      (t) async {
    await pump(t);
    final slider = Focus.of(
        t.element(find.descendant(of: find.byType(Slider), matching: find.byType(CompositedTransformTarget)).first));
    slider.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    expect(brightnessSet, isNotEmpty);
    brightnessSet.clear();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(brightnessSet, isEmpty);
    expect(slider.hasFocus, isFalse);
  });

  testWidgets('Panels sets zoomMode to panels', (t) async {
    await pump(t);
    await t.tap(find.text('Panels'));
    expect(changed?.zoomMode, 'panels');
  });

  testWidgets('store without Pro: guided zoom opens the paywall instead', (t) async {
    isStore = true;
    addTearDown(() => isStore = false);
    await pump(t);
    await t.tap(find.text('Panels'));
    await t.pumpAndSettle();
    expect(changed, isNull);
    expect(find.text('Restore Purchases'), findsOneWidget);
  });

  group('store without Pro: three free issues of guided zoom', () {
    setUp(() => isStore = true);
    tearDown(() => isStore = false);

    testWidgets('the first issue it is turned on in gets it', (t) async {
      await pump(t, comicId: 'c1');
      await t.tap(find.text('Panels'));
      await t.pumpAndSettle();
      expect(changed?.zoomMode, 'panels');
      expect(find.text('Restore Purchases'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('zoom_trial_comics'), ['c1']);
    });

    testWidgets('that issue keeps it', (t) async {
      await pump(t, comicId: 'c1', prefsValues: {'zoom_trial_comic': 'c1'});
      await t.tap(find.text('Panels'));
      await t.pumpAndSettle();
      expect(changed?.zoomMode, 'panels');
    });

    testWidgets('the third issue still gets it', (t) async {
      await pump(t, comicId: 'c3', prefsValues: {'zoom_trial_comics': ['c1', 'c2']});
      await t.tap(find.text('Panels'));
      await t.pumpAndSettle();
      expect(changed?.zoomMode, 'panels');
      expect(find.text('Restore Purchases'), findsNothing);
    });

    testWidgets('a fourth issue opens the paywall and says why', (t) async {
      await pump(t,
          comicId: 'c4', prefsValues: {'zoom_trial_comics': ['c1', 'c2', 'c3']});
      await t.tap(find.text('Panels'));
      await t.pumpAndSettle();
      expect(changed, isNull);
      expect(find.text('Restore Purchases'), findsOneWidget);
      expect(find.textContaining('free for 3 issues'), findsOneWidget);
    });
  });

  testWidgets('store on Komga: Panels (on-device), no Bubbles', (t) async {
    isStore = true;
    addTearDown(() => isStore = false);
    await pump(t, gutterServer: false);
    expect(find.text('Panels'), findsOneWidget);
    expect(find.text('Bubbles'), findsNothing);
  });

  group('Android (no on-device panel model yet)', () {
    setUp(() => isAndroid = true);
    tearDown(() => isAndroid = false);

    testWidgets('on Komga: no ZOOM row at all', (t) async {
      await pump(t, gutterServer: false);
      expect(find.text('ZOOM'), findsNothing);
      expect(find.text('Panels'), findsNothing);
    });

    testWidgets('on a Gutter server: server panels and bubbles stay', (t) async {
      await pump(t);
      expect(find.text('Panels'), findsOneWidget);
      expect(find.text('Bubbles'), findsOneWidget);
    });
  });

  testWidgets('Paper sets theme to white', (t) async {
    await pump(t);
    await t.tap(find.text('Paper'));
    expect(changed?.theme, 'white');
  });

  testWidgets('dragging brightness calls setBrightness', (t) async {
    await pump(t);
    await t.drag(find.byType(Slider), const Offset(60, 0));
    expect(brightnessSet, isNotEmpty);
  });

  testWidgets('Scroll sets readingMode to scroll', (t) async {
    await pump(t);
    await t.tap(find.text('Scroll'));
    expect(changed?.readingMode, 'scroll');
  });

  testWidgets('Mac: the default fitScreen shows as Height', (t) async {
    isMac = true;
    addTearDown(() => isMac = false);
    await pump(t);
    final fit = t.widget<SettingsSegControl>(find.ancestor(
        of: find.text('Height'), matching: find.byType(SettingsSegControl)));
    expect(fit.selected, 'fitHeight');
  });

  testWidgets('RTL sets readingDirection to rtl', (t) async {
    await pump(t);
    await t.tap(find.text('RTL'));
    expect(changed?.readingDirection, 'rtl');
  });

  Future<void> openPages(WidgetTester t) async {
    await t.ensureVisible(find.text('More reader settings'));
    await t.tap(find.text('More reader settings'));
    await t.pump();
    await t.scrollUntilVisible(find.text('Page turn'), 200);
  }

  testWidgets('Curl sets pageAnimation and shows Page sound', (t) async {
    await pump(t);
    await openPages(t);
    expect(find.text('Page sound'), findsNothing);
    await t.tap(find.text('Curl'));
    await t.pump();
    expect(changed?.pageAnimation, 'curl');
    await t.scrollUntilVisible(find.text('Page sound'), 100);
    await t.tap(find.descendant(
        of: find.widgetWithText(SettingsToggleRow, 'Page sound'),
        matching: find.byType(Switch)));
    expect(changed?.pageSound, isFalse);
    expect(changed?.pageAnimation, 'curl');
  });

  testWidgets('store: Curl is free in the first issue', (t) async {
    isStore = true;
    addTearDown(() => isStore = false);
    await pump(t, comicId: 'c1');
    await openPages(t);
    await t.tap(find.text('Curl'));
    await t.pump();
    expect(changed?.pageAnimation, 'curl');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(curlTrialKey), ['c1']);
  });

  testWidgets('store, scroll mode: Curl is allowed but claims no issue', (t) async {
    isStore = true;
    addTearDown(() => isStore = false);
    await pump(t, comicId: 'c1', settings: const ReaderSettings(readingMode: 'scroll'));
    await openPages(t);
    await t.tap(find.text('Curl'));
    await t.pump();
    expect(changed?.pageAnimation, 'curl');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(curlTrialKey), isNull,
        reason: 'no curl runs in scroll mode; page mode claims it');
  });

  testWidgets('store, scroll mode, no free issue: Curl still opens the sheet', (t) async {
    isStore = true;
    addTearDown(() => isStore = false);
    await pump(t,
        comicId: 'c1',
        settings: const ReaderSettings(readingMode: 'scroll'),
        prefsValues: {curlTrialKey: ['a']});
    await openPages(t);
    await t.tap(find.text('Curl'));
    await t.pumpAndSettle();
    expect(changed, isNull);
    expect(find.text(curlTrialOver), findsOneWidget);
  });

  testWidgets('Curl segment opens Pro sheet when no free issue', (t) async {
    isStore = true;
    addTearDown(() => isStore = false);
    await pump(t, comicId: 'c1', prefsValues: {curlTrialKey: ['a']});
    await openPages(t);
    await t.tap(find.text('Curl'));
    await t.pumpAndSettle();
    expect(changed, isNull);
    expect(find.text(curlTrialOver), findsOneWidget);
  });

  testWidgets('More reader settings reveals tap zones; sleep lives in Settings', (
    t,
  ) async {
    await pump(t);
    expect(find.text('Tap zones'), findsNothing);
    await t.ensureVisible(find.text('More reader settings'));
    await t.tap(find.text('More reader settings'));
    await t.pump();
    await t.scrollUntilVisible(find.text('Page turn'), 200);
    // The Tap zones row, not the "Tap zones" group header below it.
    expect(find.widgetWithText(SettingsSegRow, 'Tap zones'), findsOneWidget);
    expect(find.text('Keep screen on'), findsOneWidget);
    expect(find.text('Starting time'), findsNothing);
    expect(find.text('Bedtime reminder'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('Thumb tap zones add the holding hand; Left mirrors them', (t) async {
    Future<void> openMore() async {
      await t.ensureVisible(find.text('More reader settings'));
      await t.tap(find.text('More reader settings'));
      await t.pump();
      await t.scrollUntilVisible(find.text('Page turn'), 200);
    }

    await pump(t);
    await openMore();
    expect(find.text('Holding hand'), findsNothing);

    await t.pumpWidget(const SizedBox()); // a fresh panel, collapsed again
    await pump(t, settings: const ReaderSettings(tapZoneLayout: 'thumb'));
    await openMore();
    expect(find.text('Holding hand'), findsOneWidget);
    final left = find.descendant(
        of: find.byKey(const Key('settings.thumbHand')), matching: find.text('Left'));
    await t.ensureVisible(left);
    await t.tap(left);
    expect(changed?.thumbHand, 'left');
    expect(changed?.tapZoneLayout, 'thumb');
    expect(t.takeException(), isNull);
  });

  testWidgets('rebuild with the same settings object keeps earlier edits', (
    t,
  ) async {
    const opening = ReaderSettings();
    await pump(t, settings: opening);
    await t.tap(find.text('Width'));
    await pump(t, settings: opening); // route rebuild re-passes the snapshot
    await t.tap(find.text('RTL'));
    expect(changed?.readingDirection, 'rtl');
    expect(changed?.pageFit, 'fitWidth');
  });

  testWidgets('legacy paper theme selects the Paper swatch', (t) async {
    await pump(t, settings: const ReaderSettings(theme: 'paper'));
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  for (final size in const [Size(360, 700), Size(360, 520)]) {
    testWidgets('no overflow at ${size.width}x${size.height}, expanded', (
      t,
    ) async {
      await pump(
        t,
        size: size,
        settings: const ReaderSettings(zoomMode: 'panels'),
      );
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('More reader settings'));
      await t.tap(find.text('More reader settings'));
      await t.pump();
      expect(t.takeException(), isNull);
    });
  }
}
