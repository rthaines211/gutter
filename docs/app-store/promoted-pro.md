# Promoted Pro (SpinRack Pro on the App Store page)

Apple shows a promoted in-app purchase on the product page and in search. It
needs an approved image, the promotion turned on in App Store Connect, and an
app version that handles `PurchaseIntent` (from 1.1.1). Without that version
Apple doesn't show it.

Sources:
[Promote in-app purchases](https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/promote-in-app-purchases),
[Supporting promoted purchases](https://developer.apple.com/documentation/storekit/supporting-promoted-in-app-purchases-in-your-app),
[Promotional image](https://developer.apple.com/app-store/promoting-in-app-purchases/).

## Test on a device

Install a store build (`make store-ipad`, or TestFlight), then open this link
on the device from Notes or Messages:

`itms-services://?action=purchaseIntent&bundleId=com.ryanhaines.gutter&productIdentifier=com.ryanhaines.gutter.pro`

1. App closed (swiped away): it opens, the paywall comes up and Apple's
   purchase sheet over it. Buying unlocks Pro and closes the paywall.
2. App in the background: the same. A developer reported in Jan 2026 that on
   iOS 26 this case waits for the next cold launch
   ([thread](https://developer.apple.com/forums/thread/812775), Apple feedback
   FB21767675, no fix stated there), so check it.
3. Pro already unlocked: the paywall says "You already have SpinRack Pro."
4. Pro bought, app deleted and reinstalled: the same message, and Pro is on.
5. Cancel Apple's sheet: the paywall stays, and its button still works.

## Turn it on

1. App Store Connect > SpinRack > Monetization > In-App Purchases > SpinRack
   Pro > Image: upload the 1024 x 1024 image and submit it. App Review has to
   approve it.
2. When 1.1.1 is live: the same page > Promote on the App Store > show to all
   App Store users > tick Promoted > Save. Allow up to 24 hours.
