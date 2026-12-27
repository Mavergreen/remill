#!/bin/sh
# platform: host-agnostic
#   usage: [NM=llvm-nm] [OTOOL=llvm-otool] [LIPO=llvm-lipo] sh build/check-images.sh PREFIX
#          Run it before any strip: stripping an image's local symbols removes the evidence it reads.
#          Gates PREFIX on one C++ runtime per process. libLLVM.dylib and remill pass each other std
#          objects, so both must use libcxx22's shared libc++; two copies disagree, for one, on what
#          std::generic_category() is. One line for each finding, naming the file, and exit 1 when a
#          Mach-O image, or any one slice of a universal one:
#          - carries a private libc++, whole or in part: shipyard's macho-libcxx.sh finds in it a
#            symbol that only libc++'s own sources define;
#          - has no local symbols, which is where that would show;
#          - is one macho-libcxx.sh reports nothing on, or anything but "no-guard <n> symtab";
#          - loads /usr/lib/libc++.1.dylib, or anything else by an absolute path outside /usr/lib and
#            /System;
#          - does not load @rpath/libc++.1.dylib, libcxx22's install name;
#          - has an rpath that is not relative to @loader_path.
#          Also exit 1 when a file cannot be read, is 32-bit, big-endian or fat64 Mach-O or a thin
#          archive (remill ships none), or PREFIX holds no image.
#          macho-libcxx.sh does not read static libraries. One is a finding when it defines
#          __ZGVZNSt3__116generic_categoryEvE6helper, the guard of libc++'s generic_category singleton.
#          Not seen: a private libc++ that gave an image only template instantiations, which headers
#          put in any image; and one that gave a static library anything but generic_category.
#          NM, OTOOL and LIPO default to those of the clang22 components/clang22 pins.
set -eu
die() { echo "check-images: $*" >&2; exit 1; }
[ "$#" -eq 1 ] && [ -d "$1" ] || { echo "usage: check-images.sh PREFIX" >&2; exit 2; }
P="$(cd "$1" && pwd)"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/msc.sh"
if [ -z "${NM:-}" ] || [ -z "${OTOOL:-}" ] || [ -z "${LIPO:-}" ]; then
  CL="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || die "no clang22 to read images with"
  NM="${NM:-$CL/bin/llvm-nm}"
  OTOOL="${OTOOL:-$CL/bin/llvm-otool}"
  LIPO="${LIPO:-$CL/bin/llvm-lipo}"
fi
export NM OTOOL LIPO
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-images.XXXXXX")"
trap 'rm -rf "$T"' EXIT
guard=__ZGVZNSt3__116generic_categoryEvE6helper
bad=0 images=0 archives=0
finding() { echo "check-images: $*" >&2; bad=$((bad + 1)); }

find "$P" -type f > "$T/files"
. "$SHIPYARD/lib/mach-nm.sh"
while IFS= read -r f; do
  r="${f#"$P"/}"
  od -An -tx1 -N8 "$f" > "$T/magic" 2> "$T/err" || { cat "$T/err" >&2; die "cannot read $r"; }
  magic="$(tr -d ' \n' < "$T/magic")"
  # platform: universal images and static archives have the same outer header. Require the same kind in every slice.
  case "$magic" in
    cafebabe*)
      shipyard_fat_slices "$f" "$T" > "$T/slices" || die "cannot read the slices of $r"
      magic=
      while IFS='	' read -r a slice; do
        od -An -tx1 -N8 "$slice" > "$T/magic" || die "cannot read $r ($a)"
        case "$(tr -d ' \n' < "$T/magic")" in
          cffaedfe*) m=cffaedfe ;;
          213c617263683e0a) m=213c617263683e0a ;;
          *) die "$r ($a) is neither a 64-bit Mach-O image nor a static archive" ;;
        esac
        [ "${magic:-$m}" = "$m" ] || die "$r mixes images and archives"
        magic=$m
      done < "$T/slices"
      [ -n "$magic" ] || die "$r has no slices" ;;
  esac
  case "$magic" in
    cffaedfe*) kind=image; images=$((images + 1)) ;;
    213c617263683e0a) kind=archive; archives=$((archives + 1)) ;;
    cefaedfe*|feedface*) finding "$r is a 32-bit Mach-O file, which this gate does not read"; continue ;;
    feedfacf*) finding "$r is a big-endian Mach-O file, which this gate does not read"; continue ;;
    cafebabf*) finding "$r is a fat64 Mach-O file, which this gate does not read"; continue ;;
    213c7468696e3e0a) finding "$r is a thin archive, which this gate does not read"; continue ;;
    *) continue ;;
  esac
  if [ "$kind" = archive ]; then
    "$NM" -arch all -m "$f" > "$T/nm" 2> "$T/err" || { cat "$T/err" >&2; die "$NM cannot read $r"; }
    ! grep -v '(undefined)' "$T/nm" | grep -q "$guard" || finding "$r defines $guard: a private libc++"
    continue
  fi
  sh "$SHIPYARD/macho-libcxx.sh" "$f" > "$T/cxx" 2> "$T/err" || { cat "$T/err" >&2; die "macho-libcxx.sh cannot read $r"; }
  # platform: macho-libcxx.sh prints "<arch> image <install name> <guard|stateless|no-guard> <std
  #           exports> <symtab|no-symtab>".
  ! grep -Eq '^[^ ]+ image .* (guard|stateless) [0-9]+ [a-z-]+$' "$T/cxx" || finding "$r carries a private libc++"
  ! grep -Eq '^[^ ]+ image .* no-symtab$' "$T/cxx" || finding "$r has no local symbols, so a private libc++ would not show"
  # spec: tests/test-check-images.sh -- a reader that changes its words vouches for nothing.
  grep -E '^[^ ]+ image ' "$T/cxx" > "$T/image" || finding "macho-libcxx.sh reports no C++ image in $r"
  ! grep -Eqv ' (guard|stateless) [0-9]+ [a-z-]+$| no-symtab$| no-guard [0-9]+ symtab$' "$T/image" \
    || finding "macho-libcxx.sh does not vouch for $r: $(cat "$T/image")"
  # platform: llvm-lipo -info ends "... are: x86_64 arm64" for a universal file, "... is architecture: x86_64" for another.
  "$LIPO" -info "$f" > "$T/archs" 2> "$T/err" || { cat "$T/err" >&2; die "$LIPO cannot read $r"; }
  slices="$(sed -n 's/.*: //p' "$T/archs" | tr -d '\n')"
  slices="${slices% }"
  [ -n "$slices" ] || die "$LIPO names no slice of $r"
  # shellcheck disable=SC2086 # one word per slice
  printf '%s\n' $slices | sort > "$T/want"
  cut -d ' ' -f1 "$T/image" | sort > "$T/got"
  cmp -s "$T/want" "$T/got" || finding "macho-libcxx.sh did not report each slice of $r exactly once"
  # shellcheck disable=SC2086 # one word per slice
  for a in $slices; do
    at="$r"
    case "$slices" in *' '*) at="$r ($a)" ;; esac
    "$OTOOL" -arch "$a" -l "$f" > "$T/l" 2> "$T/err" || { cat "$T/err" >&2; die "$OTOOL cannot read $at"; }
    awk '$1 == "cmd" { c = $2 }
         c ~ /^LC_(LOAD|LOAD_WEAK|REEXPORT|LAZY_LOAD|LOAD_UPWARD)_DYLIB$/ && $1 == "name" ||
         c == "LC_RPATH" && $1 == "path" {
           p = $0; sub(/^ *(name|path) /, "", p); sub(/ \(offset [0-9]+\)$/, "", p)
           print (c == "LC_RPATH" ? "rpath" : "load"), p }' "$T/l" > "$T/refs"
    grep -qx 'load @rpath/libc++\.1\.dylib' "$T/refs" || finding "$at does not load @rpath/libc++.1.dylib"
    while read -r what path; do
      case "$what $path" in
        'load /usr/lib/libc++.1.dylib') finding "$at loads $path, not libcxx22's" ;;
        'load /usr/lib/'*|'load /System/'*|'load @'*|'rpath @loader_path/'*) ;;
        load*) finding "$at loads $path, an absolute path" ;;
        *) finding "$at has rpath $path, not relative to @loader_path" ;;
      esac
    done < "$T/refs"
  done
done < "$T/files"
[ "$images" -gt 0 ] || die "$P holds no Mach-O image"
[ "$bad" -eq 0 ] || die "$bad finding(s) in $images image(s) and $archives static libraries"
echo "check-images: $images image(s) and $archives static libraries clean"
