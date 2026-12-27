#!/bin/sh
# platform: host-agnostic -- run on Mac OS X 10.9 too, so POSIX sh and its awk
#   usage: sh tests/x86-suite/check-results.sh ARCH OUTPUT EXPECTED FEATURE...
#          Holds a run of run-ARCH-tests, whose output OUTPUT holds, to EXPECTED, on a CPU that reports
#          those FEATUREs (sysctl's names). Its COUNT lines say what each test did: gtest passes a test
#          that had no inputs, or whose instruction this CPU refused. A last line, `EXIT STATUS`, is what
#          the program exited with. Exits 1, naming every one, when
#          - a test failed, its lifted code hit an illegal instruction or an error, or either code
#            faulted, and EXPECTED does not say that it fails;
#          - the program did not exit with 1 for a failed test and 0 for none;
#          - a test EXPECTED says fails passed, or is not there;
#          - a test EXPECTED says faults did not, or its lifted code did not report an error for just as many of
#            its inputs as the CPU faulted on;
#          - a test tested nothing, or only some of its inputs, unless EXPECTED says that it needs a
#            feature this CPU does not report, and nothing is what it tested;
#          - a test ran though it needs AVX1.0, AVX2, FMA or F16C and this CPU does not report AVX1.0;
#          - a line of EXPECTED names no test;
#          - a test asks CPUID whether to run its instruction, and EXPECTED does not say what for, or
#            says so of one that does not ask;
#          - there are not as many tests as EXPECTED says.
#          Prints how many did what and, for each feature that this CPU lacks, how many tested nothing.
#          EXPECTED's lines, in which ARCH may be `*` and NAME a shell pattern of whole names:
#            tests ARCH NUMBER
#            fails ARCH NAME REASON...
#            needs FEATURE ARCH NAME        a CPU without it refuses the instruction
#            asks FEATURE ARCH NAME         the test jumps over the instruction without it; `-` for one that
#                                           asks for nothing
#            faults ARCH NAME               the CPU faults on some of its inputs
#            absent ARCH NAME               replay has no lifted code for this test on this target
#            nan-signs ARCH NAME COUNT      exactly this many quiet NaNs differ only in sign in replay
# spec: mavericks-vm's docs/measured.md "What each cpu-isa level proves" -- under KVM a level is what the
#       guest is told: `none` runs BMI, and `avx` runs AVX2, FMA and BMI. So an instruction whose feature is
#       not reported may run, and then its test counts like any other. `none` faults on the AVX family.
set -eu
[ "$#" -ge 4 ] && [ -r "$2" ] && [ -r "$3" ] || { echo "usage: check-results.sh ARCH OUTPUT EXPECTED FEATURE..." >&2; exit 2; }
arch=$1 out=$2 expected=$3
shift 3
grep -a '^COUNT \|^EXIT ' "$out" | awk -v arch="$arch" -v features=" $* " -v expected="$expected" '
  function finding(s) { print "check-results: " arch ": " s; bad++ }
  function pattern(p) { gsub(/[.]/, "[.]", p); gsub(/[*]/, ".*", p); return "^" p "$" }
  function has(f) { return f == "-" || index(features, " " f " ") }
  BEGIN {
    want = -1; status = ""
    while ((getline line < expected) > 0) {
      n = split(line, w, " ")
      if (n == 0 || w[1] ~ /^#/) continue
      if (w[1] == "tests" && n == 3) { if (w[2] == arch) want = w[3] + 0; continue }
      if (w[1] == "fails" && n > 3) { if (w[2] != arch && w[2] != "*") continue; k = "fails"; f = ""; p = w[3] }
      else if (w[1] == "faults" && n == 3) { if (w[2] != arch && w[2] != "*") continue; k = "faults"; f = ""; p = w[3] }
      else if (w[1] == "absent" && n == 3) { if (w[2] != arch && w[2] != "*") continue; k = "absent"; f = ""; p = w[3] }
      else if (w[1] == "nan-signs" && n == 4 && w[4] ~ /^[1-9][0-9]*$/) {
        if (w[2] != arch && w[2] != "*") continue
        k = "nan-signs"; f = w[4]; p = w[3]
      }
      else if ((w[1] == "needs" || w[1] == "asks") && n == 4) {
        if (w[3] != arch && w[3] != "*") continue
        k = w[1]; f = w[2]; p = w[4]
      } else { finding("cannot read this line of the expected results: " line); continue }
      kind[++rules] = k; feature[rules] = f; name[rules] = p; re[rules] = pattern(p); used[rules] = 0
    }
    if (want < 0) finding("the expected results do not say how many tests there are")
  }
  $1 == "EXIT" { status = $2; next }
  {
    split("", v)
    for (i = 3; i <= NF; i++) { split($i, kv, "="); v[kv[1]] = kv[2] }
    t = $2; tests++; fails = 0; lacks = ""; jumps = 0; asked = 0; faults = 0
    absent = 0; signs = 0; before = bad + 0
    if (t in seen) finding(t " ran twice")
    seen[t] = 1
    for (r = 1; r <= rules; r++) if (t ~ re[r]) {
      used[r] = 1
      if (kind[r] == "fails") { fails = 1; continue }
      if (kind[r] == "faults") { faults = 1; continue }
      if (kind[r] == "absent") { absent = 1; continue }
      if (kind[r] == "nan-signs") { signs = feature[r]; continue }
      if (kind[r] == "asks") asked = 1
      if (!has(feature[r])) { lacks = feature[r]; if (kind[r] == "asks") jumps = 1 }
    }
    why = ""
    alike = faults && v["native_fault"] + 0 == v["lifted_error"] + 0
    if (faults && v["native_fault"] + 0 == 0) finding(t " did not fault, though the expected results say so")
    if (v["lifted_signal"] + 0 > 0 || v["lifted_error"] + 0 > 0 && !alike) why = ": its lifted code faulted or stopped"
    if (v["native_fault"] + 0 > 0 && !alike) why = ": the CPU faulted"
    if (v["lifted_sigill"] + 0 > 0) why = ": an illegal instruction in its lifted code"
    if (v["failed"] + 0 > 0) gtest_failed = 1
    failed = v["failed"] + 0 > 0 || why != ""
    empty = v["compared"] + 0 == 0
    if (v["absent"] + 0 != absent) finding(t (absent ? " has lifted code" : " has no lifted code"))
    if (!absent && !failed && v["runs"] + 0 != v["compared"] + v["native_sigill"])
      finding(t " did not account for all runs")
    if (absent && !empty) finding(t " compared results without lifted code")
    if (empty && lacks != "") signs = 0
    if (v["nan_signs"] + 0 != signs) finding(t " had " (v["nan_signs"] + 0) " NaN sign differences, expected " signs)
    asks = v["bytes"] ~ /^(..)*0fa2/
    if (asks && !asked) finding(t " asks CPUID, and the expected results do not say what for")
    if (asked && !asks) finding(t " does not ask CPUID, though the expected results say so")
    if (failed && !fails) finding(t " failed" why)
    else if (fails && !failed) finding(t (empty ? " tested nothing" : " passed") ", and was expected to fail")
    else if (failed) known++
    else if (absent) omitted++
    else if (jumps || lacks != "" && empty) { nothing++; without[lacks]++ }
    else if (lacks ~ /^(AVX1[.]0|AVX2|FMA|F16C)$/ && !has("AVX1.0")) finding(t " tested something, though this CPU lacks " lacks)
    else if (empty) finding(t " tested nothing")
    else if (v["native_sigill"] + 0 > 0) finding(t " tested only some of its inputs")
    else if (bad + 0 != before) next
    else if (signs) different++
    else { passed++; if (lacks != "") unreported++ }
  }
  END {
    for (r = 1; r <= rules; r++) if (!used[r]) finding("no test is " name[r] ", which the expected results name")
    if (status == "") finding("the output does not end with the exit status")
    else if (status != gtest_failed + 0) finding("the program exited with " status ", though " (gtest_failed ? "a" : "no") " test failed")
    if (want >= 0 && tests != want) finding(tests + 0 " tests ran, not " want)
    print "check-results: " arch ": " passed + 0 " tests passed, " known + 0 " failed as expected, " nothing + 0 " tested nothing for want of a CPU feature"
    if (omitted) print "check-results: " arch ": " omitted " tests had no lifted code for this target"
    if (different) print "check-results: " arch ": " different " tests differed only in NaN signs"
    for (r = 1; r <= rules; r++) if (feature[r] in without) {
      n = without[feature[r]]
      list = list (list == "" ? "" : ", ") feature[r] " (" n (list != "" ? "" : n == 1 ? " test" : " tests") ")"
      delete without[feature[r]]
    }
    if (list != "") print "check-results: " arch ": tested nothing for want of: " list
    if (unreported) print "check-results: " arch ": " unreported " of those that passed need a feature this CPU does not report, but has"
    exit bad > 0
  }'
