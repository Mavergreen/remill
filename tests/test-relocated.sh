#!/bin/sh
# platform: macOS-only -- it runs the x86_64 Mac artifacts
#   usage: sh tests/test-relocated.sh
#          Proves that both artifacts test-pkg.sh leaves, or those in REMILL_DIST, need nothing of the
#          machine that built them. Unpacks the archive, and the pkg's payload with llvm22 and libcxx22
#          beside it as installed, at new paths. Then, in each:
#          - no file names a build path;
#          - remill-lift lifts, run from / with an empty environment, for one arch of each kind, and
#            through a link from another directory; every image and spec it opens is in the layout;
#          - tests/test-consumer.sh passes.
#          Both run in a sandbox that kills a process which reads, lists or looks for anything that
#          exists in a $MAVERICKS_BUILD_ROOT/remill-* tree, so none can find one and then fall back
#          quietly. A search for a file no tree has goes unseen there; the first check covers those
#          paths. The trees themselves are not touched. Exits 77 with no artifacts, or on any host but
#          an x86_64 Mac.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
if [ "$(uname -s)" != Darwin ] || [ "$(sysctl -n hw.optional.arm64 2> /dev/null)" = 1 ]; then
  echo "SKIP: only an x86_64 Mac runs these artifacts"; exit 77
fi
. "$ROOT/tests/lib/dist.sh"
remill_dist
LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch x86_64)" || fail "no llvm22"
LLVM_PREFIX="$(cd "$LLVM_PREFIX" && pwd -P)"
MB="$(cd "$MB" && pwd -P)"

T="$(mktemp -d "${TMPDIR:-/tmp}/moved.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
case "$T/" in "$MB"/remill-*) fail "TMPDIR is in a build tree, which this test denies itself" ;; esac

# platform: llvm22's pkg has no deps/, though its standalone archive has.
mkdir "$T/archive" "$T/pkg" "$T/pkg/llvm22" "$T/out"
tar -xzf "$ARCHIVE" -C "$T/archive"
A="$T/archive/remill-$VER"
sh "$SHIPYARD/pkg_read.sh" payload "$PKG" dev.mavergreen.remill "$T/payload" > /dev/null || fail "cannot read the payload"
mv "$T/payload/usr/local/mavergreen/remill" "$T/pkg/remill"
for e in "$LLVM_PREFIX"/*; do
  [ "${e##*/}" = deps ] || cp -R "$e" "$T/pkg/llvm22/"
done
cp -R "$LLVM_PREFIX/deps/libcxx22" "$T/pkg/libcxx22"
P="$T/pkg/remill"

re="$(printf '%s\n' "$MB" | sed 's/[][\.*^$+?(){}|]/\\&/g')"
printf '(version 1)(allow default)(deny file-read* (regex #"^%s/remill-") (with send-signal SIGKILL))\n' "$re" > "$T/no-trees.sb"
deny() { sandbox-exec -f "$T/no-trees.sb" "$@"; }
deny /usr/bin/true || fail "sandbox-exec does not run"
control="$LLVM_PREFIX/bin/llvm-config"
case "$control" in "$MB"/remill-*) ;; *) fail "$control is in no build tree, so it cannot prove the denial" ;; esac
cat "$control" > /dev/null || fail "cannot read $control even outside the sandbox"
for c in cat 'test -e' 'ls -d'; do
  rc=0
  # shellcheck disable=SC2086
  deny /bin/sh -c "exec $c \"\$0\"" "$control" > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 137 ] || fail "the sandbox let '$c' of a build tree's file exit $rc, not be killed"
done

# platform: /tmp alone is a default at run time, in glog's log directory and libc++'s
#           temp_directory_path(), and gflags_completions.h has /home/build in a comment, an example
#           of its use.
for l in "$A" "$P"; do
  LC_ALL=C grep -rlaE '/var/folders|mm-build|/Users/|/home/|/private/|/tmp/' "$l" \
    | grep -vx "$l/include/gflags/gflags_completions.h" > "$T/out/named" || :
  [ ! -s "$T/out/named" ] || { cat "$T/out/named" >&2; fail "these files name a build path"; }
done

lift() {  # LAYOUT PROGRAM ARCH BYTES OPCODE
  rm -f "$T/out/ir"
  rc=0
  (cd / && deny env -i DYLD_PRINT_LIBRARIES=1 GLOG_logtostderr=1 "$2" --arch "$3" --bytes "$4" --ir_out "$T/out/ir") \
    > "$T/out/log" 2>&1 || rc=$?
  [ "$rc" -ne 137 ] || { cat "$T/out/log" >&2; fail "$2 was killed lifting $3: it looked in a build tree"; }
  [ "$rc" -eq 0 ] || { cat "$T/out/log" >&2; fail "$2 does not lift $3"; }
  grep -q '^define ' "$T/out/ir" && grep -q "$5" "$T/out/ir" || { cat "$T/out/ir" >&2; fail "$2 lifts $3 to no '$5'"; }
  sed -n 's/^dyld: loaded: //p; s/.*] Using p*spec at: //p' "$T/out/log" | grep -vxF "$2" > "$T/out/opened"
  # platform: a system extension can load its libraries from /usr/share into this process: with
  #           AquaTransport installed, `DYLD_PRINT_LIBRARIES=1 remill-lift ...` printed "dyld: loaded:
  #           /usr/share/aquatransport/aquatransport.dylib".
  ! grep -Ev "^($1|/usr/lib|/usr/share|/System)/" "$T/out/opened" >&2 || fail "$2 opens those files for $3"
  for f in libLLVM.dylib libc++.1.dylib; do
    # platform: the system's own libraries load /usr/lib/libc++.1.dylib besides.
    n="$(grep -c "^$1/.*/$f\$" "$T/out/opened")" || :
    [ "$n" -eq 1 ] || { cat "$T/out/log" >&2; fail "$2 loads $n copies of $f from its layout, not 1"; }
  done
}
mkdir "$T/pkg/bin"
ln -s ../remill/bin/remill-lift "$T/pkg/bin/remill-lift"
ln -s "$A/bin/remill-lift" "$T/archive/link"
for l in "$A $A/bin/remill-lift" "$A $T/archive/link" "$T/pkg $P/bin/remill-lift" "$T/pkg $T/pkg/bin/remill-lift"; do
  layout="${l%% *}" program="${l#* }"
  # platform: XED decodes x86 and remill's own decoder aarch64; the others load Sleigh specs. A
  #           lifted program counter's step is `add i64 %2, 3`, not an add of two registers.
  lift "$layout" "$program" amd64 4801d8 'add i64 %[0-9]*, %'
  lift "$layout" "$program" amd64_avx c5f458c2 'fadd'
  lift "$layout" "$program" aarch64 2000028b 'add i64 %[0-9]*, %'
  lift "$layout" "$program" aarch32 020081e0 'add i32 %[0-9]*, %'
  lift "$layout" "$program" ppc 7c632214 'add i64 %[0-9]*, %'
  for x in thumb2:8818 aarch64_sleigh:2000028b amd64_sleigh:4801d8 x86_sleigh:01d8 sparc32_sleigh:82004002; do
    lift "$layout" "$program" "${x%:*}" "${x#*:}" 'add i[0-9]* %[0-9]*, %'
  done
  echo "test-relocated: $program lifts"
done

for l in "$A" "$P"; do
  deny env REMILL_STAGE="$l" LLVM_PREFIX="$T/pkg/llvm22" LIBCXX22_PREFIX="$T/pkg/libcxx22" \
    sh "$ROOT/tests/test-consumer.sh" \
    || fail "a program cannot use the remill in $l"
done
echo "PASS: test-relocated"
