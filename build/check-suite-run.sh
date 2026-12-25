#!/bin/sh
# platform: host-agnostic -- CI-only: it reads the log of shipyard's run-repo-tests.sh
#   usage: sh build/check-suite-run.sh LOG EXPECTED-SKIPS
#          Run from the repo's root after its suite, whose output LOG holds: the runner passes a run in
#          which any test skipped, and this does not. Each line of EXPECTED-SKIPS is a test that skips on
#          this kind of host, and why. Exits 1, naming every one, when another test skipped, an expected
#          one passed, or a test in tests/ has neither passed nor skipped.
set -eu
[ "$#" -eq 2 ] && [ -r "$1" ] && [ -r "$2" ] || { echo "usage: check-suite-run.sh LOG EXPECTED-SKIPS" >&2; exit 2; }
bad=0
finding() { echo "check-suite-run: $*" >&2; bad=$((bad + 1)); }
said() { awk -v t="$1" '$2 == t && $1 ~ /^(PASS|SKIP|FAIL)$/ { r = $1 } END { print r }' "$log"; }
log=$1 list=$2 skips=0 passes=0
while read -r t why; do
  [ -n "$why" ] || finding "$list gives no reason for $t"
  case "$(said "$t")" in
    SKIP) skips=$((skips + 1)) ;;
    '') finding "$t was expected to skip, and has no result" ;;
    *) finding "$t was expected to skip, and did not" ;;
  esac
done < "$list"
for t in tests/*.sh; do
  ! awk -v t="$t" '$1 == t { f = 1 } END { exit !f }' "$list" || continue
  case "$(said "$t")" in
    PASS) passes=$((passes + 1)) ;;
    SKIP) finding "$t skipped, and is not expected to" ;;
    FAIL) finding "$t failed" ;;
    *) finding "$t has no result" ;;
  esac
done
[ "$bad" -eq 0 ] || exit 1
echo "check-suite-run: $passes tests passed, and just the $skips expected to skip did"
