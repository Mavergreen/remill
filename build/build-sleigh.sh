#!/bin/sh
# platform: host-agnostic
#   usage: sh build/build-sleigh.sh --arch x86_64|arm64|linux-x86_64 [--compiler-only] SRC PREFIX
#          Builds sleigh from SRC (fetch-upstreams.sh's tree, its ghidra already patched) into PREFIX:
#          the libraries, their CMake config, the spec compiler and the compiled specs, plus the PPC
#          e200 spec that remill's patches add. Builds in PREFIX.build, recreated on each run. JOBS
#          bounds parallelism (default: every CPU). When this host does not run ARCH, a spec compiler
#          that it does run is first built from SRC, in PREFIX.build/host-sleigh; SLEIGH_EXECUTABLE names
#          one to use instead. --compiler-only builds and installs the spec compiler and nothing else,
#          on Linux with linux-env.sh's libc++ for a tool, so it needs no libcxx22. Without it,
#          linux-x86_64 takes LLVM_PREFIX or LIBCXX22_PREFIX, as build-deps.sh does. arm64 takes
#          LLVM_PREFIX, for the libcxx22 it bundles, which the arm64 spec compiler links and which itself does not ship.
#          HOST_LLVM_PREFIX overrides the arm64 host compiler's llvm22 when targeting Intel.
set -eu
usage() { echo "usage: build-sleigh.sh --arch x86_64|arm64|linux-x86_64 [--compiler-only] SRC PREFIX" >&2; exit 2; }
die() { echo "build-sleigh: $*" >&2; exit 1; }
[ "$#" -ge 4 ] && [ "$1" = --arch ] || usage
arch=$2
case "$arch" in x86_64|arm64|linux-x86_64) ;; *) usage ;; esac
shift 2
compiler_only=OFF
[ "$1" != --compiler-only ] || { compiler_only=ON; shift; }
[ "$#" -eq 2 ] || usage

[ "$arch" != linux-x86_64 ] || [ "$(uname -s)" = Linux ] || die "linux-x86_64 needs a Linux host"
cross=
if [ -n "${SLEIGH_EXECUTABLE:-}" ]; then
  case "$SLEIGH_EXECUTABLE" in /*) ;; *) die "SLEIGH_EXECUTABLE must be an absolute path" ;; esac
  [ -x "$SLEIGH_EXECUTABLE" ] || die "SLEIGH_EXECUTABLE=$SLEIGH_EXECUTABLE is not executable"
elif [ "$arch" != linux-x86_64 ]; then
  # platform: that `uname -m` answers x86_64 under Rosetta is UNVERIFIED here; hw.optional.arm64 is
  #           the CPU's own answer.
  case "$(uname -s)/$(uname -m)" in
    Darwin/*) if [ "$(sysctl -n hw.optional.arm64 2> /dev/null)" = 1 ]; then host=arm64; else host=x86_64; fi ;;
    Linux/x86_64) host=linux-x86_64 ;;
    *) die "cross-building $arch here needs SLEIGH_EXECUTABLE, a spec compiler that runs on this host" ;;
  esac
  # platform: only x86_64 on x86_64 Linux has been built across; x86_64 on an arm64 Mac, and the
  #           reverse, are UNVERIFIED.
  [ "$arch" = "$host" ] || cross=$host
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$1/sleigh/CMakeLists.txt" ] || die "$1 is not a fetch-upstreams.sh tree"
SRC="$(cd "$1" && pwd)"
e200="$SRC/ghidra/Ghidra/Processors/PowerPC/data/languages"
[ -f "$e200/ppc_32_e200_be.slaspec" ] || die "$SRC/ghidra does not have patches/ghidra/ applied"
mkdir -p "$2"
PREFIX="$(cd "$2" && pwd)"
B="$PREFIX.build"
rm -rf "$B"
mkdir -p "$B"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"

if [ -n "$cross" ]; then
  if [ "$cross" = arm64 ]; then
    host_llvm="${HOST_LLVM_PREFIX:-$(sh "$ROOT/build/fetch-llvm22.sh" --arch arm64)}" || die "no arm64 llvm22 for the host spec compiler"
    LLVM_PREFIX=$host_llvm
    export LLVM_PREFIX
  fi
  sh "$ROOT/build/build-sleigh.sh" --arch "$cross" --compiler-only "$SRC" "$B/host-sleigh"
  SLEIGH_EXECUTABLE="$B/host-sleigh/bin/sleigh"
fi

if [ "$arch" = linux-x86_64 ]; then
  . "$ROOT/build/linux-env.sh"
  if [ "$compiler_only" = ON ]; then linux_env tool; else linux_env slice; fi
  # spec: build/stage-deps.sh -- the spec compiler built here runs here, to compile the specs, and does not ship.
  LDFLAGS="$LDFLAGS $libcxx_rpath"
else
  . "$ROOT/build/darwin-env.sh"
  if [ "$arch" = arm64 ]; then
    # platform: clang22 has no libc++ of its own to link into an arm64 program, as it has for x86_64.
    libcxx="${LLVM_PREFIX:-}/deps/libcxx22/lib/libc++.1.dylib"
    [ -f "$libcxx" ] || die "arm64 needs LLVM_PREFIX, an llvm22 that bundles deps/libcxx22/lib/libc++.1.dylib"
    LDFLAGS="$LDFLAGS -nostdlib++ $libcxx -Wl,-rpath,${libcxx%/*}"
  fi
fi
# spec: INGREDIENTS.md "Building the Mac slice on Linux" -- the spec compiler's choices hang on how a double is
#       rounded, so whatever CPU it is compiled for, it must round alike.
CXXFLAGS="$CXXFLAGS -ffp-contract=off" # map_paths exports it
. "$ROOT/build/path-maps.sh"
map_paths "$SRC" "$B" "$PREFIX" ${libcxx_dir:+"$libcxx_dir"}

specs=ON
[ "$compiler_only" = OFF ] || specs=OFF
# platform: sleigh clones Ghidra and runs `git am` on it, unless
#           FETCHCONTENT_SOURCE_DIR_GHIDRASOURCE names a tree, which it takes as it is. Its
#           find_package(Git) is unconditional, and its version stamp runs what that finds.
"$CMAKE" -S "$SRC/sleigh" -B "$B/sleigh" ${cmake_arch:+"$cmake_arch"} \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DCMAKE_AR="$(command -v "$AR")" \
  -DCMAKE_RANLIB="$(command -v "$RANLIB")" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF \
  -DBUILD_SHARED_LIBS=OFF \
  -DGIT_EXECUTABLE=/usr/bin/false \
  -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
  -DFETCHCONTENT_SOURCE_DIR_GHIDRASOURCE="$SRC/ghidra" \
  -Dsleigh_RELEASE_TYPE=HEAD \
  -Dsleigh_BUILD_SUPPORT=$specs \
  -Dsleigh_BUILD_SLEIGHSPECS=$specs \
  -Dsleigh_BUILD_TOOLS=ON \
  -Dsleigh_BUILD_DECOMPILER=OFF \
  -Dsleigh_BUILD_GHIDRA=OFF \
  -Dsleigh_BUILD_EXTRATOOLS=OFF \
  ${SLEIGH_EXECUTABLE:+"-DSLEIGH_EXECUTABLE=$SLEIGH_EXECUTABLE"}
if [ "$compiler_only" = ON ]; then
  "$CMAKE" --build "$B/sleigh" --parallel "$JOBS" --target sleigh_sleigh
  "$CMAKE" --install "$B/sleigh" --component sleigh_Runtime
  exit 0
fi
"$CMAKE" --build "$B/sleigh" --parallel "$JOBS"
"$CMAKE" --install "$B/sleigh"

# platform: this spec is not in sleigh's own list; upstream remill compiles it after installing
#           sleigh, too.
out="$PREFIX/share/sleigh/specfiles/Ghidra/Processors/PowerPC/data/languages/ppc_32_e200_be.sla"
(cd "$e200" && "${SLEIGH_EXECUTABLE:-$PREFIX/bin/sleigh}" ppc_32_e200_be.slaspec "$out") \
  > "$B/ppc_32_e200_be.log" 2>&1 || { cat "$B/ppc_32_e200_be.log" >&2; die "ppc_32_e200_be did not compile"; }
