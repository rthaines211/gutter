import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:comic_reader_app/config/flavor.dart';
import 'package:comic_reader_app/config/platform.dart';
import 'package:comic_reader_app/providers/pro_provider.dart';
import 'package:comic_reader_app/providers/providers.dart';
import 'package:comic_reader_app/services/pro_store.dart';

class FakeProStore implements ProStore {
  final controller = StreamController<List<PurchaseDetails>>.broadcast();
  final completed = <PurchaseDetails>[];
  int restores = 0, buys = 0;

  @override
  Stream<List<PurchaseDetails>> get purchases => controller.stream;
  @override
  Future<ProductDetails?> product() async => ProductDetails(
      id: proProductId, title: 'Gutter Pro', description: 'Pro',
      price: r'$12.99', rawPrice: 12.99, currencyCode: 'USD');
  @override
  Future<void> buy(ProductDetails p) async => buys++;
  @override
  Future<void> restore() async => restores++;
  @override
  Future<void> complete(PurchaseDetails p) async => completed.add(p);
}

PurchaseDetails purchase(PurchaseStatus status, {bool pending = false}) =>
    PurchaseDetails(
      productID: proProductId,
      verificationData: PurchaseVerificationData(
          localVerificationData: '', serverVerificationData: '', source: 'app_store'),
      transactionDate: null,
      status: status,
    )..pendingCompletePurchase = pending;

Future<(ProviderContainer, FakeProStore)> container([Map<String, Object> prefs = const {}]) async {
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final store = FakeProStore();
  final c = ProviderContainer(overrides: [
    sharedPrefsProvider.overrideWithValue(p),
    proStoreProvider.overrideWithValue(store),
  ]);
  addTearDown(c.dispose);
  return (c, store);
}

void main() {
  tearDown(() => isStore = false);

  test('personal build is always Pro', () async {
    final (c, _) = await container();
    expect(c.read(proProvider), isTrue);
  });

  group('store', () {
    setUp(() => isStore = true);

    test('starts locked, unlocks on purchase and remembers it', () async {
      final (c, store) = await container();
      expect(c.read(proProvider), isFalse);
      store.controller.add([purchase(PurchaseStatus.purchased, pending: true)]);
      await pumpEventQueue();
      expect(c.read(proProvider), isTrue);
      expect(store.completed, hasLength(1), reason: 'StoreKit re-delivers uncompleted purchases');
      expect(c.read(sharedPrefsProvider).getBool('pro_unlocked'), isTrue);
    });

    test('a restored purchase unlocks', () async {
      final (c, store) = await container();
      c.read(proProvider);
      await c.read(proProvider.notifier).restore();
      expect(store.restores, 1);
      store.controller.add([purchase(PurchaseStatus.restored)]);
      await pumpEventQueue();
      expect(c.read(proProvider), isTrue);
    });

    test('errors and cancels are completed but do not unlock', () async {
      final (c, store) = await container();
      c.read(proProvider);
      store.controller.add([purchase(PurchaseStatus.canceled, pending: true)]);
      await pumpEventQueue();
      expect(c.read(proProvider), isFalse);
      expect(store.completed, hasLength(1));
    });

    test('a cached unlock survives a relaunch with no store events', () async {
      final (c, _) = await container({'pro_unlocked': true});
      expect(c.read(proProvider), isTrue);
    });

    test('iOS: no restore at launch (StoreKit re-delivers on its own)', () async {
      final (c, store) = await container();
      c.read(proProvider);
      await pumpEventQueue();
      expect(store.restores, 0);
    });

    test('Android: asks Play for owned purchases at launch, and acknowledges them', () async {
      isAndroid = true;
      addTearDown(() => isAndroid = false);
      final (c, store) = await container({'pro_unlocked': true});
      c.read(proProvider);
      await pumpEventQueue();
      expect(store.restores, 1);
      store.controller.add([purchase(PurchaseStatus.restored, pending: true)]);
      await pumpEventQueue();
      expect(store.completed, hasLength(1), reason: 'Play refunds unacknowledged purchases');
    });

    test('a pending purchase is not acknowledged or unlocked until it goes through', () async {
      final (c, store) = await container();
      c.read(proProvider);
      store.controller.add([purchase(PurchaseStatus.pending, pending: true)]);
      await pumpEventQueue();
      expect(c.read(proProvider), isFalse);
      expect(store.completed, isEmpty, reason: 'Play rejects acknowledging a pending purchase');
      store.controller.add([purchase(PurchaseStatus.purchased, pending: true)]);
      await pumpEventQueue();
      expect(c.read(proProvider), isTrue);
      expect(store.completed, hasLength(1));
    });

    test('a Play restore of an unpaid purchase stays pending', () {
      // What restorePurchases hands over: every purchase marked restored.
      PurchaseDetails restored(PurchaseStateWrapper state) =>
          GooglePlayPurchaseDetails.fromPurchase(PurchaseWrapper(
            orderId: 'o', packageName: 'p', purchaseTime: 0,
            purchaseToken: 't', signature: '', products: const [proProductId],
            isAutoRenewing: false, originalJson: '{}',
            isAcknowledged: false, purchaseState: state,
          )).single..status = PurchaseStatus.restored;
      expect(withPlayPending(restored(PurchaseStateWrapper.pending)).status,
          PurchaseStatus.pending);
      expect(withPlayPending(restored(PurchaseStateWrapper.purchased)).status,
          PurchaseStatus.restored);
      expect(withPlayPending(purchase(PurchaseStatus.restored)).status,
          PurchaseStatus.restored);
    });

    test('buy asks the store for the Pro product', () async {
      final (c, store) = await container();
      await c.read(proProvider.notifier).buy();
      expect(store.buys, 1);
    });
  });

  group('guided zoom trial', () {
    Future<SharedPreferences> prefs([Map<String, Object> v = const {}]) async {
      SharedPreferences.setMockInitialValues(v);
      return SharedPreferences.getInstance();
    }

    test('covers the first three issues, then no more', () async {
      final p = await prefs();
      expect(zoomTrialCovers(p, 'a'), isTrue);
      expect(zoomTrialCovers(p, 'b'), isTrue);
      expect(zoomTrialCovers(p, 'a'), isTrue); // no second slot
      expect(isLastZoomTrialIssue(p, 'b'), isFalse);
      expect(zoomTrialCovers(p, 'c'), isTrue);
      expect(isLastZoomTrialIssue(p, 'c'), isTrue);
      expect(zoomTrialCovers(p, 'd'), isFalse);
      expect(zoomTrialComics(p), ['a', 'b', 'c']);
      expect(inZoomTrial(p, 'b'), isTrue);
      expect(inZoomTrial(p, 'd'), isFalse);
      expect(zoomTrialNote(p, 'b'), contains('(2 of 3)'));
    });

    test("1.0.6's one free issue counts as the first", () async {
      final p = await prefs({'zoom_trial_comic': 'old'});
      expect(inZoomTrial(p, 'old'), isTrue);
      expect(claimZoomTrial(p, 'x'), isFalse);
      expect(zoomTrialCovers(p, 'x'), isTrue);
      expect(zoomTrialComics(p), ['old', 'x']);
    });

    test('claim only starts the trial; inZoomTrial claims nothing', () async {
      final p = await prefs();
      expect(inZoomTrial(p, 'a'), isFalse);
      expect(zoomTrialComics(p), isEmpty);
      expect(claimZoomTrial(p, 'a'), isTrue);
      expect(claimZoomTrial(p, 'b'), isFalse);
      expect(zoomTrialComics(p), ['a']);
    });
  });

  group('free downloads', () {
    Future<SharedPreferences> prefs() async {
      SharedPreferences.setMockInitialValues({});
      return SharedPreferences.getInstance();
    }

    test('three free, the third is the last, then over', () async {
      final p = await prefs();
      expect(freeDownloadsLeft(p), 3);
      expect(useFreeDownloads(p, ['s/1']), FreeDownload.allowed);
      expect(freeDownloadsLeft(p), 2);
      expect(useFreeDownloads(p, ['s/1']), FreeDownload.allowed); // a retry
      expect(freeDownloadsLeft(p), 2);
      expect(useFreeDownloads(p, ['s/2']), FreeDownload.allowed);
      expect(useFreeDownloads(p, ['s/3']), FreeDownload.last);
      expect(freeDownloadsLeft(p), 0);
      expect(useFreeDownloads(p, ['s/4']), FreeDownload.over);
      expect(useFreeDownloads(p, ['s/2']), FreeDownload.allowed);
    });

    test('a batch bigger than what is left uses none', () async {
      final p = await prefs();
      useFreeDownloads(p, ['s/1']);
      expect(useFreeDownloads(p, ['s/2', 's/3', 's/4']), FreeDownload.over);
      expect(freeDownloadsLeft(p), 2);
      expect(useFreeDownloads(p, ['s/1', 's/2', 's/3']), FreeDownload.last);
    });
  });

  group('curl trial', () {
    test('first issue is covered and claimed; a second is not', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      expect(inCurlTrial(p, 'a'), isFalse);
      expect(curlTrialCovers(p, 'a'), isTrue);
      expect(p.getStringList(curlTrialKey), ['a']);
      expect(curlTrialCovers(p, 'a'), isTrue);
      expect(curlTrialCovers(p, 'b'), isFalse);
      expect(isLastCurlTrialIssue(p, 'a'), isTrue);
    });
    test('independent of the zoom trial', () async {
      SharedPreferences.setMockInitialValues({zoomTrialKey: ['x', 'y', 'z']});
      final p = await SharedPreferences.getInstance();
      expect(curlTrialCovers(p, 'a'), isTrue);
    });
    test('offer is taken once', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      expect(takeCurlTrialOffer(p), isTrue);
      expect(takeCurlTrialOffer(p), isFalse);
    });
    test('one offer per exit: zoom first, then curl', () async {
      SharedPreferences.setMockInitialValues({
        zoomTrialKey: ['x', 'y', 'c'],
        curlTrialKey: ['c'],
      });
      final p = await SharedPreferences.getInstance();
      expect(trialExitOffer(p, 'c', zoomOn: true, curlOn: true), zoomTrialLast);
      expect(p.getBool('curl_trial_offer_shown'), isNull);
      // The curl offer waits for a later exit.
      expect(trialExitOffer(p, 'c', zoomOn: true, curlOn: true), curlTrialLast);
      expect(trialExitOffer(p, 'c', zoomOn: true, curlOn: true), isNull);
    });
    test('curl off or not the free issue: no curl offer', () async {
      SharedPreferences.setMockInitialValues({curlTrialKey: ['c']});
      final p = await SharedPreferences.getInstance();
      expect(trialExitOffer(p, 'c', zoomOn: false, curlOn: false), isNull);
      expect(trialExitOffer(p, 'd', zoomOn: false, curlOn: true), isNull);
      expect(p.getBool('curl_trial_offer_shown'), isNull);
    });
  });
}
