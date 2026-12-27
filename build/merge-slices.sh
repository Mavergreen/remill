#!/bin/sh
# platform: host-agnostic
#   usage: sh build/merge-slices.sh X86_64_STAGE ARM64_STAGE OUT
#          Merges build.sh's x86_64 and arm64 stages into the universal stage OUT, for package.sh. Every Mach-O
#          file, static libraries included, gets both slices; every other file must be the same bytes in both.
#          First each stage must hold its own arch alone, with that arch's minos and SDK, and pass check-images.sh; and
#          so must OUT, with both. OUT must not exist, and is removed when the merge fails.
set -eu
umask 022
[ "$#" -eq 3 ] || { echo "usage: merge-slices.sh X86_64_STAGE ARM64_STAGE OUT" >&2; exit 2; }
die() { echo "merge-slices: $*" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ ! -e "$3" ] || die "$3 already exists"
. "$ROOT/build/msc.sh"
CL="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || die "no clang22"
NM="$CL/bin/llvm-nm" OTOOL="$CL/bin/llvm-otool" LIPO="$CL/bin/llvm-lipo" STRINGS="$CL/bin/llvm-strings"
export NM OTOOL LIPO STRINGS
gate() {  # STAGE ARCHS
  [ -x "$1/bin/remill-lift" ] || die "no bin/remill-lift in $1"
  MAVERICKS_ALLOW_ARCHS="$2" sh "$SHIPYARD/assert_binary_compatible.sh" "$1/bin/remill-lift" \
    || die "$1's remill-lift is not $2 with the pinned minos and SDK, or is not 10.9 compatible"
  sh "$ROOT/build/check-images.sh" "$1" || die "the image gate refused $1"
}
gate "$1" x86_64
gate "$2" arm64
mkdir -p "$(dirname "$3")"
sh "$SHIPYARD/lipo-merge-tree.sh" --a "$1" --b "$2" --out "$3" --require-archs "x86_64 arm64" || die "the stages do not merge"
trap 'rm -rf "$3"' EXIT
gate "$3" "x86_64 arm64"
trap - EXIT
