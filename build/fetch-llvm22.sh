#!/bin/sh
# platform: host-agnostic
#   usage: sh build/fetch-llvm22.sh --arch x86_64|arm64|linux-x86_64
#          Prints the prefix of the llvm22 release components/llvm22/version pins, for use as
#          LLVM_PREFIX: its standalone archive, verified against that release's SHA256SUMS and unpacked,
#          never installed, at $MAVERICKS_BUILD_ROOT/remill-llvm22-<arch>/llvm22. The archive bundles
#          the libcxx22 it was built against at deps/libcxx22. A tree already there is reused while it
#          still matches. Refuses an arch llvm22 has no release for.
set -eu
usage() { echo "usage: fetch-llvm22.sh --arch x86_64|arm64|linux-x86_64" >&2; exit 2; }
die() { echo "fetch-llvm22: $*" >&2; exit 1; }
[ "$#" -eq 2 ] && [ "$1" = --arch ] || usage
arch=$2
case "$arch" in
  x86_64) platform=macos-x86_64 ;;
  arm64|linux-x86_64) die "llvm22 has no $arch release yet, so remill cannot be built for $arch" ;;
  *) usage ;;
esac
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/msc.sh"
tmp="${TMPDIR:-/tmp}"
B="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
version="$(cat "$ROOT/components/llvm22/version")"
prefix="$(sh "$SHIPYARD/fetch_product_tar.sh" --platform "$platform" llvm22 "$version" \
  "$B/remill-llvm22-$arch/llvm22" | tail -n 1)"
# platform: a pipeline's status is its last command's, so a failed fetch does not show in it.
[ -n "$prefix" ] && [ -f "$prefix/lib/cmake/llvm/LLVMConfig.cmake" ] || die "no llvm22 $version for $arch"
[ -f "$prefix/deps/libcxx22/lib/libc++.1.dylib" ] || die "llvm22 $version bundles no deps/libcxx22/lib/libc++.1.dylib"
printf '%s\n' "$prefix"
