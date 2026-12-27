#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-sleigh.sh [x86_64|arm64|linux-x86_64]
#          Default: x86_64 on every host; lib/arch.sh says which hosts skip which arch. A host that
#          cannot run the arch builds and checks what needs no run, then exits 77.
#          test-sleigh-offline.sh checks that the configure needs no network.
#          JOBS (default 2) bounds the build's parallelism.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
if [ "$arch" != x86_64 ] && [ -z "${LLVM_PREFIX:-}" ]; then
  LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")" || fail "no llvm22 for $arch"
  export LLVM_PREFIX
fi

tmp="${TMPDIR:-/tmp}"
W="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}/remill-sleigh-$arch"
MAVERICKS_SOURCE_CACHE="${MAVERICKS_SOURCE_CACHE:-${TMPDIR:-/tmp}/mavergreen-remill-sources}"
JOBS="${JOBS:-2}"
export MAVERICKS_SOURCE_CACHE JOBS
rm -rf "$W/prefix" "$W/prefix.build" "$W/bad" "$W/probe"
mkdir -p "$W/probe/bin"

rc=0
sh "$ROOT/build/build-sleigh.sh" --arch sparc "$W/src" "$W/bad" > /dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "an unknown arch exited $rc, not 2"

sh "$ROOT/build/fetch-upstreams.sh" "$W/src" || fail "fetch-upstreams.sh exited nonzero"

# platform: stock 10.9 has no git: /usr/bin/git there is a stub that needs the Command Line Tools.
cat > "$W/probe/bin/git" <<EOF
#!/bin/sh
echo "\$*" >> "$W/probe/git-was-run"
exit 1
EOF
chmod +x "$W/probe/bin/git"

PATH="$W/probe/bin:$PATH" sh "$ROOT/build/build-sleigh.sh" --arch "$arch" "$W/src" "$W/prefix" \
  || fail "build-sleigh.sh exited nonzero"
[ ! -e "$W/probe/git-was-run" ] || { cat "$W/probe/git-was-run" >&2; fail "the build ran git"; }

[ -f "$W/prefix/lib/cmake/sleigh/sleighConfig.cmake" ] || fail "missing lib/cmake/sleigh/sleighConfig.cmake"
specs="$W/prefix/share/sleigh/specfiles/Ghidra/Processors"
[ -f "$specs/PowerPC/data/languages/ppc_32_e200_be.sla" ] || fail "missing ppc_32_e200_be.sla"
# platform: remill adds the e200 spec to the ones sleigh lists.
want=$(($(grep -c '\.slaspec"' "$W/src/sleigh/src/spec_files_HEAD.cmake") + 1))
have=$(($(find "$specs" -name '*.sla' -size +0 | wc -l)))
[ "$have" -eq "$want" ] || fail "$have .sla files installed, not $want"

cat > "$W/probe/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.21)
project(probe CXX)
set(CMAKE_CXX_STANDARD 17)
# As remill's CMakeLists.txt does with REMILL_FETCH_SLEIGH=OFF.
find_package(sleigh CONFIG REQUIRED COMPONENTS Support Specs)
if(NOT EXISTS "${sleigh_INSTALL_SPECDIR}/Ghidra/Processors/PowerPC/data/languages/ppc_32_e200_be.sla")
  message(FATAL_ERROR "Installed sleigh spec not found")
endif()
add_executable(probe probe.cc)
target_compile_definitions(probe PRIVATE "SPECS=\"${sleigh_INSTALL_SPECDIR}\"")
target_link_libraries(probe PRIVATE sleigh::sla sleigh::decomp sleigh::support)
EOF
cat > "$W/probe/probe.cc" <<'EOF'
#include <cstdio>
#include <sleigh/Support.h>
#include <sleigh/libsleigh.hh>

using namespace ghidra;

struct Nops : LoadImage {
  Nops() : LoadImage("nops") {}
  void loadFill(uint1 *ptr, int4 size, const Address &) override {
    for (int4 i = 0; i < size; ++i) ptr[i] = 0x90;
  }
  std::string getArchType() const override { return "nops"; }
  void adjustVma(long) override {}
};

struct Print : AssemblyEmit {
  void dump(const Address &, const std::string &mnemonic, const std::string &) override {
    std::printf("%s\n", mnemonic.c_str());
  }
};

int main() {
  const auto sla = sleigh::FindSpecFile("x86-64.sla", {SPECS});
  if (!sla) return 1;
  AttributeId::initialize();
  ElementId::initialize();
  DocumentStorage storage;
  storage.registerTag(storage.openDocument(sla->string())->getRoot());
  ContextInternal context;
  Nops image;
  Sleigh engine(&image, &context);
  engine.initialize(storage);
  context.setVariableDefault("addrsize", 2);
  context.setVariableDefault("opsize", 1);
  Print print;
  engine.printAssembly(print, Address(engine.getDefaultCodeSpace(), 0));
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
grep -q "^sleigh_DIR:[A-Z]*=$W/prefix/" "$W/probe/b/CMakeCache.txt" || fail "sleigh was not found in the built prefix"
if [ "$arch" != linux-x86_64 ]; then
  . "$ROOT/build/msc.sh"
  . "$ROOT/tests/lib/clang22-readers.sh"
  MAVERICKS_ALLOW_ARCHS="$arch" sh "$SHIPYARD/assert_binary_compatible.sh" "$W/probe/b/probe" \
    "$W/prefix/bin/sleigh" || fail "the probe or the spec compiler is not 10.9 compatible"
  if [ "$runs" = no ]; then
    echo "SKIP: $arch sleigh is built and links, but $cannot"; exit 77
  fi
fi

out="$("$W/probe/b/probe")" || fail "the probe exited nonzero"
[ "$out" = NOP ] || fail "the probe printed '$out', not 'NOP'"

echo "PASS: test-sleigh $arch"
