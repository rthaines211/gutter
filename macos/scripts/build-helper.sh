#!/bin/sh
# Xcode build phase: builds gutter-server from GUTTER_SERVER_REF of the repo at
# GUTTER_SERVER_DIR (never its working tree) as a universal CGO binary, puts it
# in Contents/MacOS and signs it (hardened runtime, no entitlements).
set -eu
export PATH="/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin:$PATH"
DIR="${GUTTER_SERVER_DIR:-$HOME/Projects/gutter-server}"
REF="${GUTTER_SERVER_REF:-origin/main}"
git -C "$DIR" rev-parse --git-dir >/dev/null 2>&1 ||
	{ echo "error: GUTTER_SERVER_DIR ($DIR) is not a git repo" >&2; exit 1; }
git -C "$DIR" rev-parse --verify --quiet "$REF^{commit}" >/dev/null ||
	{ echo "error: ref $REF not found in $DIR" >&2; exit 1; }
SRC="$DERIVED_FILE_DIR/server-src"
rm -rf "$SRC"; mkdir -p "$SRC"
git -C "$DIR" archive "$REF" | tar -x -C "$SRC"
cd "$SRC"
OUT="$DERIVED_FILE_DIR/helper"; mkdir -p "$OUT"
MIN="-mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"
for arch in arm64 amd64; do
	carch=$arch; [ $arch = amd64 ] && carch=x86_64
	CGO_ENABLED=1 GOOS=darwin GOARCH=$arch CC="clang -arch $carch" \
		CGO_CFLAGS="-O2 $MIN" CGO_LDFLAGS="$MIN" \
		go build -trimpath -o "$OUT/gutter-server-$arch" .
done
DEST="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/gutter-server"
mkdir -p "$(dirname "$DEST")"
lipo -create "$OUT/gutter-server-arm64" "$OUT/gutter-server-amd64" -output "$DEST"
codesign -f -s "${EXPANDED_CODE_SIGN_IDENTITY:--}" -o runtime --timestamp=none "$DEST"

# What the app must show for the code it bundles (LCS > Licenses).
RES="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
mkdir -p "$RES"
"$SRCROOT/scripts/bundled-licenses.sh" "$SRC" "$(git -C "$DIR" rev-parse "$REF^{commit}")" \
	"$RES/bundled-licenses.txt" "Sparkle=$PODS_ROOT/Sparkle/LICENSE"
