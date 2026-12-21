import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/services/pro_feedback.dart';
import 'package:comic_reader_app/widgets/guided_zoom_preview.dart';
import 'package:comic_reader_app/widgets/pro_sheet.dart';

import '../providers/pro_provider_test.dart' show FakeProStore, purchase;

Future<FakeProStore> pumpHost(WidgetTester t, void Function(BuildContext, WidgetRef) onTap) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = FakeProStore();
  await t.pumpWidget(ProviderScope(
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      proStoreProvider.overrideWithValue(store),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
              onPressed: () => onTap(context, ref), child: const Text('go')),
        ),
      ),
    ),
  ));
  return store;
}

void main() {
  tearDown(() => isStore = false);

  testWidgets('store: sheet shows the price, Restore works, and it closes on unlock',
      (t) async {
    isStore = true;
    final store = await pumpHost(t, (c, _) => showProSheet(c, reason: 'Downloads are part of Pro.'));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('Downloads are part of Pro.'), findsOneWidget);
    expect(find.textContaining(r'$12.99'), findsOneWidget);
    await t.ensureVisible(find.text('Restore Purchases'));
    await t.tap(find.text('Restore Purchases'));
    await t.pump();
    expect(store.restores, 1);
    store.controller.add([purchase(PurchaseStatus.restored)]);
    await t.pumpAndSettle();
    expect(find.text('Restore Purchases'), findsNothing);
    await t.pump(const Duration(seconds: 6)); // let the restore check finish
    expect(find.text('No purchase to restore.'), findsNothing);
  });

  testWidgets('requirePro: personal build passes without a sheet', (t) async {
    bool? result;
    await pumpHost(t, (c, ref) => result = requirePro(c, ref, reason: 'x'));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(result, isTrue);
    expect(find.text('Restore Purchases'), findsNothing);
  });

  testWidgets('requirePro: locked store build opens the sheet', (t) async {
    isStore = true;
    bool? result;
    await pumpHost(t, (c, ref) => result = requirePro(c, ref, reason: 'x'));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(result, isFalse);
    expect(find.text('Restore Purchases'), findsOneWidget);
  });

  testWidgets('already unlocked: the sheet says so instead of selling', (t) async {
    await pumpHost(t, (c, _) => showProSheet(c));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('Unlocked'), findsOneWidget);
    expect(find.textContaining('Unlock for'), findsNothing);
  });

  testWidgets('store: Restore with nothing to restore says so', (t) async {
    isStore = true;
    await pumpHost(t, (c, _) => showProSheet(c));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Restore Purchases'));
    await t.tap(find.text('Restore Purchases'));
    await t.pump(const Duration(seconds: 6));
    expect(find.text('No purchase to restore.'), findsOneWidget);
  });

  testWidgets('the sheet shows guided zoom as a picture', (t) async {
    isStore = true;
    await pumpHost(t, (c, _) => showProSheet(c));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.byType(GuidedZoomPreview), findsOneWidget);
    await t.pump(const Duration(seconds: 2)); // steps to the next panel
    expect(t.takeException(), isNull);
  });

  group('Pro feedback link', () {
    const channel = MethodChannel('app.comic_reader/open_url');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const label = 'What would make Pro worth it?';
    setUp(() => isStore = true);
    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      isAndroid = false;
    });

    test('the mail link has the address and an encoded subject', () {
      expect(proFeedbackMailto,
          'mailto:ryan@getgutter.app?subject=What%20would%20make%20SpinRack%20Pro%20worth%20it%3F');
    });

    testWidgets('opens a mail to the support address', (t) async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        return true;
      });
      await pumpHost(t, (c, _) => showProSheet(c));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text(label));
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(calls.single.method, 'open');
      expect(calls.single.arguments, proFeedbackMailto);
      expect(find.textContaining('No mail app'), findsNothing);
    });

    testWidgets('with no mail app, says the address', (t) async {
      messenger.setMockMethodCallHandler(channel, (c) async => false);
      await pumpHost(t, (c, _) => showProSheet(c));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text(label));
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(
          find.text('No mail app is set up. You can write to ryan@getgutter.app.'),
          findsOneWidget);
    });

    testWidgets('not shown once Pro is unlocked', (t) async {
      isStore = false; // personal = always Pro
      await pumpHost(t, (c, _) => showProSheet(c));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      expect(find.text('Unlocked'), findsOneWidget);
      expect(find.text(label), findsNothing);
    });

    testWidgets('not shown on Android (no open_url channel)', (t) async {
      isAndroid = true;
      await pumpHost(t, (c, _) => showProSheet(c));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      expect(find.text('Restore Purchases'), findsOneWidget);
      expect(find.text(label), findsNothing);
    });
  });

  group('free downloads', () {
    setUp(() => isStore = true);

    Future<void> download(WidgetTester t, WidgetRef ref, BuildContext c,
        List<bool> results, String key) async {
      results.add(requireProDownloads(c, ref, [key]));
    }

    testWidgets('two say how many are left, the third opens the sheet after it',
        (t) async {
      final results = <bool>[];
      var n = 0;
      await pumpHost(t, (c, ref) => download(t, ref, c, results, 's/${++n}'));
      await t.tap(find.text('go'));
      await t.pump();
      expect(find.text('Downloading. 2 free downloads left.'), findsOneWidget);
      await t.tap(find.text('go'));
      await t.pump();
      expect(find.text('Downloading. 1 free download left.'), findsOneWidget);
      expect(find.text('Downloading. 2 free downloads left.'), findsNothing);
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      expect(results, [true, true, true]);
      expect(find.textContaining('last free download'), findsOneWidget);
      expect(find.text('Restore Purchases'), findsOneWidget);
    });

    testWidgets('none left: the sheet instead, and no download', (t) async {
      final results = <bool>[];
      await pumpHost(t, (c, ref) {
        final prefs = ref.read(sharedPrefsProvider);
        prefs.setStringList(freeDownloadsKey, ['s/1', 's/2', 's/3']);
        download(t, ref, c, results, 's/4');
      });
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      expect(results, [false]);
      expect(find.text(freeDownloadsUsed), findsOneWidget);
    });

    for (final (used, left) in [
      (<String>[], '3 free downloads'),
      (['s/a', 's/b'], '1 free download'),
    ]) {
      testWidgets('a series bigger than the $left left says why, and uses none',
          (t) async {
        bool? result;
        late SharedPreferences prefs;
        await pumpHost(t, (c, ref) {
          prefs = ref.read(sharedPrefsProvider);
          prefs.setStringList(freeDownloadsKey, used);
          result = requireProDownloads(
              c, ref, [for (var i = 1; i <= 24; i++) 's/$i']);
        });
        await t.tap(find.text('go'));
        await t.pumpAndSettle();
        expect(result, isFalse);
        expect(
            find.text('This download has 24 issues, and you have $left left. '
                'Get Pro to download them all, or download issues one at a '
                'time from the list.'),
            findsOneWidget);
        expect(prefs.getStringList(freeDownloadsKey), used);
      });
    }

    testWidgets('Pro downloads without counting', (t) async {
      final results = <bool>[];
      await pumpHost(t, (c, ref) {
        ref.read(sharedPrefsProvider).setBool('pro_unlocked', true);
        ref.invalidate(proProvider);
        download(t, ref, c, results, 's/1');
      });
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      expect(results, [true]);
      expect(find.textContaining('free download'), findsNothing);
      expect(find.text('Restore Purchases'), findsNothing);
    });
  });
}
