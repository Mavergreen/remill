#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-gaps.sh [x86_64|arm64|linux-x86_64]
#          With the build-remill.sh stage REMILL_STAGE names (by default the one
#          test-remill-build.sh leaves for the arch, default x86_64; with no stage there it
#          exits 77), checks that:
#          - remill-lift refuses bytes that do not decode (0x06, PUSH ES, which remill's amd64
#            decoder rejects): it exits nonzero, names the address and the bytes, and writes no IR;
#          - remill-lift refuses VROUNDSD, which decodes but has no semantics: it exits nonzero,
#            names the iform and the address, and writes no IR;
#          - remill-lift lifts `ud2; ud2`, which decodes and whose semantics trap, to a call of
#            __remill_error;
#          - CPUID and RDTSC lift to calls of __remill_sync_hyper_call and link against a stub;
#          - ROUNDSD (tests/fixtures/roundsd.c, all four rounding-mode immediates) and PMINUW
#            (tests/fixtures/pminuw.c, 128-bit operands), and each with its source in memory
#            (roundsd-mem.c, pminuw-mem.c), lift, lower with clang22 for Core 2 to code
#            with neither instruction, and on an x86_64 CPU with SSE4.1 run, through
#            tests/fixtures/verify-gap.c, equal to the fixtures' native code over 500+ inputs each.
#          An arm64 CPU runs neither the fixtures nor code for Core 2, so for arm64 it stops after lowering:
#          tests/test-x86-suite.sh runs what those instructions lift to there. On an x86_64 CPU with no SSE4.1 it exits
#          77 after lowering, and on a host that cannot run the arch, first. CLANG22 names a clang22 clang++ (default
#          /usr/local/mavergreen/clang22/bin/clang++); its clang and llvm-objdump are used.
#          The linux-x86_64 (ELF) variant runs: on a Linux Mint 27 x86_64 host, `sh tests/test-gaps.sh
#          linux-x86_64` printed both comparisons ("roundsd: 559 inputs, 4 rounding modes each, all
#          128 bits equal to native", "pminuw: 514 input pairs of 8 lanes, all equal to native") and
#          "PASS: test-gaps (...)".
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
if [ "$runs" = no ]; then
  echo "SKIP: $cannot"; exit 77
fi
case "$os" in
  Darwin) target=x86_64-apple-macos10.9 los=macos pre=_ cfg= ldflags= ;;
  # platform: clang22's clang.cfg is for macOS, and glibc keeps libm apart. Measured on a Linux Mint
  #           27 x86_64 host: with the cfg, `clang -target x86_64-linux-gnu -E` took stdio.h from
  #           clang22's include/recaulk, and both tests' links failed with "ld64.lld: error: unknown
  #           argument '--hash-style=gnu'"; without it, linking a verify-lowered.o failed with
  #           "cannot open .../x86_64-unknown-linux-gnu/libclang_rt.builtins.a"; and without -lm,
  #           test-gaps.sh's roundsd link failed with "undefined symbol: trunc".
  Linux) target=x86_64-linux-gnu los=linux pre= cfg=--no-default-config
    ldflags="-rtlib=libgcc -lm" ;;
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
W="$B/remill-gaps-$arch"
rm -rf "$W"
mkdir -p "$W"
TARGET="$cfg -target $target"
LOWER="$TARGET -march=core2 -mno-avx -mno-avx2 -O2"

# platform: objdump's addresses, raw bytes and comments can look like a mnemonic.
gap_insns() {
  "$OBJDUMP" -d --no-show-raw-insn "$@" | awk -F'\t' 'NF >= 2 && $1 ~ /^ *[0-9a-f]+:/ {
      if ($2 ~ /^v?(roundsd|pminuw)( |$)/) print
    }'
}

hyper_call() {
  "$LIFT" --arch amd64 --os "$los" --bytes "$2" --ir_out "$W/$1.ll" > "$W/$1.log" 2>&1 \
    || { cat "$W/$1.log" >&2; fail "cannot lift $1"; }
  grep -q 'call .*@__remill_sync_hyper_call(' "$W/$1.ll" || fail "$1 lost its sync hyper-call"
  # shellcheck disable=SC2086
  "$CC" $TARGET $ldflags -Wno-override-module "$W/$1.ll" "$F/hyper-call.c" -o "$W/$1" || fail "$1 IR did not link"
}

undecodable() {
  rc=0
  "$LIFT" --arch amd64 --os "$los" --bytes 06 --address 4096 --ir_out "$W/undecodable.ll" \
    > "$W/undecodable.log" 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "remill-lift exited 0 on bytes that do not decode (06)"
  grep -q '0x1000' "$W/undecodable.log" && grep -q 'bytes 06' "$W/undecodable.log" \
    || { cat "$W/undecodable.log" >&2; fail "remill-lift's refusal of 06 names not its address and bytes"; }
  [ ! -e "$W/undecodable.ll" ] || fail "remill-lift refused 06 but wrote IR anyway"
}

# spec: patches/remill/0006-roundsd.patch -- it adds only ROUNDSD's legacy forms, so VROUNDSD still
#       has no semantics.
unsupported() {
  rc=0
  "$LIFT" --arch amd64_avx --os "$los" --bytes c4e3790bc000c3 --address 4096 \
    --ir_out "$W/unsupported.ll" > "$W/unsupported.log" 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "remill-lift exited 0 on VROUNDSD, which has no semantics"
  grep -q 'VROUNDSD_XMMdq_XMMdq_XMMq_IMMb at 0x1000' "$W/unsupported.log" \
    || { cat "$W/unsupported.log" >&2; fail "remill-lift's refusal of VROUNDSD names not its iform and address"; }
  [ ! -e "$W/unsupported.ll" ] || fail "remill-lift refused VROUNDSD but wrote IR anyway"
}

# platform: UD2 decodes, and remill's semantics for it call __remill_error.
ud2() {
  "$LIFT" --arch amd64 --os "$los" --bytes 0f0b0f0b --address 4096 --ir_out "$W/ud2.ll" \
    > "$W/ud2.log" 2>&1 || { cat "$W/ud2.log" >&2; fail "remill-lift refused ud2; ud2"; }
  grep -q 'call .*@__remill_error(' "$W/ud2.ll" || fail "ud2 did not lift to a call of __remill_error"
}

gap() {
  name=$1 func=$2 def=$3
  sym="$pre$func"
  G="$W/$name"
  mkdir -p "$G"
  # shellcheck disable=SC2086
  nice -n 19 "$CC" $TARGET -msse4.1 -O2 -c "$F/$name.c" -o "$G/native.o" \
    || fail "$name.c did not compile"
  "$OBJDUMP" -d "$G/native.o" > "$G/native.dis"
  echo "$4" | while IFS= read -r want; do
    grep -Eq "$want" "$G/native.dis" || { echo "FAIL: $name.c has no $want; it would prove nothing" >&2; exit 1; }
  done || exit 1
  [ -z "$("$OBJDUMP" -r "$G/native.o" | sed -n '/RELOCATION RECORDS FOR .*text]/,/^$/{/^[0-9a-f]/p;}')" ] \
    || fail "$name.c's text has relocations, so its bytes do not stand alone"
  addr="$(sed -n "s/^\([0-9a-f]*\) <$sym>:\$/\1/p" "$G/native.dis")"
  [ -n "$addr" ] || fail "no $sym in $name.c's disassembly"
  hex="$(awk -v s="<$sym>:" '$2 == s { f = 1; next } f && /^$/ { exit } f {
      sub(/^ *[0-9a-f]+: */, ""); n = split($0, w, /[ \t]+/)
      for (i = 1; i <= n && w[i] ~ /^[0-9a-f][0-9a-f]$/; i++) printf "%s", w[i]
    }' "$G/native.dis")"
  [ -n "$hex" ] || fail "extracted no bytes of $sym"
  addr=$((0x$addr + 4096))
  fn="sub_$(printf %x "$addr")"

  "$LIFT" --arch amd64 --os "$los" --bytes "$hex" --address "$addr" --ir_out "$G/f.ll" \
    > "$G/lift.log" 2>&1 || { cat "$G/lift.log" >&2; fail "remill-lift exited nonzero on $name.c"; }
  grep -q "^define .*@$fn(" "$G/f.ll" || fail "the lifted IR of $name.c defines no $fn"
  [ "$(grep -c '^define .*@sub_' "$G/f.ll")" -eq 1 ] && ! grep -q '^declare .*@sub_' "$G/f.ll" \
    || fail "remill-lift made more than one trace of $sym"
  # platform: remill-lift exits 0 when an instruction did not lift, leaving a call of
  #           __remill_error.
  ! grep -q '@__remill_error(' "$G/f.ll" || { grep -E 'call .*(hyper_call|__remill_error)' "$G/f.ll" >&2
    fail "remill-lift exited 0, but the lifted IR of $name.c ends in __remill_error"; }
  # platform: remill v6.0.1's State holds RSP at 2312 and RIP at 2472, the offsets verify-gap.c is
  #           written for.
  grep -q 'ptr %state, i64 2312' "$G/f.ll" && grep -q 'ptr %state, i64 2472' "$G/f.ll" \
    || fail "State layout changed: the lifted IR puts RSP or RIP elsewhere than verify-gap.c does"

  # shellcheck disable=SC2086
  nice -n 19 "$CC" $LOWER -c "$G/f.ll" -o "$G/lowered.o" > "$G/lower.log" 2>&1 \
    || { cat "$G/lower.log" >&2; fail "clang22 did not lower $name.c's lifted IR for core2"; }
  # shellcheck disable=SC2086
  nice -n 19 "$CC" $LOWER "-D$def" -DNATIVE="$func" -DLIFTED="$fn" -DENTRY="$addr" -c "$F/verify-gap.c" \
    -o "$G/verify-gap.o" > "$G/verify.log" 2>&1 \
    || { cat "$G/verify.log" >&2; fail "verify-gap.c did not compile for $name"; }
  left="$(gap_insns "$G/lowered.o" "$G/verify-gap.o")"
  [ -z "$left" ] || { echo "$left" >&2; fail "the core2 objects for $name still use ROUNDSD or PMINUW"; }
  [ -n "$(gap_insns "$G/native.o")" ] || fail "the instruction scan finds nothing in $name.c's native code"
  [ "$runs" = yes ] || return 0

  # shellcheck disable=SC2086
  nice -n 19 "$CC" $TARGET $ldflags "$G/verify-gap.o" "$G/lowered.o" "$G/native.o" -o "$G/verify-gap" \
    > "$G/link.log" 2>&1 || { cat "$G/link.log" >&2; fail "verify-gap did not link for $name"; }
  rc=0
  "$G/verify-gap" > "$G/run.log" 2>&1 || rc=$?
  [ "$rc" -eq 0 ] || { cat "$G/run.log" >&2; fail "$name's lowered lifted code exited $rc"; }
  echo "  $name: $(cat "$G/run.log")"
}

# platform: the fixtures' native code is SSE4.1, which not every x86_64 CPU has.
runs=no
if [ "$cpu" = x86_64 ]; then
  case "$os" in
    Darwin) sysctl -n machdep.cpu.features | grep -q 'SSE4\.1' && runs=yes ;;
    *) grep -q '\<sse4_1\>' /proc/cpuinfo && runs=yes ;; # It matched on that host: the comparisons ran.
  esac
fi

failed=
( undecodable ) || failed="$failed undecodable"
( unsupported ) || failed="$failed unsupported"
( ud2 ) || failed="$failed ud2"
( hyper_call cpuid 0fa2c3 ) || failed="$failed cpuid"
( hyper_call rdtsc 0f31c3 ) || failed="$failed rdtsc"
for g in "roundsd round_sd_all GAP_ROUNDSD" "roundsd-mem round_sd_all_mem GAP_ROUNDSD" \
  "pminuw min_epu16 GAP_PMINUW" "pminuw-mem min_epu16_mem GAP_PMINUW"; do
  # shellcheck disable=SC2086
  set -- $g
  case "$1" in
    roundsd|pminuw) from='%xmm' ;;
    *) from='\(%r' ;;
  esac
  case "$1" in
    roundsd*) want="roundsd[[:space:]]+\\\$0x0, $from
roundsd[[:space:]]+\\\$0x1, $from
roundsd[[:space:]]+\\\$0x2, $from
roundsd[[:space:]]+\\\$0x3, $from" ;;
    pminuw*) want="pminuw[[:space:]]+$from" ;;
  esac
  ( gap "$1" "$2" "$3" "$want" ) || failed="$failed $1"
done
[ -z "$failed" ] || fail "these checks failed:$failed"
if [ "$arch" = arm64 ]; then
  echo "PASS: test-gaps arm64 (06 and VROUNDSD refused, ud2 trapped, CPUID and RDTSC linked, ROUNDSD and PMINUW, of registers and memory, lifted and lowered to core2)"
  exit 0
fi
if [ "$runs" != yes ]; then
  echo "SKIP: lifted and lowered the gap fixtures, but this CPU cannot run their native SSE4.1 code"
  exit 77
fi
echo "PASS: test-gaps (06 and VROUNDSD refused, ud2 trapped, CPUID and RDTSC linked, ROUNDSD and PMINUW, of registers and memory, lifted and lowered to core2)"
