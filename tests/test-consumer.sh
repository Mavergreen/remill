#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-consumer.sh [x86_64|linux-x86_64]
#          Uses the remill prefix REMILL_STAGE names (a build.sh stage, or remill as installed or
#          unpacked) as another CMake project would, finding everything but llvm22 through its config
#          alone. Small programs that link remill from find_package(remill), directly and through a
#          static library, with nothing but the compiler's own flags for the target (cc-env.sh's for a
#          Mac), must pass build/check-images.sh, or check-images-linux.sh, and share one libc++ with
#          LLVM's shared library when they run. Installed elsewhere, they must load semantics and Sleigh
#          specs from the directory the config names or one relative to themselves, and say where they
#          looked when they name none. The installed config must refuse an LLVM of another major, and a
#          prefix with no libcxx22 unless REMILL_LIBCXX22_DIR names one.
#          LLVM_PREFIX names the llvm22 to use (default: the one fetch-llvm22.sh prints), and
#          LIBCXX22_PREFIX the libcxx22 (default: the one that llvm22 bundles or, for linux-x86_64, the one
#          beside it).
#          REMILL_STAGE defaults to the stage test-darwin-slices.sh leaves for x86_64, the default, and
#          test-remill-build.sh for linux-x86_64. With none there, or on a host that does not run the
#          arch, it exits 77.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
[ "$arch" != arm64 ] || { echo "usage: test-consumer.sh [x86_64|linux-x86_64]" >&2; exit 2; }
[ "$runs" = yes ] || { echo "SKIP: $cannot"; exit 77; }
tmp="${TMPDIR:-/tmp}"
MB="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
case "$arch" in
  x86_64) made="$MB/remill-darwin-x86_64/remill" by="test-darwin-slices.sh" ;;
  *) made="$MB/remill-build-$arch/stage" by="test-remill-build.sh $arch" ;;
esac
S="${REMILL_STAGE:-$made}"
[ -f "$S/lib/cmake/remill/remillConfig.cmake" ] || { echo "SKIP: no remill in $S; tests/$by builds it"; exit 77; }
LLVM_PREFIX="${LLVM_PREFIX:-$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")}" || fail "no llvm22"

T="$(mktemp -d "${tmp%/}/remill-consumer.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
die() { fail "$*"; }
. "$ROOT/tests/lib/sibling-products.sh"
if [ "$arch" = linux-x86_64 ]; then
  . "$ROOT/build/linux-env.sh"
  linux_env slice
  LIBCXX22_PREFIX="$libcxx_dir"
  # spec: build/remill-config-linux.cmake -- libc++, its headers and the flags that go with them are the
  #       config's to add; these find the compiler's own runtime and linker, and no more.
  # platform: clang22 links -lc++ by default and has none for Linux, so without -nostdlib++ CMake's own test
  #           of the compiler stops at "ld.lld: error: unable to find library -lc++".
  CFLAGS="--no-default-config --target=x86_64-unknown-linux-gnu" CXXFLAGS="$CFLAGS"
  LDFLAGS="-fuse-ld=lld --ld-path=${CXX%/*}/ld.lld -rtlib=libgcc --unwindlib=libgcc -nostdlib++"
  export CFLAGS CXXFLAGS LDFLAGS
  gate="check-images-linux.sh --any-path --any-glibc"
  rpaths='$ORIGIN/../../llvm22/x86_64-unknown-linux-gnu/lib;$ORIGIN/../../libcxx22/lib/x86_64-unknown-linux-gnu'
else
  . "$ROOT/build/darwin-env.sh"
  LIBCXX22_PREFIX="${LIBCXX22_PREFIX:-$LLVM_PREFIX/deps/libcxx22}"
  gate=check-images.sh
  rpaths='@loader_path/../../llvm22/lib;@loader_path/../../libcxx22/lib'
fi
[ -d "$S/deps/libcxx22" ] || sibling_products "$S" "$LLVM_PREFIX" "$LIBCXX22_PREFIX"

mkdir "$T/src"
cat > "$T/src/CMakeLists.txt" <<'EOC'
cmake_minimum_required(VERSION 3.16)
project(consumer CXX)
set(CMAKE_CXX_STANDARD 17)
find_package(remill CONFIG REQUIRED)
include_directories(SYSTEM ${LLVM_INCLUDE_DIRS})
add_executable(direct main.cc lift.cc)
target_link_libraries(direct PRIVATE remill)
add_library(lift STATIC lift.cc)
target_link_libraries(lift PRIVATE remill)
add_executable(indirect main.cc)
target_link_libraries(indirect PRIVATE lift)
install(TARGETS direct indirect)
EOC
cat > "$T/src/main.cc" <<'EOC'
int lift(const char *share);
int main(int argc, char **argv) { return lift(argc > 1 ? argv[1] : nullptr); }
EOC
# platform: libLLVM makes the error_code, so comparing it here compares its libc++'s
#           generic_category with this program's.
cat > "$T/src/lift.cc" <<'EOC'
#include <iostream>
#include <system_error>

#include <llvm/IR/LLVMContext.h>
#include <llvm/Support/MemoryBuffer.h>
#include <llvm/IR/Module.h>
#include <remill/Arch/Arch.h>
#include <remill/BC/Util.h>

int lift(const char *share) {
  if (!share) {
    remill::SetShareDirectory(REMILL_SHARE_DIR);
  } else if (*share) {
    remill::SetShareDirectory(share);
  }
  llvm::LLVMContext context;
  // amd64 reads semantics alone, and ppc a Sleigh spec before them.
  for (auto name : {"amd64", "ppc"}) {
    auto arch = remill::Arch::Get(context, "linux", name);
    auto semantics = remill::LoadArchSemantics(arch.get());
    std::cout << name << " semantics: " << semantics->size() << " functions\n";
  }
  auto missing = llvm::MemoryBuffer::getFile("/nonexistent/file");
  bool same = missing.getError() == std::errc::no_such_file_or_directory;
  std::cout << (same ? "one libc++" : "two libc++s") << "\n";
  return same ? 0 : 1;
}
EOC
configure() {  # BUILD REMILL_PREFIX LLVM_DIR ARGS...
  b=$1 p=$2 l=$3; shift 3
  "$CMAKE" -S "$T/src" -B "$b" -DCMAKE_BUILD_TYPE=Release -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF \
    -DCMAKE_AR="$AR" -DCMAKE_RANLIB="$RANLIB" -Dremill_DIR="$p/lib/cmake/remill" -DLLVM_DIR="$l" "$@" > "$T/out" 2>&1
}
says() { tr -s ' \n' '  ' < "$T/out" | grep -qF "$1" || { cat "$T/out" >&2; fail "the config does not say '$1'"; }; }
L="$LLVM_PREFIX/lib/cmake/llvm"

P="$T/products/consumer"
mkdir -p "$P"
sibling_products "$P" "$LLVM_PREFIX" "$LIBCXX22_PREFIX"
configure "$T/build" "$S" "$L" -DCMAKE_INSTALL_PREFIX="$P" -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
  "-DCMAKE_INSTALL_RPATH=$rpaths" \
  || { cat "$T/out" >&2; fail "find_package(remill) failed"; }
{ nice -n 19 "$CMAKE" --build "$T/build" && "$CMAKE" --install "$T/build"; } > "$T/out" 2>&1 \
  || { cat "$T/out" >&2; fail "the consumer did not build"; }
# platform: below CMake 3.17 (policy CMP0099) link options do not pass through a static library that
#           links PRIVATE, though libraries do.
bad=
for c in direct indirect; do
  rc=0
  (cd / && "$P/bin/$c") || rc=$?
  [ "$rc" -eq 0 ] || bad="$bad; $c exited $rc"
done
ln -s "$S" "$T/products/remill"
(cd / && "$P/bin/direct" ../../remill/share) || bad="$bad; direct does not take a share directory relative to itself"
! (cd / && "$P/bin/direct" '') > "$T/out" 2>&1 || bad="$bad; direct found semantics it was not told of"
grep -qF "$P/share/remill/22/semantics" "$T/out" || { cat "$T/out" >&2; bad="$bad; direct does not say where it looked"; }
sh "$ROOT/build/"$gate "$P" || bad="$bad; the gate refused them"
[ -z "$bad" ] || fail "consumers linked with default flags${bad}"

mkdir "$T/llvm21"
printf 'include("%s/LLVMConfig.cmake")\nset(LLVM_VERSION_MAJOR 21)\n' "$L" > "$T/llvm21/LLVMConfig.cmake"
! configure "$T/b21" "$S" "$T/llvm21" || fail "the config accepted LLVM 21"
says "remill was built with LLVM 22, but find_package(LLVM) found LLVM 21"

mkdir "$T/alone"
cp -R "$S" "$T/alone/remill"
rm -rf "$T/alone/remill/deps"
! configure "$T/balone" "$T/alone/remill" "$L" || fail "the config accepted a prefix with no libcxx22"
says "REMILL_LIBCXX22_DIR"
configure "$T/bvar" "$T/alone/remill" "$L" -DREMILL_LIBCXX22_DIR="$LIBCXX22_PREFIX" \
  || { cat "$T/out" >&2; fail "the config refused REMILL_LIBCXX22_DIR"; }

echo "PASS: test-consumer $arch"
