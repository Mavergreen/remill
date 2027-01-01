#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-pkg.sh
#          Packages remill as a release build would, unsigned (lib/dist.sh), or takes the artifacts in
#          REMILL_DIST, and checks what the pkg installs and requires, what the standalone archive
#          bundles, that Recaulk's licences go with the images that hold it, that GoogleTest and the
#          programs that test do not ship, that both hold the same files otherwise, and shipyard's
#          artifact conformance.
#          Installs nothing. Exits 77 with no stage to package.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/dist.sh"
remill_dist build
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-pkg.XXXXXX")"
trap 'rm -rf "$T"' EXIT
R="$SHIPYARD/pkg_read.sh"
id=dev.mavergreen.remill
sh "$R" expand "$PKG" "$T/pkg" || fail "pkg_read.sh cannot expand $PKG"

sh "$R" facts "$T/pkg" > "$T/facts"
grep -qx 'distribution os-version-min 10.9.5' "$T/facts" || { cat "$T/facts" >&2; fail "the install floor is not 10.9.5"; }
first="$(sed -n 's/.*<pkg-ref [^>]*id="\([^"]*\)".*/\1/p' "$T/pkg/Distribution" | head -n 1)"
[ "$first" = dev.mavergreen.base ] || fail "the first component is '$first', not dev.mavergreen.base"
sh "$R" list "$T/pkg" "$id" | cut -f 1 > "$T/list"
p=./usr/local/mavergreen/remill
for f in bin/remill-lift bin/remill-lift-22 share/remill/22/semantics/amd64_avx.bc share/remill/22/semantics/aarch64.bc \
  share/remill/llvm22.pin lib/libremill_bc.a lib/cmake/remill/remillConfig.cmake lib/cmake/XED/XEDConfig.cmake \
  lib/cmake/gflags/gflags-config.cmake lib/cmake/glog/glog-config.cmake lib/cmake/sleigh/sleighConfig.cmake \
  LICENSE NOTICE licenses/remill/LICENSE licenses/xed/LICENSE licenses/gflags/COPYING.txt licenses/glog/COPYING \
  licenses/sleigh/LICENSE licenses/ghidra/LICENSE licenses/ghidra/NOTICE licenses/recaulk/LICENSE \
  licenses/recaulk/LICENSE.macports-legacy-support; do
  grep -qxF "$p/$f" "$T/list" || fail "the pkg does not install remill/$f"
done
! grep -F "$p/deps" "$T/list" >&2 || fail "the pkg carries what it requires"
# platform: sleigh compiles 128 specs; remill's source names these.
n="$(grep -c '\.sla$' "$T/list")" || :
[ "$n" -eq 6 ] || fail "the pkg installs $n compiled specs, not 6"
sh "$R" plist "$T/pkg" product version requires:0 requires:1 > "$T/plist" || fail "no manifest"
printf '%s\n' remill "$VER" "llvm22>=$(cat "$ROOT/components/llvm22/version")" \
  "libcxx22>=$(cat "$ROOT/components/clang22/version")" > "$T/want"
diff "$T/want" "$T/plist" >&2 || fail "the manifest is not the one expected"

! tar -tvzf "$ARCHIVE" | grep -E '^[^l](....w|.......w)' >&2 || fail "the archive holds those files writable by group or world"
mkdir "$T/a" "$T/p"
tar -xzf "$ARCHIVE" -C "$T/a"
a="$T/a/remill-$VER"
llvm="$(sh "$ROOT/build/fetch-llvm22.sh" --arch universal)" || fail "no pinned llvm22"
for f in LICENSE.TXT NOTICE licenses; do
  diff -r "$llvm/$f" "$a/deps/llvm22/$f" >&2 || fail "the archive changed llvm22's $f"
done
for f in deps/llvm22/lib/libLLVM.dylib deps/llvm22/licenses/recaulk/NOTICE.apple \
  deps/llvm22/licenses/recaulk/NOTICE.macports-legacy-support deps/libcxx22/lib/libc++.1.dylib \
  deps/libcxx22/lib/libc++abi.1.dylib deps/libcxx22/LICENSE.TXT; do
  [ -s "$a/$f" ] || fail "the archive does not bundle $f"
done
sh "$R" payload "$T/pkg" "$id" "$T/p" > /dev/null
# spec: INGREDIENTS.md "Testing the lifted code" -- GoogleTest and the programs that hold it never ship.
rc=0
LC_ALL=C grep -rl InitGoogleTest "$T/p" >&2 || rc=$?
[ "$rc" -eq 1 ] && ! grep -E 'gtest|googletest|-tests$' "$T/list" >&2 || fail "the pkg carries GoogleTest or a program that tests"
diff -r "$a" "$T/p/$p" > "$T/diff" || :
printf '%s\n' "Only in $a: deps" "Only in $T/p/$p: mavergreen.plist" | sort > "$T/want"
sort "$T/diff" | diff "$T/want" - >&2 || fail "the pkg and the archive differ in more than deps/ and the manifest"

. "$ROOT/tests/lib/clang22-readers.sh"
# spec: packaging/licenses/recaulk/LICENSE -- its notice goes with every copy, and clang22 links Recaulk
#       into any image that needs it.
"$NM" -arch arm64 "$a/bin/remill-lift-22" > "$T/nm" || fail "cannot read the Apple Silicon slice"
! grep -q ' ___recaulk_' "$T/nm" || fail "the arm64 slice holds Recaulk, contrary to NOTICE"
with=0
for f in bin/remill-lift-22 deps/llvm22/lib/libLLVM.dylib deps/libcxx22/lib/libc++.1.dylib deps/libcxx22/lib/libc++abi.1.dylib; do
  "$NM" -arch all "$a/$f" > "$T/nm" || fail "llvm-nm cannot read $f"
  grep -q ' ___recaulk_' "$T/nm" || continue
  with=$((with + 1))
  case "$f" in
    deps/llvm22/*) set -- deps/llvm22/licenses/recaulk/LICENSE deps/llvm22/licenses/recaulk/LICENSE.macports-legacy-support ;;
    deps/libcxx22/*) d="${f%/lib/*}"; set -- "$d/LICENSE.recaulk" "$d/LICENSE.macports-legacy-support" ;;
    *) set -- licenses/recaulk/LICENSE licenses/recaulk/LICENSE.macports-legacy-support ;;
  esac
  for l in "$@"; do [ -s "$a/$l" ] || fail "$f holds Recaulk, and there is no $l"; done
done
[ "$with" -gt 0 ] || fail "no image holds Recaulk, so nothing was checked"
grep -q Recaulk "$a/NOTICE" || fail "NOTICE does not name Recaulk"

[ -L "$a/bin/remill-lift" ] && [ -L "$T/p/$p/bin/remill-lift" ] || fail "bin/remill-lift is not a link"

(cd "$ROOT" && sh "$SHIPYARD/artifact-facts.sh" "$DIST" "$VER") > "$T/afacts" || { tail "$T/afacts" >&2; fail "artifact-facts.sh failed"; }
(cd "$ROOT" && sh "$SHIPYARD/check-artifact-conformance.sh") < "$T/afacts" > "$T/conf" 2>&1 \
  || { cat "$T/conf" >&2; fail "the artifacts do not conform"; }
cat "$T/conf"
grep -q ok "$T/conf" || fail "conformance does not say ok"
echo "PASS: test-pkg ($(wc -c < "$PKG" | tr -d ' ') byte pkg, $(wc -c < "$ARCHIVE" | tr -d ' ') byte archive)"
