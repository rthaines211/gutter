# Prompt for a Claude Code session on the Mac mini

Start it in `~/Projects/gutter` and paste everything below the line.

---

Get the LCS Mac app ready to download. Read `CLAUDE.md` and `docs/lcs/shipping.md` on branch
`claude/lcs-mac-release-77w2pj` first. The scripts and the Sparkle setup were written on Linux and
have never run on a Mac: expect to fix things, and commit each fix to that branch.

Rules:

- Never ask for, type, read or print an Apple password, a certificate or a private key. Never run
  `generate_keys` without `-p`, and never run `notarytool store-credentials`. Those are Ryan's.
- Don't touch the installed LCS, its settings, its keychain items or port 8081.
- Don't merge, don't run `make lcs-publish`, and don't change the website.

Part 1, before Ryan's three steps:

1. Make a worktree of the branch: `git fetch origin && git worktree add ../lcs-ship claude/lcs-mac-release-77w2pj`.
   Also run `git -C ~/Projects/gutter-server fetch origin`.
2. In it, run `flutter pub get`, then `pod install` in `macos/`. Commit `macos/Podfile.lock`: it should
   only gain Sparkle.
3. Check that `macos/Pods/Sparkle/bin` has `generate_keys` and `generate_appcast`. If it doesn't, get the
   same version's archive from Sparkle's GitHub releases, set `SPARKLE_BIN`, and say so in `shipping.md`.
4. Run `flutter test`, `python3 macos/scripts/test_release.py`, and the Swift tests
   (`xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS'`).
5. Run `FLUTTER_XCODE_ARCHS=arm64 make mac` and `macos/scripts/check-helper.sh` on the result. Open a
   test copy the way `CLAUDE.md` says. Check that LCS > Check for Updates… says that this copy doesn't update
   itself, and that LCS > Licenses lists "LCS server", "Go" and "Sparkle".
6. Run `make lcs-release-check`, push the branch, and stop. Tell Ryan which of his three steps in
   "Once only" are missing, with the commands, in order, and nothing else.

Part 2, when he says they're done:

7. Put the output of `macos/Pods/Sparkle/bin/generate_keys -p` in `SUPublicEDKey` in
   `macos/Runner/Info.plist`. Commit and push.
8. Run `make lcs-trial`. macOS may ask Ryan to allow the key to be used; he answers. It must end with
   "source=Notarized Developer ID" for the app and the disk image.
9. Tell him how to make the test account, then go through "Try it" with him, the update included.
10. Write what passed and what didn't in the pull request, then stop. Ryan merges. After that, he can say
    yes to `make lcs-release` and `make lcs-publish`.
