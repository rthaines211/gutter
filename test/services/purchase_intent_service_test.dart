import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/app.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/services/pro_store.dart';
import 'package:comic_reader_app/services/purchase_intent_service.dart';
import 'package:comic_reader_app/widgets/pro_sheet.dart';

import '../providers/pro_provider_test.dart' show FakeProStore, purchase;

const channel = MethodChannel('app.comic_reader/purchase_intent');

/// The Apple Account already owns Pro: Restore delivers it.
class OwnedProStore extends FakeProStore {
  @override
  Future<void> restore() async {
    await super.restore();
    controller.add([purchase(PurchaseStatus.restored)]);
  }
}

class FailingProStore extends FakeProStore {
  @override
  Future<void> buy(ProductDetails p) async {
    await super.buy(p);
    throw PlatformException(code: 'storekit_error');
  }
}

Map<String, Object> intent({String product = proProductId, bool owned = false}) =>
    {'product': product, 'owned': owned};

/// Delivers a native → Dart call, as PurchaseIntentBridge.swift would.
Future<void> fromNative(Map<String, Object> args) =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('intent', args)),
      (_) {},
    );

/// Launches the app shell with the service started. [waiting] is the intent
/// that launched the app (native held it until `start`).
Future<ProviderContainer> launch(
  WidgetTester t,
  FakeProStore store, {
  Map<String, Object>? waiting,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final container = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
    proStoreProvider.overrideWithValue(store),
  ]);
  addTearDown(container.dispose);
  container.read(proProvider); // as main.dart does
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel, (call) async => call.method == 'start' ? waiting : null);
  addTearDown(() =>
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  await t.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      navigatorKey: navigatorKey,
      home: const Scaffold(body: Text('home')),
    ),
  ));
  unawaited(PurchaseIntentService(container).start());
  await t.pumpAndSettle();
  return container;
}

void main() {
  setUp(() => isStore = true);
  tearDown(() => isStore = false);

  testWidgets('cold launch: the waiting intent buys, unlocks and closes the paywall',
      (t) async {
    final store = FakeProStore();
    final c = await launch(t, store, waiting: intent());
    expect(store.buys, 1);
    expect(find.byType(ProSheet), findsOneWidget);

    store.controller.add([purchase(PurchaseStatus.purchased, pending: true)]);
    await t.pumpAndSettle();
    expect(c.read(proProvider), isTrue);
    expect(store.completed, hasLength(1));
    expect(find.byType(ProSheet), findsNothing);
  });

  testWidgets('while running: an intent buys, over whatever is on screen', (t) async {
    final store = FakeProStore();
    await launch(t, store);
    expect(find.byType(ProSheet), findsNothing);
    unawaited(navigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('reader')))));
    await t.pumpAndSettle();

    await fromNative(intent());
    await t.pumpAndSettle();
    expect(store.buys, 1);
    expect(find.byType(ProSheet), findsOneWidget);

    store.controller.add([purchase(PurchaseStatus.purchased)]);
    await t.pumpAndSettle();
    expect(find.byType(ProSheet), findsNothing);
    expect(find.text('reader'), findsOneWidget);
  });

  testWidgets('already Pro: says so, and buys nothing', (t) async {
    final store = FakeProStore();
    await launch(t, store, waiting: intent(owned: true), prefs: {'pro_unlocked': true});
    expect(find.text(alreadyPro), findsOneWidget);
    expect(find.text('Unlocked'), findsOneWidget);
    expect(store.buys, 0);
    expect(store.restores, 0);
  });

  testWidgets('bought before, not unlocked here: restores instead of buying', (t) async {
    final store = OwnedProStore();
    final c = await launch(t, store, waiting: intent(owned: true));
    expect(c.read(proProvider), isTrue);
    expect(store.restores, 1);
    expect(store.buys, 0);
    expect(find.text(alreadyPro), findsOneWidget);
  });

  testWidgets('bought before, but the restore brings nothing: points at Restore',
      (t) async {
    final store = FakeProStore();
    await launch(t, store, waiting: intent(owned: true));
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text(ownedNotRestored), findsOneWidget);
    expect(store.buys, 0);
  });

  testWidgets('cancelled, then started again: buys again on the same paywall', (t) async {
    final store = FakeProStore();
    final c = await launch(t, store, waiting: intent());
    store.controller.add([purchase(PurchaseStatus.canceled)]);
    await t.pumpAndSettle();
    expect(c.read(proProvider), isFalse);

    await fromNative(intent());
    await t.pumpAndSettle();
    expect(store.buys, 2);
    expect(find.byType(ProSheet), findsOneWidget);
  });

  testWidgets('a purchase that fails to start leaves the paywall up', (t) async {
    final store = FailingProStore();
    await launch(t, store, waiting: intent());
    expect(store.buys, 1);
    expect(find.byType(ProSheet), findsOneWidget);
    expect(find.textContaining(r'$12.99'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('another product is ignored', (t) async {
    final store = FakeProStore();
    await launch(t, store, waiting: intent(product: 'com.example.other'));
    expect(store.buys, 0);
    expect(find.byType(ProSheet), findsNothing);
  });
}
