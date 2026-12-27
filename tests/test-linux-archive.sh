#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-linux-archive.sh
#          Tests the Linux archive in REMILL_DIST, by default $MAVERICKS_BUILD_ROOT/remill-dist, as a user
#          has it. Checks its layout, its manifest and that nothing in it is a test's, unpacks it at a new
#          path beside llvm22 and libcxx22, and there runs build/check-images-linux.sh, smoke-linux.sh and,
#          for linux-x86_64, each test that takes a remill; none may skip but for a CPU without AVX, and a
#          "::warning::" names what the CPU left untested. Every library remill-lift loads must be of that
#          layout or the system's.
#          CLANG22 is as in test-gaps.sh (default: the clang22 components/clang22 pins). JOBS bounds
#          parallelism. Exits 77 with no archive, or on any host but x86_64 Linux.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
tmp="${TMPDIR:-/tmp}"
MB="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
A="$(ls "${REMILL_DIST:-$MB/remill-dist}"/remill-*-linux-x86_64.tar.gz 2> /dev/null)" \
  || { echo "SKIP: no Linux archive in ${REMILL_DIST:-$MB/remill-dist}"; exit 77; }
. "$ROOT/tests/lib/arch.sh"
test_arch linux-x86_64
[ "$runs" = yes ] || { echo "SKIP: $cannot"; exit 77; }
. "$ROOT/build/msc.sh"
V="${A##*/remill-}"
V="${V%-linux-x86_64.tar.gz}"
T="$(mktemp -d "${tmp%/}/remill-linux-archive.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT

tar -tvzf "$A" > "$T/list"
! grep -E '^[^l](....w|.......w)' "$T/list" >&2 || fail "the archive holds those files writable by group or world"
tar -tzf "$A" > "$T/names"
! grep -vE '^opt/(mavergreen/(remill(/.*)?)?)?$' "$T/names" >&2 || fail "those entries are not in opt/mavergreen/remill"
! grep -E '^opt/mavergreen/remill/deps|gtest|googletest|-tests$' "$T/names" >&2 || fail "the archive carries what it requires, or a test's files"
n="$(grep -c '\.sla$' "$T/names")" || :
[ "$n" -eq 6 ] || fail "the archive holds $n compiled specs, not 6"
mkdir "$T/a"
tar -xzf "$A" -C "$T/a"
S="$T/a/opt/mavergreen/remill"
for f in bin/remill-lift-22 share/remill/22/semantics/amd64_avx.bc share/remill/22/semantics/aarch64.bc \
  share/remill/llvm22.pin lib/libremill_bc.a lib/cmake/remill/remillConfig.cmake LICENSE NOTICE licenses/xed/LICENSE; do
  [ -f "$S/$f" ] || fail "the archive has no $f"
done
[ -L "$S/bin/remill-lift" ] || fail "bin/remill-lift is not a link"
rc=0
LC_ALL=C grep -rl InitGoogleTest "$S" >&2 || rc=$?
[ "$rc" -eq 1 ] || fail "the archive holds GoogleTest"
for r in "llvm22&gt;=$(cat "$ROOT/components/llvm22/version")" "libcxx22&gt;=$(cat "$ROOT/components/clang22/version")"; do
  grep -qF "<string>$r</string>" "$S/mavergreen.plist" || { cat "$S/mavergreen.plist" >&2; fail "the manifest does not require $r"; }
done

rc=0
LC_ALL=C grep -rlai recaulk "$S/bin" "$S/lib" > "$T/recaulk" || rc=$?
[ "$rc" -eq 1 ] || { cat "$T/recaulk" >&2; fail "those hold Recaulk, which NOTICE says is in the Mac's alone"; }
tr '\n' ' ' < "$S/NOTICE" | tr -s ' ' | grep -q "Recaulk.*In the Mac's remill-lift alone" || fail "NOTICE does not say whose Recaulk is"

LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch linux-x86_64)" || fail "no llvm22"
CLANG22="${CLANG22:-$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")/bin/clang++}" || fail "no clang22"
REMILL_STAGE="$S"
export LLVM_PREFIX CLANG22 REMILL_STAGE
. "$ROOT/tests/lib/sibling-products.sh"
sibling_products "$S" "$LLVM_PREFIX"
sh "$ROOT/build/check-images-linux.sh" "$S" || fail "the image gate refused the archive"
sh "$ROOT/tests/smoke-linux.sh" "$S" "$V" || fail "smoke-linux.sh failed"
mkdir "$T/link"
ln -s "$S/bin/remill-lift" "$T/link/remill-lift"
(cd / && env -i "$T/link/remill-lift" --arch ppc --bytes 7c632214 --ir_out "$T/ir") > "$T/log" 2>&1 \
  || { cat "$T/log" >&2; fail "remill-lift does not lift when run through a link"; }

# platform: with LD_TRACE_LOADED_OBJECTS set, glibc's loader prints "<name> => <path> (<address>)" for each
#           library, and does not run the program.
LD_TRACE_LOADED_OBJECTS=1 "$S/bin/remill-lift" > "$T/loads"
for l in libLLVM.so libc++.so.1 libc++abi.so.1; do
  [ "$(grep -c "^[[:space:]]*$l.* => ${S%/*}/" "$T/loads")" -eq 1 ] || { cat "$T/loads" >&2; fail "it does not load one $l from beside it"; }
done
! grep ' => ' "$T/loads" | grep -Ev " => (${S%/*}|/lib|/lib64|/usr/lib|/usr/lib64)/" >&2 || fail "remill-lift loads those from elsewhere"

# spec: INGREDIENTS.md, Linux archive, requires the loaded LLVM to be the sibling file.
soname="$(awk '/^[[:space:]]*libLLVM[.]so/ {print $1}' "$T/loads")"
mkdir "$T/other"
cp "$LLVM_PREFIX/lib/$soname" "$T/other/$soname"
reject_fallback() {
  rc=0
  LD_LIBRARY_PATH="$T/other" "$S/bin/remill-lift" --arch amd64 --bytes 4801d8 \
    --ir_out "$T/unexpected.ll" > "$T/log" 2>&1 || rc=$?
  [ "$rc" -eq 1 ] && grep -q 'Install Mavergreen llvm22 beside remill' "$T/log" && [ ! -e "$T/unexpected.ll" ] \
    || { cat "$T/log" >&2; fail "$1 sibling llvm22 did not stop the lift with a diagnostic (exit $rc)"; }
}
reject_fallback overridden
mv "${S%/*}/llvm22" "$T/fallback"
reject_fallback missing
mv "$T/fallback" "${S%/*}/llvm22"

[ -d "$MB/remill-linux-x86_64/src/remill/tests/X86" ] \
  || sh "$ROOT/build/fetch-upstreams.sh" "$MB/remill-linux-x86_64/src" || fail "fetch-upstreams.sh exited nonzero"
for t in test-llvm-versions-agree test-gaps test-lifted-code test-atomics test-avx2-to-core2 test-consumer test-x86-suite; do
  rc=0
  sh "$ROOT/tests/$t.sh" linux-x86_64 > "$T/log" 2>&1 || rc=$?
  cat "$T/log"
  [ "$t" != test-x86-suite ] || sh "$ROOT/tests/x86-suite/warn-untested.sh" "$T/log" || fail "warn-untested.sh failed"
  case "$rc" in
    0) [ "$t" != test-lifted-code ] || grep -q "AArch64: yes" "$T/log" || fail "test-lifted-code.sh checked no AArch64 code" ;;
    77) grep -q '^SKIP: this CPU has no AVX' "$T/log" || fail "$t.sh skipped" ;;
    *) fail "$t.sh exited $rc" ;;
  esac
done
if [ -n "${X86_FOR_ARM64:-}" ]; then
  sh "$ROOT/tests/x86-suite/check-ir.sh" record "$X86_FOR_ARM64"
fi
echo "PASS: test-linux-archive ($(wc -c < "$A" | tr -d ' ') byte archive)"
