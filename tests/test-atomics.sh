#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-atomics.sh [x86_64|arm64|linux-x86_64]
#          With the build-remill.sh stage REMILL_STAGE names (by default the one
#          test-remill-build.sh leaves for the arch, default x86_64; with no stage there it
#          exits 77), lifts every instruction that an x86 processor makes atomic on memory
#          (tests/fixtures/atomics.h) and checks that:
#          - XADD, CMPXCHG, CMPXCHG8B and CMPXCHG16B change it by a __remill_fetch_and_add_* or
#            __remill_compare_exchange_memory_*, with or without LOCK;
#          - on two threads at once, through tests/fixtures/verify-atomics.c, those lose no change even
#            when __remill_atomic_begin and __remill_atomic_end do nothing, and nor does any of the
#            others when the two keep threads apart.
#          For arm64 the lifted code is compiled for arm64 and only it runs: no x86 code does there. On a host that cannot run the arch it
#          exits 77. CLANG22 names a clang22 clang++ (default
#          /usr/local/mavergreen/clang22/bin/clang++); its clang and llvm-objdump are used.
#          The linux-x86_64 (ELF) variant: on a Linux Mint 27 x86_64 host, with IR that a Mac's remill-lift
#          made of the same bytes, it printed "PASS: test-atomics (71 instructions, ...)", also when held
#          to one CPU; and with a Linux remill-lift.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
if [ "$runs" = no ]; then
  echo "SKIP: $cannot"; exit 77
fi
# platform: tests/test-gaps.sh -- it says why Linux needs these flags.
lower=
case "$os/$arch" in
  Darwin/arm64)
    target=x86_64-apple-macos10.9 los=macos cfg= ldflags=
    die() { fail "$*"; }
    . "$ROOT/build/darwin-env.sh"
    lower="$CFLAGS -O2" ldflags="$LDFLAGS" ;;
  Darwin/*) target=x86_64-apple-macos10.9 los=macos cfg= ldflags= ;;
  Linux/*) target=x86_64-linux-gnu los=linux cfg=--no-default-config ldflags="-rtlib=libgcc -pthread" ;;
  *) echo "SKIP: no fixture variant for $os"; exit 77 ;;
esac

tmp="${TMPDIR:-/tmp}"
B="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
REMILL_STAGE="${REMILL_STAGE:-$B/remill-build-$arch/stage}"
LIFT="$REMILL_STAGE/bin/remill-lift"
if [ ! -e "$LIFT" ]; then
  echo "SKIP: $REMILL_STAGE has no remill-lift; tests/test-remill-build.sh $arch builds it"
  exit 77
fi
C22="$(dirname "${CLANG22:-/usr/local/mavergreen/clang22/bin/clang++}")"
CC="$C22/clang"
OBJDUMP="$C22/llvm-objdump"
[ -x "$CC" ] || fail "no $CC"
[ -x "$OBJDUMP" ] || fail "no $OBJDUMP"
F="$ROOT/tests/fixtures"
W="$B/remill-atomics-$arch"
rm -rf "$W"
mkdir -p "$W"
NATIVE="$cfg -target $target -march=core2 -mno-avx -mno-avx2 -O2"
LOWER="${lower:-$NATIVE}"

# shellcheck disable=SC2086
"$CC" $NATIVE -c "$F/atomics.c" -o "$W/native.o" || fail "atomics.c did not compile"
"$OBJDUMP" -d "$W/native.o" > "$W/native.dis"
hex="$(awk '$2 == "<atomics>:" { f = 1; next } f && /^$/ { exit } f {
    sub(/^ *[0-9a-f]+: */, ""); n = split($0, w, /[ \t]+/)
    for (i = 1; i <= n && w[i] ~ /^[0-9a-f][0-9a-f]$/; i++) printf "%s", w[i]
  }' "$W/native.dis")"
[ -n "$hex" ] || fail "extracted no bytes of atomics"

"$LIFT" --arch amd64 --os "$los" --bytes "$hex" --address 4096 --ir_out "$W/f.ll" > "$W/lift.log" 2>&1 \
  || { cat "$W/lift.log" >&2; fail "remill-lift exited nonzero on atomics.c"; }
grep -q '^define .*@sub_1000(' "$W/f.ll" || fail "the lifted IR of atomics.c defines no sub_1000"
# platform: remill v6.0.1's State holds RSP at 2312 and RIP at 2472, the offsets verify-atomics.c is
#           written for.
grep -q 'ptr %state, i64 2312' "$W/f.ll" && grep -q 'ptr %state, i64 2472' "$W/f.ll" \
  || fail "State layout changed: the lifted IR puts RSP or RIP elsewhere than verify-atomics.c does"

failed=
# spec: tests/fixtures/atomics.h -- its WHOLE_OPS have XADD with LOCK and without in each size, and two
#       compare-exchanges of 64 bits, CMPXCHG8B's being the other.
calls() {
  n="$(grep -c "call .*@__remill_$1(" "$W/f.ll" || true)"
  [ "$n" -eq "$2" ] || { echo "FAIL: the lifted IR calls __remill_$1 $n times, not $2" >&2; failed=yes; }
}
for n in 8 16 32 64; do calls "fetch_and_add_$n" 2; done
calls compare_exchange_memory_8 1
calls compare_exchange_memory_16 1
calls compare_exchange_memory_32 1
calls compare_exchange_memory_64 2
calls compare_exchange_memory_128 1

# shellcheck disable=SC2086
nice -n 19 "$CC" $LOWER -Wno-override-module -c "$W/f.ll" -o "$W/lowered.o" > "$W/lower.log" 2>&1 \
  || { cat "$W/lower.log" >&2; fail "clang22 did not lower atomics.c's lifted IR"; }
# shellcheck disable=SC2086
nice -n 19 "$CC" $LOWER -Wall -Wextra -Werror -DLIFTED=sub_1000 -DENTRY=4096 -c "$F/verify-atomics.c" \
  -o "$W/verify.o" || fail "verify-atomics.c did not compile"
native="$W/native.o"
[ "$arch" != arm64 ] || native=
# shellcheck disable=SC2086
nice -n 19 "$CC" $LOWER $ldflags "$W/verify.o" "$W/lowered.o" ${native:+"$native"} -o "$W/verify" > "$W/link.log" 2>&1 \
  || { cat "$W/link.log" >&2; fail "verify-atomics did not link"; }
rc=0
"$W/verify" > "$W/run.log" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || { cat "$W/run.log" >&2; fail "two threads of lifted atomic instructions went wrong (exit $rc)"; }
[ -z "$failed" ] || exit 1
echo "PASS: test-atomics ($(cat "$W/run.log"))"
