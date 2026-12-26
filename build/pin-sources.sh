#!/bin/sh
# platform: host-agnostic
#   usage: sh build/pin-sources.sh values NAME | apply NAME REF DIGEST SHA256... | fill BASE_REF
#          NAME is a source build/fetch-upstreams.sh fetches, pinned in components/NAME/version.
#          values: prints the sha256 of GitHub's tarball of the pinned commit, after checking that the
#          tarball holds exactly that commit's git archive (a shallow fetch of DIGEST from REPO) and,
#          for a release tag (REF vN...), that the tag names DIGEST, peeled if annotated.
#          apply: writes those pins, each NAME once, or none if any is malformed; prints "changed" or
#          "unchanged". Only xed, mbuild, sleigh and ghidra, which move with their parents
#          (parent-pins.sh), take a new REF or DIGEST, and a branch REF stays.
#          fill: prints "NAME REF DIGEST SHA256", one a line, for each source that moved since BASE_REF
#          and whose pin is not yet right: Renovate moves REF and DIGEST and cannot compute SHA256. When
#          remill moved, sleigh, xed and mbuild are what it names, and when sleigh did, ghidra. Prints
#          nothing and fails if any of them does not check out or cannot be worked out, or if a release
#          tag (REF vN...) now names another commit.
#          The pins bot runs fill on Renovate's branch in a read-only job and apply in the job that
#          pushes, which has no shipyard; a pull request is held to fill printing nothing.
#          Needs a git that fetches a commit by its id. MAVERICKS_CODELOAD (shipyard's
#          fetch_pinned_source.sh) and REMILL_PIN_GIT_BASE (replaces https://github.com/ for git) let a
#          test serve file:// trees.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/build/parent-pins.sh"
SOURCES="remill xed mbuild gflags glog sleigh ghidra googletest"
# spec: tests/test-pins-bot.sh -- apply runs where there is no shipyard, so only what fetches asks for it.
needs_shipyard() { . "$ROOT/build/msc.sh"; . "$SHIPYARD/mavericks_fetch.sh"; }
usage() { echo "usage: pin-sources.sh values NAME | apply NAME REF DIGEST SHA256... | fill BASE_REF" >&2; exit 2; }
die() { echo "pin-sources: $*" >&2; exit 1; }
known() { case " $SOURCES " in *" $1 "*) ;; *) echo "pin-sources: no source '$1'" >&2; exit 2 ;; esac; }
field() { sed -n "s/^$1=//p" "$ROOT/components/$2/version"; }
hex() { case "$2" in ''|*[!0-9a-f]*) return 1 ;; esac; [ "${#2}" -eq "$1" ]; }
release_tag() { case "$1" in *[!0-9A-Za-z._-]*) return 1 ;; v[0-9]*) ;; *) return 1 ;; esac; }
git_url() { u="$(field REPO "$1")"; echo "${REMILL_PIN_GIT_BASE:-https://github.com/}${u#https://github.com/}"; }

W="$(mktemp -d "${TMPDIR:-/tmp}/remill-pin.XXXXXX")"
trap 'rm -rf "$W"' EXIT

tag_commit() {  # NAME TAG: the commit it names, peeled
  url="$(git_url "$1")"
  git ls-remote "$url" "refs/tags/$2" "refs/tags/$2^{}" > "$W/tags" || die "$1: cannot list tags at $url"
  awk -v t="refs/tags/$2" '$2 == t { c = $1 } $2 == (t "^{}") { p = $1 } END { print (p != "" ? p : c) }' "$W/tags"
}

values() {  # NAME REF DIGEST; leaves the tarball's tree in $W/NAME/tar/*
  repo="$(field REPO "$1")"
  ref=$2 digest=$3
  d="$W/$1"
  rm -rf "$d"
  mkdir -p "$d/git" "$d/commit" "$d/tar"
  if release_tag "$ref"; then
    named="$(tag_commit "$1" "$ref")" || exit 1
    [ -n "$named" ] || die "$1: $(git_url "$1") has no tag $ref"
    [ "$named" = "$digest" ] || die "$1: tag $ref names $named, but DIGEST is $digest"
  fi
  url="$(sh "$SHIPYARD/fetch_pinned_source.sh" --url "$repo" "$digest")" || die "$1: bad REPO or DIGEST"
  shipyard_curl "$url" "$d/tarball" || die "$1: cannot fetch $url"
  sha="$(shasum -a 256 "$d/tarball" 2> /dev/null || sha256sum "$d/tarball")"
  sha="${sha%% *}"
  hex 64 "$sha" || die "$1: cannot digest $url"
  git -C "$d/git" init -q
  git -C "$d/git" fetch -q --depth 1 "$(git_url "$1")" "$digest" || die "$1: cannot fetch $digest from $(git_url "$1")"
  [ "$(git -C "$d/git" rev-parse FETCH_HEAD)" = "$digest" ] || die "$1: $(git_url "$1") served another commit than $digest"
  git -C "$d/git" archive -o "$d/commit.tar" FETCH_HEAD || die "$1: git archive failed"
  tar -xf "$d/commit.tar" -C "$d/commit" || die "$1: cannot unpack git's archive"
  tar -xzf "$d/tarball" -C "$d/tar" || die "$1: $url is not a tarball"
  [ "$(ls -A "$d/tar" | wc -l | tr -d ' ')" -eq 1 ] || die "$1: $url does not hold one top-level directory"
  diff -r "$d/commit" "$d/tar"/* > "$d/diff" 2>&1 \
    || { head -20 "$d/diff" >&2; die "$1: the tarball's tree is not the tree of $digest"; }
  printf '%s\n' "$sha"
}

named_pin() {  # NAME TREE: "REF DIGEST" for what its parent, unpacked in TREE, names
  where="$(parent_file "$1")"
  says="$(parent_names "$1" "$2")" || die "$1: cannot read $where"
  ref="$(field REF "$1")"
  url="$(git_url "$1")"
  case "$1" in
    xed|mbuild)
      [ -n "$says" ] || die "$1: no tag was found in $where"
      release_tag "$says" || die "$1: $where names $says, not a release tag"
      commit="$(tag_commit "$1" "$says")" || exit 1
      [ -n "$commit" ] || die "$1: $where names $says, but $url has no such tag"
      echo "$says $commit" ;;
    *)
      case "$says" in *[!0-9a-f]*) says= ;; esac
      [ "${#says}" -ge 7 ] || die "$1: no commit was found in $where"
      if [ "${#says}" -eq 40 ]; then echo "$ref $says"; return; fi
      # platform: GitHub does not resolve an abbreviated commit: `git fetch --depth 1
      #           https://github.com/lifting-bits/sleigh.git 7c6b742` said "fatal: couldn't find remote
      #           ref 7c6b742", and the same with all 40 digits fetched it. A clone without trees has
      #           the ids of every commit on a branch or tag.
      rm -rf "$W/ids"
      git clone -q --bare --filter=tree:0 "$url" "$W/ids" || die "$1: cannot list the commits of $url"
      commit="$(git -C "$W/ids" rev-parse --verify -q "$says^{commit}")" \
        || die "$1: $where names $says, which is no one commit of $url"
      echo "$ref $commit" ;;
  esac
}

case "${1:-}" in
  values)
    [ "$#" -eq 2 ] || usage
    known "$2"
    needs_shipyard
    values "$2" "$(field REF "$2")" "$(field DIGEST "$2")" ;;
  apply)
    shift
    [ "$#" -gt 0 ] && [ $(($# % 4)) -eq 0 ] || usage
    mkdir "$W/new"
    while [ "$#" -gt 0 ]; do
      known "$1"
      [ ! -e "$W/new/$1" ] || die "apply: $1 is given twice"
      hex 40 "$3" && hex 64 "$4" || die "apply: $1: DIGEST is 40 hex digits and SHA256 64"
      if [ "$2" != "$(field REF "$1")" ] || [ "$3" != "$(field DIGEST "$1")" ]; then
        [ -n "$(parent_of "$1")" ] || die "apply: Renovate moves $1's REF and DIGEST, not this"
      fi
      if [ "$2" != "$(field REF "$1")" ]; then
        release_tag "$2" && release_tag "$(field REF "$1")" || die "apply: $1's REF is $(field REF "$1"), not to be $2"
      fi
      awk -v ref="$2" -v digest="$3" -v sha="$4" '
        /^REF=/ { $0 = "REF=" ref } /^DIGEST=/ { $0 = "DIGEST=" digest } /^SHA256=/ { $0 = "SHA256=" sha }
        { print }' "$ROOT/components/$1/version" > "$W/new/$1"
      shift 4
    done
    said=unchanged
    for f in "$W"/new/*; do
      pin="$ROOT/components/${f##*/}/version"
      cmp -s "$f" "$pin" || { cat "$f" > "$pin"; said=changed; }
    done
    echo "$said" ;;
  fill)
    [ "$#" -eq 2 ] || usage
    needs_shipyard
    base="$(git -C "$ROOT" merge-base "$2" HEAD)" || die "no merge base with $2"
    : > "$W/filled"
    moved=" "
    for n in $SOURCES; do
      git -C "$ROOT" show "$base:components/$n/version" > "$W/old" 2> /dev/null || : > "$W/old"
      old_ref="$(sed -n 's/^REF=//p' "$W/old")"
      old_digest="$(sed -n 's/^DIGEST=//p' "$W/old")"
      pinned="$(field REF "$n") $(field DIGEST "$n")"
      want=$pinned
      parent="$(parent_of "$n")"
      case "$moved" in *" ${parent:-none} "*) want="$(named_pin "$n" "$W/$parent"/tar/*)" || exit 1 ;; esac
      [ "$want $pinned" != "$old_ref $old_digest $old_ref $old_digest" ] || continue
      ref="${want% *}"
      ! release_tag "$ref" || [ "$ref" != "$old_ref" ] || [ "${want#* }" = "$old_digest" ] \
        || die "$n: tag $ref moved from $old_digest"
      new="$(values "$n" "$ref" "${want#* }")" || exit 1
      moved="$moved$n "
      [ "$pinned $(field SHA256 "$n")" = "$want $new" ] || echo "$n $want $new" >> "$W/filled"
    done
    cat "$W/filled" ;;
  *) usage ;;
esac
