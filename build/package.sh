#!/bin/sh
# platform: host-agnostic -- shipyard's seams run on Linux, 10.9 or modern macOS
#   usage: sh build/package.sh STAGE LLVM22 UPDATER_APP VERSION OUTDIR
#          Packages STAGE, a build.sh x86_64 stage, as
#          - OUTDIR/remill-VERSION-macos-x86_64.tar.gz, the standalone archive: STAGE with llvm22's
#            libLLVM.dylib at deps/llvm22 and libcxx22's libraries at deps/libcxx22, both out of
#            LLVM22, the prefix fetch-llvm22.sh prints, and their licences;
#          - OUTDIR/remill-VERSION.pkg, derived from that archive: no deps/, and llvm22 and libcxx22
#            required instead, with UPDATER_APP (shipyard's build_updater.sh makes it).
#          The images are the same bytes in both, and must pass check-images.sh; nothing strips them.
#          Prints the archive's path, then the pkg's.
#          The pkg requires llvm22 at the version the build linked, and libcxx22 at the clang22 pin's,
#          whose headers the build compiled against: one release makes both. llvm22's own pkg requires
#          the libcxx22 it needs, so the higher of the two holds.
set -eu
[ "$#" -eq 5 ] || { echo "usage: package.sh STAGE LLVM22 UPDATER_APP VERSION OUTDIR" >&2; exit 2; }
die() { echo "package: $*" >&2; exit 1; }
umask 022
STAGE=$1 LLVM22=$2 APP=$3 V=$4 OUT=$5
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAVERICKS_ROOT="${MAVERICKS_ROOT:-$ROOT}"
export MAVERICKS_ROOT
. "$ROOT/build/msc.sh"
llvm="$(cat "$ROOT/components/llvm22/version")"
[ -x "$STAGE/bin/remill-lift" ] || die "no bin/remill-lift in $STAGE"
cmp -s "$ROOT/components/llvm22/version" "$STAGE/share/remill/llvm22.pin" || die "$STAGE was not built against llvm22 $llvm"
[ -f "$LLVM22/lib/libLLVM.dylib" ] || die "no lib/libLLVM.dylib in $LLVM22"
[ -d "$APP" ] || die "no updater at $APP"
sh "$ROOT/build/check-images.sh" "$STAGE" >&2

w="$(mktemp -d "${TMPDIR:-/tmp}/remill-package.XXXXXX")"
trap 'rm -rf "$w"' EXIT
tree="$w/sa/usr/local/mavergreen/remill"
mkdir -p "$tree" "$OUT"
cp -pR "$STAGE/." "$tree/"
mkdir -p "$tree/deps/llvm22/lib" "$tree/deps/libcxx22/lib"
cp -p "$LLVM22/lib/libLLVM.dylib" "$tree/deps/llvm22/lib/"
# platform: libcxx22's libc++.1.dylib re-exports @loader_path/libc++abi.1.dylib (`llvm-otool -L`).
cp -p "$LLVM22/deps/libcxx22/lib/libc++.1.dylib" "$LLVM22/deps/libcxx22/lib/libc++abi.1.dylib" "$tree/deps/libcxx22/lib/"
for d in llvm22 libcxx22; do
  cp "$ROOT/packaging/licenses/$d"/* "$tree/deps/$d/"
  cp "$ROOT/packaging/licenses/recaulk/LICENSE" "$tree/deps/$d/LICENSE.recaulk"
  cp "$ROOT/packaging/licenses/recaulk/LICENSE.macports-legacy-support" "$tree/deps/$d/"
done
A="$OUT/remill-$V-macos-x86_64.tar.gz"
sh "$SHIPYARD/stage_standalone.sh" "$w/sa" remill "$V" x86_64 "$A" >&2

root="$w/root"
set -- --requires "llvm22>=$llvm" --requires "libcxx22>=$(cat "$ROOT/components/clang22/version")"
sh "$SHIPYARD/stage_pkg_from_archive.sh" --repo "$ROOT" "$@" "$A" "$ROOT/packaging/remill.standalone-bundled" "$root" >&2
sh "$SHIPYARD/stage_product.sh" --stage "$root" --product remill --name "Remill for Mavericks" --version "$V" \
  "$@" --scripts-out "$w/scripts" --updater-app "$APP" >&2
sh "$SHIPYARD/build_component_pkg.sh" --root "$root" --identifier dev.mavergreen.remill --version "$V" \
  --install-location / --scripts "$w/scripts" --out "$w/remill-component.pkg" >&2
P="$OUT/remill-$V.pkg"
sh "$SHIPYARD/set_install_floor.sh" --identifier dev.mavergreen.remill --title "Remill for Mavericks" \
  --component "$w/remill-component.pkg" --out "$P" --require-scripts --host-arch x86_64 >&2
echo "$A"
echo "$P"
