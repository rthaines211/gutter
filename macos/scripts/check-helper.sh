#!/bin/sh
# Usage: check-helper.sh <LCS.app>. Fails unless the bundled helper is
# universal, validly signed and has the flags the app passes
# (-bookmark, -offline, -mcp); an older helper exits on a flag it doesn't know.
set -u
H="${1:?usage: check-helper.sh <app>}/Contents/MacOS/gutter-server"
[ -x "$H" ] || { echo "FAIL: no helper at $H"; exit 1; }
A=$(lipo -archs "$H") || exit 1
case "$A" in *arm64*) ;; *) echo "FAIL: no arm64 ($A)"; exit 1;; esac
case "$A" in *x86_64*) ;; *) echo "FAIL: no x86_64 ($A)"; exit 1;; esac
codesign --verify --strict "$H" || { echo "FAIL: signature"; exit 1; }
for F in -bookmark -offline -mcp; do
	"$H" -h 2>&1 | grep -Eq -e "^ *$F( |\$)" || { echo "FAIL: -h does not mention $F"; exit 1; }
done
echo "PASS: $A, signed, -bookmark, -offline, -mcp"
