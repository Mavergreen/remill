#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-stage-deps.sh
#          Checks, on a made-up stage, that build/stage-deps.sh ends every exported CMake target file's
#          policy range at 4.3, and that it stops, naming the file, when one has no such line or has it
#          in another form, or a package exports none.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-stage-deps.XXXXXX")"
trap 'rm -rf "$T"' EXIT

fixture() {
  rm -rf "$T/src" "$T/deps" "$T/stage"
  mkdir -p "$T/src/remill/lib" "$T/deps/lib/cmake/XED" "$T/stage/lib/cmake/remill" "$T/deps/include/xed"
  echo 'load("x86.sla");' > "$T/src/remill/lib/a.cpp"
  specs="$T/deps/share/sleigh/specfiles/Ghidra/Processors/x86"
  mkdir -p "$specs"
  : > "$specs/x86.sla"
  : > "$T/deps/lib/libxed.a"
  echo '# by hand' > "$T/deps/lib/cmake/XED/XEDConfig.cmake"
  for d in gflags glog sleigh; do
    mkdir -p "$T/deps/lib/cmake/$d" "$T/deps/include/$d"
    policy '2.8.3...4.0' > "$T/deps/lib/cmake/$d/$d-targets.cmake"
  done
  policy '3.0.0...4.0' > "$T/stage/lib/cmake/remill/remillTargets.cmake"
  for f in remill/LICENSE xed/LICENSE gflags/COPYING.txt glog/COPYING sleigh/LICENSE ghidra/LICENSE ghidra/NOTICE; do
    mkdir -p "$T/src/${f%/*}"
    : > "$T/src/$f"
  done
}
policy() { printf 'cmake_policy(PUSH)\ncmake_policy(VERSION %s)\ncmake_policy(POP)\n' "$1"; }
stage() { rc=0; sh "$ROOT/build/stage-deps.sh" "$T/src" "$T/deps" "$T/stage" > "$T/out" 2>&1 || rc=$?; }
refuses() {  # FILE-OR-DIRECTORY WHY
  stage
  [ "$rc" -ne 0 ] || fail "stage-deps.sh accepts $2"
  grep -qF "$1" "$T/out" || { cat "$T/out" >&2; fail "stage-deps.sh does not name $1 for $2"; }
}

fixture
stage
[ "$rc" -eq 0 ] || { cat "$T/out" >&2; fail "stage-deps.sh exited $rc on a good stage"; }
[ "$(cat "$T"/stage/lib/cmake/*/*argets.cmake | grep -c '^cmake_policy(VERSION [0-9.]*\.\.\.4\.3)$')" -eq 4 ] \
  || fail "not every target file's policy range ends at 4.3"
[ ! -e "$T/stage/config" ] && [ ! -e "$T/stage/configs" ] || fail "stage-deps.sh leaves its work files"

for form in '2.8.3' '2.8.3...4.0 EXTRA' '2.8.3...<4.0'; do
  fixture
  policy "$form" > "$T/deps/lib/cmake/glog/glog-targets.cmake"
  refuses lib/cmake/glog/glog-targets.cmake "cmake_policy(VERSION $form)"
done
fixture
echo 'cmake_policy(PUSH)' > "$T/stage/lib/cmake/remill/remillTargets.cmake"
refuses lib/cmake/remill/remillTargets.cmake "a target file without the line"
fixture
rm "$T/deps/lib/cmake/sleigh/sleigh-targets.cmake"
refuses lib/cmake/sleigh "a package with no target file"
echo "PASS: test-stage-deps"
