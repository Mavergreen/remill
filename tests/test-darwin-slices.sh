#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-darwin-slices.sh [x86_64|arm64]
#          Checks that build/fetch-llvm22.sh refuses an archive its release's SHA256SUMS does not vouch
#          for and keeps one arch of what it accepts, and that build/build.sh stops at once for what it
#          cannot do.
#          Then builds that slice, by default x86_64, with build/build.sh, from nothing, into
#          $MAVERICKS_BUILD_ROOT/remill-darwin-<arch>/remill, and checks what it installs: the
#          llvm22 pin, the arch's minos and SDK, one C++ runtime (build/check-images.sh), rpaths that
#          resolve with llvm22 and libcxx22 beside remill, and that remill-lift lifts.
#          On a Mac that build can run no git and none of the Command Line Tools (lib/no-clt.sh): 10.9
#          has neither. REMILL_STAGE names a stage already made, to check instead of building one: a
#          release's, with both slices, unless an arch is given. The other tests take the stage this leaves,
#          or the one REMILL_STAGE names. On any host but a Mac that runs one of the slices, the slice is
#          built and checked, then exits 77: nothing there denies the build those tools, and nothing runs
#          what it made. Mac OS X 10.9 cannot build arm64, and exits 77 for it unless REMILL_STAGE names one.
#          JOBS (default 2) bounds the build's parallelism.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
arch="${1:-x86_64}"
case "$arch" in x86_64|arm64) ;; *) echo "usage: test-darwin-slices.sh [x86_64|arm64]" >&2; exit 2 ;; esac
archs=$arch fetch=$arch
if [ -n "${REMILL_STAGE:-}" ] && [ "$#" -eq 0 ]; then archs="x86_64 arm64" fetch=universal; fi
mavericks=no
[ "$(uname -s)/$(uname -r | cut -d. -f1)" != Darwin/13 ] || mavericks=yes

tmp="${TMPDIR:-/tmp}"
MAVERICKS_BUILD_ROOT="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
MAVERICKS_SOURCE_CACHE="${MAVERICKS_SOURCE_CACHE:-${tmp%/}/mavergreen-remill-sources}"
JOBS="${JOBS:-2}"
export MAVERICKS_BUILD_ROOT MAVERICKS_SOURCE_CACHE JOBS
T="$(mktemp -d "${tmp%/}/remill-darwin-slices.XXXXXX")"
trap 'rm -rf "$T"' EXIT

if [ "$mavericks" = yes ]; then
  rc=0
  MAVERICKS_BUILD_ROOT="$T/refused" sh "$ROOT/build/build.sh" --arch arm64 "$T/refused/stage" > "$T/out" 2>&1 || rc=$?
  [ "$rc" -eq 1 ] && grep -q "cannot build arm64" "$T/out" && [ ! -e "$T/refused" ] \
    || { cat "$T/out" >&2; fail "build.sh does not refuse arm64 at once on Mac OS X 10.9"; }
fi
rc=0
sh "$ROOT/build/build.sh" --arch sparc "$T/refused/stage" > /dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "an unknown arch exited $rc, not 2"
rc=0
MAVERICKS_BUILD_ROOT="$T/refused" PYTHON3=/nonexistent \
  sh "$ROOT/build/build.sh" --arch x86_64 "$T/refused/stage" > "$T/out" 2>&1 || rc=$?
[ "$rc" -ne 0 ] && grep -q python-315 "$T/out" && [ ! -e "$T/refused" ] \
  || { cat "$T/out" >&2; fail "build.sh does not stop at once for a missing PYTHON3, naming python-315"; }

. "$ROOT/build/msc.sh"
CL="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || fail "no clang22"
v="$(cat "$ROOT/components/llvm22/version")"
rel="$T/releases/Mavergreen/llvm-22/releases/download/$v"
a="llvm22-$v-macos-universal.tar.gz"
mkdir -p "$rel" "$T/tree/llvm22-$v/lib"
tar -czf "$rel/$a" -C "$T/tree" "llvm22-$v"
vouch() {  # SHA256SUMS-LINE REASON
  echo "$1" > "$rel/SHA256SUMS"
  rc=0
  LIPO="$CL/bin/llvm-lipo" MAVERGREEN_RELEASES="file://$T/releases" MAVERGREEN_TAR_CACHE="$T/tars" MAVERICKS_BUILD_ROOT="$T/bad" \
    SHIPYARD_FETCH_TRIES=1 sh "$ROOT/build/fetch-llvm22.sh" --arch x86_64 > "$T/out" 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "fetch-llvm22.sh accepted an archive SHA256SUMS does not vouch for: $1"
  grep -q "$2" "$T/out" || { cat "$T/out" >&2; fail "it does not say '$2'"; }
  [ -z "$(find "$T/bad" -name lib 2> /dev/null)" ] || fail "an unverified llvm22 was left in place"
}
zeros=0000000000000000000000000000000000000000000000000000000000000000
vouch "$zeros  $a" "could not fetch and verify"
vouch "$zeros  llvm22-$v.pkg" "no verified digest for $a"

if [ "$arch$mavericks" = arm64yes ] && [ -z "${REMILL_STAGE:-}" ]; then
  echo "SKIP: Mac OS X 10.9 cannot build arm64"; exit 77
fi
if [ -n "${REMILL_STAGE:-}" ]; then
  S=$REMILL_STAGE made="$REMILL_STAGE, built before"
  [ -d "$S" ] || fail "REMILL_STAGE=$S is no stage"
else
  W="$MAVERICKS_BUILD_ROOT/remill-darwin-$arch"
  S="$W/remill"
  rm -rf "$W"
  mkdir -p "$W"
  denied=
  if [ "$(uname -s)" = Darwin ]; then
    . "$ROOT/tests/lib/no-clt.sh"
    no_clt "$T"
    denied=without_clt
  fi
  start="$(date +%s)"
  $denied sh "$ROOT/build/build.sh" --arch "$arch" "$S" || fail "build.sh exited nonzero"
  made="built in $(($(date +%s) - start))s with JOBS=$JOBS${denied:+, with no git and no Command Line Tools}"
fi
cmp "$ROOT/components/llvm22/version" "$S/share/remill/llvm22.pin" || fail "share/remill/llvm22.pin is not the pin"

MAVERICKS_ALLOW_ARCHS="$archs" OTOOL="$CL/bin/llvm-otool" LIPO="$CL/bin/llvm-lipo" NM="$CL/bin/llvm-nm" \
  STRINGS="$CL/bin/llvm-strings" sh "$SHIPYARD/assert_binary_compatible.sh" "$S/bin/remill-lift" \
  || fail "remill-lift is not $archs with the pinned minos and SDK, or is not 10.9 compatible"
sh "$ROOT/build/check-images.sh" "$S" || fail "the image gate refused the stage"
"$CL/bin/llvm-otool" -L "$S/bin/remill-lift" | grep -q '@rpath/libLLVM.dylib ' || fail "remill-lift does not link libLLVM.dylib"
! find "$S" -type f -exec sh -c 'for f; do case "$(od -An -tx1 -N4 "$f" | tr -d " ")" in 7f454c46) echo "$f" ;; esac; done' sh {} + \
  | grep . >&2 || fail "the stage holds ELF files"
L="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$fetch")" || fail "no llvm22"
# spec: build/package.sh -- the archive bundles llvm22's three dylibs as they are.
for f in "$S"/lib/*.a "$L/lib/libLLVMCore.a" "$L/lib/libLLVM.dylib" "$L/deps/libcxx22/lib/libc++.1.dylib" \
  "$L/deps/libcxx22/lib/libc++abi.1.dylib"; do
  "$CL/bin/llvm-lipo" -info "$f" > "$T/archs" 2>&1 && [ "$(sed -n 's/.*: //p' "$T/archs" | tr -s ' \n' ' ' | sed 's/ $//')" = "$archs" ] \
    || { cat "$T/archs" >&2; fail "${f##*/} is not for $archs exactly"; }
done
! LC_ALL=C grep -rlaF -e "$MAVERICKS_BUILD_ROOT" -e "$HOME/" "$S" >&2 || fail "those shipped files name the build host's directories"
# spec: build/stage-deps.sh -- each host's CMake would put its own number here.
[ "$(cat "$S"/lib/cmake/*/*.cmake | grep -c '^cmake_policy(VERSION [0-9.]*\.\.\.4\.3)$')" -eq 6 ] \
  && ! grep -r '^cmake_policy(VERSION ' "$S/lib/cmake" | grep -v '\.\.\.4\.3)$' >&2 \
  || fail "the six exported CMake configs do not all have the policy bound 4.3"
cpu=x86_64
[ "$(sysctl -n hw.optional.arm64 2> /dev/null)" != 1 ] || cpu=arm64
case "$(uname -s) $archs " in
  Darwin*" $cpu "*) ;;
  *) echo "SKIP: checked ($made), but this host does not run $archs, and only a Mac here builds without git"; exit 77 ;;
esac

. "$ROOT/tests/lib/sibling-products.sh"
sibling_products "$S" "$L"
"$S/bin/remill-lift" --version > "$T/version" 2>&1 || { cat "$T/version" >&2; fail "remill-lift --version exited nonzero"; }
DYLD_PRINT_LIBRARIES=1 "$S/bin/remill-lift" --arch aarch64 --bytes 1f2003d5 --ir_out "$T/nop.ll" \
  > "$T/lift" 2>&1 || { cat "$T/lift" >&2; fail "remill-lift does not lift an aarch64 NOP"; }
[ -s "$T/nop.ll" ] || fail "remill-lift wrote no IR"
for l in libLLVM.dylib libc++.1.dylib; do
  n="$(grep -E '^dyld: loaded: |^dyld\[[0-9]+\]: ' "$T/lift" | grep -v '/usr/lib/' | grep -c "/$l\$")" || :
  [ "$n" -eq 1 ] || { cat "$T/lift" >&2; fail "the process loaded $n copies of $l outside /usr/lib, not 1"; }
done

echo "PASS: test-darwin-slices $archs ($made)"
