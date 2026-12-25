#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-check-suite-run.sh
#          Checks that build/check-suite-run.sh passes a suite's log in which just the expected tests
#          skipped, and refuses one where another skipped, an expected one did not or has no result, or
#          a test in the tree has none; and that tests/expected-skips-linux names tests that are there.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-suite-run.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tests/lib"
for t in a pkg mac gaps; do : > "$T/tests/test-$t.sh"; done
: > "$T/tests/lib/helper.sh"
printf '%s\n' 'tests/test-mac.sh runs a Mac program' 'tests/test-gaps.sh runs one, too' > "$T/tests/skips"
good='PASS tests/test-a.sh [3s]
SKIP tests/test-gaps.sh (unmet prerequisites) [1s]
SKIP tests/test-mac.sh (macOS-only)
PASS tests/test-pkg.sh [340s]
run-repo-tests: ten slowest
  340s tests/test-pkg.sh'
check() {  # LOG
  printf '%s\n' "$1" > "$T/log"
  rc=0
  (cd "$T" && sh "$ROOT/build/check-suite-run.sh" log tests/skips) > "$T/out" 2>&1 || rc=$?
}
refused() {  # SED-SCRIPT MESSAGE
  check "$(printf '%s\n' "$good" | sed "$1")"
  [ "$rc" -eq 1 ] && grep -qF "$2" "$T/out" || { cat "$T/out" >&2; fail "after '$1' it exits $rc, not 1 saying '$2'"; }
}
check "$good"
[ "$rc" -eq 0 ] || { cat "$T/out" >&2; fail "it exits $rc for a good run"; }
refused 's/^PASS\(.*pkg.sh\)/SKIP\1 (unmet prerequisites)/' "tests/test-pkg.sh skipped, and is not expected to"
refused 's/^SKIP\(.*gaps.sh\)/PASS\1/' "tests/test-gaps.sh was expected to skip, and did not"
refused '/gaps.sh/d' "tests/test-gaps.sh was expected to skip, and has no result"
refused '/^PASS.*a.sh/d' "tests/test-a.sh has no result"
refused 's/^PASS\(.*a.sh\)/CACHED\1/' "tests/test-a.sh has no result"
refused 's/^PASS\(.*a.sh\)/FAIL\1 (exit 1)/' "tests/test-a.sh failed"
refused d "tests/test-pkg.sh has no result"
printf '%s\n' 'tests/test-gone.sh was here' >> "$T/tests/skips"
refused '' "tests/test-gone.sh was expected to skip, and has no result"
echo 'tests/test-mac.sh' > "$T/tests/skips"
refused '' "tests/skips gives no reason for tests/test-mac.sh"
rm "$T/log"
rc=0
(cd "$T" && sh "$ROOT/build/check-suite-run.sh" log tests/skips) > "$T/out" 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "it passes with no log"

while read -r t why; do
  [ -f "$ROOT/$t" ] && [ -n "$why" ] || fail "tests/expected-skips-linux: no test, or no reason, in '$t $why'"
done < "$ROOT/tests/expected-skips-linux"
echo "PASS: test-check-suite-run"
