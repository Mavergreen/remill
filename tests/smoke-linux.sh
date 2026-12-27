#!/bin/sh
# platform: host-agnostic -- runs on x86_64 Linux, with nothing there but sh, sed, grep and the like
#   usage: sh tests/smoke-linux.sh PREFIX VERSION
#          Checks the Linux remill in PREFIX, with llvm22 and libcxx22 beside it as installed: its manifest
#          and its remill-lift say VERSION; run from / with an empty environment it lifts one instruction
#          for an arch of each kind; and it refuses a byte that is no instruction with exit 1, saying where.
#          Exits 77 with no arguments, as when the whole suite runs.
set -eu
[ "$#" -eq 2 ] || { echo "SKIP: name the prefix of a Linux remill, and its version"; exit 77; }
fail() { echo "FAIL: $*" >&2; exit 1; }
P="$(cd "$1" && pwd)" V=$2
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/smoke-linux.XXXXXX")"
trap 'rm -rf "$T"' EXIT
have="$(awk '/<key>version<\/key>/ { getline; gsub(/.*<string>|<\/string>.*/, ""); print; exit }' "$P/mavergreen.plist")"
[ "$have" = "$V" ] || fail "$P is remill $have, not $V"
lift() { rc=0; (cd / && env -i GLOG_logtostderr=1 "$P/bin/remill-lift" "$@") > "$T/log" 2>&1 || rc=$?; }
lift --version
[ "$rc" -eq 0 ] && [ "$(cat "$T/log")" = "remill-lift version v${V%-mavericks.*}" ] \
  || { cat "$T/log" >&2; fail "remill-lift --version exited $rc, or does not say just v${V%-mavericks.*}"; }
n=0
one() {  # ARCH BYTES PATTERN
  rm -f "$T/ir"
  lift --arch "$1" --bytes "$2" --ir_out "$T/ir"
  [ "$rc" -eq 0 ] || { cat "$T/log" >&2; fail "remill-lift exited $rc for $1"; }
  grep -q '^define ' "$T/ir" && grep -q "$3" "$T/ir" || { cat "$T/ir" >&2; fail "$1 lifts to no '$3'"; }
  n=$((n + 1))
}
. "$ROOT/tests/lib/one-of-each-arch.sh"
one_of_each_arch one
lift --arch amd64 --bytes 06 --address 4096 --ir_out "$T/none"
[ "$rc" -eq 1 ] && grep -q 0x1000 "$T/log" && [ ! -e "$T/none" ] \
  || { cat "$T/log" >&2; fail "remill-lift exited $rc for a byte that is no instruction, not 1 naming its address, or wrote IR"; }
echo "PASS: smoke-linux (remill $V lifts for $n arches)"
