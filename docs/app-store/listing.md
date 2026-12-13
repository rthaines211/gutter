# App Store Listing

Copy for App Store Connect. Only describe what the build actually does;
recheck the copy after any feature change.

## App Information

- **Name:** see `fastlane/metadata/en-US/name.txt` (SpinRack since 1.0.9; Gutter before)
- **Subtitle (30):** see `fastlane/metadata/en-US/subtitle.txt`
- **Bundle ID:** `com.ryanhaines.gutter`
- **Primary category:** Books · **Secondary:** Entertainment
- **Privacy policy URL:** `https://getgutter.app/privacy`
- **Support URL:** `https://getgutter.app/support`
- **Age rating:** 12+ (the app shows whatever the user's own server holds; answer "Infrequent/Mild" for mature themes only if Apple's questionnaire requires a rating for unrestricted user content)
- **Price:** Free, with the in-app purchase below

## In-App Purchase

- **Type:** Non-consumable · **Product ID:** `com.ryanhaines.gutter.pro`
- **Reference name:** Gutter Pro (internal, can stay) · **Price:** $12.99 (tier closest)
- **Display name:** SpinRack Pro (was Gutter Pro until 1.0.9)
- **Description (55):** Downloads, guided zoom, more servers and stats.
- Attach it to the first version you submit; it needs its own review screenshot (the Pro sheet).

## Store copy

The name, subtitle, promotional text, description, keywords, release notes
and URLs live in `fastlane/metadata/en-US/`, and the App Review notes in
`fastlane/metadata/review_information/notes.txt`. Edit them there, not here.
Run the `listing-accuracy` check after any feature change.

## App Privacy

- Data collection: **Data Not Collected** (all categories "No").
- Tracking: No.

## Screenshots

Public-domain or self-owned comics only (e.g. from Digital Comic Museum, loaded
into the demo Komga). Required sets: 13" iPad (2064×2752 or 2752×2064) and
6.9" iPhone (1320×2868). Suggested shots: library grid, series detail,
reader on a spread, guided zoom step, Pro sheet, offline library.
