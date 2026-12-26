#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-lifted-code.sh [x86_64|arm64|linux-x86_64]
#          With the stage REMILL_STAGE names, as in test-gaps.sh, checks the code that lifted instructions
#          become. PSHUFB, PAVGB, PAVGW, PMADDWD and PMADDUBSW, of registers and memory, and PSHUFB in a
#          loop that changes only what it shuffles, lift, and clang22 lowers them for Core 2 to one such
#          instruction each, not to code that takes one element at a time. Where that clang22 can compile
#          for AArch64, as a Linux host's can and a Mac's cannot, they become the AArch64 instructions
#          listed below too. tests/test-x86-suite.sh checks the results.
#          And PINSRB, PINSRW, PINSRD and PINSRQ of memory read the element, and nothing around it. Every
#          listed instruction has a RET after it, which reads 64 bits itself.
#          CLANG22 is as in test-gaps.sh. On a host that cannot run the arch it exits 77.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
[ "$runs" = yes ] || { echo "SKIP: $cannot"; exit 77; }
tmp="${TMPDIR:-/tmp}"
B="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
LIFT="${REMILL_STAGE:-$B/remill-build-$arch/stage}/bin/remill-lift"
[ -e "$LIFT" ] || { echo "SKIP: no $LIFT; tests/test-remill-build.sh $arch builds it"; exit 77; }
C22="$(dirname "${CLANG22:-/usr/local/mavergreen/clang22/bin/clang++}")"
[ -x "$C22/clang" ] && [ -x "$C22/llvm-objdump" ] || fail "no clang and llvm-objdump in $C22"
W="$(mktemp -d "${tmp%/}/remill-lifted-code.XXXXXX")"
trap 'rm -rf "$W"' EXIT

# platform: LLVM takes a function it cannot see to use any memory, State's too, and keeps what State holds
#           there. Those a program gives its lifted code for the ones declared here use none of State, so
#           this says so, and then a loop is compiled as in a whole program.
lift() {  # NAME HEX
  "$LIFT" --arch amd64 --os linux --bytes "$2" --address 4096 --ir_out "$W/$1.lifted.ll" > "$W/$1.log" 2>&1 \
    || { cat "$W/$1.log" >&2; fail "remill-lift refused $1"; }
  sed 's/^\(declare .*@__remill_[a-z0-9_]*(.*)\).*$/\1 nounwind willreturn memory(none)/' "$W/$1.lifted.ll" > "$W/$1.ll"
  grep -q '^declare .*@__remill_.* memory(none)$' "$W/$1.ll" || fail "the lifted IR of $1 declares no __remill function"
}

mnemonics() {  # NAME CLANG-FLAG...
  name=$1
  shift
  nice -n 19 "$C22/clang" --no-default-config -Wno-override-module "$@" -O2 -c "$W/$name.ll" -o "$W/$name.o" \
    > "$W/$name.log" 2>&1 || { cat "$W/$name.log" >&2; fail "clang22 did not lower $name with $*"; }
  "$C22/llvm-objdump" -d --no-show-raw-insn "$W/$name.o" \
    | awk '/^ *[0-9a-f]+:/ { print $2 }' > "$W/$name.mnemonics"
  [ -s "$W/$name.mnemonics" ] || fail "$name lowered to nothing with $*"
}

a64=no
if "$C22/clang" --print-targets | grep -q '^ *aarch64 '; then a64=yes; fi

whole_vectors() {
  while read -r name hex x86 arm; do
    lift "$name" "$hex"
    mnemonics "$name" -target x86_64-none-elf -march=core2
    n="$(grep -cx "$x86" "$W/$name.mnemonics" || :)"
    [ "$n" -eq 1 ] || { cat "$W/$name.ll" >&2; fail "lifted $name has $n of $x86 for Core 2, not 1"; }
    [ "$a64" = yes ] || continue
    mnemonics "$name" -target aarch64-none-elf
    grep -qx "$arm" "$W/$name.mnemonics" || { cat "$W/$name.ll" >&2; fail "lifted $name has no $arm for AArch64"; }
  done << 'E'
pshufb 660f3800cbc3 pshufb tbl
pshufb-mem 660f38000fc3 pshufb tbl
pshufb-loop 660f6f1a660f6f0e660f3800cb660f7f0f4883c6104883c71048ffc975e6c3 pshufb tbl
pavgb 660fe0cbc3 pavgb urhadd
pavgb-mem 660fe00fc3 pavgb urhadd
pavgb-mmx 0fe0cbc3 pavgb urhadd
pavgw 660fe3cbc3 pavgw urhadd
pavgw-mem 660fe30fc3 pavgw urhadd
pavgw-mmx 0fe3cbc3 pavgw urhadd
pmaddwd 660ff5cbc3 pmaddwd smull
pmaddwd-mem 660ff50fc3 pmaddwd smull
pmaddwd-mmx 0ff5cbc3 pmullw smull
pmaddubsw 660f3804cbc3 pmaddubsw sqxtn
pmaddubsw-mem 660f38040fc3 pmaddubsw sqxtn
pmaddubsw-mmx 0f3804cbc3 pmaddubsw sqxtn
E
}

element_reads() {
  while read -r name hex size; do
    lift "$name" "$hex"
    reads="$(sed -n 's/.*call .*@__remill_read_memory_\([a-z0-9]*\)(.*/\1/p' "$W/$name.ll" | tr '\n' ' ')"
    [ "$reads" = "$size 64 " ] || fail "lifted $name and its RET read memory of these sizes, not $size and 64: $reads"
  done << 'E'
pinsrb 660f3a200f05c3 8
pinsrw 660fc40f05c3 16
pinsrd 660f3a220f01c3 32
pinsrq 66480f3a220f01c3 64
E
}

whole_vectors
element_reads
echo "PASS: test-lifted-code (Core 2; AArch64: $a64)"
