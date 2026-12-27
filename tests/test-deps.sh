#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-deps.sh [x86_64|arm64|linux-x86_64]
#          Default: x86_64 on every host; lib/arch.sh says which hosts skip which arch. A host that
#          cannot run the arch builds and checks what needs no run, then exits 77.
#          JOBS (default 2) bounds the build's parallelism.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
die() { fail "$*"; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
if [ "$arch" != x86_64 ] && [ -z "${LLVM_PREFIX:-}" ]; then
  LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")" || fail "no llvm22 for $arch"
  export LLVM_PREFIX
fi

tmp="${TMPDIR:-/tmp}"
W="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}/remill-deps-$arch"
MAVERICKS_SOURCE_CACHE="${MAVERICKS_SOURCE_CACHE:-${TMPDIR:-/tmp}/mavergreen-remill-sources}"
JOBS="${JOBS:-2}"
export MAVERICKS_SOURCE_CACHE JOBS
rm -rf "$W/prefix" "$W/nopy" "$W/probe"
mkdir -p "$W/probe"

rc=0
sh "$ROOT/build/build-deps.sh" --arch sparc "$W/src" "$W/nopy" > /dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "an unknown arch exited $rc, not 2"

start="$(date +%s)"
rc=0
PYTHON3=/nonexistent sh "$ROOT/build/build-deps.sh" --arch "$arch" "$W/src" "$W/nopy" 2> "$W/probe/nopy.err" || rc=$?
took=$(($(date +%s) - start))
[ "$rc" -ne 0 ] || fail "a missing PYTHON3 did not make the build exit nonzero"
[ "$took" -le 5 ] || fail "a missing PYTHON3 took ${took}s to fail"
grep -q python-315 "$W/probe/nopy.err" || { cat "$W/probe/nopy.err" >&2; fail "the PYTHON3 error does not name python-315"; }
[ ! -e "$W/nopy" ] || fail "work started before PYTHON3 was checked"

sh "$ROOT/build/fetch-upstreams.sh" "$W/src" || fail "fetch-upstreams.sh exited nonzero"
. "$ROOT/build/python3.sh"
# platform: the order mbuild lists sources in is the order they are in libxed.a.
PYTHONPATH="$W/src/mbuild" PYTHONDONTWRITEBYTECODE=1 "$PYTHON3" -c '
import glob, sys, mbuild
glob.glob = lambda *a, **k: ["b.c", "a.c"]
sys.exit(mbuild.glob("*.c") != ["a.c", "b.c"])' || fail "mbuild lists files in the order the file system does"
mkdir -p "$W/probe/unpinned/mbuild"
: > "$W/probe/unpinned/mbuild/__init__.py"
PYTHONPATH="$W/probe/unpinned" sh "$ROOT/build/build-deps.sh" --arch "$arch" "$W/src" "$W/prefix" || fail "build-deps.sh exited nonzero"

for f in lib/libxed.a lib/libgflags.a lib/libglog.a lib/cmake/XED/XEDConfig.cmake \
         lib/cmake/gflags/gflags-config.cmake lib/cmake/glog/glog-config.cmake; do
  [ -f "$W/prefix/$f" ] || fail "missing $f"
done
cache="$W/prefix.build/glog/CMakeCache.txt"
grep -q '^WITH_UNWIND:[A-Z]*=none$' "$cache" || fail "$cache is not glog's, configured with WITH_UNWIND=none"
! grep '^Unwind_[A-Z_]*:' "$cache" >&2 || fail "glog looked for a libunwind on this host"
shared="$(find "$W/prefix" -name '*.dylib' -o -name '*.so' -o -name '*.so.*')"
[ -z "$shared" ] || fail "shared libraries in a static prefix: $shared"

cat > "$W/probe/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.16)
project(probe CXX)
set(CMAKE_CXX_STANDARD 17)
# The same order and variables as remill's CMakeLists.txt.
find_package(XED CONFIG REQUIRED)
find_package(glog CONFIG REQUIRED)
set(GFLAGS_USE_TARGET_NAMESPACE ON)
find_package(gflags CONFIG REQUIRED)
add_executable(probe probe.cc)
target_link_libraries(probe PRIVATE XED::XED glog::glog gflags::gflags)
EOF
cat > "$W/probe/probe.cc" <<'EOF'
#include <cstdio>
#include <gflags/gflags.h>
#include <glog/logging.h>
extern "C" {
#include <xed/xed-interface.h>
}

DEFINE_string(word, "unset", "echoed back");

int main(int argc, char **argv) {
  google::ParseCommandLineFlags(&argc, &argv, true);
  google::InitGoogleLogging(argv[0]);
  xed_tables_init();
  const xed_uint8_t nop = 0x90;
  xed_decoded_inst_t inst;
  xed_decoded_inst_zero(&inst);
  xed_decoded_inst_set_mode(&inst, XED_MACHINE_MODE_LONG_64, XED_ADDRESS_WIDTH_64b);
  if (xed_decode(&inst, &nop, 1) != XED_ERROR_NONE) return 1;
  std::printf("%s %s\n", FLAGS_word.c_str(),
              xed_iclass_enum_t2str(xed_decoded_inst_get_iclass(&inst)));
  return 0;
}
EOF
(
  # platform: a shell ignores set -e in a command left of ||.
  die() { echo "$*" >&2; exit 1; }
  if [ "$arch" = linux-x86_64 ]; then
    . "$ROOT/build/linux-env.sh"
    linux_env slice
    LDFLAGS="$LDFLAGS $libcxx_rpath"
  else
    . "$ROOT/build/darwin-env.sh"
    if [ "$arch" = arm64 ]; then
      lib="$LLVM_PREFIX/deps/libcxx22/lib"
      LDFLAGS="$LDFLAGS -nostdlib++ $lib/libc++.1.dylib -Wl,-rpath,$lib"
    fi
  fi
  "$CMAKE" -S "$W/probe" -B "$W/probe/b" -DCMAKE_PREFIX_PATH="$W/prefix" \
    -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF > "$W/probe/configure.log" &&
  "$CMAKE" --build "$W/probe/b" > "$W/probe/build.log"
) || { cat "$W/probe"/*.log >&2 || :; fail "the probe did not build"; }
for p in XED glog gflags; do
  grep -q "^${p}_DIR:[A-Z]*=$W/prefix/" "$W/probe/b/CMakeCache.txt" || fail "$p was not found in the built prefix"
done
if [ "$arch" != linux-x86_64 ]; then
  . "$ROOT/build/msc.sh"
  . "$ROOT/tests/lib/clang22-readers.sh"
  MAVERICKS_ALLOW_ARCHS="$arch" sh "$SHIPYARD/assert_binary_compatible.sh" "$W/probe/b/probe" \
    || fail "the probe is not 10.9 compatible"
  if [ "$runs" = no ]; then
    echo "SKIP: $arch XED, gflags and glog are built and link, but $cannot"; exit 77
  fi
fi

out="$("$W/probe/b/probe" --word=hello)" || fail "the probe exited nonzero"
[ "$out" = "hello NOP" ] || fail "the probe printed '$out', not 'hello NOP'"

echo "PASS: test-deps $arch"
