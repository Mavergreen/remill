# platform: host-agnostic
#   usage: . build/python3.sh
#          Sourced by build scripts that define die(). Sets PYTHON3, which runs XED's build: the
#          caller's, else the python-315 product's on Mac OS X 10.9, else python3. Stops when it is no
#          runnable Python 3.9 or later.
if [ -z "${PYTHON3:-}" ]; then
  PYTHON3=python3
  if [ "$(uname -s)" = Darwin ]; then
    # platform: guarded macOS-only call -- uname -s is Darwin
    case "$(sw_vers -productVersion)" in 10.9|10.9.*) PYTHON3=/usr/local/mavergreen/python315/bin/python3 ;; esac
  fi
fi
"$PYTHON3" -c 'import sys; sys.exit(sys.version_info < (3, 9))' > /dev/null 2>&1 \
  || die "PYTHON3=$PYTHON3 is not a runnable Python 3.9 or later (on Mac OS X 10.9, install the python-315 product)"
