# platform: macOS-only -- sandbox-exec, and the Command Line Tools' stubs in /usr/bin
#   usage: . tests/lib/no-clt.sh; no_clt DIR; without_clt COMMAND...
#          Sourced by tests that define fail(). no_clt writes a sandbox profile into DIR and checks that
#          it works; without_clt runs COMMAND in it, as on a Mac OS X 10.9 with nothing but Mavergreen's
#          products installed: it can run no git, wherever one is, and none of the programs in /usr/bin
#          that stand for the Command Line Tools', can read nothing in /Library/Developer or Xcode, and
#          has only the products and the system on its PATH. What it is refused fails, as a missing
#          program does. Unlike a Mac without the tools, it puts up no dialog offering them.
no_clt() {
  no_clt_sb="$1/no-clt.sb"
  # platform: a program in /usr/bin that stands for one of the tools' loads libxcselect.dylib.
  LC_ALL=C grep -l libxcselect /usr/bin/* > "$1/stubs" 2> /dev/null || :
  grep -qx /usr/bin/git "$1/stubs" && grep -qx /usr/bin/clang "$1/stubs" || fail "cannot tell which programs in /usr/bin are the tools' stubs"
  {
    printf '%s\n' '(version 1)(allow default)' '(deny process-exec (regex #"/git[^/]*$")'
    sed 's/.*/  (literal "&")/' "$1/stubs"
    printf '%s\n' ')' '(deny file-read* (subpath "/Library/Developer") (regex #"^/Applications/Xcode[^/]*\.app/"))'
  } > "$no_clt_sb"
  without_clt /usr/bin/true || fail "sandbox-exec does not run"
  cp /usr/bin/true "$1/git"
  for no_clt_p in /usr/bin/git /usr/bin/make /usr/bin/xcrun /usr/bin/clang "$1/git" "/bin/ls /Library/Developer"; do
    # shellcheck disable=SC2086
    ! without_clt $no_clt_p > /dev/null 2>&1 || fail "the sandbox lets '$no_clt_p' run"
  done
}
without_clt() {
  PATH=/usr/local/mavergreen/bin:/usr/bin:/bin:/usr/sbin:/sbin sandbox-exec -f "$no_clt_sb" "$@"
}
