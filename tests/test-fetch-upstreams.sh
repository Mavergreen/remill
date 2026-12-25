#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-fetch-upstreams.sh
#          The committed pins fetch and patch; a corrupted checksum is refused; and so is a sleigh, xed
#          or mbuild pin that remill does not name, a Ghidra pin that sleigh does not name, and a parent
#          whose name cannot be found.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d "${TMPDIR:-/tmp}/remill-fetch-test.XXXXXX")"
trap 'rm -rf "$W"' EXIT
MAVERICKS_SOURCE_CACHE="${MAVERICKS_SOURCE_CACHE:-${TMPDIR:-/tmp}/mavergreen-remill-sources}"
export MAVERICKS_SOURCE_CACHE
fail() { echo "FAIL: $*" >&2; exit 1; }

sh "$ROOT/build/fetch-upstreams.sh" "$W/src" || fail "fetch of the committed pins exited nonzero"
for f in remill/CMakeLists.txt xed/mfile.py mbuild/mbuild/__init__.py gflags/CMakeLists.txt \
         glog/CMakeLists.txt sleigh/CMakeLists.txt \
         ghidra/Ghidra/Features/Decompiler/src/decompile/cpp/sleigh.cc; do
  [ -f "$W/src/$f" ] || fail "missing $f"
done

copied=0
for set in 01:sleigh/src/patches/HEAD 02:remill/dependencies/sleigh_patches; do
  order=${set%%:*}; dir=$W/src/${set#*:}
  for p in "$dir"/*.patch; do
    cmp -s "$p" "$ROOT/patches/ghidra/$order-${p##*/}" \
      || fail "patches/ghidra/$order-${p##*/} is not a copy of ${set#*:}/${p##*/}"
    copied=$((copied + 1))
  done
done
have=0
for p in "$ROOT"/patches/ghidra/*.patch; do have=$((have + 1)); done
[ "$have" -eq "$copied" ] || fail "patches/ghidra/ has $have patches, its sources $copied"
[ -f "$W/src/ghidra/Ghidra/Processors/PowerPC/data/languages/ppc_32_e200_be.slaspec" ] \
  || fail "patches/ghidra/ was not applied to ghidra"

mkdir -p "$W/repo/patches/remill" "$W/cache"
cp -R "$ROOT/build" "$ROOT/components" "$W/repo/"
printf '%s\n' '--- /dev/null' '+++ b/added-by-test' '@@ -0,0 +1 @@' '+patched' > "$W/repo/patches/remill/0001-test.patch"
cp "$MAVERICKS_SOURCE_CACHE"/remill-*.tar.gz "$MAVERICKS_SOURCE_CACHE"/xed-*.tar.gz "$W/cache/"
bad=0000000000000000000000000000000000000000000000000000000000000000
sed "s/^SHA256=.*/SHA256=$bad/" "$ROOT/components/xed/version" > "$W/repo/components/xed/version"
rc=0
MAVERICKS_SOURCE_CACHE="$W/cache" sh "$W/repo/build/fetch-upstreams.sh" "$W/bad" 2> "$W/err" || rc=$?
[ "$rc" -ne 0 ] || fail "a corrupted SHA256 did not make the fetch exit nonzero"
grep -q "not the pinned $bad" "$W/err" || { cat "$W/err" >&2; fail "failed for a reason other than the checksum"; }
[ ! -e "$W/bad/xed" ] || fail "an unverified xed tree was left in place"
[ -f "$W/bad/remill/added-by-test" ] || fail "patches/remill/*.patch was not applied to remill"

mkdir "$W/agree-cache"
for n in remill xed mbuild gflags glog sleigh; do cp "$MAVERICKS_SOURCE_CACHE/$n"-*.tar.gz "$W/agree-cache/"; done
fresh() {
  rm -rf "$W/neg" "$W/neg-out" "$W/alter"
  mkdir -p "$W/neg" "$W/alter"
  cp -R "$ROOT/build" "$ROOT/components" "$ROOT/patches" "$W/neg/"
}
set_pin() { # component key value
  sed "s/^$2=.*/$2=$3/" "$W/neg/components/$1/version" > "$W/alter/pin"
  cp "$W/alter/pin" "$W/neg/components/$1/version"
}
get_pin() { sed -n "s/^$2=//p" "$ROOT/components/$1/version"; }
alter() { # component file sed-script: the component's tarball with that file edited, and pinned
  d=$(get_pin "$1" DIGEST)
  tar -xzf "$MAVERICKS_SOURCE_CACHE/$1-$d.tar.gz" -C "$W/alter"
  sed "$3" "$W/alter/$1-$d/$2" > "$W/alter/edited"
  ! cmp -s "$W/alter/edited" "$W/alter/$1-$d/$2" || fail "the edit of $2 changed nothing"
  cp "$W/alter/edited" "$W/alter/$1-$d/$2"
  tar -czf "$W/agree-cache/$1-$d.tar.gz" -C "$W/alter" "$1-$d"
  sha=$(shasum -a 256 "$W/agree-cache/$1-$d.tar.gz" 2> /dev/null || sha256sum "$W/agree-cache/$1-$d.tar.gz")
  set_pin "$1" SHA256 "${sha%% *}"
}
refused() { # the whole message expected
  rc=0
  MAVERICKS_SOURCE_CACHE="$W/agree-cache" sh "$W/neg/build/fetch-upstreams.sh" "$W/neg-out" 2> "$W/err" || rc=$?
  [ "$rc" -ne 0 ] || fail "not refused: $1"
  grep -qxF "fetch-upstreams: $1" "$W/err" || { cat "$W/err" >&2; fail "expected: $1"; }
  cp "$MAVERICKS_SOURCE_CACHE"/remill-*.tar.gz "$MAVERICKS_SOURCE_CACHE"/sleigh-*.tar.gz "$W/agree-cache/"
}

zero=0000000000000000000000000000000000000000
cml="remill's CMakeLists.txt"
xc="remill's dependencies/xed.cmake"
named=$(sed -n '/FetchContent_Declare(sleigh$/,/)/s/^ *GIT_TAG //p' "$W/src/remill/CMakeLists.txt")
[ -n "$named" ] || fail "this test cannot read the sleigh commit remill names"
sg="sleigh's src/setup-ghidra-source.cmake"

fresh; set_pin sleigh DIGEST $zero
refused "sleigh: we pin $zero, but $cml names $named"
for n in xed mbuild; do
  fresh; set_pin $n REF v0.0.0
  refused "$n: we pin v0.0.0, but $xc names $(get_pin $n REF)"
done
fresh; set_pin ghidra DIGEST $zero
refused "ghidra: we pin $zero, but $sg names $(get_pin ghidra DIGEST)"

fresh; alter remill CMakeLists.txt 's/FetchContent_Declare(sleigh$/FetchContent_Declare(other/'
refused "sleigh: we pin $(get_pin sleigh DIGEST), but no sleigh commit was found in $cml"
for n in xed mbuild; do
  fresh; alter remill dependencies/xed.cmake "s/ExternalProject_Add($n\$/ExternalProject_Add(other/"
  refused "$n: we pin $(get_pin $n REF), but no $n tag was found in $xc"
done
fresh; alter sleigh src/setup-ghidra-source.cmake 's/set(ghidra_head_git_tag /set(other_tag /'
refused "ghidra: we pin $(get_pin ghidra DIGEST), but no ghidra commit was found in $sg"

short=$(printf %s "$named" | cut -c1-6)
fresh; alter remill CMakeLists.txt "s/GIT_TAG $named\$/GIT_TAG $short/"
refused "sleigh: we pin $(get_pin sleigh DIGEST), but $cml names only '$short'"

fresh; set_pin sleigh DIGEST $zero
alter remill CMakeLists.txt 's/^\( *\)GIT_TAG [0-9a-f]*$/\1# GIT_TAG 1111111\
\1#[[ GIT_TAG 2222222\
\1GIT_TAG 3333333 ]]\
& # GIT_TAG 4444444/'
refused "sleigh: we pin $zero, but $cml names $named"

one_line() { # what the call holds
  fresh; set_pin sleigh DIGEST $zero
  alter remill CMakeLists.txt "s/FetchContent_Declare(sleigh\$/FetchContent_Declare(sleigh $1)\\
  FetchContent_Declare(other/"
}
one_line "GIT_TAG 5555555"
refused "sleigh: we pin $zero, but $cml names 5555555"
one_line "URL x"
refused "sleigh: we pin $zero, but no sleigh commit was found in $cml"

echo "PASS: test-fetch-upstreams"
