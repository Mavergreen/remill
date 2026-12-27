#!/bin/sh
# platform: host-agnostic -- reads ELF with clang22's llvm-readobj and llvm-nm; runs nothing
#   usage: [CLANG22_PREFIX=DIR] sh build/check-images-linux.sh [--any-path] [--any-glibc] PREFIX
#          check-images.sh's peer for the Linux x86_64 remill in PREFIX, as built or as its archive holds it.
#          One line for each finding, naming the file, and exit 1 when an ELF program or shared object
#          - is not 64-bit x86_64;
#          - has a RUNPATH that is not exactly llvm22's and libcxx22's libraries as siblings of remill's
#            prefix, or has an RPATH;
#          - does not need libc++.so.1 and libc++abi.so.1, or needs a library that is not libcxx22's,
#            llvm22's, glibc's or libgcc_s;
#          - carries a private libc++, or may, as shipyard's elf-libcxx.sh reads it: anything but "no-guard"
#            with a symbol table;
#          - needs a glibc newer than 2.34, which is libcxx22's floor, unless --any-glibc says that is no finding;
#          when a static library holds anything but x86_64 ELF objects, or defines the guard of libc++'s
#          generic_category singleton, as in check-images.sh; when a file is Mach-O; and when any file
#          names a directory builds use, unless --any-path says that is no finding. Also exit 1 when a file
#          cannot be read, or PREFIX holds no image.
#          Prints the newest glibc any image needs.
#          CLANG22_PREFIX is the clang22 whose tools read them (default: the one components/clang22 pins).
set -eu
die() { echo "check-images-linux: $*" >&2; exit 1; }
any_path=no floor=2.34
while :; do
  case "${1:-}" in
    --any-path) any_path=yes; shift ;;
    --any-glibc) floor=; shift ;;
    *) break ;;
  esac
done
[ "$#" -eq 1 ] && [ -d "$1" ] || { echo "usage: check-images-linux.sh [--any-path] [--any-glibc] PREFIX" >&2; exit 2; }
P="$(cd "$1" && pwd)"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/msc.sh"
CL="${CLANG22_PREFIX:-$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")}" || die "no clang22 to read images with"
[ -f "$SHIPYARD/elf-libcxx.sh" ] || die "this shipyard has no elf-libcxx.sh; 1.0.1284 has"
NM="$CL/bin/llvm-nm" READOBJ="$CL/bin/llvm-readobj"
export NM READOBJ
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-images.XXXXXX")"
trap 'rm -rf "$T"' EXIT
runpath='$ORIGIN/../../llvm22/x86_64-unknown-linux-gnu/lib:$ORIGIN/../../libcxx22/lib/x86_64-unknown-linux-gnu'
guard=_ZGVZNSt3__116generic_categoryEvE6helper
bad=0 images=0 archives=0
finding() { echo "check-images-linux: $*" >&2; bad=$((bad + 1)); }
# platform: clang22's Linux archive has llvm-readobj and no llvm-readelf.
readelf() { "$READOBJ" --elf-output-style=GNU "$@" 2> "$T/err" || { cat "$T/err" >&2; die "llvm-readobj cannot read $r"; }; }
newest() { sort -t. -k1,1n -k2,2n -k3,3n "$@" | tail -n 1; }

: > "$T/glibc"
find "$P" -type f > "$T/files"
while IFS= read -r f; do
  r="${f#"$P"/}"
  od -An -tx1 -N18 "$f" > "$T/magic" 2> "$T/err" || { cat "$T/err" >&2; die "cannot read $r"; }
  case "$(tr -d ' \n' < "$T/magic")" in
    7f454c46????????????????????????0100) finding "$r is an object file"; continue ;;
    7f454c46*) images=$((images + 1)) ;;
    213c617263683e0a*)
      archives=$((archives + 1))
      readelf --file-header "$f" > "$T/h"
      grep '^ *Machine:' "$T/h" | grep -v 'X86-64$' > "$T/other" || :
      grep -q '^ *Machine:' "$T/h" && [ ! -s "$T/other" ] || finding "$r is not all x86_64 ELF"
      "$NM" --defined-only "$f" > "$T/nm" 2> "$T/err" || { cat "$T/err" >&2; die "llvm-nm cannot read $r"; }
      ! grep -q "$guard" "$T/nm" || finding "$r defines $guard: a private libc++"
      continue ;;
    213c7468696e3e0a*) finding "$r is a thin archive"; continue ;;
    cffaedfe*|cafebabe*|cefaedfe*|feedface*|feedfacf*|cafebabf*) finding "$r is Mach-O, a Mac's"; continue ;;
    *) continue ;;
  esac
  readelf --file-header "$f" > "$T/h"
  grep -q 'Class: *ELF64$' "$T/h" && grep -q 'Machine: .*X86-64$' "$T/h" || { finding "$r is not x86_64"; continue; }
  readelf --dynamic-table "$f" > "$T/d"
  have="$(sed -n 's/.*(RUNPATH) *Library runpath: \[\(.*\)\]$/\1/p' "$T/d")"
  [ "$have" = "$runpath" ] || finding "$r has RUNPATH [$have], not [$runpath]"
  ! grep -q '(RPATH)' "$T/d" || finding "$r has an RPATH"
  sed -n 's/.*(NEEDED) *Shared library: \[\(.*\)\]$/\1/p' "$T/d" > "$T/need"
  for l in libc++.so.1 libc++abi.so.1; do grep -qxF "$l" "$T/need" || finding "$r does not need $l"; done
  while IFS= read -r l; do
    case "$l" in
      libc++.so.1|libc++abi.so.1|libLLVM.so.*|libc.so.6|libm.so.6|libgcc_s.so.1|ld-linux-x86-64.so.2) ;;
      *) finding "$r needs $l, which is not libcxx22's, llvm22's, glibc's or libgcc_s" ;;
    esac
  done < "$T/need"
  # platform: elf-libcxx.sh prints "<arch> image <soname> <guard|stateless|no-guard> <std exports>
  #           <symtab|no-symtab>".
  sh "$SHIPYARD/elf-libcxx.sh" "$f" > "$T/cxx" 2> "$T/err" || { cat "$T/err" >&2; die "elf-libcxx.sh cannot read $r"; }
  grep -Eq '^x86_64 image .* no-guard [0-9]+ symtab$' "$T/cxx" \
    || finding "$r may carry a private libc++: elf-libcxx.sh says '$(grep ' image ' "$T/cxx" || cat "$T/cxx")'"
  readelf --version-info "$f" | grep -o 'GLIBC_[0-9][0-9.]*' | sed 's/GLIBC_//' | sort -u > "$T/v" || :
  cat "$T/v" >> "$T/glibc"
  v="$(newest "$T/v")"
  [ -z "$v" ] || [ -z "$floor" ] || [ "$({ echo "$v"; echo "$floor"; } | newest)" = "$floor" ] || finding "$r needs GLIBC_$v, newer than $floor"
done < "$T/files"

# spec: tests/test-relocated.sh -- what it says of /tmp/ and gflags_completions.h; /work is the container's.
LC_ALL=C grep -rlaE '/var/folders|mm-build|/Users/|/home/|/private/|/tmp/|/work/' "$P" > "$T/named" || :
[ "$any_path" = no ] || : > "$T/named"
while IFS= read -r f; do
  [ "$f" = "$P/include/gflags/gflags_completions.h" ] || finding "${f#"$P"/} names a directory builds use"
done < "$T/named"
[ "$images" -gt 0 ] || die "$P holds no ELF image"
[ "$bad" -eq 0 ] || die "$bad finding(s) in $images image(s) and $archives static libraries"
echo "check-images-linux: $images image(s) and $archives static libraries clean; they need glibc $(newest "$T/glibc")"
