# platform: host-agnostic
#   usage: . tests/lib/dist.sh; remill_dist [build]
#          Sourced by tests that define ROOT and fail(). Sets VER, ARCHIVE and PKG to the artifacts in
#          REMILL_DIST, by default $MAVERICKS_BUILD_ROOT/remill-dist, and exports DIST. With `build` and
#          REMILL_DIST unset, first makes that directory afresh, unsigned, as a release build would: from
#          the stage REMILL_STAGE names (default: the one test-darwin-slices.sh leaves), the updater, both
#          artifacts, a stand-in feed and notes, and SHA256SUMS. That stage must be universal, which no Mac OS X
#          10.9 can make: clang22 there compiles no arm64. Exits 77 with nothing to use.
remill_dist() {
  _tmp="${TMPDIR:-/tmp}"
  MB="${MAVERICKS_BUILD_ROOT:-${_tmp%/}/mm-build}"
  DIST="${REMILL_DIST:-$MB/remill-dist}"
  export DIST
  . "$ROOT/build/msc.sh"
  if [ "${1:-}" = build ] && [ -z "${REMILL_DIST:-}" ]; then
    _s="${REMILL_STAGE:-$MB/remill-darwin-x86_64/remill}"
    [ -x "$_s/bin/remill-lift" ] || { echo "SKIP: no remill in $_s; tests/test-darwin-slices.sh builds it"; exit 77; }
    _cl="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || fail "no clang22"
    "$_cl/bin/llvm-lipo" "$_s/bin/remill-lift" -verify_arch x86_64 arm64 \
      || { echo "SKIP: the remill in $_s has not both slices; build/merge-slices.sh makes one that has"; exit 77; }
    _d="$DIST.new" # renamed when complete, so a test beside this one never reads half of it
    rm -rf "$_d" "$DIST.updater"
    mkdir -p "$_d"
    MAVERICKS_ROOT="$ROOT"
    export MAVERICKS_ROOT
    VER="$(cd "$ROOT" && sh "$SHIPYARD/release-version.sh" --product remill --mode local)" || fail "no release version"
    _l="$(sh "$ROOT/build/fetch-llvm22.sh" --arch universal)" || fail "no llvm22"
    _a="$(sh "$ROOT/build/updater.sh" "$VER" "$DIST.updater")" || fail "the updater did not build"
    sh "$ROOT/build/package.sh" "$_s" "$_l" "$_a" "$VER" "$_d" || fail "package.sh exited nonzero"
    LIPO="$_cl/bin/llvm-lipo" OTOOL="$_cl/bin/llvm-otool" NM="$_cl/bin/llvm-nm" \
      sh "$SHIPYARD/stand-in-feeds.sh" "$_d" "$VER" || fail "no stand-in feed"
    (cd "$_d" && shasum -a 256 remill-*.pkg remill-*.tar.gz remill.xml > SHA256SUMS) || fail "no SHA256SUMS"
    rm -rf "$DIST"
    mv "$_d" "$DIST"
  fi
  PKG="$(ls "$DIST"/remill-*.pkg 2> /dev/null)" && ARCHIVE="$(ls "$DIST"/remill-*-macos-universal.tar.gz 2> /dev/null)" \
    || { echo "SKIP: no pkg and archive in $DIST; tests/test-pkg.sh makes them"; exit 77; }
  VER="${PKG##*/remill-}"
  VER="${VER%.pkg}"
}
