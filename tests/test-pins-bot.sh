#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/test-pins-bot.sh
#          Checks what .github/workflows/pins-bot.yml may do: it runs on pushes to Renovate's branches
#          alone; the job that reads upstream's bytes can write nothing; the one that writes reads none,
#          and writes with the pins bot's App token; and no value reaches a shell but through env:. Each
#          check is shown to catch its own breakage. Also checks that a pull request to main is held to
#          pin-sources.sh fill printing nothing. Then runs the writing job's own commands on a scratch
#          repo with no shipyard to be found, as on its runner, and checks what they push.
#          test-pin-sources.sh covers what the script answers.
#          Exits 77, after the rest, with no git that runs.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/remill-pins-bot.XXXXXX")"
trap 'rm -rf "$T"' EXIT
W="$ROOT/.github/workflows/pins-bot.yml"
bot='342268518+mavergreen-pins-bot[bot]@users.noreply.github.com'

job() { awk -v j="  $2:" '/^jobs:$/ { all = 1 } all && $0 == j { f = 1; next } f && /^  [^ ]/ { exit } f' "$1"; }  # FILE JOB: its lines
has() { grep -qxF -- "$2" "$1"; }  # FILE LINE
holds() {  # FILE: prints the first thing wrong with it
  on="$(awk '/^on:/ { f = 1; next } f && /^[^ #]/ { exit } f && NF' "$1")"
  [ "$on" = "  push:
    branches: ['renovate/**']" ] || { echo "it runs on something but pushes to renovate/**"; return 1; }
  has "$1" 'permissions: {}' || { echo "it grants a default permission"; return 1; }
  has "$1" "  group: pins-bot-\${{ github.ref }}\${{ github.actor == 'mavergreen-pins-bot[bot]' && format('-{0}', github.run_id) || '' }}" \
    || { echo "the run its own push starts can cancel the run that pushed"; return 1; }
  awk 'function ind(l) { match(l, /^ */); return RLENGTH }
    r && (NF == 0 || ind($0) > ri) { if (index($0, "${{")) bad = 1; next }
    { r = 0 }
    /^ *(- )?run:/ { ri = ind($0); r = 1; if (index($0, "${{")) bad = 1 }
    END { exit bad }' "$1" || { echo "a run: block holds \${{ }}"; return 1; }

  job "$1" pins > "$T/pins"
  job "$1" push > "$T/push"
  has "$T/pins" "    if: github.actor != 'mavergreen-pins-bot[bot]'" || { echo "the bot's own push is answered again"; return 1; }
  [ "$(grep -A1 '^    permissions:$' "$T/pins")" = "    permissions:
      contents: read" ] && ! grep -q 'write\|secrets\.\|git push' "$T/pins" || { echo "the pins job can write"; return 1; }
  grep -q '^          persist-credentials: false' "$T/pins" || { echo "the pins job's checkout keeps its token"; return 1; }
  has "$T/pins" '          pins="$(sh build/pin-sources.sh fill origin/main)"' || { echo "the pins job does not ask fill, or loses its status"; return 1; }

  has "$T/push" '    needs: pins' && has "$T/push" "    if: needs.pins.outputs.pins != ''" || { echo "the push job does not wait for pins"; return 1; }
  [ "$(grep -A1 '^    permissions:$' "$T/push")" = "    permissions:
      contents: read" ] && [ "$(grep -c '^ *permission-' "$T/push")" -eq 1 ] && has "$T/push" '          permission-contents: write' \
    || { echo "the push job has more than the App's contents: write"; return 1; }
  has "$T/push" '          private-key: ${{ secrets.PINS_BOT_PRIVATE_KEY }}' && has "$T/push" '          token: ${{ steps.app.outputs.token }}' \
    || { echo "the push job does not push as the App, whose pushes start release.yml"; return 1; }
  ! grep -q 'install@\|curl\|pin-sources.sh \(fill\|values\)\|fetch-upstreams' "$T/push" || { echo "the push job reads upstream's bytes"; return 1; }
  has "$T/push" '          applied="$(sh build/pin-sources.sh apply $PINS)"' || { echo "the push job loses a refused apply"; return 1; }
  grep -qF "user.email='$bot'" "$T/push" || { echo "the bot commits as another"; return 1; }
}
why="$(holds "$W")" || fail "pins-bot.yml: $why"
grep -qF "\"$bot\"" "$ROOT/.github/renovate.json" || fail "renovate.json's gitIgnoredAuthors lacks the bot"

mutant() {  # MESSAGE SED-SCRIPT
  sed "$2" "$W" > "$T/mutant.yml"
  ! cmp -s "$W" "$T/mutant.yml" || fail "the mutant for '$1' changed nothing"
  ! why="$(holds "$T/mutant.yml")" || fail "nothing catches a workflow of which this is true: $1"
  [ "$why" = "$1" ] || fail "for '$1' it says '$why'"
}
mutant "it runs on something but pushes to renovate/**" "s|'renovate/\*\*'|'**'|"
mutant "it runs on something but pushes to renovate/**" 's/^  push:$/  pull_request_target:\
  push:/'
mutant "it grants a default permission" 's/^permissions: {}$/permissions: write-all/'
mutant "the run its own push starts can cancel the run that pushed" "s/format('-{0}', github.run_id)/''/"
mutant "a run: block holds \${{ }}" 's/^          set -eu$/          echo "${{ github.event.head_commit.message }}"/'
mutant "the bot's own push is answered again" '/^    if: github.actor/d'
mutant "the pins job can write" '/^  pins:/,/^  push:/s/contents: read/contents: write/'
mutant "the pins job's checkout keeps its token" '/persist-credentials/d'
mutant "the pins job does not ask fill, or loses its status" 's/pins="$(sh/echo "$(sh/'
mutant "the push job does not wait for pins" '/^    needs: pins$/d'
mutant "the push job has more than the App's contents: write" 's/^          permission-contents: write$/&\
          permission-actions: write/'
mutant "the push job does not push as the App, whose pushes start release.yml" 's/steps.app.outputs.token/github.token/'
mutant "the push job reads upstream's bytes" 's/pin-sources.sh apply/pin-sources.sh fill/'
mutant "the push job loses a refused apply" 's/applied="$(\(.*\))"$/\1/'

R="$ROOT/.github/workflows/release.yml"
job "$R" pins > "$T/check"
grep -qxF '          stale="$(sh build/pin-sources.sh fill origin/main)"' "$T/check" \
  && grep -qF '[ -z "$stale" ] ||' "$T/check" && ! grep -q '^    if:' "$T/check" \
  || fail "release.yml's pins job does not hold every pull request to fill printing nothing"
job "$R" required | grep '^    needs:' | grep -q '[[ ]pins[],]' || fail "the required check does not need the pins job"

git --version > /dev/null 2>&1 || { echo "SKIP: the workflows are as they should be, but no git here runs the push job"; exit 77; }
job "$W" push | awk '/^        run: \|$/ { f = 1; next } f' | sed 's/^          //' > "$T/push.sh"
grep -q '^git push ' "$T/push.sh" || fail "cannot read the push job's commands"
mkdir "$T/repo" "$T/home"
# platform: msc.sh looks for shipyard at /usr/local/mavergreen, too, where a developer's host has it.
cp -R "$ROOT/build" "$ROOT/components" "$T/repo/"
for f in "$T"/repo/build/*.sh; do
  sed 's|/usr/local/mavergreen|/nonexistent|g' "$f" > "$T/edited"
  cp "$T/edited" "$f"
done
bare() {  # COMMAND...: in the repo, with the system's tools alone
  (cd "$T/repo" && exec env -i PATH=/usr/bin:/bin HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 "$@")
}
g() { bare git -c user.name=t -c user.email=t@t "$@"; }
g init -q; g add -A; g commit -q -m base; g checkout -q -b renovate/x
git init -q --bare "$T/origin.git"
g remote add origin "$T/origin.git"
! bare sh build/pin-sources.sh values xed > "$T/out" 2>&1 && grep -q 'cannot locate shipyard' "$T/out" \
  || { cat "$T/out" >&2; fail "shipyard can still be found, so this proves nothing"; }
ones=1111111111111111111111111111111111111111
sha="$(printf %064d 2)"
push() {  # PINS
  rc=0
  bare PINS="$1" BRANCH=renovate/x bash -e "$T/push.sh" > "$T/out" 2>&1 || rc=$?
}
push "xed v2099.01.01 $ones $sha"
[ "$rc" -eq 0 ] || { cat "$T/out" >&2; fail "with no shipyard the push job exits $rc"; }
git -C "$T/origin.git" show renovate/x:components/xed/version > "$T/pushed" || fail "the push job pushed nothing"
grep -E '^(REF|DIGEST|SHA256)=' "$T/pushed" | tr '\n' ' ' > "$T/got"
[ "$(sed 's/ *$//' "$T/got")" = "REF=v2099.01.01 DIGEST=$ones SHA256=$sha" ] || { cat "$T/pushed" >&2; fail "the push job pushed another pin"; }
[ "$(git -C "$T/origin.git" log -1 --format=%ae renovate/x)" = "$bot" ] || fail "the pushed commit is not the bot's"
head="$(git -C "$T/origin.git" rev-parse renovate/x)"
push "xed v2099.01.01 $ones"
[ "$rc" -ne 0 ] || fail "the push job passes when apply refuses the pins"
[ "$(git -C "$T/origin.git" rev-parse renovate/x)" = "$head" ] || fail "the push job pushed refused pins"
echo "PASS: test-pins-bot"
