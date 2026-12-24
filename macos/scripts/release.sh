#!/bin/bash
# Makes the LCS download: builds, signs, has Apple notarize, packs LCS.dmg and writes the
# signed update feed. Publishes nothing (publish.sh does). Setup and steps:
# docs/lcs/shipping.md.
#
#   release.sh --check   only say what is missing
#   release.sh           make build/lcs-release/{LCS.dmg,appcast.xml,release.env}
#   release.sh --trial   the same from any branch, for trying out; publish.sh refuses it.
#                        LCS_DOWNLOAD_PREFIX is where its feed says LCS.dmg is, for trying
#                        an update from a local server.
#
# It never asks for an Apple password or a key: notarytool, codesign and Sparkle's tools
# read them from the keychain.
set -euo pipefail
cd "$(dirname "$0")/../.."
S=macos/scripts
OUT=build/lcs-release
REPO=rthaines211/spinrack
PROFILE="${NOTARY_PROFILE:-spinrack-notary}"
SPARKLE_BIN="${SPARKLE_BIN:-macos/Pods/Sparkle/bin}"
SERVER_DIR="${GUTTER_SERVER_DIR:-$HOME/Projects/gutter-server}"
SERVER_REF="${GUTTER_SERVER_REF:-origin/main}"
# Apple silicon only while Flutter can't build both with Xcode 27 (CLAUDE.md, Build & Run).
ARCHS="${LCS_ARCHS:-arm64}"

MODE="${1:-make}"
case "$MODE" in make | --check | --trial) ;; *) echo "usage: release.sh [--check | --trial]" >&2; exit 2 ;; esac
step() { echo; echo "== $*"; }

# --- What is missing, all of it at once ---------------------------------------------

problems=0
need() { problems=$((problems + 1)); echo "$problems. $1"; echo "   $2"; }
plist() { plutil -extract "$1" raw -o - macos/Runner/Info.plist 2>/dev/null || true; }

[ "$(uname)" = Darwin ] || { echo "release.sh needs a Mac." >&2; exit 1; }
VERSION="$(sed -n 's/^version: *\([0-9.]*\)+[0-9]*.*/\1/p' pubspec.yaml)"
BUILD="$(sed -n 's/^version: *[0-9.]*+\([0-9]*\).*/\1/p' pubspec.yaml)"
[ -n "$VERSION" ] && [ -n "$BUILD" ] || { echo "can't read the version in pubspec.yaml" >&2; exit 1; }
FEED="$(plist SUFeedURL)"
NOTES="docs/lcs/releases/$VERSION.md"
TAG="lcs-v$VERSION"

echo "LCS $VERSION ($BUILD)"
git fetch --quiet origin main || need "Can't reach the app's repo." "Check: git fetch origin main"
git -C "$SERVER_DIR" fetch --quiet origin main || need "Can't reach the server's repo at $SERVER_DIR." "Check: git -C $SERVER_DIR fetch origin main"
[ -z "$(git status --porcelain)" ] || need "There are uncommitted changes." "See: git status"
[ "$MODE" = --trial ] || [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] ||
	need "This isn't the latest main." "A download is always made from main: git switch main && git pull"
COMMIT="$(git -C "$SERVER_DIR" rev-parse --verify --quiet "$SERVER_REF^{commit}")" || {
	COMMIT=""; need "No server commit $SERVER_REF in $SERVER_DIR." "Check: git -C $SERVER_DIR fetch origin"; }
[ -s "$NOTES" ] || need "No release notes for $VERSION." "Write $NOTES"

IDS="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | sort -u)"
ID="${LCS_SIGN_IDENTITY:-$IDS}"
if [ -z "$ID" ]; then
	need "No Developer ID certificate on this Mac." "Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application"
elif [ "$(wc -l <<<"$ID" | tr -d ' ')" != 1 ]; then
	need "More than one Developer ID certificate." "Set LCS_SIGN_IDENTITY to the one to use."
fi
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 ||
	need "Apple's notary login isn't saved (or Apple can't be reached)." "xcrun notarytool store-credentials $PROFILE"

KEY="$(plist SUPublicEDKey)"
if [ ! -x "$SPARKLE_BIN/generate_keys" ]; then
	need "Sparkle's tools aren't here yet." "flutter pub get && (cd macos && pod install)"
elif ! MINE="$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null)"; then
	need "No update key in this Mac's keychain." "$SPARKLE_BIN/generate_keys"
elif [ "$KEY" != "$MINE" ]; then
	need "SUPublicEDKey in macos/Runner/Info.plist isn't this Mac's update key." "It should be: $MINE"
fi

# Sparkle compares build numbers: the same or a lower one never reaches anyone.
LIVE="$(mktemp)"; trap 'rm -f "$LIVE"' EXIT
case "$(curl -sSL -o "$LIVE" -w '%{http_code}' "$FEED" || true)" in
200)
	last="$(sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' "$LIVE" | sort -n | tail -1)"
	[ -n "$last" ] && [ "$BUILD" -gt "$last" ] ||
		need "Build $BUILD isn't newer than the published one (${last:-unreadable})." "Raise the number after + in pubspec.yaml." ;;
404) echo "Nothing is published yet: this is the first LCS." ;;
*) need "Can't read the published feed." "$FEED" ;;
esac

if [ "$problems" -gt 0 ]; then echo; echo "Not ready: $problems to fix."; exit 1; fi
echo "Ready. Server $COMMIT, signed by \"$ID\"."
[ "$MODE" != --check ] || exit 0
PREFIX="https://github.com/$REPO/releases/download/$TAG/"
[ "$MODE" != --trial ] || PREFIX="${LCS_DOWNLOAD_PREFIX:-$PREFIX}"

# --- Build ---------------------------------------------------------------------------

step "Building"
GUTTER_SERVER_DIR="$SERVER_DIR" GUTTER_SERVER_REF="$COMMIT" FLUTTER_XCODE_ARCHS="$ARCHS" \
	flutter build macos --release
[ -z "$(git status --porcelain)" ] || { git status --short; echo "The build changed files in the repo. Commit them and start again." >&2; exit 1; }

step "Signing"
rm -rf "$OUT"
mkdir -p "$OUT/work" "$OUT/feed"
APP="$OUT/work/LCS.app"
ditto build/macos/Build/Products/Release/LCS.app "$APP"
xattr -cr "$APP"
"$S/sign-app.sh" "$APP" "$ID"
"$S/check-release.sh" "$APP" "$COMMIT"

# --- Notarize ------------------------------------------------------------------------

# notarytool can exit 0 for a refused upload, so read the status.
notarize() {
	local reply="$OUT/work/notary-$2.json" status id
	xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format json >"$reply" || true
	status="$(plutil -extract status raw -o - "$reply" 2>/dev/null || true)"
	if [ "$status" != Accepted ]; then
		id="$(plutil -extract id raw -o - "$reply" 2>/dev/null || true)"
		echo "Apple didn't accept $1: ${status:-no answer}" >&2
		[ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
		exit 1
	fi
}

# The app gets its own ticket, so it opens offline once it's out of the disk image.
step "Notarizing the app (Apple takes a few minutes)"
ditto -c -k --keepParent "$APP" "$OUT/work/LCS.zip"
notarize "$OUT/work/LCS.zip" app
xcrun stapler staple "$APP"

step "Packing and notarizing LCS.dmg"
DMG="$OUT/feed/LCS.dmg"
mkdir "$OUT/work/dmg"
ditto "$APP" "$OUT/work/dmg/LCS.app"
ln -s /Applications "$OUT/work/dmg/Applications"
hdiutil create -volname LCS -srcfolder "$OUT/work/dmg" -fs HFS+ -format UDZO -ov "$DMG"
codesign --force --sign "$ID" --timestamp "$DMG"
notarize "$DMG" dmg
xcrun stapler staple "$DMG"

step "Asking macOS whether it would open them"
spctl --assess --type execute -vv "$APP" 2>&1 | tee "$OUT/work/spctl-app.txt"
grep -q 'source=Notarized Developer ID' "$OUT/work/spctl-app.txt" || { echo "macOS would refuse LCS.app" >&2; exit 1; }
spctl --assess --type open --context context:primary-signature -vv "$DMG" 2>&1 | tee "$OUT/work/spctl-dmg.txt"
grep -q 'source=Notarized Developer ID' "$OUT/work/spctl-dmg.txt" || { echo "macOS would refuse LCS.dmg" >&2; exit 1; }

# --- Update feed ---------------------------------------------------------------------

# One release in the feed: every copy updates straight to the newest.
step "Writing the signed update feed (allow it to use the key if macOS asks)"
cp "$NOTES" "$OUT/feed/LCS.md"
"$SPARKLE_BIN/generate_appcast" --maximum-deltas 0 --embed-release-notes \
	--download-url-prefix "$PREFIX" \
	--link "https://github.com/$REPO/releases/tag/$TAG" \
	-o "$OUT/feed/appcast.xml" "$OUT/feed"
for want in 'sparkle:edSignature="' "<sparkle:version>$BUILD<" "${PREFIX}LCS.dmg\""; do
	grep -qF "$want" "$OUT/feed/appcast.xml" || { echo "appcast.xml has no $want" >&2; exit 1; }
done

mv "$DMG" "$OUT/feed/appcast.xml" "$OUT/"
{
	cat "$NOTES"
	echo
	echo "For Macs with Apple silicon, macOS $(plutil -extract LSMinimumSystemVersion raw -o - "$APP/Contents/Info.plist") or later."
	echo
	echo "Source: [LCS server](https://github.com/rthaines211/local-comic-server/tree/$COMMIT) (AGPL-3.0)," \
		"[Mac app](https://github.com/$REPO/tree/$(git rev-parse HEAD)) (PolyForm Noncommercial)."
} >"$OUT/notes.md"
cat >"$OUT/release.env" <<EOF
MODE=${MODE#--}
VERSION=$VERSION
BUILD=$BUILD
TAG=$TAG
REPO=$REPO
FEED=$FEED
APP_COMMIT=$(git rev-parse HEAD)
SERVER_COMMIT=$COMMIT
DMG_SHA256=$(shasum -a 256 "$OUT/LCS.dmg" | cut -d' ' -f1)
APPCAST_SHA256=$(shasum -a 256 "$OUT/appcast.xml" | cut -d' ' -f1)
EOF
echo
echo "Made $OUT/LCS.dmg. Nothing is published."
[ "$MODE" = --trial ] || echo "Next: try it (docs/lcs/shipping.md, \"Try it\"), then make lcs-publish."
