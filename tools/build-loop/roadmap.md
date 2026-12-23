# Build loop roadmap

Naming (Ryan, Dec 16 2026): the Mac app is **LCS: Local Comic Server** ("LCS" in menus and the menu bar); the iOS app is SpinRack. Mac work says LCS in every user-visible string, doc and PR title, and "SpinRack on your iPad" only where it means the iPad app. Bundle ids, IAP ids, keychain services, channels and data folders keep their old names.

## 1. server-admin-api
repo: gutter-server
requires: rthaines211/gutter-server#15, rthaines211/gutter-server#16
done when: the admin actions, event stream, logs and the remaining server rows are served as JSON by one merged PR
JSON endpoints for the admin actions, keeping the mutual-exclusion guards; an SSE event stream for scan, match, organize and writeback; logs and activity as JSON. Also the spec's remaining server rows, each where it fits best: page manifest, thumbnails, device registry, issue search.

## 2. rebrand
repo: gutter
done when: the spec's phase 0 rebrand is merged in one PR
Spec phase 0.

## 3. macos-target
repo: gutter
done when: a `macos/` Flutter target builds and runs, hosting the bundled Go helper, in one merged PR
A `macos/` Flutter target; the Swift runner hosts the server supervisor, folder bookmarks and the menu bar item; the Go helper is bundled (gutter-server's helper build supports it). This replaces `gutter-server/macapp`.

## 4. desktop-library
repo: gutter
done when: the desktop library screens work on the Mac in one merged PR
Desktop breakpoint and sidebar, Mac menus and shortcuts, first run, Home, Series, Series detail.

## 5. mac-reader
repo: gutter
done when: the reader works on the Mac with spreads, RTL, scrubber and guided view in one merged PR
Reader on the Mac, with spreads, RTL, scrubber and guided view.

## 6. inbox-server
repo: gutter
done when: Inbox, Server area and Command-K work on the Mac in one merged PR
Inbox for matching, Server area, Command-K.

## 7. ship
repo: gutter
done when: the PR holds the release scripts, the Sparkle setup and a notarized build that passes spctl --assess and launches on this Mac
Developer ID signing, notarization, and Sparkle updates with a signed appcast built by Woodpecker (the Mac spec's decision). Ryan's decision: before this entry starts, he saves a notary profile in the keychain once (`xcrun notarytool store-credentials`) and confirms the Developer ID certificate is installed. The loop then signs, notarizes and staples the build itself, and proves it with `spctl --assess` and a launch on this Mac. The entry is done when the PR holds the release scripts, the Sparkle setup and a notarized build that passes those checks. If the profile or certificate is missing, that's a needs-ryan stop.
The scripts and the Sparkle setup exist (`docs/lcs/shipping.md`); what's left is running them on the Mac with Ryan's certificate, notary login and update key. The feed is written on the Mac by `release.sh`, not by Woodpecker: it runs in Linux containers and would need a copy of the update key.

## 8. retire-macapp
repo: gutter-server
done when: `macapp/` is removed and the README and docs point to the LCS Mac app (gutter's `macos/`) in one merged PR
Remove `macapp/` once the LCS Mac app (gutter's `macos/`) replaces it, with the README and docs pointing to it. Claude's call: retire it rather than keep a server-only app, because the spec has the Mac app's menu bar item and supervisor take over its whole job. Its own entry, so each entry stays one PR in one repo.
