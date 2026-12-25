#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-darwin-env.sh
#          Checks that the first CMake build/darwin-env.sh runs, msc.sh's probe for shipyard, is told to
#          use Ninja: a host with ninja and no make has nothing else. A stub stands in for
#          shipyard-cmake, and records what it is told.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-darwin-env.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
printf '#!/bin/sh\necho "${CMAKE_GENERATOR:-none}" >> "%s"\nexit 1\n' "$T/generator" > "$T/bin/shipyard-cmake"
chmod +x "$T/bin/shipyard-cmake"
rc=0
env -u SHIPYARD_SCRIPTS -u CMAKE_GENERATOR PATH="$T/bin:$PATH" ROOT="$ROOT" sh -c \
  'die() { exit 1; }; arch=x86_64; . "$ROOT/build/darwin-env.sh"' > "$T/out" 2>&1 || rc=$?
[ "$rc" -ne 0 ] && [ -s "$T/generator" ] || { cat "$T/out" >&2; fail "darwin-env.sh did not run the probe"; }
[ "$(sed -n 1p "$T/generator")" = Ninja ] || fail "the probe is told the generator '$(sed -n 1p "$T/generator")', not Ninja"
echo "PASS: test-darwin-env"
