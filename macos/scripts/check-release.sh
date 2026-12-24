#!/bin/bash
# Usage: check-release.sh <LCS.app> <server commit>
# Fails unless the app is one Apple will notarize and Sparkle can update: every program in
# it signed by the same Developer ID with the hardened runtime and a secure timestamp, none
# debuggable, an update key, the licenses, and the server built from that commit.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="${1:?usage: check-release.sh <app> <server commit>}"
COMMIT="${2:?usage: check-release.sh <app> <server commit>}"
bad=0
fail() { echo "FAIL: $*"; bad=1; }

"$HERE/check-helper.sh" "$APP" || bad=1
codesign --verify --deep --strict "$APP" || fail "codesign --verify"

n=0; team=""
while IFS= read -r -d '' f; do
	case "$(file -b "$f")" in *Mach-O*) ;; *) continue ;; esac
	n=$((n + 1)); rel="${f#"$APP"/}"
	info="$(codesign -d --verbose=4 "$f" 2>&1)" || { fail "$rel isn't signed"; continue; }
	grep -q '^Authority=Developer ID Application:' <<<"$info" || fail "$rel: not signed with a Developer ID"
	grep -Eq '^CodeDirectory .*flags=[^ ]*runtime' <<<"$info" || fail "$rel: no hardened runtime"
	grep -q '^Timestamp=' <<<"$info" || fail "$rel: no secure timestamp"
	t="$(sed -n 's/^TeamIdentifier=//p' <<<"$info")"
	[ -n "$team" ] || team="$t"
	[ "$t" = "$team" ] || fail "$rel: team $t, not $team"
	ents="$(codesign -d --entitlements - --xml "$f" 2>/dev/null || true)"
	case "$ents" in *get-task-allow*) fail "$rel: debuggable (get-task-allow)" ;; esac
done < <(find "$APP/Contents" -type f -print0)
[ "$n" -ge 6 ] || fail "found only $n programs in the app"

plist() { plutil -extract "$1" raw -o - "$APP/Contents/Info.plist" 2>/dev/null || true; }
[ "$(plist CFBundleIdentifier)" = com.ryanhaines.spinrack ] || fail "bundle id is $(plist CFBundleIdentifier)"
[ "$(plist SUPublicEDKey | base64 -d 2>/dev/null | wc -c | tr -d ' ')" = 32 ] || fail "SUPublicEDKey isn't an update key"
[ "$(plist SURequireSignedFeed)" = true ] || fail "SURequireSignedFeed is off"
L="$APP/Contents/Resources/bundled-licenses.txt"
[ -s "$L" ] || fail "no bundled-licenses.txt"
grep -qs "/tree/$COMMIT\$" "$L" || fail "the server wasn't built from $COMMIT"

[ "$bad" = 0 ] || exit 1
echo "PASS: $n programs, team $team, server $COMMIT"
