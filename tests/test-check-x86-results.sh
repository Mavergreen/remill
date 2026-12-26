#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-check-x86-results.sh
#          Checks that tests/x86-suite/check-results.sh passes a run that did what the expected results
#          say, and refuses one with a failure they do not name, an expected failure that passed or is
#          gone, a pass that tested nothing, or a missing test; and that it can read
#          tests/x86-suite/expected, each of whose failures has a reason.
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
} > "$T/good"
cat > "$T/expected" <<'E2'
# a comment

tests amd64 5
tests amd64_avx 900
fails * DIV_2 divides by zero
fails amd64_avx VADD_2 is only in the other
needs SSE4.2 * PCMPGTQ_*
asks POPCNT amd64 POPCNT_1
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
passes "1 tests passed, 1 failed as expected, 3 tested nothing"
sed '/PCMPGTQ/s/native_sigill=128/native_sigill=0/; /PCMPGTQ/s/compared=0/compared=128/' "$T/good" > "$T/run"
passes "4 tests passed, 1 failed as expected, 0 tested nothing" SSE4.2 POPCNT

refused '/ADD_2/s/failed=0/failed=1/' '' "ADD_2 failed"
refused '/ADD_2/s/lifted_sigill=0/lifted_sigill=1/' '' "ADD_2 failed: an illegal instruction in its lifted code"
refused '/DIV_2/s/failed=1/failed=0/' '' "DIV_2 passed, and was expected to fail"
refused '/COUNT DIV_2/d' 's/amd64 5/amd64 4/' "no test is DIV_2"
refused '/COUNT ADD_2/d' '' "4 tests ran, not 5"
refused '/ADD_2/s/runs=128/runs=0/; /ADD_2/s/compared=128/compared=0/' '' "ADD_2 tested nothing"
refused '' '' "PCMPGTQ_1 tested nothing" SSE4.2
refused '/PCMPGTQ_mem/s/compared=0/compared=128/' '' "PCMPGTQ_mem_1 tested something, though this CPU lacks SSE4.2"
refused '/ADD_2/s/native_sigill=0/native_sigill=1/' '' "ADD_2 tested only some of its inputs"
refused '' /POPCNT/d "POPCNT_1 asks CPUID"
refused '/POPCNT/s/0fa2//' '' "POPCNT_1 does not ask CPUID"
refused '$p' '' "POPCNT_1 ran twice"
refused '' '/^tests/d' "do not say how many tests there are"
refused '' 's/ divides by zero//' "cannot read this line of the expected results: fails * DIV_2"
refused d '' "0 tests ran, not 5"

while read -r kind a rest; do
  case "$kind" in
    ''|'#'*) ;;
    tests|needs|asks) ;;
    fails) [ "$rest" != "${rest#* }" ] || fail "tests/x86-suite/expected gives no reason for: $rest" ;;
    *) fail "tests/x86-suite/expected: cannot read '$kind $a $rest'" ;;
  esac
done < "$ROOT/tests/x86-suite/expected"
echo "PASS: test-check-x86-results"
