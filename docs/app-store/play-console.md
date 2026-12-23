# Google Play setup

What the Android build expects in Play Console. Keep it true to the build.
Ryan fills in and submits every form himself: they are declarations in his
name.

## App

- Package name: `com.ryanhaines.gutter` (same as the iOS store bundle id).
  Play never lets you change it after the first upload.
- App name: SpinRack (it was Gutter until 1.0.9; package, product id and
  storage keys keep the old name). App, not game. Free. Category: Comics.
- Listing text and graphics: `fastlane/metadata/android/en-US/`. The text
  promises panel by panel only with an LCS server: Android has no panel
  finder on the device.
- Contact email: the ryan@ address on getgutter.app. Website:
  `https://getgutter.app`.
- Privacy policy: `https://getgutter.app/privacy` (also in the app: More →
  Privacy).

## Pro product

- Monetize → Products → One-time products → Create (not a subscription).
- Product ID: `com.ryanhaines.gutter.pro`, exactly the iOS id
  (`proProductId` in `lib/services/pro_store.dart`).
- Name "SpinRack Pro", description "Downloads, spread zoom, page curl, more
  servers and stats."; price to match the App Store ($12.99); activate it.
- It is non-consumable in practice: the app never consumes it. `ProNotifier`
  acknowledges it (`completePurchase`) on delivery and calls
  `restorePurchases` at every launch on Android, because Play does not
  re-deliver purchases at launch like StoreKit and refunds purchases left
  unacknowledged for 3 days.
- Play lets people pay later (cash, slow card). `restorePurchases` marks such
  a purchase as restored; `withPlayPending` puts it back to pending so it
  doesn't unlock Pro before it is paid.
- Products load only for builds installed from Play (any testing track) and
  signed with the upload key; a sideloaded APK shows "Unavailable" on the Pro
  sheet. License testers (Manage account → Play apps settings → Monetization
  settings → License testing) buy without being charged; Ryan's own account
  is one already.

## Signing

- The upload key is `~/gutter-upload.jks` (alias `upload`). Its password is
  only in `android/key.properties` (untracked; `*.jks` and `key.properties`
  are gitignored in `android/`). Back up both files: with Play App Signing a
  lost upload key can be reset by Google, but only through support.
- `android/app/build.gradle.kts` signs release builds with that key when
  `key.properties` exists, and with the debug key when it does not.
- Build the upload with `flutter build appbundle --release` (no FLAVOR define: store is the default); the file is
  `build/app/outputs/bundle/release/app-release.aab`. Enrol in Play App
  Signing at the first upload.
- A git worktree has no `key.properties` (gitignored): copy it in from the
  main checkout, or the bundle is debug-signed and Play rejects it.
- Check the signer: `keytool -printcert -jarfile <aab>` must show the
  `upload` key's SHA-256. macOS has no system Java; set
  `JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home`.

## Play requirements (checked 2026-12-23 on Google's help pages)

- **Closed test**: personal accounts created after 13 Nov 2023 need at least
  12 testers opted in for 14 days in a row before they can apply for
  production. Someone who leaves stops counting. Internal testing doesn't
  count, and a person in the internal test can't get the closed one until
  they leave it. The application asks how testers were found, what they did,
  and what changed because of them.
  (support.google.com/googleplay/android-developer/answer/14151465)
- **Phone check**: a new personal account must prove it has a real Android
  phone (Android 10+, not rooted) by scanning a code with the Play Console
  app. An emulator doesn't pass. (…/answer/14316361)
- **What the public sees**: a personal account shows the legal name, country
  and developer email, and the **full legal address once the app sells
  anything**, which Pro does. (…/answer/13628312)
- **Organization account**: no 12-tester test, but needs a D-U-N-S number
  (free, up to 30 days) for a registered business. (same page)
- **Fee**: US$25 once; no prepaid cards. (…/answer/6112435)
- **Google's share** of a sale, first $1M a year: 10% plus 5% for Google's
  billing. (…/answer/16954621)
- **Target API**: 36 (Flutter's default) is what Play asks for since
  2026-08-31. **Don't raise it to 37 without work**: Android 17 then blocks
  home-network servers until the app asks for `ACCESS_LOCAL_NETWORK` at
  runtime. At 36 access is granted automatically.
  (developer.android.com/privacy-and-security/local-network-permission)
- **Billing**: `in_app_purchase_android` 0.5.0 bundles Play Billing 8.0.0,
  accepted until 2027-08-31.
- 16 KB pages: every `.so` in the bundle needs LOAD alignment of 16 KB or
  more (checked on the November build: NDK 28, AGP 8.11).
- Merged release manifest permissions (November build): INTERNET,
  ACCESS_NETWORK_STATE, WAKE_LOCK, RECEIVE_BOOT_COMPLETED and
  FOREGROUND_SERVICE (WorkManager / background_downloader), BILLING. No
  runtime permissions and no typed `FOREGROUND_SERVICE_*` permission, so
  there is no foreground-service declaration to file. If Play Console asks
  anyway: downloads the user starts (data sync). Importing comics uses the
  system file picker and needs no permission.

## App content answers (draft)

Suggested answers, from the code and `PRIVACY.md`. Read each question as Play
words it on the day; the wording changes.

| Section | Answer |
|---|---|
| Privacy policy | `https://getgutter.app/privacy` |
| Ads | No |
| Sign-in details | "Some features need the user's own comic server." Give the demo Komga login from App Store Connect's review notes (never commit it), plus: "No login needed to try it: tap Try a sample comic on the first screen." |
| Target audience | 18 and over only, with the "restrict minors" box left unticked. The people it's for run their own servers, the app can't filter what their files hold, and any younger group can bring in the Families rules. |
| Data safety | See below |
| Content rating | See below |
| Government app, financial features, health, news | No to each |
| Advertising ID | No |

### Data safety

- **Does the app collect or share any of the listed data? No.**
- Why: Play calls it collection when data leaves the device to the developer
  or someone else. SpinRack sends the login, reading progress and reading
  sessions only to the server the person typed in, which is theirs and which
  the developer can't see. Google's own example of data that needn't be
  declared is an upload to the user's own Drive or Dropbox. Card details for
  Pro go to Google Play, which needn't be declared either. There is no
  analytics or crash reporting.
- This is a reading of Google's rule, not a rule about self-hosted servers:
  Google has none. If a reviewer disagrees, declare User IDs and App
  activity as collected, not shared, optional, for app functionality; answer
  **No** to "encrypted in transit" (home servers often use plain http).
- It stays true only while nothing calls home. The free classics shelf
  (`freeShelfAvailable`) fetches a list from getgutter.app: turning it on for
  Android means checking this answer and `PRIVACY.md` again.

### Content rating (IARC questionnaire)

- Category: the one for all other apps (not game, not social).
- Violence, fear, sexual content, language, drugs, gambling: No. The app
  ships one sample comic, Pepper&Carrot #1, which is family-friendly.
- Do people interact or share content with each other? No.
- Does it share the person's location? No.
- Can people buy digital goods? Yes (SpinRack Pro).
- Is it a web browser or search engine? No.
- If it asks about content that isn't in the download: Yes, people open
  comics from their own files and servers, and SpinRack supplies none.
  Apple's questions came out at 13+ in most countries.

## Store pictures

Done: `images/icon.png` (512) and `images/featureGraphic.png` (1024×500),
both made by `tools/make_play_graphics.py`.

Still needed: 4 phone and 4 tablet screenshots, taken on the Android build
(no iPhone or iPad frames, no captions on the tablet ones).

- Play refuses a picture whose long side is over twice its short side, so a
  normal 1080×2400 phone capture fails. Set the emulator to 1080×1920 first
  (`adb shell wm size 1080x1920`), tablet 1440×2560 or 2560×1440.
- JPEG or 24-bit PNG with no transparency; `screencap` PNGs have it, so
  convert to JPEG.
- Public-domain or CC BY comics only: the demo Komga.

| # | Phone | Tablet |
|---|---|---|
| 1 | A page in the reader, no controls | Read tab |
| 2 | Library grid | Library with a series open beside it |
| 3 | Read tab, mid-way through a few comics | A two-page spread |
| 4 | Downloads, with a finished download | Reader with the Aa menu open |

