#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-llvm-versions-agree.sh [x86_64|arm64|linux-x86_64]
#          Checks that the LLVM remill links (LLVM_PREFIX; for a Mac arch, by default the llvm22
#          build/fetch-llvm22.sh prints) and the clang that compiles its semantics
#          (CLANG22; for a Mac arch, by default the clang22 build-remill.sh takes, else
#          /usr/local/mavergreen/clang22/bin/clang++) are the same major.minor.
#          Then checks that remill-lift refuses semantics written by a different LLVM major. It uses
#          the build-remill.sh stage REMILL_STAGE names, by default the one test-remill-build.sh
#          leaves for the arch (default: x86_64); with no stage there, that half exits 77.
#          test-remill-build.sh runs this against the stage it has just built.
#          Exits 77 after the versions on a host that cannot run that remill-lift, and for an arch
#          lib/arch.sh skips here.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
if [ -z "${LLVM_PREFIX:-}" ] && [ "$arch" != linux-x86_64 ]; then
  LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")" || fail "no llvm22 for $arch"
fi
config="${LLVM_PREFIX:-}/lib/cmake/llvm/LLVMConfig.cmake"
[ -f "$config" ] || fail "LLVM_PREFIX must name an installed LLVM 22 with every target"
if [ -z "${CLANG22:-}" ] && [ "$arch" != linux-x86_64 ]; then
  . "$ROOT/build/msc.sh"
  CLANG22="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")/bin/clang++" || fail "no clang22"
fi
CLANG22="${CLANG22:-/usr/local/mavergreen/clang22/bin/clang++}"

lv="$(sed -n 's/^set(LLVM_PACKAGE_VERSION \([0-9.]*\))$/\1/p' "$config")"
[ -n "$lv" ] || fail "$config names no LLVM version"
cv="$("$CLANG22" --version | sed -n '1s/.*clang version \([0-9][0-9.]*\).*/\1/p')"
[ -n "$cv" ] || fail "$CLANG22 --version names no clang version"
lmm="$(echo "$lv" | cut -d. -f1-2)"
cmm="$(echo "$cv" | cut -d. -f1-2)"
[ "$lmm" = "$cmm" ] || fail "LLVM_PREFIX is LLVM $lv but $CLANG22 is clang $cv"

tmp="${TMPDIR:-/tmp}"
REMILL_STAGE="${REMILL_STAGE:-${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}/remill-build-$arch/stage}"
if [ ! -e "$REMILL_STAGE/bin/remill-lift" ]; then
  echo "SKIP: LLVM $lmm agrees, but $REMILL_STAGE has no remill-lift to check; tests/test-remill-build.sh $arch builds it"
  exit 77
fi
if [ "$runs" = no ]; then
  echo "SKIP: LLVM $lmm agrees, but $cannot"; exit 77
fi
major="${lv%%.*}"
lift="$REMILL_STAGE/bin/remill-lift"
sem="$REMILL_STAGE/share/remill/$major/semantics/aarch64.bc"
[ -x "$lift" ] || fail "no $lift"
[ -f "$sem" ] || fail "no $sem"
T="$(mktemp -d "${TMPDIR:-/tmp}/llvm-versions-agree.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir "$T/same" "$T/other"
cp "$sem" "$T/same/aarch64.bc"
cp "$sem" "$T/other/aarch64.bc"

# platform: LLVM 22.1.8's writeIdentificationBlock (lib/Bitcode/Writer/BitcodeWriter.cpp) writes the
#           producer, "LLVM22.1.8", first and as Char6, which puts the major's first digit at bits
#           158-163 of the bitstream; '2' (54) differs from '1' (53) in its two low bits, bits 6 and
#           7 of byte 19. Measured: XOR 0xC0 on byte 19 of an `llvm-as` output made `llvm-bcanalyzer
#           -dump` read "record string = 'LLVM12.1.8'", and `llvm-dis` still read the module. A
#           macosx-triple `llvm-as` output starts de c0 17 0b, the Darwin bitcode wrapper; that its
#           third word is the bitstream's offset is UNVERIFIED.
u8() { od -An -tu1 -j"$2" -N1 "$1" | tr -d ' '; }
f="$T/other/aarch64.bc"
off=0
if [ "$(od -An -tx1 -N4 "$f" | tr -d ' ')" = dec0170b ]; then
  off=$(($(u8 "$f" 8) + 256 * $(u8 "$f" 9) + 65536 * $(u8 "$f" 10)))
fi
at=$((off + 19))
b="$(u8 "$f" "$at")"
printf "\\$(printf %o $((b ^ 192)))" | dd of="$f" bs=1 seek="$at" conv=notrunc 2> /dev/null
producer="$("$LLVM_PREFIX/bin/llvm-bcanalyzer" -dump "$f" | sed -n "s/.*record string = 'LLVM\([0-9.]*\)'.*/\1/p" | head -1)"
case "$producer" in
  "$major".*|'') fail "could not rewrite the producer of a copy of aarch64.bc (it reads '$producer')" ;;
esac

# platform: 1f2003d5 is AArch64's NOP.
"$lift" --arch aarch64 --bytes 1f2003d5 --semantics_dir "$T/same" --ir_out "$T/same.ll" \
  > "$T/same.log" 2>&1 || { cat "$T/same.log" >&2; fail "remill-lift exited nonzero with its own semantics"; }
[ -s "$T/same.ll" ] || fail "remill-lift wrote no IR with its own semantics"
rc=0
# platform: glog's LOG(FATAL) aborts, and a shell reports its child's abort on its own stderr.
sh -c '"$@" > "$0" 2>&1' "$T/other.log" \
  "$lift" --arch aarch64 --bytes 1f2003d5 --semantics_dir "$T/other" --ir_out "$T/other.ll" \
  2> /dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "remill-lift lifted with semantics from LLVM $producer"
grep -q "LLVM$producer" "$T/other.log" \
  || { cat "$T/other.log" >&2; fail "remill-lift exited $rc but did not name the semantics' LLVM $producer"; }

echo "PASS: test-llvm-versions-agree (LLVM $lv, clang $cv)"
