#!/bin/sh
# platform: host-agnostic
#   usage: sh build/build-remill.sh --arch x86_64|arm64|linux-x86_64 SRC DEPS STAGE
#          Builds remill from SRC (fetch-upstreams.sh's tree, patches/remill applied) against the
#          LLVM installed at LLVM_PREFIX and the XED, gflags, glog and sleigh that build-deps.sh and
#          build-sleigh.sh installed into DEPS. Installs into STAGE: bin/remill-lift, lib/libremill*.a,
#          include/remill/, lib/cmake/remill/, share/remill/<LLVM major>/semantics/*.bc and what
#          stage-deps.sh adds. STAGE works wherever it is moved, given llvm22 and libcxx22.
#          Replaces STAGE, which must be empty or an earlier stage, and builds in STAGE.build, recreated
#          on each run. CLANG22 names the clang++ that compiles the semantics (default: the clang22
#          components/clang22 pins); JOBS bounds parallelism (default: every CPU).
#          For x86_64 and arm64, LLVM_PREFIX is fetch-llvm22.sh's: its LLVMConfig.cmake makes remill link
#          libLLVM.dylib, and every image links the libcxx22 it bundles, finds both in remill's own
#          deps/ or as siblings of its prefix, and must pass check-images.sh.
#          For linux-x86_64 it is fetch-llvm22.sh's too, with libLLVM.so, and libcxx22 is a second product
#          beside llvm22. Every image finds both as siblings of its prefix, and must pass
#          check-images-linux.sh, whatever glibc this host links it for: package-linux.sh, which packages
#          what ships, holds that to the floor. remill's CMake config also gets remill-config-linux.cmake.
set -eu
usage() { echo "usage: build-remill.sh --arch x86_64|arm64|linux-x86_64 SRC DEPS STAGE" >&2; exit 2; }
die() { echo "build-remill: $*" >&2; exit 1; }
[ "$#" -eq 5 ] && [ "$1" = --arch ] || usage
arch=$2
case "$arch" in x86_64|arm64|linux-x86_64) ;; *) usage ;; esac

[ "$arch" != linux-x86_64 ] || [ "$(uname -s)" = Linux ] || die "linux-x86_64 needs a Linux host"
[ -n "${LLVM_PREFIX:-}" ] || die "LLVM_PREFIX must name an installed LLVM 22 with every target"
LLVM_DIR="$LLVM_PREFIX/lib/cmake/llvm"
[ -f "$LLVM_DIR/LLVMConfig.cmake" ] || die "LLVM_PREFIX=$LLVM_PREFIX has no lib/cmake/llvm/LLVMConfig.cmake"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$3/remill/CMakeLists.txt" ] || die "$3 is not a fetch-upstreams.sh tree"
SRC="$(cd "$3" && pwd)"
[ -f "$4/lib/cmake/sleigh/sleighConfig.cmake" ] || die "$4 has no sleigh; run build-sleigh.sh into it"
[ -f "$4/lib/cmake/XED/XEDConfig.cmake" ] || die "$4 has no XED; run build-deps.sh into it"
DEPS="$(cd "$4" && pwd)"
mkdir -p "$5"
STAGE="$(cd "$5" && pwd)"
[ -z "$(ls -A "$STAGE")" ] || [ -d "$STAGE/share/remill" ] || die "$STAGE is neither empty nor an earlier remill stage"
B="$STAGE.build"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"

if [ "$arch" = linux-x86_64 ]; then
  . "$ROOT/build/linux-env.sh"
  linux_env slice
  CLANG22="${CLANG22:-$CXX}"
  # spec: build/check-images-linux.sh -- llvm22 and libcxx22 are siblings of remill's prefix, and these
  #       two, in this order, are all an image looks in.
  rpaths='$ORIGIN/../../llvm22/x86_64-unknown-linux-gnu/lib;$ORIGIN/../../libcxx22/lib/x86_64-unknown-linux-gnu'
else
  . "$ROOT/build/darwin-env.sh"
  CLANG22="${CLANG22:-$CXX}"
  libcxx="$LLVM_PREFIX/deps/libcxx22/lib/libc++.1.dylib"
  [ -f "$libcxx" ] || die "LLVM_PREFIX=$LLVM_PREFIX has no deps/libcxx22/lib/libc++.1.dylib"
  # platform: clang22's clang++.cfg links through portable-ld, which gives an image a private, hidden
  #           libc++ unless the link names another, as this one does (`cat portable-ld`: `[ -z "$hidden" ]
  #           || set -- "$@" -load_hidden "$RT/libc++.a"`). Before 22.1.8-mavericks.52 it always did.
  LDFLAGS="$LDFLAGS -nostdlib++ --ld-path=$(dirname "$CXX")/ld64.lld $libcxx"
  # spec: tests/test-relocated.sh -- the same images run from a standalone archive's deps/, listed
  #       first so that a stray sibling cannot win, and beside their siblings under
  #       /usr/local/mavergreen; and no image names the build machine's paths.
  rpaths="@loader_path/../deps/llvm22/lib;@loader_path/../deps/libcxx22/lib"
  rpaths="$rpaths;@loader_path/../../llvm22/lib;@loader_path/../../libcxx22/lib"
fi
[ -x "$CLANG22" ] || die "CLANG22=$CLANG22 is not executable"

# spec: tests/test-remill-build.sh -- a build that cannot start leaves the earlier stage alone.
rm -rf "$STAGE" "$B"
mkdir "$STAGE" "$B"
. "$ROOT/build/path-maps.sh"
map_paths "$SRC" "$B" "$DEPS" "$(cd "$LLVM_PREFIX" && pwd)" ${libcxx_dir:+"$libcxx_dir"}

# spec: patches/remill/0015-version-without-git.patch -- given its version, remill does not ask git.
version="$(sed -n 's/^REF=//p' "$ROOT/components/remill/version")"
[ -n "$version" ] || die "components/remill/version has no REF"
"$CMAKE" -S "$SRC/remill" -B "$B" ${cmake_arch:+"$cmake_arch"} \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$STAGE" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DCMAKE_PREFIX_PATH="$DEPS" \
  -DCMAKE_AR="$(command -v "$AR")" \
  -DCMAKE_RANLIB="$(command -v "$RANLIB")" \
  -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF \
  -DLLVM_DIR="$LLVM_DIR" \
  -DCLANG_PATH="$CLANG22" \
  -DREMILL_FETCH_SLEIGH=OFF \
  -DREMILL_ENABLE_TESTING=OFF \
  -DREMILL_VERSION="$version" \
  "-DCMAKE_INSTALL_RPATH=$rpaths" \
  -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
"$CMAKE" --build "$B" --parallel "$JOBS"
"$CMAKE" --install "$B"

# platform: remill installs the tool as remill-lift-<LLVM major>.
major="$(sed -n 's/^set(LLVM_VERSION_MAJOR \([0-9]*\))$/\1/p' "$LLVM_DIR/LLVMConfig.cmake")"
[ -x "$STAGE/bin/remill-lift-$major" ] || die "no bin/remill-lift-$major installed"
ln -sf "remill-lift-$major" "$STAGE/bin/remill-lift"
sh "$ROOT/build/stage-deps.sh" "$SRC" "$DEPS" "$STAGE"

if [ "$arch" = linux-x86_64 ]; then
  cat "$ROOT/build/remill-config-linux.cmake" >> "$STAGE/lib/cmake/remill/remillConfig.cmake"
  sh "$ROOT/build/check-images-linux.sh" --any-glibc "$STAGE"
else
  sh "$ROOT/build/check-images.sh" "$STAGE"
fi
