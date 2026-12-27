#!/bin/sh
# platform: host-agnostic -- shipyard's build_updater.sh builds it on Linux, 10.9 or modern macOS
#   usage: sh build/updater.sh VERSION OUTDIR
#          Builds remill's Sparkle updater, universal, for the pkg of VERSION into OUTDIR, for package.sh, and
#          prints its path.
set -eu
[ "$#" -eq 2 ] || { echo "usage: updater.sh VERSION OUTDIR" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/msc.sh"
sh "$SHIPYARD/build_updater.sh" --product remill --display-name "Remill for Mavericks" \
  --confirm-title "Remill for Mavericks updated" --confirm-body "The next lift uses the new Remill." \
  --pubkey "$ROOT/updater/ed25519_key.pub" --version "$1" --clang22-pin "$ROOT/components/clang22" \
  --arch x86_64 --arch arm64 --generic-icon --out-dir "$2"
