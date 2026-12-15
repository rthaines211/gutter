#!/bin/sh
# Usage: check-helper.sh <SpinRack.app>. Fails unless the bundled helper is
# universal, validly signed and is the library-folders build (-bookmark flag).
set -u
H="${1:?usage: check-helper.sh <app>}/Contents/MacOS/gutter-server"
[ -x "$H" ] || { echo "FAIL: no helper at $H"; exit 1; }
A=$(lipo -archs "$H") || exit 1
case "$A" in *arm64*) ;; *) echo "FAIL: no arm64 ($A)"; exit 1;; esac
case "$A" in *x86_64*) ;; *) echo "FAIL: no x86_64 ($A)"; exit 1;; esac
codesign --verify --strict "$H" || { echo "FAIL: signature"; exit 1; }
"$H" -h 2>&1 | grep -q -e -bookmark || { echo "FAIL: -h does not mention -bookmark"; exit 1; }
echo "PASS: $A, signed, -bookmark"
