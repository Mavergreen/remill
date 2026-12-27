#!/bin/sh
# platform: host-agnostic -- for x86_64 Linux: docker, or podman where there is no docker
#   usage: sh build/build-linux-container.sh WORK
#          Runs `build/build.sh --arch linux-x86_64` in the ubuntu 22.04 of build/linux/, and prints where
#          under WORK its stage is. The container has this checkout read-only at /src, this host's shipyard,
#          read-only at its own path, and WORK at /work, where everything it fetches and builds goes.
#          JOBS bounds parallelism (default: every CPU).
set -eu
[ "$#" -eq 1 ] || { echo "usage: build-linux-container.sh WORK" >&2; exit 2; }
die() { echo "build-linux-container: $*" >&2; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/msc.sh"
SP="$(cd "$SHIPYARD/../../../.." && pwd -P)" # SHIPYARD is <prefix>/share/cmake/MavericksShipyard/scripts
[ -x "$SP/bin/shipyard-cmake" ] || die "no shipyard-cmake in $SP/bin"
mkdir -p "$1/home" "$1/tmp"
W="$(cd "$1" && pwd)"
if command -v docker > /dev/null 2>&1; then engine=docker; else engine=podman; fi
"$engine" build -q -t remill-linux-build --build-arg "BASE_IMAGE=$(cat "$ROOT/build/linux/base-image")" "$ROOT/build/linux" >&2
"$engine" run --rm -v "$ROOT:/src:ro" -v "$SP:$SP:ro" -v "$W:/work" -w /src \
  -e "SHIPYARD_SCRIPTS=$SP/share/cmake/MavericksShipyard/scripts" \
  -e "PATH=$SP/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  -e HOME=/work/home -e TMPDIR=/work/tmp -e MAVERICKS_BUILD_ROOT=/work/mm-build \
  -e MAVERICKS_SOURCE_CACHE=/work/sources ${JOBS:+-e "JOBS=$JOBS"} \
  remill-linux-build sh build/build.sh --arch linux-x86_64 /work/stage/remill >&2
echo "$W/stage/remill"
