#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-remill-build.sh [x86_64|arm64|linux-x86_64]
#          Default: x86_64 on every host; lib/arch.sh says which hosts skip which arch. A host that
#          cannot run the arch builds and checks what needs no run, then exits 77.
#          Builds XED, gflags, glog and sleigh, then remill against LLVM_PREFIX (an installed LLVM 22
#          with every target; for a Mac arch, by default the llvm22 build/fetch-llvm22.sh prints), and checks
#          what it installs. Then runs test-llvm-versions-agree.sh
#          against that build. JOBS (default 2) bounds the builds' parallelism.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"
if [ -z "${LLVM_PREFIX:-}" ] && [ "$arch" != linux-x86_64 ]; then
  LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")" || fail "no llvm22 for $arch"
fi
[ -f "${LLVM_PREFIX:-}/lib/cmake/llvm/LLVMConfig.cmake" ] || fail "LLVM_PREFIX must name an installed LLVM 22 with every target"

tmp="${TMPDIR:-/tmp}"
W="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}/remill-build-$arch"
MAVERICKS_SOURCE_CACHE="${MAVERICKS_SOURCE_CACHE:-${TMPDIR:-/tmp}/mavergreen-remill-sources}"
JOBS="${JOBS:-2}"
export MAVERICKS_SOURCE_CACHE JOBS LLVM_PREFIX
rm -rf "$W/deps" "$W/deps.build" "$W/stage" "$W/stage.build" "$W/bad" "$W/probe"
mkdir -p "$W/probe/bin"

rc=0
sh "$ROOT/build/build-remill.sh" --arch sparc "$W/src" "$W/deps" "$W/bad" > /dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "an unknown arch exited $rc, not 2"

sh "$ROOT/build/fetch-upstreams.sh" "$W/src" || fail "fetch-upstreams.sh exited nonzero"
sh "$ROOT/build/build-deps.sh" --arch "$arch" "$W/src" "$W/deps" || fail "build-deps.sh exited nonzero"
sh "$ROOT/build/build-sleigh.sh" --arch "$arch" "$W/src" "$W/deps" || fail "build-sleigh.sh exited nonzero"

# platform: stock 10.9 has no git: /usr/bin/git there is a stub that needs the Command Line Tools.
cat > "$W/probe/bin/git" <<EOF
#!/bin/sh
echo "\$*" >> "$W/probe/git-was-run"
exit 1
EOF
chmod +x "$W/probe/bin/git"

mkdir -p "$W/stage/share/remill" "$W/bad"
: > "$W/stage/share/remill/stale"
: > "$W/bad/precious"
rc=0
sh "$ROOT/build/build-remill.sh" --arch "$arch" "$W/src" "$W/deps" "$W/bad" > "$W/probe/bad.out" 2>&1 || rc=$?
[ "$rc" -eq 1 ] && grep -q 'nor an earlier remill stage' "$W/probe/bad.out" && [ -e "$W/bad/precious" ] \
  || { cat "$W/probe/bad.out" >&2; fail "build-remill.sh did not refuse a STAGE that is not its own"; }

rc=0
CLANG22=/nonexistent sh "$ROOT/build/build-remill.sh" --arch "$arch" "$W/src" "$W/deps" "$W/stage" \
  > "$W/probe/early.out" 2>&1 || rc=$?
[ "$rc" -eq 1 ] && grep -q 'CLANG22=/nonexistent' "$W/probe/early.out" && [ -e "$W/stage/share/remill/stale" ] \
  || { cat "$W/probe/early.out" >&2; fail "build-remill.sh deleted STAGE before checking CLANG22"; }

PATH="$W/probe/bin:$PATH" sh "$ROOT/build/build-remill.sh" --arch "$arch" "$W/src" "$W/deps" "$W/stage" \
  || fail "build-remill.sh exited nonzero"
[ ! -e "$W/probe/git-was-run" ] || { cat "$W/probe/git-was-run" >&2; fail "the build ran git"; }

[ ! -e "$W/stage/share/remill/stale" ] || fail "build-remill.sh kept an earlier stage's files"

S="$W/stage"
. "$ROOT/tests/lib/sibling-products.sh"
sibling_products "$S" "$LLVM_PREFIX"
ref="$(sed -n 's/^REF=//p' "$ROOT/components/remill/version")"
LC_ALL=C grep -qaF "$ref" "$S/lib/libremill_version.a" || fail "libremill_version.a does not hold remill's version, $ref"
if [ "$runs" = yes ]; then
  "$S/bin/remill-lift" --version > "$W/probe/version.out" 2>&1 \
    || { cat "$W/probe/version.out" >&2; fail "remill-lift --version exited nonzero"; }
  [ "$(cat "$W/probe/version.out")" = "remill-lift version $ref" ] \
    || { cat "$W/probe/version.out" >&2; fail "remill-lift --version does not say just $ref"; }
fi
for d in include/remill lib/cmake/remill; do
  [ -d "$S/$d" ] || fail "missing $d/"
done
[ -f "$S/lib/cmake/remill/remillConfig.cmake" ] || fail "missing lib/cmake/remill/remillConfig.cmake"
ls "$S"/lib/libremill*.a > /dev/null 2>&1 || fail "no lib/libremill*.a"
for f in "$S"/bin/*; do
  case "${f##*/}" in remill-lift|remill-lift-[0-9]*) ;; *) fail "unexpected bin/${f##*/}" ;; esac
done
! LC_ALL=C grep -rlaF -e "$W" -e "$(cd "$W" && pwd -P)" -e /Users/ "$S" >&2 || fail "those installed files name a build path"

major="$(sed -n 's/^set(LLVM_VERSION_MAJOR \([0-9]*\))$/\1/p' "$LLVM_PREFIX/lib/cmake/llvm/LLVMConfig.cmake")"
sem="$S/share/remill/$major/semantics"
# platform: upstream builds no sparc64.bc: `grep subdirectory lib/Arch/SPARC64/CMakeLists.txt` finds
#           nothing, and adding Runtime/ there stops at "No rule to make target
#           .../SPARC32/Semantics/FLAGS.cpp".
for a in x86 amd64_avx amd64_avx512 aarch64 sparc32 sparc32_sleigh; do
  [ -f "$sem/$a.bc" ] || fail "missing semantics $a.bc"
done
. "$ROOT/build/msc.sh"
CL="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || fail "no clang22"
for f in "$sem"/*.bc; do
  "$CL/bin/clang" -c -emit-llvm -Xclang -disable-llvm-passes -Wno-override-module -x ir "$f" -o /dev/null \
    > "$W/probe/bc.out" 2>&1 || { cat "$W/probe/bc.out" >&2; fail "clang cannot read ${f##*/}"; }
done

if [ "$arch" != linux-x86_64 ]; then
  MAVERICKS_ALLOW_ARCHS="$arch" OTOOL="$CL/bin/llvm-otool" LIPO="$CL/bin/llvm-lipo" NM="$CL/bin/llvm-nm" \
    STRINGS="$CL/bin/llvm-strings" sh "$SHIPYARD/assert_binary_compatible.sh" "$S/bin/remill-lift" \
    || fail "remill-lift is not 10.9 compatible"
fi

rc=0
REMILL_STAGE="$S" CLANG22="${CLANG22:-$CL/bin/clang++}" sh "$ROOT/tests/test-llvm-versions-agree.sh" "$arch" || rc=$?
if [ "$runs" = no ]; then
  [ "$rc" -eq 77 ] || fail "test-llvm-versions-agree.sh exited $rc, not 77, against this build"
  echo "SKIP: $arch remill is built and checked, but $cannot"; exit 77
fi
[ "$rc" -eq 0 ] || fail "test-llvm-versions-agree.sh failed against this build"

echo "PASS: test-remill-build $arch"
