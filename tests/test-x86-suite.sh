#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-x86-suite.sh [x86_64|linux-x86_64|arm64]
#          Runs x86 machine code natively and as remill lifts it, and compares all of the state each
#          leaves: remill's own tests/X86 and what tests/x86-suite/gen-tests.py adds, about 4500 tests.
#          Holds the results to tests/x86-suite/expected, which names each test that fails, and each
#          that tests nothing on a CPU without some feature. Lifts with the semantics in REMILL_STAGE
#          (default: the stage test-darwin-slices.sh leaves for x86_64, the default, and
#          test-remill-build.sh for linux-x86_64), which must be the remill the programs were
#          built from.
#          X86_TESTS names a directory build-x86-tests.sh made (default: made here, from the tree that
#          stage was built from). The AVX tests run only on a CPU with AVX and when the directory has
#          them. LLVM_PREFIX and LIBCXX22_PREFIX are as in test-consumer.sh. CLANG22 names a clang22
#          clang++ (default /usr/local/mavergreen/clang22/bin/clang++).
#          An arm64 Mac cannot run the native half, so linux-x86_64 prepares its run: X86_FOR_ARM64 names
#          a new directory, in which it leaves what the CPU did for four of the 128 flag settings per input
#          (ARCH.runs.gz), the CPU's features, the same lifted tests compiled for arm64 (lifted-ARCH.dylib) and the
#          digests of the semantics they were lifted with. arm64 runs those with the programs that
#          build-x86-tests.sh --arm64 makes, all in X86_TESTS, and holds them to `expected` and
#          `expected-arm64`. x87 and inline x86 assembly are not in them: LLVM compiles neither for arm64.
#          Exits 77 on a host that does not run the arch or has no SSE4.1, and with no stage; and, once the other
#          tests pass, on a CPU without AVX, unless X86_TESTS_AVX=no says not to run the AVX ones.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
[ "$runs" = yes ] || { echo "SKIP: $cannot"; exit 77; }
if [ "$arch" = arm64 ]; then
  [ -f "${X86_TESTS:-}/features" ] || { echo "SKIP: X86_TESTS names no directory with an x86 CPU's results"; exit 77; }
  features=" $(cat "$X86_TESTS/features") "
elif [ "$os" = Darwin ]; then
  features="$(sysctl -n machdep.cpu.features machdep.cpu.leaf7_features machdep.cpu.extfeatures 2> /dev/null | tr '\n' ' ')"
else
  # platform: Linux's names for the CPUID bits, turned into the Mac's, which tests/x86-suite/expected uses.
  features="$(sed -n 's/^flags[[:space:]]*: //p;/^flags/q' /proc/cpuinfo | tr ' ' '\n' | awk '
    BEGIN { m["avx"] = "AVX1.0"; m["abm"] = "LZCNT"; m["sse4_1"] = "SSE4.1"; m["sse4_2"] = "SSE4.2"
      for (n = split("avx2 fma f16c bmi1 bmi2 movbe popcnt osxsave", f, " "); n > 0; n--) m[f[n]] = toupper(f[n]) }
    $0 in m { print m[$0] }' | tr '\n' ' ')"
  # platform: Linux reports AVX only once it has set CR4.OSXSAVE, and lists no osxsave of its own.
  case " $features " in *" AVX1.0 "*) features="$features OSXSAVE " ;; esac
fi
case " $features " in *" SSE4.1 "*) ;; *) echo "SKIP: this CPU has no SSE4.1, which many of the tests need"; exit 77 ;; esac
tmp="${TMPDIR:-/tmp}"
MB="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
if [ "$arch" != linux-x86_64 ]; then
  made="$MB/remill-darwin-$arch/remill" by="test-darwin-slices.sh" src="$MB/remill-$arch/src" linux=
  sha256() { shasum -a 256 "$@"; }
else
  made="$MB/remill-build-$arch/stage" by="test-remill-build.sh $arch" src="$MB/remill-$arch/src" linux=--linux
  sha256() { sha256sum "$@"; }
fi
S="${REMILL_STAGE:-$made}"
[ -f "$S/lib/cmake/remill/remillConfig.cmake" ] || { echo "SKIP: no remill in $S; tests/$by builds it"; exit 77; }
S="$(cd "$S" && pwd)"
LLVM_PREFIX="${LLVM_PREFIX:-$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")}" || fail "no llvm22"
export LLVM_PREFIX
llvm22="$LLVM_PREFIX" libcxx22="$LLVM_PREFIX/deps/libcxx22"
[ "$arch" != linux-x86_64 ] || llvm22="$(cd "$LLVM_PREFIX/.." && pwd)" libcxx22="$LLVM_PREFIX/../../libcxx22"
libcxx22="$(cd "${LIBCXX22_PREFIX:-$libcxx22}" && pwd)" || fail "no libcxx22"
C22="$(dirname "${CLANG22:-/usr/local/mavergreen/clang22/bin/clang++}")"
[ "$arch" = arm64 ] || [ -x "$C22/clang" ] || fail "no $C22/clang"

T="$(mktemp -d "${tmp%/}/remill-x86-suite.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
if [ -z "${X86_TESTS:-}" ]; then
  [ -d "$src/remill/tests/X86" ] || { echo "SKIP: no source tree in $src; build/build.sh leaves it"; exit 77; }
  X86_TESTS="$T/programs"
  nice -n 19 sh "$ROOT/build/build-x86-tests.sh" $linux "$src" "$S" "$X86_TESTS" > "$T/out" 2>&1 \
    || { tail -40 "$T/out" >&2; fail "the test programs did not build"; }
fi
X86_TESTS="$(cd "$X86_TESTS" && pwd)"
(cd "$S" && sha256 -c "$X86_TESTS/remill.sha256") > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "$X86_TESTS was built from another remill than $S"; }
if [ "$arch" = arm64 ]; then
  (cd "$S" && sha256 -c "$X86_TESTS/semantics.sha256") > "$T/out" 2>&1 \
    || { cat "$T/out" >&2; fail "the tests in $X86_TESTS were lifted with other semantics than $S has"; }
fi
if [ -n "${X86_FOR_ARM64:-}" ]; then
  [ "$arch" = linux-x86_64 ] || fail "only linux-x86_64 prepares the arm64 run, not $arch"
  mkdir "$X86_FOR_ARM64" || fail "X86_FOR_ARM64=$X86_FOR_ARM64 cannot be made anew"
  X86_FOR_ARM64="$(cd "$X86_FOR_ARM64" && pwd)"
fi

# spec: build/build-x86-tests.sh -- the programs' rpaths name deps/ beside them.
mkdir -p "$T/run/deps"
ln -s "$llvm22" "$T/run/deps/llvm22"
ln -s "$libcxx22" "$T/run/deps/libcxx22"

expected="$ROOT/tests/x86-suite/expected" pinned=
if [ "$arch" != x86_64 ]; then
  expected="$T/expected"
  { grep -v '^tests ' "$ROOT/tests/x86-suite/expected"; cat "$ROOT/tests/x86-suite/expected-linux"; } > "$expected"
  [ "$arch" != arm64 ] || cat "$ROOT/tests/x86-suite/expected-arm64" >> "$expected"
fi
# platform: the CPUID test, which a Mac's suite has not, reads the APIC id, and that changes when the
#           thread moves to another CPU.
[ "$os" != Linux ] || pinned="taskset -c $(sed -n 's/^Cpus_allowed_list:[[:space:]]*\([0-9]*\).*/\1/p' /proc/self/status)"

compiled() {  # sets insert and option for the $a tests, lifted and compiled by the host that ran them natively
  lifted="$X86_TESTS/lifted-$a.dylib" insert="DYLD_INSERT_LIBRARIES=$X86_TESTS/lifted-$a.dylib"
  gzip -dc "$X86_TESTS/$a.runs.gz" > "$T/$a.runs" || fail "no record of the $a tests in $X86_TESTS"
  option="--replay=$T/$a.runs"
}

lift_and_compile() {  # sets the same, for the $a tests lifted here
  cp "$X86_TESTS/lift-$a-tests" "$T/run/"
  chmod +x "$T/run/lift-$a-tests"
  "$T/run/lift-$a-tests" --arch "$a" --sem_dir "$S/share/remill/22/semantics" --bc_out "$T/$a.bc" > "$T/out" 2>&1 \
    || { tail -40 "$T/out" >&2; fail "the $a tests did not lift"; }
  # spec: tests/X86/CMakeLists.txt in remill's source -- -O0, so that a semantics' own operations run,
  #       not what an optimizer makes of them.
  case "$os" in
    Darwin) lifted="$T/lifted-$a.dylib" insert="DYLD_INSERT_LIBRARIES=$T/lifted-$a.dylib" pic= ;;
    *) lifted="$T/lifted-$a.so" insert="LD_PRELOAD=$T/lifted-$a.so" pic="--no-default-config --target=x86_64-unknown-linux-gnu -fPIC" ;;
  esac
  if [ "$os" != Darwin ]; then
    # platform: the semantics are compiled for a program, whose every symbol is its own (dso_local), and lld
    #           refuses that in a shared library: "relocation R_X86_64_PC32 cannot be used against symbol
    #           '__remill_read_memory_8'".
    "$LLVM_PREFIX/bin/llvm-dis" "$T/$a.bc" -o "$T/$a.ll" && sed 's/ dso_local / /' "$T/$a.ll" > "$T/$a.shared.ll" \
      && "$LLVM_PREFIX/bin/llvm-as" "$T/$a.shared.ll" -o "$T/$a.bc" || fail "the lifted $a tests cannot be made a library's"
  fi
  # shellcheck disable=SC2086
  "$C22/clang" $pic -Wno-override-module -O0 -c "$T/$a.bc" -o "$T/$a.o" || fail "the lifted $a tests did not compile"
  if [ "$os" = Darwin ]; then
    "$C22/clang" -dynamiclib -nostdlib++ --ld-path="$C22/ld64.lld" -undefined dynamic_lookup "$T/$a.o" -o "$lifted"
  else
    "$C22/clang" --no-default-config --target=x86_64-unknown-linux-gnu -shared -fuse-ld=lld --ld-path="$C22/ld.lld" \
      -rtlib=libgcc "$T/$a.o" -lm -o "$lifted"
  fi || fail "the lifted $a tests did not link"
  option=
  [ -z "${X86_FOR_ARM64:-}" ] || option="--record=$T/$a.runs"
}

for_arm64() {  # leaves what an arm64 Mac needs for the $a tests in X86_FOR_ARM64
  "$T/run/lift-$a-tests" --arch "$a" --for_arch aarch64 --sem_dir "$S/share/remill/22/semantics" --bc_out "$T/$a.arm64.bc" \
    > "$T/out" 2>&1 || { tail -40 "$T/out" >&2; fail "the $a tests did not lift for arm64"; }
  (
    die() { fail "$*"; }
    arch=arm64
    . "$ROOT/build/darwin-env.sh"
    # shellcheck disable=SC2086
    "$CC" $CFLAGS -Wno-override-module -O0 -c "$T/$a.arm64.bc" -o "$T/$a.arm64.o" \
      && "$CC" $LDFLAGS -dynamiclib -undefined dynamic_lookup "$T/$a.arm64.o" -o "$X86_FOR_ARM64/lifted-$a.dylib"
  ) || fail "the lifted $a tests did not compile for arm64"
  gzip -c "$T/$a.runs" > "$X86_FOR_ARM64/$a.runs.gz"
  # shellcheck disable=SC2086 # one word per feature
  echo $features > "$X86_FOR_ARM64/features"
  (cd "$S" && sha256 share/remill/*/semantics/amd64*.bc) > "$X86_FOR_ARM64/semantics.sha256"
}

suite() {  # ARCH
  a=$1
  cp "$X86_TESTS/run-$a-tests" "$T/run/"
  chmod +x "$T/run/run-$a-tests" # an uploaded artifact keeps no modes
  if [ "$arch" = arm64 ]; then compiled; else lift_and_compile; fi
  rc=0
  # platform: run-ARCH-tests looks each lifted test up by name in the whole process.
  # shellcheck disable=SC2086
  $pinned env GLOG_logtostderr=1 "$insert" "$T/run/run-$a-tests" ${option:+"$option"} > "$T/$a.out" 2>&1 || rc=$?
  # platform: GoogleTest exits 1 when any test failed, as those tests/x86-suite/expected names do.
  case "$rc" in
    0|1) printf '\nEXIT %s\n' "$rc" >> "$T/$a.out" ;;
    *) tail -40 "$T/$a.out" >&2; fail "run-$a-tests exited $rc" ;;
  esac
  # shellcheck disable=SC2086 # one word per feature
  sh "$ROOT/tests/x86-suite/check-results.sh" "$a" "$T/$a.out" "$expected" $features > "$T/found" || {
    cat "$T/found" >&2
    echo "--- what the first of them printed" >&2
    t="$(sed -n 's/^check-results: [^ ]*: \([^ ]*\) failed.*/\1/p' "$T/found" | head -1)"
    [ -z "$t" ] || awk -v t="/$t" '/^\[ RUN / { on = substr($0, length($0) - length(t) + 1) == t } on' "$T/$a.out" | head -60 >&2
    fail "the $a tests"
  }
  cat "$T/found"
  [ -z "${X86_FOR_ARM64:-}" ] || for_arm64
}

suite amd64
[ "${X86_TESTS_AVX:-}" != no ] || { echo "PASS: test-x86-suite $arch (not AVX)"; exit 0; }
case " $features " in
  *" AVX1.0 "*) ;;
  *) echo "SKIP: this CPU has no AVX, so the AVX tests did not run; the others passed"; exit 77 ;;
esac
suite amd64_avx
echo "PASS: test-x86-suite $arch"
