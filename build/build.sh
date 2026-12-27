#!/bin/sh
# platform: host-agnostic
#   usage: sh build/build.sh --arch x86_64|arm64|linux-x86_64 STAGE
#          Builds remill for one arch from its pins alone into STAGE, laid out as
#          /usr/local/mavergreen/remill: fetches the sources and llvm22, builds XED, gflags, glog and
#          sleigh, then remill against that llvm22, and records llvm22's release in
#          share/remill/llvm22.pin. Works in $MAVERICKS_BUILD_ROOT/remill-<arch> and STAGE.build. JOBS
#          bounds parallelism (default: every CPU). A release's Mac stage is x86_64's and arm64's, merged by
#          merge-slices.sh. Mac OS X 10.9 builds no arm64.
#          Needs the shipyard, cmake, ninja and clang22 products and, on Mac OS X 10.9, python-315. On
#          Linux it needs shipyard, whose scripts fetch clang22 and the SDK, and the host's own cmake,
#          ninja, python3, and cc and c++, for the C library's and libgcc's files that clang22 links
#          what runs there with. What ships for Linux is built in build-linux-container.sh. check-host.sh
#          lists the smaller tools, and stops at once, naming everything missing.
#          remill-lift finds llvm22 and libcxx22 beside STAGE, as they are when installed.
set -eu
usage() { echo "usage: build.sh --arch x86_64|arm64|linux-x86_64 STAGE" >&2; exit 2; }
die() { echo "build: $*" >&2; exit 1; }
[ "$#" -eq 3 ] && [ "$1" = --arch ] || usage
arch=$2
case "$arch" in x86_64|arm64|linux-x86_64) ;; *) usage ;; esac
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$arch $(uname -s)/$(uname -r | cut -d. -f1)" != "arm64 Darwin/13" ] || die "Mac OS X 10.9 cannot build arm64: clang22 there compiles none"
umask 022 # what ships is not writable by whichever group the builder's umask trusts
sh "$ROOT/build/check-host.sh" || exit 1
# platform: shipyard-cmake on Linux with ninja and no make stops with 'CMake was unable to find a
#           build program corresponding to "Unix Makefiles"', and msc.sh runs it.
CMAKE_GENERATOR=Ninja
export CMAKE_GENERATOR
. "$ROOT/build/python3.sh"
export PYTHON3
LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")" || exit 1
export LLVM_PREFIX

tmp="${TMPDIR:-/tmp}"
W="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}/remill-$arch"
rm -rf "$W"
mkdir -p "$W"
sh "$ROOT/build/fetch-upstreams.sh" "$W/src"
sh "$ROOT/build/build-deps.sh" --arch "$arch" "$W/src" "$W/deps"
sh "$ROOT/build/build-sleigh.sh" --arch "$arch" "$W/src" "$W/deps"
sh "$ROOT/build/build-remill.sh" --arch "$arch" "$W/src" "$W/deps" "$3"
cp "$ROOT/components/llvm22/version" "$3/share/remill/llvm22.pin"
