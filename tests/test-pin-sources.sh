#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-pin-sources.sh
#          build/pin-sources.sh gives a source's SHA256 only for a tarball whose tree equals the pinned
#          commit's git archive; fill answers only for pins that moved and are stale, and for those a
#          moved remill or sleigh names, or fails when it cannot work one out; apply writes nothing it
#          should not; and a release tag that moved to another commit, or does not name DIGEST, is
#          refused. A file:// codeload tree and scratch git upstreams
#          stand in for GitHub. Exits 77 with no git that runs, or one that cannot fetch a commit by id.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
git --version > /dev/null 2>&1 || { echo "SKIP: no git that runs"; exit 77; }
. "$ROOT/build/msc.sh"
fail() { echo "FAIL: $*" >&2; exit 1; }
[ -f "$ROOT/build/pin-sources.sh" ] || fail "build/pin-sources.sh does not exist"
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-pin-test.XXXXXX")"
# platform: Mac OS X 10.9's bash 3.2 can leave a `set -u` death with status 0 once an EXIT trap succeeds.
passed=
trap 'rc=$?; rm -rf "$T"; [ "$rc" -ne 0 ] || [ -n "$passed" ] || rc=1; exit $rc' EXIT

mkdir -p "$T/repo/build"
cp "$ROOT/build/pin-sources.sh" "$ROOT/build/msc.sh" "$ROOT/build/parent-pins.sh" "$T/repo/build/"
u() { d=$1; shift; git -C "$T/up/o/$d.git" -c user.name=t -c user.email=t@t "$@"; }
g() { git -C "$T/repo" -c user.name=t -c user.email=t@t "$@"; }
sha_of() { s="$(shasum -a 256 "$1" 2> /dev/null || sha256sum "$1")"; echo "${s%% *}"; }
name_sleigh= name_xed=v1.0.0 name_mbuild=v1.0.0 name_ghidra=
commit() {  # NAME CONTENT; a remill or sleigh names the children the name_* variables hold
  up="$T/up/o/$1.git"
  echo "$2" > "$up/a.c"
  case "$1" in
    remill)
      mkdir -p "$up/dependencies"
      printf 'FetchContent_Declare(sleigh\n  GIT_TAG %s\n)\n' "$name_sleigh" > "$up/CMakeLists.txt"
      printf 'ExternalProject_Add(mbuild\n  GIT_TAG\n    "%s"\n)\nExternalProject_Add(xed\n  GIT_TAG\n    "%s"\n)\n' \
        "$name_mbuild" "$name_xed" > "$up/dependencies/xed.cmake" ;;
    sleigh)
      mkdir -p "$up/src"
      printf '  set(ghidra_head_git_tag "%s")\n' "$name_ghidra" > "$up/src/setup-ghidra-source.cmake" ;;
  esac
  u "$1" add -A; u "$1" commit -q -m "$2"
  c="$(u "$1" rev-parse HEAD)"
  mkdir -p "$T/cl/o/$1/tar.gz"
  u "$1" archive --format=tar.gz --prefix="$1-$c/" -o "$T/cl/o/$1/tar.gz/$c" "$c"
}
pinfile() {
  mkdir -p "$T/repo/components/$1"
  printf 'REPO=https://github.com/o/%s.git\nREF=%s\nDIGEST=%s\nSHA256=%s\n' "$1" "$2" "$3" "$4" \
    > "$T/repo/components/$1/version"
}
export MAVERICKS_CODELOAD="file://$T/cl" REMILL_PIN_GIT_BASE="file://$T/up/"
P="$T/repo/build/pin-sources.sh"

for n in ghidra sleigh xed mbuild gflags glog remill googletest; do
  mkdir -p "$T/up/o/$n.git"
  u "$n" init -q; u "$n" config uploadpack.allowAnySHA1InWant true
  u "$n" config uploadpack.allowFilter true
  commit "$n" one
  eval "one_$n=\$c"
  case "$n" in ghidra) name_ghidra=$c ;; sleigh) name_sleigh="$(echo "$c" | cut -c1-7)" ;; esac
  case "$n" in gflags) ref=main ;; ghidra|sleigh) ref=master ;; *) ref=v1.0.0 ;; esac
  case "$n" in xed) u "$n" tag -a -m v1 v1.0.0 ;; gflags|ghidra|sleigh) ;; *) u "$n" tag v1.0.0 ;; esac
  pinfile "$n" "$ref" "$c" "$(sha_of "$T/cl/o/$n/tar.gz/$c")"
done
git init -q "$T/probe"
git -C "$T/probe" fetch -q --depth 1 "file://$T/up/o/remill.git" "$one_remill" 2> /dev/null \
  || { echo "SKIP: this git cannot fetch a commit by its id (Apple git 1.9.5 cannot)"; passed=1; exit 77; }
g init -q; g add -A; g commit -q -m base; g branch -q base

out="$(sh "$P" fill base)" && [ -z "$out" ] || fail "fill must succeed and print nothing when no pin moved"

commit xed two; xed2=$c; xedsha="$(sha_of "$T/cl/o/xed/tar.gz/$c")"
u xed tag -a -m v2 v1.0.1
commit gflags two; gf2=$c; gfsha="$(sha_of "$T/cl/o/gflags/tar.gz/$c")"
pinfile xed v1.0.1 "$xed2" "$(sha_of "$T/cl/o/xed/tar.gz/$one_xed")"
pinfile gflags main "$gf2" "$(sha_of "$T/cl/o/gflags/tar.gz/$one_gflags")"
g commit -q -am bump
[ "$(sh "$P" values xed)" = "$xedsha" ] || fail "values must print the tarball's sha256"
got="$(sh "$P" fill base)" || fail "fill exited nonzero for a tag bump and a branch bump"
[ "$got" = "xed v1.0.1 $xed2 $xedsha
gflags main $gf2 $gfsha" ] || fail "fill printed '$got'"
before="$(grep -v '^SHA256=' "$T/repo/components/xed/version")"
[ "$(sh "$P" apply xed v1.0.1 "$xed2" "$xedsha")" = changed ] || fail "apply does not say it changed the pin"
[ "$(sh "$P" apply xed v1.0.1 "$xed2" "$xedsha")" = unchanged ] || fail "apply says it changed a current pin"
[ "$(grep -v '^SHA256=' "$T/repo/components/xed/version")" = "$before" ] || fail "apply changed another line"
grep -qx "SHA256=$xedsha" "$T/repo/components/xed/version" || fail "apply did not write SHA256"
sh "$P" apply gflags main "$gf2" "$gfsha" > /dev/null
g commit -q -am pin
out="$(sh "$P" fill base)" && [ -z "$out" ] || fail "fill must print nothing once every SHA256 is current"
ones=1111111111111111111111111111111111111111
unapplied() {  # WHY ARG...: refused, with nothing written, not even the good pin before it
  why=$1; shift
  if sh "$P" apply xed v1.0.1 "$xed2" "$(printf %064d 0)" "$@" > /dev/null 2>&1; then fail "apply must refuse $why"; fi
  git -C "$T/repo" diff --quiet || fail "apply wrote something before refusing $why"
}
unapplied "what is not a SHA-256" mbuild v1.0.0 "$one_mbuild" nothex
unapplied "what is not a commit" mbuild v1.0.0 1234567 "$xedsha"
unapplied "what is not a release tag" mbuild 'v1;x' "$one_mbuild" "$xedsha"
unapplied "another branch" sleigh other "$ones" "$xedsha"
unapplied "a new commit for a source Renovate moves" gflags main "$ones" "$xedsha"
unapplied "a new tag for a source Renovate moves" glog v1.0.9 "$one_glog" "$xedsha"
unapplied "an unknown source" nosuch v1.0.0 "$ones" "$xedsha"
unapplied "an incomplete pin" mbuild v1.0.0 "$one_mbuild"
unapplied "a source given twice" xed v1.0.1 "$xed2" "$xedsha"
if sh "$P" values nosuch > /dev/null 2>&1; then fail "values must refuse an unknown source"; fi

commit glog moved
pinfile glog v1.0.0 "$c" "$(sha_of "$T/cl/o/glog/tar.gz/$one_glog")"
g commit -q -am moved
if sh "$P" fill base > "$T/out" 2> "$T/err"; then fail "fill must refuse a release tag that moved"; fi
[ ! -s "$T/out" ] || fail "a refused fill must print nothing"
grep -q 'v1.0.0 moved' "$T/err" || { cat "$T/err" >&2; fail "refused for another reason than the moved tag"; }
g reset -q --hard HEAD~1

disagrees() { # name ref digest expected-message
  pinfile "$1" "$2" "$3" "$(sha_of "$T/cl/o/$1/tar.gz/$3" 2> /dev/null || echo 0)"
  g commit -q -am disagree
  if out="$(sh "$P" values "$1" 2> "$T/err")"; then fail "values accepted $1 REF $2 with DIGEST $3"; fi
  [ -z "$out" ] || fail "a refused values must print nothing"
  grep -qF "$4" "$T/err" || { cat "$T/err" >&2; fail "expected: $4"; }
  if out="$(sh "$P" fill HEAD~1 2> /dev/null)"; then fail "fill accepted $1 REF $2 with DIGEST $3"; fi
  [ -z "$out" ] || fail "a refused fill must print nothing"
  g reset -q --hard HEAD~1
}
commit mbuild two; u mbuild tag v1.0.1
disagrees mbuild v1.0.1 "$one_mbuild" "tag v1.0.1 names $c, but DIGEST is $one_mbuild"
commit remill two; u remill tag -a -m v2 v1.0.1
disagrees remill v1.0.1 "$one_remill" "tag v1.0.1 names $c, but DIGEST is $one_remill"
disagrees glog v9.9.9 "$one_glog" "has no tag v9.9.9"
# platform: an annotated tag's own id is not its commit.
object="$(u xed rev-parse v1.0.1)"
[ "$object" != "$xed2" ] || fail "the scratch tag v1.0.1 is not annotated"
disagrees xed v1.0.1 "$object" "tag v1.0.1 names $xed2, but DIGEST is $object"

pin_of() { sed -n "s/^$2=//p" "$T/repo/components/$1/version"; }
line() { echo "$1 $2 $3 $(sha_of "$T/cl/o/$1/tar.gz/$3")"; }
bump() {  # TAG: a remill release of that tag, and the PR Renovate makes of it: REF and DIGEST move alone
  commit remill "$1"; u remill tag "$1"; remill_c=$c
  pinfile remill "$1" "$c" "$(pin_of remill SHA256)"
  g commit -q -am "remill $1"
}
cannot() {  # MESSAGE
  if sh "$P" fill HEAD~1 > "$T/out" 2> "$T/err"; then fail "fill passed a remill bump, not saying: $1"; fi
  [ ! -s "$T/out" ] || fail "a refused fill must print nothing"
  grep -qF "$1" "$T/err" || { cat "$T/err" >&2; fail "expected: $1"; }
  g reset -q --hard HEAD~1
}
name_xed=v1.0.1
bump v1.1.0
got="$(sh "$P" fill HEAD~1)" || fail "fill exited nonzero for a remill that names what we pin"
[ "$got" = "$(line remill v1.1.0 "$remill_c")" ] || fail "fill printed '$got' for a remill that names what we pin"
g reset -q --hard HEAD~1

commit ghidra three; ghidra3=$c; name_ghidra=$c
commit sleigh three; sleigh3=$c; name_sleigh="$(echo "$c" | cut -c1-7)"
commit mbuild three; mbuild3=$c; u mbuild tag v1.2.0; name_mbuild=v1.2.0
commit xed three; xed3=$c; u xed tag -a -m v v1.2.0; name_xed=v1.2.0
bump v1.2.0
got="$(sh "$P" fill HEAD~1)" || fail "fill exited nonzero for a remill bump"
want="$(line remill v1.2.0 "$remill_c")
$(line xed v1.2.0 "$xed3")
$(line mbuild v1.2.0 "$mbuild3")
$(line sleigh master "$sleigh3")
$(line ghidra master "$ghidra3")"
[ "$got" = "$want" ] || fail "for a remill bump fill printed
$got
not
$want"
# shellcheck disable=SC2086
[ "$(sh "$P" apply $got)" = changed ] || fail "apply does not say it changed what a remill bump moves"
g commit -q -am pins
out="$(sh "$P" fill HEAD~2)" && [ -z "$out" ] || fail "fill is not done after its own answer is applied: $out"
pinfile mbuild v1.0.0 "$one_mbuild" "$(sha_of "$T/cl/o/mbuild/tar.gz/$one_mbuild")"
g commit -q -am back
[ "$(sh "$P" fill HEAD~3)" = "$(line mbuild v1.2.0 "$mbuild3")" ] || fail "fill passes a pin the moved remill does not name"
g reset -q --hard HEAD~3

name_mbuild=v9.9.9
bump v1.3.0
cannot "mbuild: remill's dependencies/xed.cmake names v9.9.9, but"
name_mbuild=
bump v1.3.1
cannot "mbuild: no tag was found in remill's dependencies/xed.cmake"
name_mbuild=main
bump v1.3.2
cannot "mbuild: remill's dependencies/xed.cmake names main, not a release tag"
name_mbuild=v1.2.0 name_sleigh=abcdef0
bump v1.3.3
cannot "sleigh: remill's CMakeLists.txt names abcdef0, which is no one commit of"
name_sleigh="$(echo "$sleigh3" | cut -c1-6)"
bump v1.3.4
cannot "sleigh: no commit was found in remill's CMakeLists.txt"
name_sleigh=main
bump v1.3.5
cannot "sleigh: no commit was found in remill's CMakeLists.txt"
name_ghidra=
commit sleigh four; name_sleigh=$c
bump v1.3.6
cannot "ghidra: no commit was found in sleigh's src/setup-ghidra-source.cmake"

mkdir "$T/evil"
tar -xzf "$T/cl/o/xed/tar.gz/$xed2" -C "$T/evil"
echo evil >> "$T/evil/xed-$xed2/a.c"
tar -czf "$T/cl/o/xed/tar.gz/$xed2" -C "$T/evil" "xed-$xed2"
if out="$(sh "$P" values xed 2> "$T/err")"; then fail "values must refuse a tarball that differs from the commit"; fi
[ -z "$out" ] || fail "a refused values must print nothing"
grep -q 'not the tree of' "$T/err" || { cat "$T/err" >&2; fail "refused for another reason than the tree"; }
rm -rf "$T/up/o/xed.git"
if sh "$P" values xed > /dev/null 2>&1; then fail "values must fail when the commit cannot be fetched"; fi

passed=1
echo "PASS: test-pin-sources"
