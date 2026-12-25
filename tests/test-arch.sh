#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-arch.sh
#          Checks what tests/lib/arch.sh makes of a host, for x86_64 and, on Linux, linux-x86_64. Stubs
#          of uname and sysctl answer for each host, so an arm64 Mac needs none here. A stub of arch
#          records any attempt to run a program translated: there must be none.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-arch.XXXXXX")"
trap 'rm -rf "$T"' EXIT
cat > "$T/uname" <<'EOF'
#!/bin/sh
case "$1" in -s) echo "$STUB_OS" ;; -m) echo "$STUB_CPU" ;; esac
EOF
cat > "$T/sysctl" <<'EOF'
#!/bin/sh
[ "$*" = "-n hw.optional.arm64" ] && [ "$STUB_CPU" = arm64 ] && echo 1
EOF
cat > "$T/arch" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB_LOG"
EOF
chmod +x "$T/uname" "$T/sysctl" "$T/arch"

host() {  # OS CPU ARCH RUNS [WHY-NOT]
  : > "$T/log"
  got="$(PATH="$T:$PATH" STUB_OS=$1 STUB_CPU=$2 STUB_LOG="$T/log" ROOT="$ROOT" sh -eu -c \
    '. "$ROOT/tests/lib/arch.sh"; test_arch "$1"; echo "$runs"; [ "$runs" = yes ] || echo "$cannot"' x "$3")" \
    || fail "$3 on $1/$2 exited nonzero: $got"
  [ "$(echo "$got" | sed -n 1p)" = "$4" ] || fail "$3 on $1/$2: runs is '$got', not '$4'"
  [ "$(echo "$got" | sed -n 2p)" = "${5:-}" ] || fail "$3 on $1/$2: the reason is '$got', not '${5:-}'"
  [ ! -s "$T/log" ] || fail "$3 on $1/$2 tries translation: arch $(cat "$T/log")"
}
host Darwin x86_64 x86_64 yes
host Darwin arm64 x86_64 no "this arm64 CPU cannot run x86_64 code"
host Linux x86_64 x86_64 no "a Linux host cannot run a Mac's programs"
host Linux x86_64 linux-x86_64 yes
host Linux aarch64 linux-x86_64 no "this aarch64 CPU cannot run linux-x86_64 code"
echo "PASS: test-arch"
