#!/bin/sh
# platform: host-agnostic
#   usage: sh build/build-x86-tests.sh SRC STAGE OUT [ARCH...]
#          Builds the programs tests/test-x86-suite.sh runs: remill's own tests/X86, plus the tests
#          tests/x86-suite/gen-tests.py writes, for each ARCH (amd64, amd64_avx; default: both). SRC is
#          the fetch-upstreams.sh tree the x86_64 STAGE was built from. GoogleTest, pinned in
#          components/googletest, is fetched into OUT.build, and only these programs hold it. OUT gets
#          lift-ARCH-tests, linked with STAGE's own libraries, run-ARCH-tests, and remill.sha256, the
#          digests of those libraries and of STAGE's x86 semantics, by which a test tells whether the
#          remill in front of it is the one these programs were built from.
#          Replaces OUT and OUT.build. LLVM_PREFIX is build-remill.sh's; JOBS bounds parallelism
#          (default: every CPU).
#          A test must run to be lifted, so a Linux host stops here: the Mac that runs the suite
#          lifts it, with the semantics installed there, and compiles what it lifted.
set -eu
usage() { echo "usage: build-x86-tests.sh SRC STAGE OUT [ARCH...]" >&2; exit 2; }
die() { echo "build-x86-tests: $*" >&2; exit 1; }
[ "$#" -ge 3 ] || usage
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -d "$1/remill/tests/X86" ] || die "$1 is not a fetch-upstreams.sh tree"
SRC="$(cd "$1" && pwd)"
[ -f "$2/lib/cmake/remill/remillConfig.cmake" ] || die "$2 is not a remill stage"
STAGE="$(cd "$2" && pwd)"
[ -d "${LLVM_PREFIX:-}/deps/libcxx22" ] || die "LLVM_PREFIX must name fetch-llvm22.sh's llvm22"
[ ! -e "$3" ] || [ -f "$3/remill.sha256" ] || [ -z "$(ls -A "$3")" ] || die "$3 holds something else"
rm -rf "$3" "$3.build"
mkdir -p "$3" "$3.build"
OUT="$(cd "$3" && pwd)"
B="$OUT.build"
shift 3
[ "$#" -gt 0 ] || set -- amd64 amd64_avx
programs=
for a in "$@"; do
  case "$a" in amd64|amd64_avx) programs="$programs lift-$a-tests run-$a-tests" ;; *) usage ;; esac
done

arch=x86_64
. "$ROOT/build/darwin-env.sh"
. "$ROOT/build/python3.sh"
pin() { sed -n "s/^$1=//p" "$ROOT/components/googletest/version"; }
sh "$SHIPYARD/fetch_pinned_source.sh" "$(pin REPO)" "$(pin DIGEST)" "$(pin SHA256)" "$B/googletest"
"$PYTHON3" "$ROOT/tests/x86-suite/gen-tests.py" > "$B/extra-tests.S"

"$CMAKE" -S "$ROOT/tests/x86-suite" -B "$B/cmake" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF \
  -DCMAKE_AR="$(command -v "$AR")" -DCMAKE_RANLIB="$(command -v "$RANLIB")" \
  -Dremill_DIR="$STAGE/lib/cmake/remill" -DLLVM_DIR="$LLVM_PREFIX/lib/cmake/llvm" \
  -DREMILL_LIBCXX22_DIR="$LLVM_PREFIX/deps/libcxx22" \
  -DREMILL_SRC="$SRC/remill" -DGTEST_SRC="$B/googletest" -DEXTRA_TESTS="$B/extra-tests.S" \
  -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
  "-DCMAKE_INSTALL_RPATH=@loader_path/deps/llvm22/lib;@loader_path/deps/libcxx22/lib"
# shellcheck disable=SC2086 # one word per program
"$CMAKE" --build "$B/cmake" --parallel "${JOBS:-$(getconf _NPROCESSORS_ONLN)}" --target $programs
for p in $programs; do cp "$B/cmake/$p" "$OUT/"; done
sha256() { if command -v shasum > /dev/null; then shasum -a 256 "$@"; else sha256sum "$@"; fi; }
(cd "$STAGE" && sha256 share/remill/*/semantics/amd64*.bc lib/libremill*.a) > "$OUT/remill.sha256"
