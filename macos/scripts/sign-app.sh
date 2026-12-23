#!/bin/bash
# Usage: sign-app.sh <LCS.app> <identity>
# Signs every program in the app for download, inside out: hardened runtime, a secure
# timestamp, one identity. Not --deep: Sparkle's docs rule it out, and it would put the
# app's entitlements on code that shouldn't have them.
# https://sparkle-project.org/documentation/sandboxing/#code-signing
set -euo pipefail
APP="${1:?usage: sign-app.sh <app> <identity>}"
ID="${2:?usage: sign-app.sh <app> <identity>}"
ENT="$(cd "$(dirname "$0")/.." && pwd)/Runner/Release.entitlements"
F="$APP/Contents/Frameworks"

sign() { codesign --force --sign "$ID" --options runtime --timestamp "$@"; }

SP="$F/Sparkle.framework/Versions/B"
[ -d "$SP" ] || { echo "error: no Sparkle.framework in $APP" >&2; exit 1; }
sign "$SP/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SP/XPCServices/Downloader.xpc"
sign "$SP/Autoupdate"
sign "$SP/Updater.app"

for code in "$F"/*.dylib "$F"/*.framework; do
	[ -e "$code" ] || continue
	sign "$code"
done
sign "$APP/Contents/MacOS/gutter-server"
sign --entitlements "$ENT" "$APP"
