#!/bin/sh
# Usage: bundled-licenses.sh <server source dir> <server commit> <out file> [<name>=<license file>...]
# Writes the licenses of the bundled server, of every Go module built into it and
# of the C code inside those, then any extra files. The app lists them under
# LCS > Licenses (lib/services/bundled_licenses.dart reads "=== <name>" lines).
set -eu
SRC="$1"; COMMIT="$2"; OUT="$3"; shift 3
cd "$SRC"
[ -f LICENSE ] || { echo "error: no LICENSE in $SRC" >&2; exit 1; }
TMP="$OUT.new"
{
	echo "=== LCS server"
	echo "Source code of this version:"
	echo
	echo "https://github.com/rthaines211/local-comic-server/tree/$COMMIT"
	echo
	cat LICENSE
	echo
} >"$TMP"
MODS=$(go list -deps -f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Dir}}{{end}}{{end}}' . | sort -u)
[ -n "$MODS" ] || { echo "error: go list named no modules" >&2; exit 1; }
echo "$MODS" | while read -r mod dir; do
	[ -n "$mod" ] || continue
	found=$(find "$dir" -type f \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \) | sort)
	[ -n "$found" ] || { echo "error: no license file for $mod" >&2; exit 1; }
	echo "$found" | while read -r f; do
		sub=${f#"$dir"/}
		case "$sub" in */*) echo "=== $mod ($(dirname "$sub"))" ;; *) echo "=== $mod" ;; esac
		cat "$f"
		echo
	done
done >>"$TMP"
GOROOT=$(go env GOROOT)
for f in "$GOROOT/LICENSE" "$GOROOT/../LICENSE"; do
	[ -f "$f" ] && { echo "=== Go"; cat "$f"; echo; break; }
done >>"$TMP"
for extra in "$@"; do
	echo "=== ${extra%%=*}"
	cat "${extra#*=}"
	echo
done >>"$TMP"
mv "$TMP" "$OUT"
