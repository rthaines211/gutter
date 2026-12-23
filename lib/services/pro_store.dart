import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart'
    show PurchaseStateWrapper;
import 'package:in_app_purchase_android/in_app_purchase_android.dart'
    show GooglePlayPurchaseDetails;

/// The one-time Pro unlock (non-consumable, $12.99 in App Store Connect).
const proProductId = 'com.ryanhaines.gutter.pro';

/// StoreKit, narrowed to what Pro needs, so tests can fake it.
abstract class ProStore {
  Stream<List<PurchaseDetails>> get purchases;
  Future<ProductDetails?> product();
  Future<void> buy(ProductDetails product);
  Future<void> restore();
  Future<void> complete(PurchaseDetails purchase);
}

/// `restorePurchases` on Play marks everything it finds as restored, a
/// purchase still waiting for payment (cash, slow card) included. The app
/// restores at every Android launch, so without this an unpaid purchase
/// would unlock Pro. StoreKit purchases pass through unchanged.
@visibleForTesting
PurchaseDetails withPlayPending(PurchaseDetails p) {
  if (p is GooglePlayPurchaseDetails &&
      p.billingClientPurchase.purchaseState == PurchaseStateWrapper.pending) {
    p.status = PurchaseStatus.pending;
  }
  return p;
}

class InAppPurchaseProStore implements ProStore {
  InAppPurchase get _iap => InAppPurchase.instance;

  @override
  Stream<List<PurchaseDetails>> get purchases =>
      _iap.purchaseStream.map((list) => list.map(withPlayPending).toList());

  @override
  Future<ProductDetails?> product() async {
    if (!await _iap.isAvailable()) return null;
    final res = await _iap.queryProductDetails({proProductId});
    return res.productDetails.firstOrNull;
  }

  @override
  Future<void> buy(ProductDetails product) =>
      _iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: product));

  @override
  Future<void> restore() => _iap.restorePurchases();

  @override
  Future<void> complete(PurchaseDetails purchase) => _iap.completePurchase(purchase);
}
