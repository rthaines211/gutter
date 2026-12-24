# Shipping LCS for other people

How LCS becomes a download, and how installed copies update themselves. Written Dec 23, 2026.

## Where it stands

The app works on Ryan's Macs. These are what it needs before anyone else can install it:

| # | What's missing | State |
|---|---|---|
| 1 | Signed with a Developer ID, hardened runtime, notarized by Apple | Scripts ready, not run yet |
| 2 | Updates itself | Sparkle is wired in; waits for Ryan's update key |
| 3 | A disk image to download | `release.sh` makes it, not run yet |
| 4 | Shows the licenses of its server, the code inside it (unarr is LGPL) and Sparkle | Done: LCS > Licenses |
| 5 | A privacy text that is true for LCS | Done: LCS > Privacy, `PRIVACY.md` |
| 6 | Tried on a Mac that never had it | Not done: see [Try it](#try-it) |
| 7 | A page to download it from | Text in [download-page.md](download-page.md) |

Not blockers, but a stranger would see them: the sidebar and first run show SpinRack's icon, and
a series with no year shows "0" ([issues](../issues.md) 4 and 3). A new look for LCS is being designed
(Dec 23). The one-time steps and the trial don't depend on it; the first public release is better after it.

Build loop entries (`tools/build-loop/roadmap.md`): 1 to 5 are merged. 6 is merged except ⌘K, which
nobody has built; it isn't needed for a download. 7 is this. 8 (`gutter-server/macapp`) is still
there and comes after 7.

## Once only (Ryan)

On the Mac mini, in `~/Projects/gutter`. No session should do these or see what you type.

1. **Developer ID certificate.** Xcode > Settings > Accounts > your team > Manage Certificates >
   **+** > **Developer ID Application**.
2. **Notary login.** Make an app-specific password at account.apple.com, then run this and paste
   the password when it asks:

   ```sh
   xcrun notarytool store-credentials spinrack-notary --team-id N5CXCS4RMU
   ```

   It also asks for your Apple Account email. If it first asks for an API key, press Return.

3. **Update key.** This makes the key and prints its public half:

   ```sh
   macos/Pods/Sparkle/bin/generate_keys
   ```

   Then save a copy of the private half in your password manager and delete the file. Without it,
   a lost Mac means that installed copies can't be updated:

   ```sh
   macos/Pods/Sparkle/bin/generate_keys -x ~/Desktop/lcs-update-key.txt
   ```

The public half goes in `macos/Runner/Info.plist` as `SUPublicEDKey` and is committed. It isn't secret.

## Each release

```sh
make lcs-release-check   # says what's missing
make lcs-release         # tests, builds, signs, notarizes: build/lcs-release/LCS.dmg
make lcs-publish         # asks for the version, then puts it on GitHub for everyone
```

Before: raise the version in `pubspec.yaml` (LCS and SpinRack share it; the number after `+` must
go up) and write `docs/lcs/releases/<version>.md`. People see it in the update window.

`make lcs-trial` makes the same thing from any branch, and `make lcs-publish` refuses it.

If a release is bad, publish a fixed one with a higher build number. Sparkle never goes back to an
older version. Deleting the GitHub release only stops new downloads and takes the feed back to the
release before it.

## Try it

Use a new macOS user account on the Mac mini, so nothing touches the real LCS, its keychain or
port 8081. With the real LCS running, the test also shows what a taken port looks like.

1. Download LCS.dmg with a browser in that account (`python3 -m http.server --bind 127.0.0.1 8765`
   in `build/lcs-release`), so macOS treats it as a download.
2. Open it, drag LCS to a new `~/Applications` folder, and open it. macOS asks once and shows no
   "damaged" or "unidentified developer" message.
3. Go through first run with a few comics. Connect an iPad to it and read a page.
4. Quit and open it again: no keychain question, same password.
5. LCS > Licenses lists "LCS server" and "Sparkle". LCS > Privacy is about LCS.
6. **An update, before the first release:** on a throwaway branch raise the build number, then run
   `LCS_DOWNLOAD_PREFIX=http://127.0.0.1:8765/ make lcs-trial` and serve that folder. In the test account run
   `defaults write com.ryanhaines.spinrack SUFeedURL http://127.0.0.1:8765/appcast.xml`, then
   Check for Updates. It installs, comes back, serves comics, and doesn't ask for the keychain.
   (Sparkle documents that saved address as an old way to set the feed. If this version ignores it,
   build both trials with that address in Info.plist instead, and never commit it.)
7. Change one byte of the served LCS.dmg and try again: Sparkle must refuse it.

**The real LCS on the Mac mini** is signed with another certificate today. The first Developer ID
build over it can ask for the keychain password once, or need the server's password saved again.
Replace it only after the test account passes, and with Ryan's yes.

## Choices made here

- **Signed by the scripts, not by Xcode.** Everyday builds stay as they are and need no team.
- **Built on the Mac mini, not by Woodpecker.** The December 14 spec has Woodpecker build the signed
  feed. Woodpecker runs in Linux containers, which can't sign Mac apps, and it would need a copy of
  the update key. `release.sh` writes the feed on the Mac, where the key already is.
- **GitHub releases hold the download and the feed**, in the app's repo, tagged `lcs-v<version>`.
  The feed address is built into every copy, so it can't depend on the site's domain, which is about
  to change. The app's repo must have no other kind of release marked "latest".
- **The feed is signed too** (`SURequireSignedFeed`), so a stolen GitHub login isn't enough to send
  people an update.
- **LCS asks before it checks for updates by itself.** That's Sparkle's own question, on the second
  launch. It fits the privacy text.
- **Apple silicon only at first.** Flutter 3.41 can't build for both kinds of Mac with Xcode 27
  (`CLAUDE.md`). Set `LCS_ARCHS="arm64 x86_64"` once it can.
- **Sparkle through CocoaPods**, like every other Mac plugin here. CocoaPods planned to stop taking
  new versions on Dec 2, 2026; what's there keeps installing. A later Sparkle has to come
  through Swift Package Manager.

## Later: libraries laid out for Komga or Kavita

Not part of the first download. What it would take:

- **Komga** (a folder per series) already works: LCS makes a series of any folder with comics in it.
- **Kavita** (a series folder with volume or Specials folders inside): each inner folder becomes its
  own series today. The scanner would need a rule that joins them to the parent, from the folder name
  or the `Series` field in ComicInfo.xml. Series ids come from folder names, so people who already use
  LCS need a migration that keeps their progress. This is most of the work.
- **Loose files** in the chosen folder itself are skipped today. Both layouts can have them.
- **Reading progress** from Komga or Kavita is a separate import through their APIs, matched by file name.
- **PDF and EPUB**, which both serve, aren't read by LCS.
