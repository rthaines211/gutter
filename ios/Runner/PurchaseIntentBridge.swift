import Flutter
import StoreKit

/// Purchases started on the App Store (channel `app.comic_reader/purchase_intent`):
/// tapping promoted Pro on the product page opens the app and sends a
/// `PurchaseIntent`. The purchase itself is made in Dart, through the paywall
/// (lib/services/purchase_intent_service.dart), so there is one purchase path.
/// Never add `paymentQueue(_:shouldAddStorePayment:for:)` too: Apple allows
/// only one of the two.
///
/// An intent is {product, owned}; `owned` = this Apple Account already bought it.
/// Dart → native: `start` (Dart is listening now; returns the intent that
/// arrived before that, a cold launch, or nil).
/// Native → Dart: `intent`.
final class PurchaseIntentBridge {
  private let channel: FlutterMethodChannel
  private var dartListening = false
  private var waiting: [String: Any]?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "app.comic_reader/purchase_intent", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "start" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.dartListening = true
      result(self?.waiting)
      self?.waiting = nil
    }
    // Runs for the life of the app, like the bridge.
    Task { @MainActor [weak self] in
      for await intent in PurchaseIntent.intents {
        let owned = await PurchaseIntentBridge.owns(intent.id)
        self?.deliver(["product": intent.id, "owned": owned])
      }
    }
  }

  private func deliver(_ intent: [String: Any]) {
    if dartListening {
      channel.invokeMethod("intent", arguments: intent)
    } else {
      waiting = intent
    }
  }

  private static func owns(_ productID: String) async -> Bool {
    for await entitlement in Transaction.currentEntitlements {
      if case .verified(let transaction) = entitlement, transaction.productID == productID {
        return true
      }
    }
    return false
  }
}
