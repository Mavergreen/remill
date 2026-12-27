#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-sleigh-offline.sh [x86_64|arm64|linux-x86_64]
#          build-sleigh.sh's configure step, where FetchContent would reach out, succeeds with the
#          network denied (sandbox-exec on Darwin, unshare -n on Linux). Exits 77 where neither
#          works, and for an arch lib/arch.sh skips here. Default: x86_64. Builds nothing.
#          A cross build configures the host's own spec compiler first, unless SLEIGH_EXECUTABLE names
#          one: both configures are checked, and that the named one is the one used.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$ROOT/tests/lib/arch.sh"
test_arch "$@"

nonet='(version 1)(allow default)(deny network*)'
if [ "$os" = Darwin ] && sandbox-exec -p "$nonet" true 2> /dev/null; then
  deny() { sandbox-exec -p "$nonet" "$@"; }
elif [ "$os" = Linux ] && unshare -n true 2> /dev/null; then
  deny() { unshare -n "$@"; }
elif [ "$os" = Linux ] && unshare -rn true 2> /dev/null; then
  deny() { unshare -rn "$@"; }
else
  echo "SKIP: nothing here can deny the network (sandbox-exec, unshare -n)"; exit 77
fi

tmp="${TMPDIR:-/tmp}"
W="${MAVERICKS_BUILD_ROOT:-${tmp%/}/mm-build}/remill-sleigh-offline-$arch"
MAVERICKS_SOURCE_CACHE="${MAVERICKS_SOURCE_CACHE:-${TMPDIR:-/tmp}/mavergreen-remill-sources}"
export MAVERICKS_SOURCE_CACHE
rm -rf "$W/prefix" "$W/prefix.build" "$W/probe"
mkdir -p "$W/probe/bin"

sh "$ROOT/build/fetch-upstreams.sh" "$W/src" || fail "fetch-upstreams.sh exited nonzero"
# platform: fetch_clang22.sh checks a clang22 in its per-user cache against its release on every call,
#           over the network; one CLANG22_INSTALLED names is not. What else linux-env.sh fetches is
#           cached and not checked again.
. "$ROOT/build/msc.sh"
CLANG22_INSTALLED="$(sh "$SHIPYARD/fetch_clang22.sh" "$ROOT/components/clang22")" || fail "no clang22"
export CLANG22_INSTALLED
if [ "$arch" != x86_64 ]; then
  LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch "$arch")" || fail "no llvm22 for $arch"
  export LLVM_PREFIX
elif [ "$cpu" = arm64 ]; then
  HOST_LLVM_PREFIX="$(sh "$ROOT/build/fetch-llvm22.sh" --arch arm64)" || fail "no host llvm22"
  export HOST_LLVM_PREFIX
elif [ "$os" = Linux ]; then
  sh "$SHIPYARD/fetch_host_libcxx.sh" "$ROOT/components/clang22" "$CLANG22_INSTALLED" > /dev/null || fail "no libc++ for this host"
fi

if [ "$arch" != linux-x86_64 ]; then
  sh "$SHIPYARD/fetch_sdk.sh" --arch "$arch" > /dev/null || fail "no $arch SDK"
  if [ "$os" = Darwin ] && [ "$cpu" != "$arch" ]; then
    sh "$SHIPYARD/fetch_sdk.sh" --arch "$cpu" > /dev/null || fail "no host SDK"
  fi
fi

real="$(command -v shipyard-cmake)" || fail "no shipyard-cmake on PATH"
cat > "$W/probe/bin/shipyard-cmake" <<EOF
#!/bin/sh
if [ "\$1" = --build ]; then : > "$W/probe/configured"; exit 1; fi
exec "$real" "\$@"
EOF
chmod +x "$W/probe/bin/shipyard-cmake"

configures() {  # BUILD-DIR-NAME
  rm -f "$W/probe/configured"
  (PATH="$W/probe/bin:$PATH" && export PATH &&
    deny sh "$ROOT/build/build-sleigh.sh" --arch "$arch" "$W/src" "$W/prefix") > "$W/probe/configure.log" 2>&1 || :
  [ -e "$W/probe/configured" ] || { cat "$W/probe/configure.log" >&2; fail "configure did not succeed offline"; }
  [ -f "$W/prefix.build/$1/CMakeCache.txt" ] || fail "configure left no $1/CMakeCache.txt"
}
if [ "$runs" = yes ]; then
  configures sleigh
else
  configures host-sleigh.build/sleigh
  # platform: a Linux host cannot run what the target's flags would make.
  [ "$os" = Darwin ] || grep -q '^CMAKE_CXX_FLAGS:.*--target=x86_64-unknown-linux-gnu ' "$W/prefix.build/host-sleigh.build/sleigh/CMakeCache.txt" \
    || fail "the host's spec compiler is configured for $arch"
fi
printf '#!/bin/sh\nexit 1\n' > "$W/probe/bin/named-sleigh"
chmod +x "$W/probe/bin/named-sleigh"
SLEIGH_EXECUTABLE="$W/probe/bin/named-sleigh"
export SLEIGH_EXECUTABLE
configures sleigh
grep -q "^SLEIGH_EXECUTABLE:[A-Z]*=$SLEIGH_EXECUTABLE\$" "$W/prefix.build/sleigh/CMakeCache.txt" || fail "SLEIGH_EXECUTABLE is not the spec compiler used"
[ ! -e "$W/prefix.build/host-sleigh.build" ] || fail "a spec compiler was configured although SLEIGH_EXECUTABLE names one"

echo "PASS: test-sleigh-offline $arch"
