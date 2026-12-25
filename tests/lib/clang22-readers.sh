# platform: host-agnostic
#   usage: . tests/lib/clang22-readers.sh
#          Sourced by tests that define ROOT, SHIPYARD and fail(). Exports the pinned clang22's Mach-O
#          readers for shipyard's scripts: Mac OS X 10.9 has none without the Command Line Tools.
CL="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || fail "no clang22"
OTOOL="$CL/bin/llvm-otool" LIPO="$CL/bin/llvm-lipo" NM="$CL/bin/llvm-nm" STRINGS="$CL/bin/llvm-strings"
export OTOOL LIPO NM STRINGS
