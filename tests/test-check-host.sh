#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-check-host.sh
#          Checks that build/build.sh names at once, before any work, everything a host lacks, and that
#          build/check-host.sh accepts a host with just what it lists, a Mac OS X 10.9 without the
#          Command Line Tools too, and names each tool that is missing alone. `uname` and `sw_vers` are
#          stubs, so every host tests both systems, and so are the tools.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-check-host.XXXXXX")"
trap 'rm -rf "$T"' EXIT
both="shipyard-cmake ninja awk cmp curl find getconf grep gzip patch sed shasum tar"
linux="$both xz cmake cc c++"

stub() { for c in "$@"; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; chmod +x "$T/bin/$c"; done; }
host() {  # OS CPU TOOL...: a PATH of these and what the scripts run before the check
  rm -rf "$T/bin"
  mkdir "$T/bin"
  for c in sh dirname; do ln -s "$(command -v "$c")" "$T/bin/$c"; done
  printf '#!/bin/sh\ncase "$1" in -s) echo %s ;; -m) echo %s ;; esac\n' "$1" "$2" > "$T/bin/uname"
  printf '#!/bin/sh\necho 10.9.5\n' > "$T/bin/sw_vers"
  chmod +x "$T/bin/uname" "$T/bin/sw_vers"
  shift 2
  stub "$@"
}
run() {  # [NAME=VALUE...] SCRIPT [ARG...]
  rc=0
  env -u CC -u CXX -u JOBS -u PYTHON3 -u SLEIGH_EXECUTABLE PATH="$T/bin" MAVERICKS_BUILD_ROOT="$T/refused" "$@" \
    > "$T/out" 2>&1 || rc=$?
}
names() {  # TOOL...: these, one a line, and nothing else
  [ "$rc" -eq 1 ] && [ ! -e "$T/refused" ] || { cat "$T/out" >&2; fail "it exited $rc, or started work, without $*"; }
  for n in "$@"; do echo "$n"; done | sort > "$T/want"
  sed -n 's/^  \([^ ]*\).*/\1/p' "$T/out" | sed 's/^PYTHON3=.*/PYTHON3/' | sort > "$T/got"
  diff "$T/want" "$T/got" >&2 || { cat "$T/out" >&2; fail "it does not name just $*"; }
}

host Linux x86_64
run "$T/bin/sh" "$ROOT/build/build.sh" --arch x86_64 "$T/refused/stage"
# shellcheck disable=SC2086
names $linux PYTHON3

check="$ROOT/build/check-host.sh"
stub python3
run SLEIGH_EXECUTABLE=/named JOBS=1 "$T/bin/sh" "$check"
# shellcheck disable=SC2086
names $(echo " $linux " | sed 's/ cc c++ //; s/ getconf / /')

for os in Linux Darwin; do
  [ "$os" = Linux ] && tools=$linux || tools=$both
  # shellcheck disable=SC2086
  host "$os" x86_64 $tools python3
  run PYTHON3=python3 "$T/bin/sh" "$check"
  [ "$rc" -eq 0 ] || { cat "$T/out" >&2; fail "it refuses an x86_64 $os host that has everything"; }
  for t in $tools; do
    rm "$T/bin/$t"
    run PYTHON3=python3 "$T/bin/sh" "$check"
    names "$t"
    stub "$t"
  done
done

refusal="a Linux host with a riscv64 CPU is not supported"
# shellcheck disable=SC2086
host Linux riscv64 $linux python3
run "$T/bin/sh" "$check"
[ "$rc" -eq 1 ] && grep -q "^  $refusal" "$T/out" || { cat "$T/out" >&2; fail "it does not say '$refusal'"; }
echo "PASS: test-check-host"
