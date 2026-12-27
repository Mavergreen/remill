#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-check-x86-results.sh
#          Checks that tests/x86-suite/check-results.sh passes a run that did what the expected results
#          say, whether or not the CPU ran an instruction it does not report, and refuses one with a
#          failure or a fault they do not name, an expected failure that passed or is gone, a pass that
#          tested nothing, an AVX test that ran without AVX, a missing test, or an exit status that its
#          tests do not explain; that warn-untested.sh warns of what a CPU left untested; and that the checker reads the expectations for
#          each platform, including the omitted tests and NaN sign counts for arm64.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-x86-results.XXXXXX")"
trap 'rm -rf "$T"' EXIT
line() {  # NAME FAILED RUNS NATIVE_SIGILL LIFTED_SIGILL COMPARED BYTES
  echo "COUNT $1 failed=$2 runs=$3 native_sigill=$4 lifted_sigill=$5 native_fault=0 lifted_signal=0 lifted_error=0 compared=$6 bytes=$7"
}
{
  echo '[ RUN      ] Tests/ADD_2'
  line ADD_2 0 128 0 0 128 4801f0
  line DIV_2 1 128 0 0 128 f7f6
  line PCMPGTQ_1 0 128 128 0 0 660f3837c1
  line PCMPGTQ_mem_1 0 128 128 0 0 660f3837c1
  line POPCNT_1 0 128 0 0 128 0fa2f30fb8c7
  line MULX_2 0 128 128 0 0 c4e27bf6d3
  line VPMASK_1 0 128 128 0 0 c4e2758c
  echo 'EXIT 1'
} > "$T/good"
cat > "$T/expected" <<'E2'
# a comment

tests amd64 7
tests amd64_avx 900
fails * DIV_2 divides by zero
fails amd64_avx VADD_2 is only in the other
needs SSE4.2 * PCMPGTQ_*
asks POPCNT amd64 POPCNT_1
needs BMI2 * MULX_*
needs AVX2 * VPMASK_*
E2
C="$ROOT/tests/x86-suite/check-results.sh"
check() {  # FEATURE...
  rc=0
  sh "$C" amd64 "$T/run" "$T/list" SSE "$@" > "$T/out" 2>&1 || rc=$?
}
passes() {  # MESSAGE FEATURE...
  m=$1; shift
  check "$@"
  [ "$rc" -eq 0 ] && grep -qF "$m" "$T/out" || { cat "$T/out" >&2; fail "it exits $rc for a good run, or does not say '$m'"; }
}
refused() {  # RUN-SED LIST-SED MESSAGE FEATURE...
  sed "$1" "$T/good" > "$T/run"
  sed "$2" "$T/expected" > "$T/list"
  m=$3; shift 3
  check "$@"
  [ "$rc" -eq 1 ] && grep -qF "$m" "$T/out" || { cat "$T/out" >&2; fail "it exits $rc, not 1 saying '$m'"; }
}
cp "$T/good" "$T/run"; cp "$T/expected" "$T/list"
passes "1 tests passed, 1 failed as expected, 5 tested nothing"
passes "amd64: tested nothing for want of: SSE4.2 (2 tests), POPCNT (1), BMI2 (1), AVX2 (1)"
sed '/PCMPGTQ/s/native_sigill=128/native_sigill=0/; /PCMPGTQ/s/compared=0/compared=128/' "$T/good" > "$T/run"
passes "4 tests passed, 1 failed as expected, 2 tested nothing" SSE4.2 POPCNT
ran() { sed "/$1/s/native_sigill=128/native_sigill=0/; /$1/s/compared=0/compared=128/" "$T/good"; }
ran MULX > "$T/run"
passes "2 tests passed, 1 failed as expected, 4 tested nothing"
passes "1 of those that passed need a feature this CPU does not report, but has"
ran VPMASK > "$T/run"
passes "2 tests passed, 1 failed as expected, 4 tested nothing" AVX1.0

warns() {  # WARNING LOG-LINE...
  m=$1; shift
  printf '%s\n' "$@" > "$T/log"
  sh "$ROOT/tests/x86-suite/warn-untested.sh" "$T/log" > "$T/out" || fail "warn-untested.sh failed"
  printf '%s' "$m" | cmp -s - "$T/out" || { cat "$T/out" >&2; fail "warn-untested.sh does not say '$m'"; }
}
cp "$T/good" "$T/run"
check
warns "::warning::The x86 suite did not check every instruction, for this CPU lacks some. amd64: SSE4.2 (2 tests), POPCNT (1), BMI2 (1), AVX2 (1).
" "$(cat "$T/out")"
warns "::warning::The x86 suite did not check every instruction, for this CPU lacks some. amd64: BMI2 (8 tests). amd64_avx: AVX2 (90 tests), FMA (12).
" 'check-results: amd64: tested nothing for want of: BMI2 (8 tests)' 'check-results: amd64_avx: tested nothing for want of: AVX2 (90 tests), FMA (12)'
warns "::warning::The x86 suite did not check every instruction, for this CPU lacks some. amd64: BMI2 (8 tests). amd64_avx: AVX (every test).
" 'check-results: amd64: tested nothing for want of: BMI2 (8 tests)' 'SKIP: this CPU has no AVX, so the AVX tests did not run; the others passed'
# platform: Mac OS X 10.9's sed, in a UTF-8 locale, stops at a byte that is not UTF-8: "RE error: illegal byte sequence".
bad="$(printf 'a\377b')"
LC_ALL=en_US.UTF-8
export LC_ALL
warns "::warning::The x86 suite did not check every instruction, for this CPU lacks some. amd64: BMI2 (8 tests).
" "$bad" 'check-results: amd64: tested nothing for want of: BMI2 (8 tests)'
unset LC_ALL
warns "" 'check-results: amd64: 3999 tests passed, 0 failed as expected, 0 tested nothing for want of a CPU feature' 'PASS: test-x86-suite linux-x86_64'

refused '/ADD_2/s/compared=128/compared=1/' '' "ADD_2 did not account for all runs"
grep -q '0 tests passed' "$T/out" || fail "an incomplete comparison was counted as a pass"
refused '/ADD_2/s/failed=0/failed=1/' '' "ADD_2 failed"
refused '/ADD_2/s/lifted_sigill=0/lifted_sigill=1/' '' "ADD_2 failed: an illegal instruction in its lifted code"
refused '/DIV_2/s/failed=1/failed=0/' '' "DIV_2 passed, and was expected to fail"
refused '/COUNT DIV_2/d' 's/amd64 7/amd64 6/' "no test is DIV_2"
refused '/COUNT ADD_2/d' '' "6 tests ran, not 7"
refused '/ADD_2/s/runs=128/runs=0/; /ADD_2/s/compared=128/compared=0/' '' "ADD_2 tested nothing"
refused '' '' "PCMPGTQ_1 tested nothing" SSE4.2
refused '/VPMASK/s/native_sigill=128/native_sigill=0/; /VPMASK/s/compared=0/compared=128/' '' "VPMASK_1 tested something, though this CPU lacks AVX2"
refused '/MULX/s/failed=0/failed=1/' '' "MULX_2 failed"
refused '/MULX/s/compared=0/compared=127/; /MULX/s/native_sigill=128/native_sigill=1/' '' "MULX_2 tested only some of its inputs"
refused '/ADD_2/s/native_fault=0/native_fault=128/; /ADD_2/s/compared=128/compared=0/' '' "ADD_2 failed: the CPU faulted"
refused '/ADD_2/s/native_fault=0/native_fault=128/' '' "ADD_2 failed: the CPU faulted"
refused '/ADD_2/s/lifted_error=0/lifted_error=1/' '' "ADD_2 failed: its lifted code faulted or stopped"
refused '/ADD_2/s/lifted_signal=0/lifted_signal=1/' '' "ADD_2 failed: its lifted code faulted or stopped"
refused '/DIV_2/s/failed=1/failed=0/; /DIV_2/s/native_fault=0/native_fault=128/' '' "exited with 1, though no test failed"
refused 's/EXIT 1/EXIT 0/' '' "exited with 0, though a test failed"
refused '/EXIT/d' '' "does not end with the exit status"
refused '/ADD_2/s/native_sigill=0/native_sigill=1/' '' "ADD_2 tested only some of its inputs"
refused '' /POPCNT/d "POPCNT_1 asks CPUID"
refused '/POPCNT/s/0fa2//' '' "POPCNT_1 does not ask CPUID"
refused '/POPCNT/p' '' "POPCNT_1 ran twice"
faulted='/ADD_2/s/native_fault=0/native_fault=32/; /ADD_2/s/lifted_error=0/lifted_error=32/'
sed "$faulted" "$T/good" > "$T/run"
{ cat "$T/expected"; echo 'faults * ADD_2'; } > "$T/list"
passes "1 tests passed, 1 failed as expected, 5 tested nothing"
refused "$faulted" '' "ADD_2 failed: the CPU faulted"
refused '/ADD_2/s/native_fault=0/native_fault=32/; /ADD_2/s/lifted_error=0/lifted_error=31/' '$a\
faults * ADD_2
' "ADD_2 failed: the CPU faulted"
refused '' '$a\
faults * ADD_2
' "ADD_2 did not fault"
refused "$faulted; /ADD_2/s/lifted_signal=0/lifted_signal=1/" '$a\
faults * ADD_2
' "ADD_2 failed: its lifted code faulted or stopped"
sed '/ADD_2/s/4801f0/0fa2/' "$T/good" > "$T/run"
{ cat "$T/expected"; echo 'asks - * ADD_2'; } > "$T/list"
passes "1 tests passed, 1 failed as expected, 5 tested nothing"

refused '' '/^tests/d' "do not say how many tests there are"
refused '' 's/ divides by zero//' "cannot read this line of the expected results: fails * DIV_2"
refused d '' "0 tests ran, not 7"

nan='/ADD_2/s/bytes=/nan_signs=4 bytes=/'
sed "$nan" "$T/good" > "$T/run"
{ cat "$T/expected"; echo 'nan-signs * ADD_2 4'; } > "$T/list"
passes "1 tests differed only in NaN signs"
refused "$nan" '' "ADD_2 had 4 NaN sign differences"
refused '' '$a\
nan-signs * ADD_2 4
' "ADD_2 had 0 NaN sign differences"
refused "$nan; /ADD_2/s/failed=0/failed=1/" '$a\
nan-signs * ADD_2 4
' "ADD_2 failed"
absent='/ADD_2/s/compared=128/compared=0 absent=1/'
sed "$absent" "$T/good" > "$T/run"
{ cat "$T/expected"; echo 'absent * ADD_2'; } > "$T/list"
passes "1 tests had no lifted code for this target"
refused "$absent" '' "ADD_2 has no lifted code"
refused '' '$a\
absent * ADD_2
' "ADD_2 has lifted code"

cat "$ROOT/tests/x86-suite/expected" "$ROOT/tests/x86-suite/expected-linux" "$ROOT/tests/x86-suite/expected-arm64" > "$T/both"
while read -r kind a rest; do
  case "$kind" in
    ''|'#'*) ;;
    tests|needs|asks|faults|absent|nan-signs) ;;
    fails) [ "$rest" != "${rest#* }" ] || fail "tests/x86-suite/expected gives no reason for: $rest" ;;
    *) fail "tests/x86-suite/expected: cannot read '$kind $a $rest'" ;;
  esac
done < "$T/both"
echo "PASS: test-check-x86-results"
