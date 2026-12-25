#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-avx2-to-core2.sh [x86_64|arm64|linux-x86_64]
#          Compiles tests/fixtures/avx2-add.c with -mavx2, lifts vec_add_i32's bytes with the
#          build-remill.sh stage REMILL_STAGE names (by default the one test-remill-build.sh leaves
#          for the arch, default x86_64; with no stage there it exits 77), and lowers the
#          lifted IR with clang22 for Core 2. On an x86_64 host it then checks the lowered code uses
#          no AVX and runs it, through tests/fixtures/verify-lowered.c, against a scalar reference.
#          Elsewhere it exits 77 after lowering. On a host that cannot run the arch it exits 77 first.
#          CLANG22 names a clang22 clang++ (default /usr/local/mavergreen/clang22/bin/clang++); its
#          clang and llvm-objdump are used.
#          The linux-x86_64 (ELF) variant runs: on a Linux Mint 27 x86_64 host, `sh
#          tests/test-avx2-to-core2.sh linux-x86_64` printed "PASS: test-avx2-to-core2 (vec_add_i32
#          lifted from AVX2, lowered to core2, 1025 lengths, up to 1024 elements, all equal; ...)".
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
if [ "$runs" = no ]; then
  echo "SKIP: $cannot"; exit 77
fi
case "$os" in
  Darwin) target=x86_64-apple-macos10.9 los=macos sym=_vec_add_i32 cfg= ldflags= ;;
  # platform: clang22's clang.cfg is for macOS, and glibc keeps libm apart. Measured on a Linux Mint
  #           27 x86_64 host: with the cfg, `clang -target x86_64-linux-gnu -E` took stdio.h from
  #           clang22's include/recaulk, and both tests' links failed with "ld64.lld: error: unknown
  #           argument '--hash-style=gnu'"; without it, linking a verify-lowered.o failed with
  #           "cannot open .../x86_64-unknown-linux-gnu/libclang_rt.builtins.a"; and without -lm,
  #           test-gaps.sh's roundsd link failed with "undefined symbol: trunc".
  Linux) target=x86_64-linux-gnu los=linux sym=vec_add_i32 cfg=--no-default-config
    ldflags="-rtlib=libgcc -lm" ;;
  *) echo "SKIP: no fixture variant for $os"; exit 77 ;;
esac

tmp="${TMPDIR:-/tmp}"
B="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
REMILL_STAGE="${REMILL_STAGE:-$B/remill-build-$arch/stage}"
if [ ! -e "$REMILL_STAGE/bin/remill-lift" ]; then
  echo "SKIP: $REMILL_STAGE has no remill-lift; tests/test-remill-build.sh $arch builds it"
  exit 77
fi
C22="$(dirname "${CLANG22:-/usr/local/mavergreen/clang22/bin/clang++}")"
CC="$C22/clang"
OBJDUMP="$C22/llvm-objdump"
[ -x "$CC" ] || fail "no $CC"
[ -x "$OBJDUMP" ] || fail "no $OBJDUMP"
F="$ROOT/tests/fixtures"
W="$B/remill-avx2-to-core2-$arch"
rm -rf "$W"
mkdir -p "$W"
TARGET="$cfg -target $target"
LOWER="$TARGET -march=core2 -mno-avx -mno-avx2 -O2"

# platform: AVX instructions are the ones with a v-prefixed (VEX- or EVEX-encoded) mnemonic or a ymm
#           operand; objdump's addresses, raw bytes, <symbol> annotations and # comments can look
#           like either.
avx_insns() {
  "$OBJDUMP" -d --no-show-raw-insn "$@" | awk -F'\t' 'NF >= 2 && $1 ~ /^ *[0-9a-f]+:/ {
      insn = $2 " " $3
      sub(/<.*/, "", insn); sub(/#.*/, "", insn)
      if ($2 ~ /^v[a-z]/ || insn ~ /ymm/) print
    }'
}

# shellcheck disable=SC2086
nice -n 19 "$CC" $TARGET -mavx2 -O2 -c "$F/avx2-add.c" -o "$W/avx2-add.o" \
  || fail "the fixture did not compile"
"$OBJDUMP" -d "$W/avx2-add.o" > "$W/avx2-add.dis"
grep -q '%ymm' "$W/avx2-add.dis" || fail "the fixture uses no ymm register; it would prove nothing"
[ -n "$(avx_insns "$W/avx2-add.o")" ] || fail "the AVX scan finds nothing in the AVX2 fixture"
[ -z "$("$OBJDUMP" -r "$W/avx2-add.o" | sed -n '/RELOCATION RECORDS FOR .*text]/,/^$/{/^[0-9a-f]/p;}')" ] \
  || fail "the fixture's text has relocations, so its bytes do not stand alone"
addr="$(sed -n "s/^\([0-9a-f]*\) <$sym>:\$/\1/p" "$W/avx2-add.dis")"
[ -n "$addr" ] || fail "no $sym in the fixture's disassembly"
hex="$(awk -v s="<$sym>:" '$2 == s { f = 1; next } f && /^$/ { exit } f {
    sub(/^ *[0-9a-f]+: */, ""); n = split($0, w, /[ \t]+/)
    for (i = 1; i <= n && w[i] ~ /^[0-9a-f][0-9a-f]$/; i++) printf "%s", w[i]
  }' "$W/avx2-add.dis")"
[ -n "$hex" ] || fail "extracted no bytes of $sym"
addr=$((0x$addr))
fn="sub_$(printf %x "$addr")"

"$REMILL_STAGE/bin/remill-lift" --arch amd64_avx --os "$los" --bytes "$hex" --address "$addr" \
  --ir_out "$W/f.ll" > "$W/lift.log" 2>&1 \
  || { cat "$W/lift.log" >&2; fail "remill-lift exited nonzero"; }
grep -q "^define .*@$fn(" "$W/f.ll" || fail "the lifted IR defines no $fn"
[ "$(grep -c '^define .*@sub_' "$W/f.ll")" -eq 1 ] && ! grep -q '^declare .*@sub_' "$W/f.ll" \
  || fail "remill-lift made more than one trace of $sym"
# platform: remill v6.0.1's State holds RSP at 2312 and RIP at 2472, the offsets verify-lowered.c is
#           written for.
grep -q 'ptr %state, i64 2312' "$W/f.ll" && grep -q 'ptr %state, i64 2472' "$W/f.ll" \
  || fail "State layout changed: the lifted IR puts RSP or RIP elsewhere than verify-lowered.c does"

# shellcheck disable=SC2086
nice -n 19 "$CC" $LOWER -c "$W/f.ll" -o "$W/lowered.o" > "$W/lower.log" 2>&1 \
  || { cat "$W/lower.log" >&2; fail "clang22 did not lower the lifted IR for core2"; }

if [ "$cpu" != x86_64 ]; then
  echo "SKIP: lifted and lowered $sym, but this $cpu CPU cannot run the x86_64 checks"
  exit 77
fi

# shellcheck disable=SC2086
nice -n 19 "$CC" $LOWER -DLIFTED="$fn" -DENTRY="$addr" -c "$F/verify-lowered.c" -o "$W/verify-lowered.o" \
  > "$W/verify.log" 2>&1 || { cat "$W/verify.log" >&2; fail "verify-lowered.c did not compile"; }
avx="$(avx_insns "$W/lowered.o" "$W/verify-lowered.o")"
[ -z "$avx" ] || { echo "$avx" >&2; fail "the core2 objects still use AVX"; }

# shellcheck disable=SC2086
nice -n 19 "$CC" $TARGET $ldflags "$W/verify-lowered.o" "$W/lowered.o" -o "$W/verify-lowered" \
  > "$W/link.log" 2>&1 || { cat "$W/link.log" >&2; fail "verify-lowered did not link"; }
rc=0
"$W/verify-lowered" > "$W/run.log" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || { cat "$W/run.log" >&2; fail "the lowered lifted code exited $rc"; }

echo "PASS: test-avx2-to-core2 ($sym lifted from AVX2, lowered to core2, $(cat "$W/run.log"))"
