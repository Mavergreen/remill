#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-check-images.sh
#          build/check-images.sh passes a small program linked as remill's images are, and refuses each
#          way an image can break the one-C++-runtime rule, naming the image and the reason. Its
#          fixtures are 10.9 images, which it links and reads but never runs.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-check-images.XXXXXX")"
trap 'rm -rf "$T"' EXIT
. "$ROOT/build/msc.sh"
env="$(sh "$SHIPYARD/cc-env.sh" --sh --arch x86_64 "$ROOT/components/clang22")" || fail "cc-env.sh failed"
eval "$env"
CL="$(dirname "$(dirname "$CC")")"
LX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch x86_64)/deps/libcxx22/lib/libc++.1.dylib" || fail "no llvm22"

cat > "$T/main.cc" <<'EOC'
#include <iostream>
#include <system_error>
int main(int argc, char **) {
  std::cout << argc << std::endl;
  return std::error_code(argc, std::generic_category()) == std::errc::no_such_file_or_directory;
}
EOC
# platform: clang22's Linux archive has a libc++.a and no dylib (`ls lib` in 22.1.8-mavericks.51's),
#           so the shared one is libcxx22's.
shared="-nostdlib++ --ld-path=$CL/bin/ld64.lld"
link() {  # OUT ARGS...
  out=$1; shift
  mkdir -p "$(dirname "$out")"
  # shellcheck disable=SC2086
  nice -n 19 "$CXX" $CXXFLAGS -std=c++17 "$T/main.cc" "$@" -o "$out" > "$T/link.log" 2>&1 \
    || { cat "$T/link.log" >&2; fail "the fixture $out did not link"; }
}
refused() {  # DIR IMAGE REASON
  rc=0
  sh "$ROOT/build/check-images.sh" "$1" > "$T/out" 2>&1 || rc=$?
  [ "$rc" -eq 1 ] || { cat "$T/out" >&2; fail "$1: the gate exited $rc, not 1"; }
  grep -F "$2 $3" "$T/out" > /dev/null || { cat "$T/out" >&2; fail "$1: the gate does not say '$2 $3'"; }
}
rel="-Wl,-rpath,@loader_path/../../libcxx22/lib"

# shellcheck disable=SC2086
link "$T/good/bin/t" $shared "$LX" $rel
sh "$ROOT/build/check-images.sh" "$T/good" > "$T/out" 2>&1 || { cat "$T/out" >&2; fail "the gate refused a good image"; }
grep -q '1 image' "$T/out" || fail "the gate does not count the one good image"

# platform: clang22's default link gives an image a private libc++.
link "$T/private/bin/t" $rel
refused "$T/private" bin/t "carries a private libc++"
refused "$T/private" bin/t "does not load @rpath/libc++.1.dylib"

# platform: an image linked with the shared libc++ and, hidden, clang22's libc++.a gets parts of both, and not
#           the private generic_category. clang22's own linker, portable-ld, made such images until
#           22.1.8-mavericks.52, which adds its libc++.a only to a link that names no other (`cat portable-ld`).
# shellcheck disable=SC2086
link "$T/both/bin/t" $shared "$LX" "-Wl,-load_hidden,$CL/lib/libc++.a" $rel
"$CL/bin/llvm-otool" -L "$T/both/bin/t" | grep -q '@rpath/libc++.1.dylib' || fail "the mixed fixture loads no shared libc++"
! "$NM" "$T/both/bin/t" | grep -v ' U ' | grep -q generic_category || fail "the mixed fixture defines generic_category"
refused "$T/both" bin/t "carries a private libc++"
cp -R "$T/both" "$T/stripped"
"$STRIP" -x "$T/stripped/bin/t" 2> /dev/null
refused "$T/stripped" bin/t "has no local symbols"

# platform: a plain -lc++ takes the 10.9 SDK's.
# shellcheck disable=SC2086
link "$T/system/bin/t" $shared -lc++ -lc++abi -Wl,-U,__ZNSt3__116generic_categoryEv $rel
refused "$T/system" bin/t "loads /usr/lib/libc++.1.dylib"

# shellcheck disable=SC2086
link "$T/absolute/bin/t" $shared "$LX" $rel -Wl,-rpath,/usr/local/mavergreen/libcxx22/lib
refused "$T/absolute" bin/t "has rpath /usr/local/mavergreen/libcxx22/lib"

cp -R "$T/good" "$T/load"
"$INSTALL_NAME_TOOL" -change @rpath/libc++.1.dylib "$T/libc++.1.dylib" "$T/load/bin/t"
refused "$T/load" bin/t "loads $T/libc++.1.dylib"

cp -R "$T/good" "$T/archive"
mkdir "$T/archive/lib"
cp "$CL/lib/libc++.a" "$T/archive/lib/libbad.a"
refused "$T/archive" lib/libbad.a "defines __ZGVZNSt3__116generic_categoryEvE6helper"

cp -R "$T/good" "$T/unreadable"
cp "$T/private/bin/t" "$T/unreadable/bin/locked"
chmod 000 "$T/unreadable/bin/locked"
refused "$T/unreadable" "cannot read" bin/locked

unread() {  # NAME MAGIC KIND
  cp -R "$T/good" "$T/$1"
  # shellcheck disable=SC2059
  printf "$2" > "$T/$1/bin/odd"
  refused "$T/$1" bin/odd "is a $3"
}
unread thin32le '\316\372\355\376\7\0\0\0' '32-bit Mach-O file'
unread thin32be '\376\355\372\316\0\0\0\22' '32-bit Mach-O file'
unread fat64 '\312\376\272\277\0\0\0\1' 'fat64 Mach-O file'
unread thinar '!<thin>\n' 'thin archive'

reader() {  # NAME SED-PROGRAM FIXTURE
  mkdir "$T/$1"
  cp -R "$SHIPYARD" "$T/$1/scripts"
  mv "$T/$1/scripts/macho-libcxx.sh" "$T/$1/scripts/real.sh"
  printf 'sh "%s" "$@" | sed "%s"\n' "$T/$1/scripts/real.sh" "$2" > "$T/$1/scripts/macho-libcxx.sh"
  rc=0
  SHIPYARD_SCRIPTS="$T/$1/scripts" sh "$ROOT/build/check-images.sh" "$T/$3" > "$T/out" 2>&1 || rc=$?
}
reader same 's/^//' good
[ "$rc" -eq 0 ] || { cat "$T/out" >&2; fail "the gate refused a good image through a copied reader"; }
for d in good private; do
  reader "reworded-$d" 's/ image / picture /' "$d"
  [ "$rc" -eq 1 ] && grep -qF 'macho-libcxx.sh reports no C++ image in bin/t' "$T/out" \
    || { cat "$T/out" >&2; fail "the gate took a $d image whose reader reports none"; }
  reader "longer-$d" 's/\$/ more/' "$d"
  [ "$rc" -eq 1 ] && grep -qF 'does not vouch for bin/t' "$T/out" \
    || { cat "$T/out" >&2; fail "the gate took a $d image whose reader says something new"; }
done

mkdir "$T/empty"
rc=0
sh "$ROOT/build/check-images.sh" "$T/empty" > "$T/out" 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "the gate passed a tree with no image in it"
rc=0
NM=/usr/bin/false sh "$ROOT/build/check-images.sh" "$T/good" > "$T/out" 2>&1 || rc=$?
[ "$rc" -ne 0 ] || fail "the gate passed an image its reader could not read"

echo "PASS: test-check-images"
