#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-x86-suite.sh
#          Runs x86 machine code natively and as remill lifts it, and compares all of the state each
#          leaves: remill's own tests/X86 and what tests/x86-suite/gen-tests.py adds, about 4500 tests.
#          Holds the results to tests/x86-suite/expected, which names each test that fails, and each
#          that tests nothing on a CPU without some feature. Lifts with the semantics in REMILL_STAGE
#          (default: the stage test-darwin-slices.sh leaves), which must be the remill the programs were
#          built from.
#          X86_TESTS names a directory build-x86-tests.sh made (default: made here, from the tree that
#          stage was built from). The AVX tests run only on a CPU with AVX and when the directory has
#          them. LLVM_PREFIX and LIBCXX22_PREFIX are as in test-consumer.sh. CLANG22 names a clang22
#          clang++ (default /usr/local/mavergreen/clang22/bin/clang++).
#          Exits 77 on any host but an x86_64 Mac with SSE4.1, and with no stage; and, once the other
#          tests pass, on a CPU without AVX, unless X86_TESTS_AVX=no says not to run the AVX ones.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
if [ "$(uname -s)" != Darwin ] || [ "$(sysctl -n hw.optional.arm64 2> /dev/null)" = 1 ]; then
  echo "SKIP: only an x86_64 Mac can run the lifted and the native code"; exit 77
fi
features="$(sysctl -n machdep.cpu.features machdep.cpu.leaf7_features machdep.cpu.extfeatures 2> /dev/null | tr '\n' ' ')"
case " $features " in *" SSE4.1 "*) ;; *) echo "SKIP: this CPU has no SSE4.1, which many of the tests need"; exit 77 ;; esac
tmp="${TMPDIR:-/tmp}"
MB="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
S="${REMILL_STAGE:-$MB/remill-darwin-x86_64/remill}"
[ -f "$S/lib/cmake/remill/remillConfig.cmake" ] \
  || { echo "SKIP: no remill in $S; tests/test-darwin-slices.sh builds it"; exit 77; }
S="$(cd "$S" && pwd)"
LLVM_PREFIX="${LLVM_PREFIX:-$(sh "$ROOT/build/fetch-llvm22.sh" --arch x86_64)}" || fail "no llvm22"
export LLVM_PREFIX
LIBCXX22_PREFIX="${LIBCXX22_PREFIX:-$LLVM_PREFIX/deps/libcxx22}"
C22="$(dirname "${CLANG22:-/usr/local/mavergreen/clang22/bin/clang++}")"
[ -x "$C22/clang" ] || fail "no $C22/clang"

T="$(mktemp -d "${tmp%/}/remill-x86-suite.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
if [ -z "${X86_TESTS:-}" ]; then
  [ -d "$MB/remill-x86_64/src/remill/tests/X86" ] \
    || { echo "SKIP: no source tree in $MB/remill-x86_64/src; build/build.sh leaves it"; exit 77; }
  X86_TESTS="$T/programs"
  nice -n 19 sh "$ROOT/build/build-x86-tests.sh" "$MB/remill-x86_64/src" "$S" "$X86_TESTS" > "$T/out" 2>&1 \
    || { tail -40 "$T/out" >&2; fail "the test programs did not build"; }
fi
X86_TESTS="$(cd "$X86_TESTS" && pwd)"
(cd "$S" && shasum -a 256 -c "$X86_TESTS/remill.sha256") > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "$X86_TESTS was built from another remill than $S"; }

# spec: build/build-x86-tests.sh -- the programs' rpaths name deps/ beside them.
mkdir -p "$T/run/deps"
ln -s "$LLVM_PREFIX" "$T/run/deps/llvm22"
ln -s "$LIBCXX22_PREFIX" "$T/run/deps/libcxx22"

suite() {  # ARCH
  a=$1
  cp "$X86_TESTS/lift-$a-tests" "$X86_TESTS/run-$a-tests" "$T/run/"
  chmod +x "$T/run/lift-$a-tests" "$T/run/run-$a-tests" # an uploaded artifact keeps no modes
  "$T/run/lift-$a-tests" --arch "$a" --sem_dir "$S/share/remill/22/semantics" --bc_out "$T/$a.bc" > "$T/out" 2>&1 \
    || { tail -40 "$T/out" >&2; fail "the $a tests did not lift"; }
  # spec: tests/X86/CMakeLists.txt in remill's source -- -O0, so that a semantics' own operations run,
  #       not what an optimizer makes of them.
  "$C22/clang" -Wno-override-module -O0 -c "$T/$a.bc" -o "$T/$a.o" || fail "the lifted $a tests did not compile"
  "$C22/clang" -dynamiclib -nostdlib++ --ld-path="$C22/ld64.lld" -undefined dynamic_lookup \
    "$T/$a.o" -o "$T/lifted-$a.dylib" || fail "the lifted $a tests did not link"
  rc=0
  # platform: run-ARCH-tests looks each lifted test up by name in the whole process.
  GLOG_logtostderr=1 DYLD_INSERT_LIBRARIES="$T/lifted-$a.dylib" "$T/run/run-$a-tests" > "$T/$a.out" 2>&1 || rc=$?
  # platform: GoogleTest exits 1 when any test failed, as those tests/x86-suite/expected names do.
  case "$rc" in
    0|1) printf '\nEXIT %s\n' "$rc" >> "$T/$a.out" ;;
    *) tail -40 "$T/$a.out" >&2; fail "run-$a-tests exited $rc" ;;
  esac
  # shellcheck disable=SC2086 # one word per feature
  sh "$ROOT/tests/x86-suite/check-results.sh" "$a" "$T/$a.out" "$ROOT/tests/x86-suite/expected" $features > "$T/found" || {
    cat "$T/found" >&2
    echo "--- what the first of them printed" >&2
    t="$(sed -n 's/^check-results: [^ ]*: \([^ ]*\) failed.*/\1/p' "$T/found" | head -1)"
    [ -z "$t" ] || awk -v t="/$t" '/^\[ RUN / { on = substr($0, length($0) - length(t) + 1) == t } on' "$T/$a.out" | head -60 >&2
    fail "the $a tests"
  }
  cat "$T/found"
}

suite amd64
[ "${X86_TESTS_AVX:-}" != no ] || { echo "PASS: test-x86-suite (not AVX)"; exit 0; }
case " $features " in
  *" AVX1.0 "*) ;;
  *) echo "SKIP: this CPU has no AVX, so the AVX tests did not run; the others passed"; exit 77 ;;
esac
suite amd64_avx
echo "PASS: test-x86-suite"
