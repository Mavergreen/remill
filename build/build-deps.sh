#!/bin/sh
# platform: host-agnostic
#   usage: sh build/build-deps.sh --arch x86_64|arm64|linux-x86_64 SRC PREFIX
#          Builds static XED, gflags and glog from SRC (fetch-upstreams.sh's tree) into PREFIX,
#          with their CMake configs. Builds in PREFIX.build, recreated on each run. PYTHON3 names
#          the Python that runs XED's build; JOBS bounds parallelism (default: every CPU).
set -eu
usage() { echo "usage: build-deps.sh --arch x86_64|arm64|linux-x86_64 SRC PREFIX" >&2; exit 2; }
die() { echo "build-deps: $*" >&2; exit 1; }
[ "$#" -eq 4 ] && [ "$1" = --arch ] || usage
arch=$2
case "$arch" in x86_64|arm64|linux-x86_64) ;; *) usage ;; esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/python3.sh"
[ "$arch" != linux-x86_64 ] || [ "$(uname -s)" = Linux ] || die "linux-x86_64 needs a Linux host"

[ -f "$3/xed/mfile.py" ] || die "$3 is not a fetch-upstreams.sh tree"
SRC="$(cd "$3" && pwd)"
mkdir -p "$4"
PREFIX="$(cd "$4" && pwd)"
B="$PREFIX.build"
rm -rf "$B"
mkdir -p "$B"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"

if [ "$arch" = linux-x86_64 ]; then
  CC="${CC:-cc}"
  CXX="${CXX:-c++}"
  AR="${AR:-ar}"
  RANLIB="${RANLIB:-ranlib}"
  CFLAGS="${CFLAGS:-} -fPIC"
  CXXFLAGS="${CXXFLAGS:-} -fPIC"
  export CC CXX CFLAGS CXXFLAGS
  CMAKE="$(command -v shipyard-cmake || command -v cmake)" || die "no cmake on PATH"
  CMAKE_GENERATOR=Ninja # as darwin-env.sh has it, so no build needs make
  export CMAKE_GENERATOR
else
  . "$ROOT/build/darwin-env.sh"
fi
. "$ROOT/build/path-maps.sh"
map_paths "$SRC" "$B" "$PREFIX"

cmake_dep() {  # NAME [-D...]
  name=$1; shift
  "$CMAKE" -S "$SRC/$name" -B "$B/$name" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_PREFIX_PATH="$PREFIX" \
    -DCMAKE_AR="$(command -v "$AR")" \
    -DCMAKE_RANLIB="$(command -v "$RANLIB")" \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_TESTING=OFF \
    "$@"
  "$CMAKE" --build "$B/$name" --parallel "$JOBS"
  "$CMAKE" --install "$B/$name"
}

cmake_dep gflags -DREGISTER_INSTALL_PREFIX=OFF
# platform: glog's CMakeLists.txt skips its find_package(Unwind) only for WITH_UNWIND=none; OFF
#           still looks for a libunwind on this host and links one. remill consumes gflags::gflags,
#           so glog must name it that way too, as upstream's superbuild has it.
cmake_dep glog -DWITH_UNWIND=none -DWITH_GTEST=OFF -DGFLAGS_USE_TARGET_NAMESPACE=ON

# platform: remill's dependencies/xed.cmake sets these mbuild flags.
case "$("$CXX" --version)" in *clang*) compiler=clang ;; *) compiler=gnu ;; esac
set -- install --jobs="$JOBS" --static --compiler="$compiler" \
  --install-dir="$B/xed-kit" --build-dir="$B/xed-obj" \
  --cc="$CC" --cxx="$CXX" --ar="$AR" \
  --extra-ccflags="${CFLAGS:-}" --extra-cxxflags="${CXXFLAGS:-}"
# platform: mbuild takes the build host's OS and CPU for the target's unless told.
case "$arch" in
  x86_64) set -- "$@" --host-os=mac --host-cpu=x86-64 ;;
  arm64) set -- "$@" --host-os=mac --host-cpu=aarch64 ;;
esac
# platform: XED's mfile.py takes any importable mbuild before the sibling it is pinned with.
(cd "$B" && PYTHONPATH="$SRC/mbuild" PYTHONDONTWRITEBYTECODE=1 "$PYTHON3" "$SRC/xed/mfile.py" "$@") || exit 1
mkdir -p "$PREFIX/lib/cmake/XED" "$PREFIX/include"
cp "$B"/xed-kit/lib/*.a "$PREFIX/lib/"
cp -R "$B/xed-kit/include/xed" "$PREFIX/include/"
# platform: remill's XEDConfig.cmake.in has no @VARS@: it finds the prefix from its own location.
#           Its first line is a comment naming a directory on an upstream developer's Mac.
sed '1{/^# \/Users\//d;}' "$SRC/remill/dependencies/XEDConfig.cmake.in" > "$PREFIX/lib/cmake/XED/XEDConfig.cmake"
