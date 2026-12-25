#!/bin/sh
# platform: host-agnostic
#   usage: sh build/stage-deps.sh SRC DEPS STAGE
#          Adds to STAGE, a build-remill.sh stage, what it needs besides llvm22 and libcxx22:
#          - XED, gflags, glog and sleigh from DEPS: static libraries, headers and CMake configs, for
#            find_package(remill). sleigh's spec compiler stays out;
#          - one policy range in every exported CMake config, whichever CMake wrote it;
#          - in share/sleigh/specfiles, the compiled Sleigh specs remill can load: those its own
#            source in SRC names, no others. All 128 are 461 MB;
#          - LICENSE, NOTICE and licenses/, from here and from SRC.
set -eu
die() { echo "stage-deps: $*" >&2; exit 1; }
[ "$#" -eq 3 ] || { echo "usage: stage-deps.sh SRC DEPS STAGE" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC=$1 DEPS=$2 STAGE=$3
[ -d "$STAGE/lib/cmake/remill" ] || die "$STAGE is not a build-remill.sh stage"

cp "$DEPS"/lib/*.a "$STAGE/lib/"
for d in XED gflags glog sleigh; do
  cp -R "$DEPS/lib/cmake/$d" "$STAGE/lib/cmake/"
done
for d in gflags glog sleigh xed; do
  cp -R "$DEPS/include/$d" "$STAGE/include/"
done

# platform: CMake ends the policy range of each target file it exports with a version of its own
#           choosing: `grep '^cmake_policy(VERSION' eTargets.cmake`, after an install(EXPORT) under
#           cmake_minimum_required 3.16, printed "cmake_policy(VERSION 3.0.0...4.3)" from CMake
#           4.5.0 and 4.5.2, and "...4.0)" from 4.2.3. The end decides policies: on all three,
#           cmake_policy(GET CMP0200 v) set v to NEW after cmake_policy(VERSION 2.8.3...4.3), and to
#           nothing after 2.8.3...4.0.
# spec: tests/test-stage-deps.sh -- what ships does not depend on the CMake that built it.
for d in gflags glog remill sleigh; do
  find "$STAGE/lib/cmake/$d" -name '*[Tt]argets.cmake' > "$STAGE/configs"
  [ -s "$STAGE/configs" ] || die "$d exports no *targets.cmake in $STAGE/lib/cmake/$d"
  while IFS= read -r f; do
    [ "$(grep -c '^[[:space:]]*cmake_policy[[:space:]]*([[:space:]]*VERSION' "$f")" -eq 1 ] \
      && grep -q '^cmake_policy(VERSION [0-9.]*[0-9]\.\.\.[0-9][0-9.]*)$' "$f" \
      || die "$f has not exactly one line 'cmake_policy(VERSION <min>...<max>)' to fix the end of"
    sed 's/^\(cmake_policy(VERSION [0-9.]*\.\.\.\)[0-9.]*)$/\14.3)/' "$f" > "$STAGE/config"
    cat "$STAGE/config" > "$f"
  done < "$STAGE/configs"
done
rm -f "$STAGE/configs" "$STAGE/config"

specs="$(grep -rhoE '"[A-Za-z0-9_-]+\.(sla|pspec)"' "$SRC/remill/lib" | tr -d '"' | LC_ALL=C sort -u)"
[ -n "$specs" ] || die "no .sla named in $SRC/remill/lib"
from="$DEPS/share/sleigh/specfiles"
for s in $specs; do
  f="$(cd "$from" && find Ghidra/Processors -name "$s")"
  [ -n "$f" ] && [ -f "$from/$f" ] || die "remill names $s, and $from holds not exactly one: '$f'"
  mkdir -p "$STAGE/share/sleigh/specfiles/${f%/*}"
  cp "$from/$f" "$STAGE/share/sleigh/specfiles/$f"
done

cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$STAGE/"
licence() {  # COMPONENT FILE...
  c=$1; shift
  mkdir -p "$STAGE/licenses/$c"
  for f in "$@"; do cp "$SRC/$c/$f" "$STAGE/licenses/$c/"; done
}
licence remill LICENSE
licence xed LICENSE
licence gflags COPYING.txt
licence glog COPYING
licence sleigh LICENSE
licence ghidra LICENSE NOTICE
mkdir -p "$STAGE/licenses/recaulk"
cp "$ROOT/packaging/licenses/recaulk"/* "$STAGE/licenses/recaulk/"
