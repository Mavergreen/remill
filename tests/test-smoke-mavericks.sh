#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-smoke-mavericks.sh
#          Checks that tests/smoke-mavericks.sh passes a remill that is installed, is the version named
#          and lifts, and fails one that is absent, another version, says another version, does not
#          start, does not lift, or lifts to nothing. Stand-ins under MAVERGREEN_ROOT take the installed
#          remill's place.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-smoke.XXXXXX")"
trap 'rm -rf "$T"' EXIT
v=1.2.3-mavericks.1

installed() {  # VERSION VERSION-STATUS LIFT-STATUS IR [REMILL-VERSION]
  rm -rf "$T/mg"
  mkdir -p "$T/mg/remill/bin" "$T/mg/bin"
  cat > "$T/mg/remill/mavergreen.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
	<key>product</key>
	<string>remill</string>
	<key>version</key>
	<string>$1</string>
</dict></plist>
EOF
  cat > "$T/mg/remill/bin/remill-lift" <<EOF
#!/bin/sh
[ "\$*" != --version ] || { echo "remill-lift version ${5:-v1.2.3}"; exit $2; }
[ "\$1 \$2 \$3 \$4 \$5" = "--arch amd64 --bytes 90 --ir_out" ] || { echo "called with \$*" >&2; exit 9; }
printf '%s' '$4' > "\$6"
exit $3
EOF
  chmod +x "$T/mg/remill/bin/remill-lift"
  ln -s ../remill/bin/remill-lift "$T/mg/bin/remill-lift"
}
smoke() { rc=0; MAVERGREEN_ROOT="$T/mg" sh "$ROOT/tests/smoke-mavericks.sh" "$@" > "$T/out" 2>&1 || rc=$?; }
refused() {  # WHAT MESSAGE
  smoke "$v"
  [ "$rc" -eq 1 ] && grep -qF "$2" "$T/out" || { cat "$T/out" >&2; fail "it exits $rc for $1, not 1 saying '$2'"; }
}
ir='define ptr @sub_0() {'
installed "$v" 0 0 "$ir"
smoke "$v"
[ "$rc" -eq 0 ] || { cat "$T/out" >&2; fail "it exits $rc for a good remill"; }
smoke
[ "$rc" -eq 77 ] || fail "with no version to expect it exits $rc, not 77"
installed 1.2.3-mavericks.2 0 0 "$ir"
refused "another version" "remill 1.2.3-mavericks.2 is installed, not $v"
installed "$v" 1 0 "$ir"
refused "a remill-lift that does not start" "remill-lift --version exited 1"
for other in unknown v1.2.30 1.2.3; do
  installed "$v" 0 0 "$ir" "$other"
  refused "a remill-lift that says version $other" "does not say just v1.2.3"
done
installed "$v" 0 1 "$ir"
refused "a remill-lift that does not lift" "exited 1 lifting"
installed "$v" 0 0 ""
refused "a remill-lift that writes no function" "no function"
rm "$T/mg/bin/remill-lift"
refused "a command that is not linked" "no $T/mg/bin/remill-lift"
rm -rf "$T/mg"
refused "no remill" "remill is not installed"
echo "PASS: test-smoke-mavericks"
