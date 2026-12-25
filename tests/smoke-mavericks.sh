#!/bin/sh
# platform: macOS-only -- it runs the installed remill
#   usage: sh tests/smoke-mavericks.sh VERSION
#          Checks that the remill installed on this Mac is VERSION, as its manifest says, and that the
#          linked command says that version of remill and lifts an amd64 NOP. MAVERGREEN_ROOT replaces /usr/local/mavergreen.
#          Exits 77 with no VERSION to expect, as when the whole suite runs.
set -eu
[ "$#" -eq 1 ] || { echo "SKIP: name the version that should be installed"; exit 77; }
fail() { echo "FAIL: $*" >&2; exit 1; }
M="${MAVERGREEN_ROOT:-/usr/local/mavergreen}"
T="$(mktemp -d "${TMPDIR:-/tmp}/smoke-mavericks.XXXXXX")"
trap 'rm -rf "$T"' EXIT
plist="$M/remill/mavergreen.plist"
[ -f "$plist" ] || fail "remill is not installed: no $plist"
have="$(awk '/<key>version<\/key>/ { getline; gsub(/.*<string>|<\/string>.*/, ""); print; exit }' "$plist")"
[ "$have" = "$1" ] || fail "remill $have is installed, not $1"
lift="$M/bin/remill-lift"
[ -x "$lift" ] || fail "no $lift"
rc=0
"$lift" --version > "$T/log" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || { cat "$T/log" >&2; fail "remill-lift --version exited $rc"; }
[ "$(cat "$T/log")" = "remill-lift version v${1%-mavericks.*}" ] \
  || { cat "$T/log" >&2; fail "remill-lift --version does not say just v${1%-mavericks.*}"; }
"$lift" --arch amd64 --bytes 90 --ir_out "$T/nop.ll" > "$T/log" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || { cat "$T/log" >&2; fail "remill-lift exited $rc lifting an amd64 NOP"; }
grep -q '^define ' "$T/nop.ll" || fail "remill-lift wrote no function for an amd64 NOP"
echo "PASS: smoke-mavericks (remill $1)"
