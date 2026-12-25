# platform: host-agnostic
#   usage: . build/parent-pins.sh
#          What remill and sleigh say of the sources that move only with them. Sourced by
#          fetch-upstreams.sh, which refuses a pin its parent does not name, and pin-sources.sh, which
#          writes the one it names.
#          parent_of NAME prints the source that names NAME: remill or sleigh, or nothing.
#          parent_file NAME prints where, for a message.
#          parent_names NAME TREE prints the tag or commit, maybe abbreviated, that TREE, the parent as
#          upstream ships it, names; nothing when it names none.
parent_of() {
  case "$1" in xed|mbuild|sleigh) echo remill ;; ghidra) echo sleigh ;; esac
}
parent_file() {
  case "$1" in
    xed|mbuild) echo "remill's dependencies/xed.cmake" ;;
    sleigh) echo "remill's CMakeLists.txt" ;;
    ghidra) echo "sleigh's src/setup-ghidra-source.cmake" ;;
  esac
}
parent_names() {
  case "$1" in
    xed|mbuild) git_tag "$2/dependencies/xed.cmake" ExternalProject_Add "$1" ;;
    sleigh) git_tag "$2/CMakeLists.txt" FetchContent_Declare sleigh ;;
    ghidra) sed -n 's/^[ 	]*set(ghidra_head_git_tag "\([^"]*\)").*/\1/p' "$2/src/setup-ghidra-source.cmake" ;;
  esac
}
# spec: tests/test-fetch-upstreams.sh -- git_tag FILE CALL NAME prints the GIT_TAG CMake reads
#       inside CALL(NAME, not one in a comment, nor a later call's.
git_tag() {
  awk -v open="$2[(]$3([ \t)]|\$)" '
    {
      if (comment) { if (!sub(/^.*\]\]/, "")) next; comment = 0 }
      while (match($0, /#\[\[/)) {
        head = substr($0, 1, RSTART - 1)
        rest = substr($0, RSTART + 3)
        e = index(rest, "]]")
        if (e) $0 = head substr(rest, e + 2)
        else { $0 = head; comment = 1 }
      }
      sub(/#.*/, "")
    }
    !inside && match($0, open) { inside = 1; $0 = substr($0, RSTART + RLENGTH - 1) }
    inside {
      closed = sub(/[)].*/, "")
      for (i = 1; i <= NF; i++) {
        if (seen) { gsub(/"/, "", $i); print $i; exit }
        if ($i == "GIT_TAG") seen = 1
      }
      if (closed) exit
    }' "$1"
}
