#!/bin/sh
# platform: host-agnostic -- it stops on anything but Linux, whose hosts it is for
#   usage: CLANG22_REPO=<checkout of Mavergreen/clang-22> sh tools/scratch-llvm.sh OUT
#          Measured on a Linux Mint 27 x86_64 host with 12 CPUs: `CLANG22_REPO=... JOBS=10 nice -n 19
#          sh tools/scratch-llvm.sh OUT` exited 0 after 75 minutes; OUT held 3.2 GB, LLVM 22.1.8
#          with all 20 targets (`llvm-config --targets-built`), and OUT.build 7.1 GB.
#          PROTOTYPE ONLY. No release path uses this script or anything it builds: releases take LLVM
#          from the llvm22 product through LLVM_PREFIX.
#          Builds the llvm-project release that CLANG22_REPO's components/clang22/llvm-project names
#          ("<version> <tarball SHA-256>"), with every LLVM backend, and installs it into OUT for use
#          as LLVM_PREFIX. Works in OUT.build, recreated on each run, keeping the downloaded tarball
#          there. JOBS bounds parallelism (default: every CPU).
set -eu
usage() { echo "usage: CLANG22_REPO=DIR scratch-llvm.sh OUT" >&2; exit 2; }
die() { echo "scratch-llvm: $*" >&2; exit 1; }
[ "$#" -eq 1 ] || usage
[ "$(uname -s)" = Linux ] || die "this builds a prototyping LLVM for Linux hosts only"
pin="${CLANG22_REPO:-}/components/clang22/llvm-project"
[ -f "$pin" ] || die "CLANG22_REPO must name a checkout of Mavergreen/clang-22 (no $pin)"
read -r version sha256 < "$pin" || die "cannot read $pin"
case "$version" in [0-9]*.[0-9]*.[0-9]*) ;; *) die "$pin names no llvm-project version" ;; esac
[ "${#sha256}" -eq 64 ] || die "$pin names no SHA-256"

mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
B="$OUT.build"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"
mkdir -p "$B"
tb="$B/llvm-project-$version.src.tar.xz"
if [ ! -f "$tb" ]; then
  curl -fsSL -o "$tb.part" \
    "https://github.com/llvm/llvm-project/releases/download/llvmorg-$version/llvm-project-$version.src.tar.xz"
  mv "$tb.part" "$tb"
fi
[ "$(sha256sum "$tb" | cut -d' ' -f1)" = "$sha256" ] || die "$tb does not have the SHA-256 $pin names"
rm -rf "$B/src" "$B/obj"
mkdir -p "$B/src"
tar -xJf "$tb" -C "$B/src" --strip-components=1

shipyard-cmake -S "$B/src/llvm" -B "$B/obj" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$OUT" \
  -DLLVM_TARGETS_TO_BUILD=all \
  -DLLVM_ENABLE_PROJECTS= \
  -DLLVM_ENABLE_ASSERTIONS=OFF \
  -DLLVM_INSTALL_UTILS=ON \
  -DLLVM_INCLUDE_TESTS=OFF \
  -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_ENABLE_ZSTD=OFF \
  -DLLVM_ENABLE_ZLIB=OFF \
  -DLLVM_ENABLE_LIBXML2=OFF
shipyard-cmake --build "$B/obj" --parallel "$JOBS"
shipyard-cmake --install "$B/obj"
