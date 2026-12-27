# platform: host-agnostic
#   usage: . tests/lib/arch.sh; test_arch [ARCH]
#          Sourced by tests that define ROOT and take [x86_64|arm64|linux-x86_64]. ARCH defaults to
#          x86_64, the Mac slice, on every host: it is what the pkg holds. linux-x86_64 is what the Linux
#          archive holds, tested only on request, as test-linux-archive.sh does. Sets arch; os and cpu,
#          this host's, from the CPU itself on a Mac; runs, `yes` when arch is this host's own, so that
#          what is built for it runs here; and cannot, why it does not. Exits 2 for an unknown arch, and
#          77 for
#          - linux-x86_64 off Linux;
#          - arm64 off a Mac, on Mac OS X 10.9, where cc-env.sh refuses it, and on a Mac whose CPU
#            cannot run it.
#          UNVERIFIED: any of it on an arm64 Mac. test-arch.sh stands in for one with stubs.
test_arch() {
  arch="${1:-x86_64}"
  case "$arch" in x86_64|arm64|linux-x86_64) ;; *) echo "usage: ${0##*/} [x86_64|arm64|linux-x86_64]" >&2; exit 2 ;; esac
  os="$(uname -s)"
  case "$os" in
    Darwin) if [ "$(sysctl -n hw.optional.arm64 2> /dev/null)" = 1 ]; then cpu=arm64; else cpu=x86_64; fi ;;
    *) cpu="$(uname -m)" ;;
  esac
  case "$arch/$os/$cpu" in linux-x86_64/Linux/x86_64|x86_64/Darwin/x86_64|arm64/Darwin/arm64) runs=yes ;; *) runs=no ;; esac
  cannot="this $cpu CPU cannot run $arch code"
  case "$arch/$os" in linux-x86_64/*|*/Darwin) ;; *) cannot="a $os host cannot run a Mac's programs" ;; esac
  if [ "$arch" = linux-x86_64 ] && [ "$os" != Linux ]; then
    echo "SKIP: linux-x86_64 needs a Linux host"; exit 77
  fi
  if [ "$arch" = arm64 ]; then
    [ "$os" = Darwin ] || { echo "SKIP: arm64 is a Mac arch, and a $os host does not test it"; exit 77; }
    . "$ROOT/build/msc.sh"
    [ "$(sh "$SHIPYARD/mavericks_mode.sh")" != mavericks ] || { echo "SKIP: arm64 is not built on Mac OS X 10.9"; exit 77; }
    [ "$cpu" = arm64 ] || { echo "SKIP: this CPU cannot run arm64"; exit 77; }
  fi
}
