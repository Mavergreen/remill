#!/bin/sh
# platform: host-agnostic -- shipyard's seams run on Linux, 10.9 or modern macOS
#   usage: sh build/package.sh STAGE LLVM22 UPDATER_APP VERSION OUTDIR
#          Packages STAGE, the universal stage merge-slices.sh makes, as
#          - OUTDIR/remill-VERSION-macos-universal.tar.gz, the standalone archive: STAGE with llvm22's
#            libLLVM.dylib at deps/llvm22 and libcxx22's libraries at deps/libcxx22, both out of
#            LLVM22, the prefix fetch-llvm22.sh --arch universal prints, and their licences;
#          - OUTDIR/remill-VERSION.pkg, derived from that archive: no deps/, and llvm22 and libcxx22
#            required instead, with UPDATER_APP (shipyard's build_updater.sh makes it).
#          The images are the same bytes in both, and must pass check-images.sh; nothing strips them.
#          Prints the archive's path, then the pkg's.
#          Every Mach-O image packaged must have an x86_64 and an arm64 slice. On an x86_64 Mac the pkg keeps only
#          x86_64 of the programs in bin/ (mavergreen's slimming); a build links lib/, which keeps both.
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
cp -R "$LLVM22/LICENSE.TXT" "$LLVM22/NOTICE" "$LLVM22/licenses" "$tree/deps/llvm22/"
cp "$ROOT/packaging/licenses/libcxx22/"* "$tree/deps/libcxx22/"
cp "$ROOT/packaging/licenses/recaulk/LICENSE" "$tree/deps/libcxx22/LICENSE.recaulk"
cp "$ROOT/packaging/licenses/recaulk/LICENSE.macports-legacy-support" "$tree/deps/libcxx22/"
CL="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || die "no clang22"
for f in "$tree/bin/remill-lift" "$tree"/lib/*.a "$tree"/deps/*/lib/*.dylib "$APP"/Contents/MacOS/*; do
  "$CL/bin/llvm-lipo" "$f" -verify_arch x86_64 arm64 || die "${f#"$tree/"} has not both an x86_64 and an arm64 slice"
done
A="$OUT/remill-$V-macos-universal.tar.gz"
sh "$SHIPYARD/stage_standalone.sh" "$w/sa" remill "$V" universal "$A" >&2

root="$w/root"
set -- --requires "llvm22>=$llvm" --requires "libcxx22>=$(cat "$ROOT/components/clang22/version")"
sh "$SHIPYARD/stage_pkg_from_archive.sh" --repo "$ROOT" "$@" "$A" "$ROOT/packaging/remill.standalone-bundled" "$root" >&2
sh "$SHIPYARD/stage_product.sh" --stage "$root" --product remill --name "Remill for Mavericks" --version "$V" \
  "$@" --slim-host 'bin/*' --scripts-out "$w/scripts" --updater-app "$APP" >&2
sh "$SHIPYARD/build_component_pkg.sh" --root "$root" --identifier dev.mavergreen.remill --version "$V" \
  --install-location / --scripts "$w/scripts" --out "$w/remill-component.pkg" >&2
P="$OUT/remill-$V.pkg"
sh "$SHIPYARD/set_install_floor.sh" --identifier dev.mavergreen.remill --title "Remill for Mavericks" \
  --component "$w/remill-component.pkg" --out "$P" --require-scripts --host-arch x86_64,arm64 >&2
echo "$A"
echo "$P"
