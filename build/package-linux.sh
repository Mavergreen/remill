#!/bin/sh
# platform: host-agnostic -- pkg_read.sh and stage_host_archive.sh run anywhere
#   usage: sh build/package-linux.sh STAGE PKG VERSION OUTDIR
#          Packages STAGE, a build.sh linux-x86_64 stage, as OUTDIR/remill-VERSION-linux-x86_64.tar.gz: the
#          stage as opt/mavergreen/remill, with the mavergreen.plist of PKG, the same release's, so that both
#          require the same llvm22 and libcxx22. What does not depend on the host must be the pkg's too:
#          fails unless its share/, include/, licenses/, LICENSE and NOTICE are the same bytes in STAGE,
#          glog's export.h aside.
#          Prints the archive's path.
set -eu
[ "$#" -eq 4 ] || { echo "usage: package-linux.sh STAGE PKG VERSION OUTDIR" >&2; exit 2; }
die() { echo "package-linux: $*" >&2; exit 1; }
umask 022
STAGE=$1 PKG=$2 V=$3 OUT=$4
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAVERICKS_ROOT="${MAVERICKS_ROOT:-$ROOT}"
export MAVERICKS_ROOT
. "$ROOT/build/msc.sh"
[ -x "$STAGE/bin/remill-lift" ] || die "no bin/remill-lift in $STAGE"
sh "$ROOT/build/check-images-linux.sh" "$STAGE" >&2
w="$(mktemp -d "${TMPDIR:-/tmp}/remill-package.XXXXXX")"
trap 'rm -rf "$w"' EXIT
sh "$SHIPYARD/pkg_read.sh" payload "$PKG" dev.mavergreen.remill "$w/payload" > /dev/null || die "cannot read $PKG"
mac="$w/payload/usr/local/mavergreen/remill"
[ -f "$mac/mavergreen.plist" ] || die "$PKG has no mavergreen.plist"
# platform: CMake writes glog's export.h, and a comment in it depends on CMake's version: 4.2.3 writes one
#           "NOLINTNEXTLINE" line that ubuntu 22.04's does not.
for f in share include licenses LICENSE NOTICE; do
  diff -r -x export.h "$mac/$f" "$STAGE/$f" >&2 || die "$f is not the same in $PKG and $STAGE"
done
cp -pR "$STAGE" "$w/remill"
cp "$mac/mavergreen.plist" "$w/remill/"
mkdir -p "$OUT"
A="$OUT/remill-$V-linux-x86_64.tar.gz"
sh "$SHIPYARD/stage_host_archive.sh" "$w/remill" remill "$V" linux x86_64 "$A" >&2
echo "$A"
