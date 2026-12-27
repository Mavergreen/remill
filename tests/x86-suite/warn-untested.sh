#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/x86-suite/warn-untested.sh LOG
#          LOG is what tests/test-x86-suite.sh printed. Prints one "::warning::" line, which GitHub shows on
#          the run's page, naming the features for want of which tests in it tested nothing, and how many
#          tests; nothing when there are none.
set -eu
[ "$#" -eq 1 ] && [ -r "$1" ] || { echo "usage: warn-untested.sh LOG" >&2; exit 2; }
# platform: in a UTF-8 locale a Mac's sed stops at a byte that is not UTF-8, which a test may print.
LC_ALL=C sed -n 's/^check-results: \([^ ]*: \)tested nothing for want of: \(.*\)/ \1\2./p
  s/^SKIP: this CPU has no AVX.*/ amd64_avx: AVX (every test)./p' "$1" | tr -d '\n' \
  | awk '{ print "::warning::The x86 suite did not check every instruction, for this CPU lacks some." $0 }'
