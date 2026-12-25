#!/bin/sh
# platform: host-agnostic
#   usage: sh build/fetch-upstreams.sh DEST
#          Fetches every pinned source into DEST/<component> and applies patches/<component>/. Stops
#          when our sleigh, xed or mbuild pin is not the one the fetched remill names, or our Ghidra
#          pin not the one the fetched sleigh names: this build takes its own trees whatever they name.
#          A parent is read before our patches are applied to it.
set -eu
[ "$#" -eq 1 ] || { echo "usage: fetch-upstreams.sh DEST" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/msc.sh"
. "$ROOT/build/parent-pins.sh"

pin() { sed -n "s/^$1=//p" "$ROOT/components/$2/version"; }
die() { echo "fetch-upstreams: $*" >&2; exit 1; }

tag_agrees() { # component, parent's file, the tag it names
  ours=$(pin REF "$1")
  [ -n "$3" ] || die "$1: we pin $ours, but no $1 tag was found in $2"
  [ "$ours" = "$3" ] || die "$1: we pin $ours, but $2 names $3"
}

commit_agrees() { # component, parent's file, the commit it names, maybe abbreviated
  ours=$(pin DIGEST "$1")
  case "$3" in
    ''|*[!0-9a-f]*) die "$1: we pin $ours, but no $1 commit was found in $2" ;;
  esac
  [ "${#3}" -ge 7 ] || die "$1: we pin $ours, but $2 names only '$3'"
  case "$ours" in
    "$3"*) ;;
    *) die "$1: we pin $ours, but $2 names $3" ;;
  esac
}

for c in remill xed mbuild gflags glog sleigh ghidra; do
  sh "$SHIPYARD/fetch_pinned_source.sh" "$(pin REPO "$c")" "$(pin DIGEST "$c")" "$(pin SHA256 "$c")" "$1/$c"
  for d in xed mbuild sleigh ghidra; do
    [ "$(parent_of "$d")" = "$c" ] || continue
    case "$d" in xed|mbuild) agrees=tag_agrees ;; *) agrees=commit_agrees ;; esac
    "$agrees" "$d" "$(parent_file "$d")" "$(parent_names "$d" "$1/$c")"
  done
  if [ -d "$ROOT/patches/$c" ]; then
    sh "$SHIPYARD/apply_patches.sh" "$1/$c" "$ROOT/patches/$c"
  fi
done
