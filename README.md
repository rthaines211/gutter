# SpinRack

A comic reader for iPad and iPhone for self-hosted comic libraries. Built with
Flutter. An Android build is in preparation. The same code builds the Mac app,
LCS: Local Comic Server, which serves your comics and reads them on the Mac.

[SpinRack on the App Store](https://apps.apple.com/app/id6831270255). SpinRack was
called Gutter before version 1.0.9. The bundle id, Pro purchase and storage
keys keep the old name, so installs and purchases carry over.

- Connects to [Komga](https://komga.org), [Kavita](https://www.kavitareader.com)
  (0.9+) or [LCS: Local Comic Server](https://github.com/rthaines211/local-comic-server)
  (formerly Gutter Server),
  with two-way progress sync
- Local-first library mirror, so the library and reading progress work offline
- Fit modes, page or vertical scroll, left-to-right or right-to-left
- SpinRack Pro (one-time purchase): offline downloads, guided zoom panel by
  panel and through two-page spreads, more than one server, reading stats.
  Panels are found on the device, so guided zoom works with Komga and Kavita

## Build

```sh
flutter pub get
flutter run
```

On a Mac, `make mac` builds the Mac app, LCS: Local Comic Server, as
`build/macos/Build/Products/Release/LCS.app`, which bundles and runs its own
server. The build needs Go and a clone of
[gutter-server](https://github.com/rthaines211/local-comic-server) at
`~/Projects/gutter-server` (or set `GUTTER_SERVER_DIR`); it builds that repo's
last-fetched `origin/main` (or `GUTTER_SERVER_REF`) and never fetches, so run
`git -C ~/Projects/gutter-server fetch` first for the latest. With Xcode 27, use
`FLUTTER_XCODE_ARCHS=arm64 make mac` (see CLAUDE.md). Check the bundled server with
`macos/scripts/check-helper.sh build/macos/Build/Products/Release/LCS.app`.
Making a copy other people can download is in [docs/lcs/shipping.md](docs/lcs/shipping.md).

Personal build settings (device IDs, a default server) can go in an untracked
`Makefile.local`; see the top of `Makefile`.

## License

Source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE).
You may read, modify and run it for noncommercial purposes. Commercial use,
including publishing builds to an app store, is reserved to the copyright holder.
Third-party assets are not covered by that license; see [NOTICE](NOTICE).
