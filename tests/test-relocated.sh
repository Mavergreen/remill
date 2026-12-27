#!/bin/sh
# platform: macOS-only -- it runs the Mac artifacts
#   usage: sh tests/test-relocated.sh [x86_64|arm64]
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
#          a Mac whose own CPU is the arch's, by default x86_64.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
[ "$arch" != linux-x86_64 ] || { echo "usage: test-relocated.sh [x86_64|arm64]" >&2; exit 2; }
[ "$runs" = yes ] || { echo "SKIP: $cannot"; exit 77; }
. "$ROOT/tests/lib/dist.sh"
remill_dist
LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")" || fail "no llvm22"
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

# platform: llvm-strings on the arm64 libLLVM.dylib from llvm22 22.1.8-mavericks.5 printed
#           /var/tmp/ alone. Keep rejecting paths below it. gflags_completions.h has /home/build
#           in an example.
paths='/var/folders|mm-build|/Users/|/home/|/private/|/tmp/'
for l in "$A" "$P"; do
  rc=0
  LC_ALL=C grep -rlaE "$paths" "$l" > "$T/out/named" || rc=$?
  [ "$rc" -le 1 ] || fail "cannot scan $l for build paths"
  while IFS= read -r file; do
    case "$file" in
      "$l/include/gflags/gflags_completions.h")
        LC_ALL=C grep -E "$paths" "$file" > "$T/out/paths" || fail "cannot read $file"
        [ "$(cat "$T/out/paths")" != " '/home/build/eng/bash/bash_completions.sh --tab_completion_columns \$COLUMNS' \\" ] || continue ;;
      "$A/deps/llvm22/lib/libLLVM.dylib")
        # platform: llvm-strings drops non-ASCII bytes. Match the complete NUL-delimited string.
        PATHS="$paths" /usr/bin/perl -0ne '
          next unless /$ENV{PATHS}/;
          die "unexpected build path in $ARGV\n" unless $_ eq "/var/tmp/\0";
          $seen++;
          END { exit 1 unless $seen == 1 }
        ' "$file" && continue ;;
    esac
    fail "$file names a build path"
  done < "$T/out/named"
done

lift() {  # LAYOUT PROGRAM ARCH BYTES OPCODE
  rm -f "$T/out/ir"
  rc=0
  (cd / && deny env -i DYLD_PRINT_LIBRARIES=1 GLOG_logtostderr=1 "$2" --arch "$3" --bytes "$4" --ir_out "$T/out/ir") \
    > "$T/out/log" 2>&1 || rc=$?
  [ "$rc" -ne 137 ] || { cat "$T/out/log" >&2; fail "$2 was killed lifting $3: it looked in a build tree"; }
  [ "$rc" -eq 0 ] || { cat "$T/out/log" >&2; fail "$2 does not lift $3"; }
  grep -q '^define ' "$T/out/ir" && grep -q "$5" "$T/out/ir" || { cat "$T/out/ir" >&2; fail "$2 lifts $3 to no '$5'"; }
  # platform: a macOS after 10.9 prints "dyld[<pid>]: <<UUID>> <path>" for a library. UNVERIFIED which first did.
  sed -n 's/^dyld: loaded: //p; s/^dyld\[[0-9]*\]: <[-0-9A-F]*> //p; s/.*] Using p*spec at: //p' "$T/out/log" | grep -vxF "$2" > "$T/out/opened"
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
. "$ROOT/tests/lib/one-of-each-arch.sh"
mkdir "$T/pkg/bin"
ln -s ../remill/bin/remill-lift "$T/pkg/bin/remill-lift"
ln -s "$A/bin/remill-lift" "$T/archive/link"
for l in "$A $A/bin/remill-lift" "$A $T/archive/link" "$T/pkg $P/bin/remill-lift" "$T/pkg $T/pkg/bin/remill-lift"; do
  layout="${l%% *}" program="${l#* }"
  one_of_each_arch lift "$layout" "$program"
  echo "test-relocated: $program lifts"
done

for l in "$A" "$P"; do
  deny env REMILL_STAGE="$l" LLVM_PREFIX="$T/pkg/llvm22" LIBCXX22_PREFIX="$T/pkg/libcxx22" \
    sh "$ROOT/tests/test-consumer.sh" "$arch" \
    || fail "a program cannot use the remill in $l"
done
echo "PASS: test-relocated"
