#!/bin/bash
# Publishes what release.sh made: a GitHub release with LCS.dmg and appcast.xml. From then
# on anyone can download it and every installed LCS is offered it. Asks for the version first.
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT=build/lcs-release
[ -f "$OUT/release.env" ] || { echo "Nothing to publish. Run make lcs-release first." >&2; exit 1; }
. "$OUT/release.env"
[ "$MODE" = make ] || { echo "This is a trial build. Run make lcs-release from main." >&2; exit 1; }
sum() { shasum -a 256 "$1" | cut -d' ' -f1; }
[ "$(sum "$OUT/LCS.dmg")" = "$DMG_SHA256" ] && [ "$(sum "$OUT/appcast.xml")" = "$APPCAST_SHA256" ] ||
	{ echo "LCS.dmg or appcast.xml changed since it was made. Run make lcs-release again." >&2; exit 1; }
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
	echo "$TAG is already published." >&2; exit 1
fi

echo "This publishes LCS $VERSION ($BUILD) at github.com/$REPO for anyone to download,"
echo "and offers it to every installed LCS. It can't be taken back from people who got it."
printf 'Type the version to publish: '
read -r answer
[ "$answer" = "$VERSION" ] || { echo "Not published."; exit 1; }

# gh uploads both files to a draft and publishes last, so the feed never names a missing file.
gh release create "$TAG" --repo "$REPO" --target "$APP_COMMIT" --title "LCS $VERSION" \
	--notes-file "$OUT/notes.md" --latest "$OUT/LCS.dmg" "$OUT/appcast.xml"

LIVE="$(mktemp)"; trap 'rm -f "$LIVE"' EXIT
curl -fsSL -o "$LIVE" "$FEED" && [ "$(sum "$LIVE")" = "$APPCAST_SHA256" ] ||
	{ echo "Published, but $FEED doesn't answer with the new feed yet. Check it in a minute." >&2; exit 1; }
echo "Published. Installed copies find it on their next check."
