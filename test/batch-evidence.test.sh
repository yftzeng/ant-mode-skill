#!/usr/bin/env bash
# ant evidence for a batch (S-evidence-046..049): members run every check but
# the layers (BATCH-READY), the top runs the layers once on the stacked tree,
# and only a passing top turns its members' reports into PASS.
# Variables read inside the check strings, which shellcheck does not see.
# shellcheck disable=SC2034
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# A slot directory of this suite's own: never the host's.
export ANT_HEAVY_DIR="$T/heavy"
unset ANT_HEAVY_HELD

R="$T/repo"
mkdir -p "$R" && cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
"$ANT" init >/dev/null 2>&1
# The one layer counts its runs and says which tree it ran on.
# Switches: $T/red makes it fail; $T/poke edits member a's records mid-run.
printf 'suite | 1 | pass | git rev-parse "HEAD^{tree}" >> %s/ran.log; [ ! -e %s/poke ] || echo poke >> %s/.ant/work/a/notes.md; [ ! -e %s/red ]\n' "$T" "$T" "$R" "$T" > .ant/gauntlet.conf
git add -A; git commit -q --no-verify -m init
runs() { [ -f "$T/ran.log" ] && wc -l < "$T/ran.log" | tr -d ' ' || echo 0; }
htree() { git rev-parse 'HEAD^{tree}'; }
# A change with one committed file, approved and walked.
mkchange() {  # <name>
  "$ANT" change new "$1" --outcome "a user sees $1" >/dev/null 2>&1
  printf 'Outcome: VERIFIED ran %s [outcome %s]\n' "$1" "$(git hash-object ".ant/work/$1/outcome")" > ".ant/work/$1/walk"
  echo "$1" > "f-$1"; git add "f-$1"; git commit -q --no-verify -m "feat: $1"
  "$ANT" change approve "$1" --by "approved" >/dev/null 2>&1
}
EVA=.ant/work/a/EVIDENCE.md EVB=.ant/work/b/EVIDENCE.md EVT=.ant/work/top/EVIDENCE.md

# @S-evidence-046
mkchange a
echo dirty > f-a
check "member: uncommitted work fails, naming why" \
  '! "$ANT" evidence a --tier 1 --batch-member > "$T/m0" 2>&1 && grep -q "a batch member.s tree is a commit.s tree" "$T/m0" || { cat "$T/m0"; false; }'
git checkout -q -- f-a
check "member: a member run ends BATCH-READY and runs no layer" \
  '"$ANT" evidence a --tier 1 --batch-member > "$T/m1" 2>&1 && [ "$(tail -n 1 "$T/m1")" = "ant evidence: BATCH-READY (1 layer(s) wait for the batch top)" ] && [ "$(runs)" = 0 ] || { cat "$T/m1"; false; }'
TA="$(htree)"
check "member: its report names its own tree, a digest of its records, and BATCH-READY" \
  'grep -q "^- source tree $TA " "$EVA" && grep -qE "^- batch member digest [0-9a-f]{40}$" "$EVA" && [ "$(tail -n 1 "$EVA")" = "verdict: BATCH-READY (1 layer(s) wait for the batch top)" ] || { cat "$EVA"; false; }'
check "member: the layer row says it runs in the batch top's run; no slot is taken" \
  'grep -qF "| suite | 1 | pass | batch: runs in the batch top'"'"'s run |" "$EVA" && grep -qx -- "- heavy slot: not needed (no layer ran)" "$EVA" || { cat "$EVA"; false; }'
check "member: BATCH-READY is not a PASS to commit.sh" \
  '! grep -q "^verdict: PASS (" "$EVA"'

mkchange b
"$ANT" evidence b --tier 1 --batch-member > "$T/m2" 2>&1
TB="$(htree)"
mkchange top
TT="$(htree)"
cp "$EVA" "$T/eva.ready"; cp "$EVB" "$T/evb.ready"

# @S-evidence-047
before_refusals="$(runs)"
refuse() {  # <title> <message ERE> <args...> -- fails before any layer, naming why
  local t="$1" m="$2"; shift 2
  if ! "$ANT" evidence top --tier 1 "$@" > "$T/r" 2>&1 && grep -qE -- "$m" "$T/r" && [ "$(runs)" = "$before_refusals" ] \
     && cmp -s "$EVA" "$T/eva.ready" && cmp -s "$EVB" "$T/evb.ready"; then ok "$t"; else bad "$t"; cat "$T/r"; fi
}
refuse "top: members out of stack order are refused" "member a.*order" --batch .ant/work/b,.ant/work/a
refuse "top: a member named twice is refused" "named twice" --batch .ant/work/a,.ant/work/a
refuse "top: the top as its own member is refused" "named twice|is the top" --batch .ant/work/a,.ant/work/top
refuse "top: more than 3 members (a batch of 5) is refused" "1 to 3 members" --batch .ant/work/a,.ant/work/b,.ant/work/c,.ant/work/d
refuse "top: an empty member list is refused" "1 to 3 members" --batch ""
ln -s "$R/.ant/work/a" "$T/alink"
refuse "top: a member directory that is a link is refused" "is a link" --batch "$T/alink",.ant/work/b
refuse "top: a member directory that is no change is refused" "not a change" --batch "$T",.ant/work/b
mkdir -p "$T/other" && (cd "$T/other" && git init -q . && mkdir -p .ant/work/a && cp "$R/.ant/work/a/"* .ant/work/a/)
refuse "top: a member in another repository is refused" "not a worktree of this repository" --batch "$T/other/.ant/work/a",.ant/work/b
echo "late note" >> .ant/work/a/notes.md
refuse "top: a member whose records changed since its run is refused" "member a.*records changed" --batch .ant/work/a,.ant/work/b
rm -f .ant/work/a/notes.md
sed -i.bak 's/^verdict: BATCH-READY.*/verdict: PASS (1 run, 0 not run)/' "$EVA"
refuse "top: a member whose report is not BATCH-READY is refused" "member a.*not BATCH-READY" --batch .ant/work/a,.ant/work/b
cp "$T/eva.ready" "$EVA"
sed -i.bak 's/^- run: \(.*\), tier 1, /- run: \1, tier 2, /' "$EVA"
refuse "top: a member at a higher tier than the top is refused" "member a.*tier 2.*above" --batch .ant/work/a,.ant/work/b
cp "$T/eva.ready" "$EVA"
sed -i.bak "s/^- source tree $TA /- source tree $(git hash-object -t tree /dev/null) /" "$EVA"
refuse "top: a member whose tree is in no commit below HEAD is refused" "member a.*not the tree of a commit" --batch .ant/work/a,.ant/work/b
cp "$T/eva.ready" "$EVA"
sed -i.bak 's/^- gauntlet [0-9a-f]*/- gauntlet 0000000000000000000000000000000000000000/' "$EVA"
refuse "top: a member run under another gauntlet is refused" "member a.*gauntlet" --batch .ant/work/a,.ant/work/b
cp "$T/eva.ready" "$EVA"; rm -f .ant/work/a/*.bak
echo dirty > f-top
refuse "top: uncommitted work at the top is refused" "batch top.s tree is a commit.s tree" --batch .ant/work/a,.ant/work/b
git checkout -q -- f-top
cp .ant/config "$T/config.keep"; echo evidence=commit >> .ant/config
refuse "top: evidence=commit with a batch is refused" "evidence=commit" --batch .ant/work/a,.ant/work/b
cp "$T/config.keep" .ant/config

# @S-evidence-049
touch "$T/red"
check "red: a red top fails, its layers having run once" \
  '! "$ANT" evidence top --tier 1 --batch .ant/work/a,.ant/work/b > "$T/t0" 2>&1 && [ "$(runs)" = $((before_refusals + 1)) ] && grep -q "^ant evidence: FAILED" "$T/t0" || { cat "$T/t0"; false; }'
check "red: no member passes; each stays BATCH-READY byte for byte" \
  'cmp -s "$EVA" "$T/eva.ready" && cmp -s "$EVB" "$T/evb.ready"'
rm -f "$T/red"

# @S-evidence-048
touch "$T/poke"
check "pass: a member whose records change during the run fails the top, and no member is rewritten" \
  '! "$ANT" evidence top --tier 1 --batch .ant/work/a,.ant/work/b > "$T/t1" 2>&1 && grep -q "member a.*changed during the run" "$T/t1" && cmp -s "$EVA" "$T/eva.ready" && cmp -s "$EVB" "$T/evb.ready" || { cat "$T/t1"; false; }'
rm -f "$T/poke" .ant/work/a/notes.md
n0="$(runs)"
# @S-evidence-047
check "top: a batch runs its layers once, on the top's tree, and passes" \
  '"$ANT" evidence top --tier 1 --batch .ant/work/a,.ant/work/b > "$T/t2" 2>&1 && [ "$(runs)" = $((n0 + 1)) ] && [ "$(tail -n 1 "$T/ran.log")" = "$TT" ] && [ "$(tail -n 1 "$T/t2")" = "ant evidence: PASS (1 run, 0 not run)" ] || { cat "$T/t2"; false; }'
check "top: its report names the batch and each member's tree" \
  'grep -qx -- "- batch: top of 3 (a, b, top)" "$EVT" && grep -qx -- "- batch member: a tree $TA" "$EVT" && grep -qx -- "- batch member: b tree $TB" "$EVT" || { cat "$EVT"; false; }'
# @S-evidence-048
check "pass: a member keeps its own tree and gains the batch line naming the top's tree" \
  'grep -q "^- source tree $TA " "$EVA" && grep -qE "^- batch: member 1 of 3 \(a, b, top\) -- layers ran on tree $TT in the run of top at [0-9T:-]+Z$" "$EVA" && grep -qE "^- batch: member 2 of 3 \(a, b, top\) -- layers ran on tree $TT in the run of top at " "$EVB" || { cat "$EVA"; false; }'
check "pass: a member's layer rows are the top's, its own rows kept, and it ends PASS (batch top: ...)" \
  'grep -qE "^\| suite \| 1 \| pass \| pass \| 0 \| [0-9]+s \|" "$EVA" && ! grep -q "batch: runs in the batch top" "$EVA" && grep -q "^| outcome | " "$EVA" && [ "$(tail -n 1 "$EVA")" = "verdict: PASS (batch top: 1 run, 0 not run)" ] || { cat "$EVA"; false; }'
check "pass: a member's other sections are its own" \
  'grep -q "^# EVIDENCE: a$" "$EVA" && grep -qE "^- batch member digest [0-9a-f]{40}$" "$EVA" && grep -q "^## Layers not run" "$EVA"'
check "pass: no temp file is left beside a member's report" \
  '[ -z "$(find .ant/work/a .ant/work/b -name "EVIDENCE.md.*" -o -name ".EVIDENCE*")" ]'
check "pass: a member that passed is not BATCH-READY for a second batch" \
  '! "$ANT" evidence top --tier 1 --batch .ant/work/a,.ant/work/b > "$T/t3" 2>&1 && grep -q "member a.*not BATCH-READY" "$T/t3" || { cat "$T/t3"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
