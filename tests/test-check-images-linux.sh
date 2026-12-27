#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-check-images-linux.sh
#          Checks that build/check-images-linux.sh passes a prefix with one shared object linked as the
#          Linux build links and one static library, and names what is wrong with each of those that
#          differ from it in one way. Stand-in libraries carry the names it looks for, so no Linux
#          library is needed. Exits 77 with a shipyard that has no elf-libcxx.sh.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/build/msc.sh"
[ -f "$SHIPYARD/elf-libcxx.sh" ] || { echo "SKIP: this shipyard has no elf-libcxx.sh; 1.0.1284 has"; exit 77; }
CL="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || fail "no clang22"
CLANG22_PREFIX="$CL"
export CLANG22_PREFIX
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-elf.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
mkdir "$T/w" "$T/p"
cd "$T/w"
cc() {  # CPU ARG...
  cpu=$1; shift
  "$CL/bin/clang" --no-default-config "--target=$cpu-unknown-linux-gnu" -fPIC -nostdlib -Wno-unused-command-line-argument -fuse-ld=lld \
    "--ld-path=$CL/bin/ld.lld" "$@"
}
for a in x86_64 i386; do
  mkdir "$a"
  for l in libc++.so.1 libc++abi.so.1 libLLVM.so.22.1 libstdc++.so.6 libz.so.1; do
    echo "int stub_$(echo "$l" | tr -c 'a-zA-Z0-9\n' _);" > s.c
    cc "$a" -shared "-Wl,-soname,$l" s.c -o "$a/$l"
  done
done
for v in 2.34 2.35; do
  echo 'int new_in_libc(void) { return 0; }' > c.c
  echo "GLIBC_$v { global: new_in_libc; local: *; };" > c.map
  cc x86_64 -shared -Wl,-soname,libc.so.6 -Wl,--version-script=c.map c.c -o "x86_64/libc-$v.so.6"
done
# platform: elf-libcxx.sh says no-symtab of an image with no local symbol, which a static function gives it.
own="static int own(void) { return 1; }"
echo "$own int new_in_libc(void); int f(void) { return own() + new_in_libc(); }" > libc.c
echo "$own int f(void) { return own(); }" > f.c
echo "$own int f(void) { return own(); } int g __asm__(\"_ZGVZNSt3__116generic_categoryEvE6helper\") = 0;" > guard.c
echo "$own const char *f(void) { return own() ? \"/home/build/remill/lib/x.cpp\" : 0; }" > path.c
o='$ORIGIN/../..' t=x86_64-unknown-linux-gnu
rp="-Wl,-rpath,$o/llvm22/$t/lib:$o/libcxx22/lib/$t"
x="x86_64/libc++.so.1 x86_64/libc++abi.so.1"
mach() { "$CL/bin/clang" --no-default-config -target x86_64-apple-macos10.9 -c f.c -o "$1"; }

prefix() {  # NAME CPU SOURCE LINK-ARG...: a prefix whose one image is of SOURCE, linked so
  n=$1 cpu=$2 src=$3; shift 3
  mkdir -p "$T/p/$n/lib"
  cc "$cpu" -shared "$src" "$@" -o "$T/p/$n/lib/libf.so"
  cc x86_64 -c f.c -o f.o
  "$CL/bin/llvm-ar" rc "$T/p/$n/lib/libremill_f.a" f.o
}
gate() { rc=0; sh "$ROOT/build/check-images-linux.sh" "$T/p/$1" > "$T/out" 2>&1 || rc=$?; }
refused() {  # NAME WHY
  gate "$1"
  [ "$rc" -eq 1 ] && grep -qF "$2" "$T/out" || { cat "$T/out" >&2; fail "$1: the gate exited $rc, not 1 saying '$2'"; }
}

# shellcheck disable=SC2086
{
  prefix good x86_64 libc.c "$rp" $x x86_64/libLLVM.so.22.1 x86_64/libc-2.34.so.6
  gate good
  [ "$rc" -eq 0 ] || { cat "$T/out" >&2; fail "the gate refuses an image linked as the build links"; }
  grep -qF '1 image(s) and 1 static libraries clean; they need glibc 2.34' "$T/out" || { cat "$T/out" >&2; fail "it did not count them"; }

  prefix runpath x86_64 f.c "-Wl,-rpath,$o/libcxx22/lib/$t" $x
  refused runpath "has RUNPATH [$o/libcxx22/lib/$t], not"
  prefix none x86_64 f.c $x
  refused none "has RUNPATH [], not"
  prefix rpath x86_64 f.c -Wl,--disable-new-dtags "$rp" $x
  refused rpath "has an RPATH"
  prefix noabi x86_64 f.c "$rp" x86_64/libc++.so.1
  refused noabi "does not need libc++abi.so.1"
  prefix gnu x86_64 f.c "$rp" $x x86_64/libstdc++.so.6
  refused gnu "needs libstdc++.so.6"
  prefix zlib x86_64 f.c "$rp" $x x86_64/libz.so.1
  refused zlib "needs libz.so.1"
  prefix glibc x86_64 libc.c "$rp" $x x86_64/libc-2.35.so.6
  refused glibc "needs GLIBC_2.35, newer than 2.34"
  sh "$ROOT/build/check-images-linux.sh" --any-glibc "$T/p/glibc" > "$T/out" 2>&1 && grep -q 'they need glibc 2.35' "$T/out" \
    || { cat "$T/out" >&2; fail "--any-glibc does not let an image need glibc 2.35"; }
  prefix private x86_64 guard.c "$rp" $x
  refused private "may carry a private libc++"
  prefix stripped x86_64 f.c "$rp" $x -Wl,-s
  refused stripped "no-symtab"
  prefix path x86_64 path.c "$rp" $x
  refused path "lib/libf.so names a directory builds use"
  sh "$ROOT/build/check-images-linux.sh" --any-path "$T/p/path" > "$T/out" 2>&1 \
    || { cat "$T/out" >&2; fail "--any-path does not let an image name a build directory"; }
  prefix i386 i386 f.c "$rp" i386/libc++.so.1 i386/libc++abi.so.1
  refused i386 "is not x86_64"
  for n in macho-lib macho-file guard-lib object; do prefix $n x86_64 f.c "$rp" $x; done
}
mach mac.o
"$CL/bin/llvm-ar" rc "$T/p/macho-lib/lib/libremill_m.a" mac.o
refused macho-lib "libremill_m.a is not all x86_64 ELF"
cp mac.o "$T/p/macho-file/lib/f"
refused macho-file "is Mach-O"
cc x86_64 -c guard.c -o guard.o
"$CL/bin/llvm-ar" rc "$T/p/guard-lib/lib/libremill_g.a" guard.o
refused guard-lib "libremill_g.a defines"
cp guard.o "$T/p/object/lib/g.o"
refused object "g.o is an object file"
mkdir "$T/p/empty"
refused empty "holds no ELF image"
echo "PASS: test-check-images-linux"
