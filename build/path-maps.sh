# platform: host-agnostic
#   usage: . build/path-maps.sh; map_paths DIR...
#          Sourced by build scripts, after CFLAGS and CXXFLAGS are set. Adds the flags that make a
#          compiler leave each DIR, spelled as given or resolved, out of what it writes: __FILE__ puts
#          source and header paths in the libraries remill ships.
map_paths() {
  for _d in "$@"; do
    _p="$(cd "$_d" && pwd -P)" || return 1
    CFLAGS="${CFLAGS:-} -ffile-prefix-map=$_d/="
    CXXFLAGS="${CXXFLAGS:-} -ffile-prefix-map=$_d/="
    [ "$_p" != "$_d" ] || continue
    CFLAGS="$CFLAGS -ffile-prefix-map=$_p/="
    CXXFLAGS="$CXXFLAGS -ffile-prefix-map=$_p/="
  done
  export CFLAGS CXXFLAGS
}
