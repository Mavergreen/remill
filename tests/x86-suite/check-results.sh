#!/bin/sh
# platform: host-agnostic -- run on Mac OS X 10.9 too, so POSIX sh and its awk
#   usage: sh tests/x86-suite/check-results.sh ARCH OUTPUT EXPECTED FEATURE...
#          Holds a run of run-ARCH-tests, whose output OUTPUT holds, to EXPECTED, on a CPU with those
#          FEATUREs (sysctl's names). Its COUNT lines say what each test did: gtest passes a test that
#          had no inputs, or whose instruction this CPU refused. Exits 1, naming every one, when
#          - a test failed, or its lifted code hit an illegal instruction, and EXPECTED does not say so;
#          - a test EXPECTED says fails passed, or is not there;
#          - a test tested nothing, unless EXPECTED says that it needs a feature this CPU lacks;
#          - a test needing a feature this CPU lacks tested something, or a line names no test;
#          - a test asks CPUID whether to run its instruction, and EXPECTED does not say what for, or
#            says so of one that does not ask;
#          - there are not as many tests as EXPECTED says.
#          EXPECTED's lines, in which ARCH may be `*` and NAME a shell pattern of whole names:
#            tests ARCH NUMBER
#            fails ARCH NAME REASON...
#            needs FEATURE ARCH NAME        this CPU refuses the instruction without it
#            asks FEATURE ARCH NAME         the test jumps over the instruction without it
set -eu
[ "$#" -ge 4 ] && [ -r "$2" ] && [ -r "$3" ] || { echo "usage: check-results.sh ARCH OUTPUT EXPECTED FEATURE..." >&2; exit 2; }
arch=$1 out=$2 expected=$3
shift 3
grep -a '^COUNT ' "$out" | awk -v arch="$arch" -v features=" $* " -v expected="$expected" '
  function finding(s) { print "check-results: " arch ": " s; bad++ }
  function pattern(p) { gsub(/[.]/, "[.]", p); gsub(/[*]/, ".*", p); return "^" p "$" }
  BEGIN {
    want = -1
    while ((getline line < expected) > 0) {
      n = split(line, w, " ")
      if (n == 0 || w[1] ~ /^#/) continue
      if (w[1] == "tests" && n == 3) { if (w[2] == arch) want = w[3] + 0; continue }
      if (w[1] == "fails" && n > 3) { if (w[2] != arch && w[2] != "*") continue; k = "fails"; f = ""; p = w[3] }
      else if ((w[1] == "needs" || w[1] == "asks") && n == 4) {
        if (w[3] != arch && w[3] != "*") continue
        k = w[1]; f = w[2]; p = w[4]
      } else { finding("cannot read this line of the expected results: " line); continue }
      kind[++rules] = k; feature[rules] = f; name[rules] = p; re[rules] = pattern(p); used[rules] = 0
    }
    if (want < 0) finding("the expected results do not say how many tests there are")
  }
  {
    split("", v)
    for (i = 3; i <= NF; i++) { split($i, kv, "="); v[kv[1]] = kv[2] }
    t = $2; tests++; fails = 0; lacks = ""; jumps = 0; asked = 0
    if (t in seen) finding(t " ran twice")
    seen[t] = 1
    for (r = 1; r <= rules; r++) if (t ~ re[r]) {
      used[r] = 1
      if (kind[r] == "fails") { fails = 1; continue }
      if (kind[r] == "asks") asked = 1
      if (!index(features, " " feature[r] " ")) { lacks = feature[r]; if (kind[r] == "asks") jumps = 1 }
    }
    failed = v["failed"] + 0 > 0 || v["lifted_sigill"] + 0 > 0
    empty = v["compared"] + 0 == 0
    asks = v["bytes"] ~ /^(..)*0fa2/
    if (asks && !asked) finding(t " asks CPUID, and the expected results do not say what for")
    if (asked && !asks) finding(t " does not ask CPUID, though the expected results say so")
    if (failed && !fails) finding(t " failed" (v["lifted_sigill"] + 0 > 0 ? ": an illegal instruction in its lifted code" : ""))
    else if (fails && !failed) finding(t (empty ? " tested nothing" : " passed") ", and was expected to fail")
    else if (failed) known++
    else if (jumps) nothing++
    else if (lacks != "" && !empty) finding(t " tested something, though this CPU lacks " lacks)
    else if (lacks != "") nothing++
    else if (empty) finding(t " tested nothing")
    else if (v["native_sigill"] + 0 > 0) finding(t " tested only some of its inputs")
    else passed++
  }
  END {
    for (r = 1; r <= rules; r++) if (!used[r]) finding("no test is " name[r] ", which the expected results name")
    if (want >= 0 && tests != want) finding(tests + 0 " tests ran, not " want)
    print "check-results: " arch ": " passed + 0 " tests passed, " known + 0 " failed as expected, " nothing + 0 " tested nothing for want of a CPU feature"
    exit bad > 0
  }'
