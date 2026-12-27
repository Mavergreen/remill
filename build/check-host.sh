#!/bin/sh
# platform: host-agnostic
#   usage: [PYTHON3=python3] [SLEIGH_EXECUTABLE=FILE] sh build/check-host.sh
#          Exits 1, naming everything this host lacks that build.sh runs and does not fetch. Reads
#          nothing but PATH and the host's names. cc and c++ compile nothing: their packages bring the
#          crt files, libgcc and libstdc++ that clang22 links with when it makes the spec compiler a
#          Linux host builds for itself, and its libc++ (shipyard's fetch_host_libcxx.sh). One that
#          SLEIGH_EXECUTABLE names makes them unneeded. clang22 has no Linux archive but x86_64's.
#          The list is what `strace -f -e trace=execve sh build/build.sh --arch x86_64` ran on Linux Mint
#          27 with every cache empty, less sh, coreutils and lsb_release, which ran once and is not needed;
#          getconf counts CPUs when JOBS does not. It ran no cc, c++, make, git, ar or ranlib. Mac OS X
#          10.9 has all that a Mac needs here but shipyard, ninja and python-315: for each of the others
#          `pkgutil --file-info` names a package of the system, and `otool -L` no libxcselect.dylib,
#          which the stubs for the Command Line Tools load.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
missing=
lacks() { missing="$missing
  $1"; }
need() { command -v "${1%% *}" > /dev/null 2>&1 || lacks "$1${2:+ ($2)}"; }
need shipyard-cmake "the shipyard product"
need ninja
for t in awk cmp curl find grep gzip patch sed tar; do need "$t"; done
need shasum "part of perl"
[ -n "${JOBS:-}" ] || need getconf
case "$(uname -s)" in
  Darwin) ;;
  Linux)
    need cmake
    need xz "tar runs it for the SDK; a Mac's reads .xz itself"
    if [ -z "${SLEIGH_EXECUTABLE:-}" ]; then
      need cc "this host's C compiler, for the files clang22 links with"
      need c++ "this host's C++ compiler, for the files clang22 links with"
    fi
    cpu="$(uname -m)"
    [ "$cpu" = x86_64 ] || lacks "a Linux host with a $cpu CPU is not supported, only x86_64" ;;
  *) lacks "a $(uname -s) host is not supported, only a Mac or x86_64 Linux" ;;
esac
python="$(die() { echo "$*"; exit 1; }; . "$ROOT/build/python3.sh")" || lacks "$python"
[ -z "$missing" ] || { echo "check-host: this host cannot build remill. Missing or unsupported:$missing" >&2; exit 1; }
