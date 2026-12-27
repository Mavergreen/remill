#!/bin/sh
# platform: host-agnostic
#   usage: sh build/fetch-llvm22.sh --arch x86_64|arm64|linux-x86_64
#          Prints the prefix of the llvm22 release components/llvm22/version pins, for use as
#          LLVM_PREFIX: its standalone archive, verified against that release's SHA256SUMS and unpacked,
#          never installed, at $MAVERICKS_BUILD_ROOT/remill-llvm22-<arch>/llvm22. The archive bundles
#          the libcxx22 it was built against at deps/libcxx22. A tree already there is reused while it
#          still matches. The Mac archive is universal; this keeps <arch>'s slice of each file, all that remill
#          for <arch> links and bundles. Refuses arm64, for which remill takes no llvm22 yet.
#          For linux-x86_64 the archive is llvm22's Linux one, whose LLVM for Linux is the prefix this
#          prints, .../llvm22/x86_64-unknown-linux-gnu. It bundles no libcxx22, so libcxx22's own Linux
#          archive, of the release components/clang22/version pins, is put beside llvm22, as installed.
set -eu
usage() { echo "usage: fetch-llvm22.sh --arch x86_64|arm64|linux-x86_64" >&2; exit 2; }
die() { echo "fetch-llvm22: $*" >&2; exit 1; }
[ "$#" -eq 2 ] && [ "$1" = --arch ] || usage
arch=$2
case "$arch" in
  x86_64) platform=macos-universal thin=$arch ;;
  linux-x86_64) platform=$arch thin= ;;
  arm64) die "remill takes no $arch llvm22 yet, so it cannot be built for $arch" ;;
  *) usage ;;
esac
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/msc.sh"
tmp="${TMPDIR:-/tmp}"
B="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}"
version="$(cat "$ROOT/components/llvm22/version")"
# platform: a pipeline's status is its last command's, so a failed fetch does not show in it.
fetch() { sh "$SHIPYARD/fetch_product_tar.sh" --platform "$platform" ${thin:+--thin "$thin"} "$1" "$2" "$B/remill-llvm22-$arch/$1" | tail -n 1; }
prefix="$(fetch llvm22 "$version")"
if [ "$arch" = linux-x86_64 ]; then
  t=x86_64-unknown-linux-gnu
  [ -n "$prefix" ] && [ -f "$prefix/$t/lib/cmake/llvm/LLVMConfig.cmake" ] || die "no llvm22 $version for $arch"
  cxx="$(cat "$ROOT/components/clang22/version")"
  libcxx="$(fetch libcxx22 "$cxx")"
  [ -n "$libcxx" ] && [ -f "$libcxx/lib/$t/libc++.so.1" ] || die "no libcxx22 $cxx for $arch"
  printf '%s\n' "$prefix/$t"
  exit 0
fi
[ -n "$prefix" ] && [ -f "$prefix/lib/cmake/llvm/LLVMConfig.cmake" ] || die "no llvm22 $version for $arch"
[ -f "$prefix/deps/libcxx22/lib/libc++.1.dylib" ] || die "llvm22 $version bundles no deps/libcxx22/lib/libc++.1.dylib"
printf '%s\n' "$prefix"
