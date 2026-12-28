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
# $T/redout is what it prints (red lines for S-evidence-050).
printf 'suite | 1 | pass | git rev-parse "HEAD^{tree}" >> %s/ran.log; [ ! -e %s/poke ] || echo poke >> %s/.ant/work/a/notes.md; [ ! -e %s/redout ] || cat %s/redout; [ ! -e %s/red ]\n' "$T" "$T" "$R" "$T" "$T" "$T" > .ant/gauntlet.conf
# The audit layer, required only when a manifest changes.
printf 'deps | 3 | pass | echo AUDIT >> %s/audit.log\n' "$T" >> .ant/gauntlet.conf
# A land's gate is covered by the evidence's suite layer, as in a consuming repo.
printf 'gate_covered_by=suite\n' >> .ant/config
# The spec index ant evidence writes before it reads the tree, committed.
"$ANT" spec index >/dev/null 2>&1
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
# Review r1 (opus lens L2): a notes heading that reads as a section stays notes.
printf '## Layers not run\nafter-notes\n' > .ant/work/b/notes.md
"$ANT" evidence b --tier 1 --batch-member > "$T/m2" 2>&1
TB="$(htree)"
mkchange top
TT="$(htree)"
cp "$EVA" "$T/eva.ready"; cp "$EVB" "$T/evb.ready"

# @S-evidence-047
before_refusals="$(runs)"
refuse() {  # <title> <message ERE> <args...> -- fails before any layer, naming why
  local t="$1" m="$2"; shift 2
  cp "$EVA" "$T/eva.now"; cp "$EVB" "$T/evb.now"
  if ! "$ANT" evidence top --tier 1 "$@" > "$T/r" 2>&1 && grep -qE -- "$m" "$T/r" && [ "$(runs)" = "$before_refusals" ] \
     && cmp -s "$EVA" "$T/eva.now" && cmp -s "$EVB" "$T/evb.now"; then ok "$t"; else bad "$t"; cat "$T/r"; fi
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
# Review r2 (opus lens L4): a skip line added after the member run is a record change.
echo "deps n-a not this change" > .ant/work/a/skip
refuse "top: a skip line added to a member after its run is refused" "member a.*records changed" --batch .ant/work/a,.ant/work/b
rm -f .ant/work/a/skip
mkdir -p ".ant/work/a/ui/walk one"; echo "step: failed" > ".ant/work/a/ui/walk one/walk.md"
refuse "top: a UI walk added to a member after its run (a name with a space) is refused" "member a.*records changed" --batch .ant/work/a,.ant/work/b
rm -rf .ant/work/a/ui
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
"$ANT" evidence-mode commit >/dev/null 2>&1
refuse "top: evidence=commit with a batch is refused" "evidence=commit" --batch .ant/work/a,.ant/work/b
git checkout -q -- .ant/config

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
  '! "$ANT" evidence top --tier 1 --batch .ant/work/a,.ant/work/b > "$T/t1" 2>&1 && grep -qF "batch member a changed during the run (its records or its report)" "$T/t1" && cmp -s "$EVA" "$T/eva.ready" && cmp -s "$EVB" "$T/evb.ready" || { cat "$T/t1"; false; }'
# @S-evidence-050
check "red: a red with no red layer (a member changed during the run) prints no attribution" \
  '! grep -q "batch attribution" "$T/t1" && ! grep -q "^## Batch attribution" "$EVT"'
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
check "pass: a member's heavy slot line says the layers ran in the top's run" \
  'grep -qx -- "- heavy slot: not needed here (the layers ran in the batch top'"'"'s run)" "$EVA" || { cat "$EVA"; false; }'
check "pass: a member's other sections are its own" \
  'grep -q "^# EVIDENCE: a$" "$EVA" && grep -qE "^- batch member digest [0-9a-f]{40}$" "$EVA" && grep -q "^## Layers not run" "$EVA"'
check "pass: no temp file is left beside a member's report" \
  '[ -z "$(find .ant/work/a .ant/work/b -name "EVIDENCE.md.*" -o -name ".EVIDENCE*")" ]'
check "pass: a notes line that reads as a section heading keeps the notes after it" \
  'grep -qx "after-notes" "$EVB" || { cat "$EVB"; false; }'
check "pass: a member's report keeps the mode a new file gets" \
  '[ "$(stat -c %a "$EVA" 2>/dev/null || stat -f %Lp "$EVA")" = "$(printf "%o" $(( 0666 & ~$(umask) )))" ]'
# @S-commit-017
# Review r1 (opus lens H1, disproof): a member lands as the docubank land does
# -- its diff applied to a clean checkout of its base, its record copied -- and
# commit.sh commits it with the Evidence-batch trailer.
BASE0="$(git rev-parse HEAD~2)"
git worktree add -q --detach "$T/land" "$(git rev-parse HEAD~2)~1" 2>/dev/null
(cd "$T/land" && git diff "$BASE0~1" "$BASE0" | git apply && mkdir -p .ant/work && cp -a "$R/.ant/work/a" .ant/work/a)
check "land: commit.sh commits a member with its Evidence-batch trailer" \
  '(cd "$T/land" && scripts/commit.sh --change a -q -m "feat: a" -- f-a > "$T/l1" 2>&1) && grep -qE "^Evidence-batch: member 1 of 3 \(a, b, top\) -- layers ran on tree $TT in the run of top at " <<<"$(git -C "$T/land" log -1 --format="%(trailers:only)")" || { cat "$T/l1"; false; }'
check "land: the gate is covered by the batch run, and says to land the whole stack" \
  'grep -q "gate covered by the batch run on ${TT:0:12} (EVIDENCE layer suite); this tree alone ran no layer -- land the whole stack" "$T/l1" || { cat "$T/l1"; false; }'
check "pass: a member that passed is not BATCH-READY for a second batch" \
  '! "$ANT" evidence top --tier 1 --batch .ant/work/a,.ant/work/b > "$T/t3" 2>&1 && grep -q "member a.*not BATCH-READY" "$T/t3" || { cat "$T/t3"; false; }'

# Review r1 (opus lens M1): a member report replaced after the recheck is never
# the one promoted -- a mktemp on PATH rewrites it at the moment of the copy.
git worktree remove --force "$T/land" 2>/dev/null
cp "$T/eva.ready" "$EVA"; cp "$T/evb.ready" "$EVB"
mkdir -p "$T/shim"
cat > "$T/shim/mktemp" <<SHIM
#!/bin/sh
case "\$1" in *.ant/work/a/.EVIDENCE.md.*) [ -e "$T/shim.done" ] || { touch "$T/shim.done"; sed -i.bak 's/^- source tree [0-9a-f]* /- source tree 1111111111111111111111111111111111111111 /' "$R/$EVA"; rm -f "$R/$EVA.bak"; } ;; esac
PATH="$PATH" exec mktemp "\$@"
SHIM
chmod +x "$T/shim/mktemp"
check "race: a member report replaced after the layers is not promoted; no member is" \
  '! PATH="$T/shim:$PATH" "$ANT" evidence top --tier 1 --batch .ant/work/a,.ant/work/b > "$T/t4" 2>&1 && [ -e "$T/shim.done" ] && ! grep -q "^verdict: PASS" "$EVA" && cmp -s "$EVB" "$T/evb.ready" && grep -q "^verdict: FAILED" "$EVT" || { cat "$T/t4"; false; }'
cp "$T/eva.ready" "$EVA"

# Review r1 (sonnet M1): a member that changed a manifest makes the top run the audit.
mkchange c
echo '{}' > package.json; git add package.json; git commit -q --no-verify -m "deps: c"
"$ANT" change approve c --by "approved" >/dev/null 2>&1
"$ANT" evidence c --tier 1 --batch-member > "$T/m3" 2>&1
mkchange top2
check "deps: a member's changed manifest makes the top run the audit layer" \
  '"$ANT" evidence top2 --tier 1 --batch .ant/work/c > "$T/t5" 2>&1 && grep -qx AUDIT "$T/audit.log" && grep -qE "^\| deps \| 3 \| pass \| pass \|" .ant/work/c/EVIDENCE.md || { cat "$T/m3" "$T/t5"; false; }'

# Review r2 (opus lens L2): a commit above a member that edits its files is refused.
mkchange d
"$ANT" evidence d --tier 1 --batch-member > "$T/m4" 2>&1
echo edited > f-d; git add f-d; git commit -q --no-verify -m "edit d above it"
mkchange top3
check "stack: a member whose file is changed above it is refused before any layer" \
  'n1="$(runs)"; ! "$ANT" evidence top3 --tier 1 --batch .ant/work/d > "$T/t6" 2>&1 && grep -q "member d: f-d changed above it in the stack" "$T/t6" && [ "$(runs)" = "$n1" ] || { cat "$T/m4" "$T/t6"; false; }'

# Review r3 (sonnet M1, opus lens M1): a member of two commits whose first
# commit's file is edited above it, and an empty commit above a member.
"$ANT" change new g --outcome "a user sees g" >/dev/null 2>&1
printf 'Outcome: VERIFIED ran g [outcome %s]\n' "$(git hash-object .ant/work/g/outcome)" > .ant/work/g/walk
echo g1 > f-g1; git add f-g1; git commit -q --no-verify -m "feat: g part 1"
echo g2 > f-g2; git add f-g2; git commit -q --no-verify -m "feat: g part 2"
"$ANT" change approve g --by "approved" >/dev/null 2>&1
"$ANT" evidence g --tier 1 --batch-member > "$T/m6" 2>&1
git commit -q --no-verify --allow-empty -m "empty"
echo evil > f-g1; git add f-g1; git commit -q --no-verify -m "edit g part 1 above it"
mkchange top4
check "stack: a file of a member's earlier commit changed above it, past an empty commit, is refused" \
  'n1="$(runs)"; ! "$ANT" evidence top4 --tier 1 --batch .ant/work/g > "$T/t7" 2>&1 && grep -q "member g: f-g1 changed above it in the stack" "$T/t7" && [ "$(runs)" = "$n1" ] || { cat "$T/m6" "$T/t7"; false; }'

# Review r4 (opus lens M1): a bottom member whose base was recorded after its
# code changed nothing since it; its code would go unchecked, so it is refused.
echo good > f-h; git add f-h; git commit -q --no-verify -m "feat: h code"
"$ANT" change new h --outcome "a user sees h" >/dev/null 2>&1
printf 'Outcome: VERIFIED ran h [outcome %s]\n' "$(git hash-object .ant/work/h/outcome)" > .ant/work/h/walk
"$ANT" change approve h --by "approved" >/dev/null 2>&1
"$ANT" evidence h --tier 1 --batch-member > "$T/m7" 2>&1
echo reverted > f-h; git add f-h; git commit -q --no-verify -m "revert h above it"
mkchange top5
check "stack: a bottom member that changed nothing since its base is refused before any layer" \
  'n1="$(runs)"; ! "$ANT" evidence top5 --tier 1 --batch .ant/work/h > "$T/t8" 2>&1 && grep -q "member h changed nothing since" "$T/t8" && [ "$(runs)" = "$n1" ] || { cat "$T/m7" "$T/t8"; false; }'

# batchspec (2026-12-28): members that only append to a feature spec's
# Revisions share it; any other overlap is refused as before.
mkdir -p specs/features docs
printf '# sp\n\n```gherkin\nFeature: sp\n  Scenario: one\n    Given x\n```\n\n## Notes\n\n- a note\n\n## Revisions\n\n- 2026-12-01 first\n' > specs/features/sp.md
printf '# notes\n\n## Revisions\n\n- 2026-12-01 first\n' > docs/notes.md
"$ANT" spec index >/dev/null 2>&1
git add specs docs/notes.md; git commit -q --no-verify -m "specs"
apprev() { printf -- '- 2026-12-28 %s\n' "$2" >> "$1"; }  # <file> <text>
editscen() { awk -v w="$1" '{ sub(/Given [a-z]+$/, "Given " w) } 1' specs/features/sp.md > "$T/sp" && cat "$T/sp" > specs/features/sp.md; }
addnote() { awk '1; $0 == "- a note" { print "- another note" }' specs/features/sp.md > "$T/sp" && cat "$T/sp" > specs/features/sp.md; }
mkedit() {  # <name> <command> -- one commit: f-<name> plus what the command edits
  "$ANT" change new "$1" --outcome "a user sees $1" >/dev/null 2>&1
  printf 'Outcome: VERIFIED ran %s [outcome %s]\n' "$1" "$(git hash-object ".ant/work/$1/outcome")" > ".ant/work/$1/walk"
  echo "$1" > "f-$1"; eval "$2"; "$ANT" spec index >/dev/null 2>&1; git add "f-$1"; git add -u; git commit -q --no-verify -m "feat: $1"
  "$ANT" change approve "$1" --by "approved" >/dev/null 2>&1
}
member() { mkedit "$1" "$2"; "$ANT" evidence "$1" --tier 1 --batch-member > "$T/mm-$1" 2>&1; }
refused_above() {  # <title> <top> <member dir list> <member> <path>
  local n1; n1="$(runs)"
  if ! "$ANT" evidence "$2" --tier 1 --batch "$3" > "$T/rs" 2>&1 && grep -qF "member $4: $5 changed above it in the stack" "$T/rs" && [ "$(runs)" = "$n1" ]; then ok "$1"; else bad "$1"; cat "$T/rs"; fi
}
member ra 'apprev specs/features/sp.md "ra"'
member rb 'apprev specs/features/sp.md "rb"'
mkedit top7 'apprev specs/features/sp.md "top7"'
check "spec: members that only append to a spec's Revisions share it, and the batch runs" \
  'n1="$(runs)"; "$ANT" evidence top7 --tier 1 --batch .ant/work/ra,.ant/work/rb > "$T/t9" 2>&1 && [ "$(runs)" = $((n1 + 1)) ] && grep -q "^verdict: PASS" .ant/work/ra/EVIDENCE.md && grep -q "^verdict: PASS" .ant/work/rb/EVIDENCE.md || { cat "$T/mm-ra" "$T/mm-rb" "$T/t9"; false; }'
member sa 'apprev specs/features/sp.md "sa"'
mkedit top8 'editscen y'
refused_above "spec: a scenario line edited above a member that appended to Revisions is refused" top8 .ant/work/sa sa specs/features/sp.md
member sb 'editscen z'
mkedit top9 'apprev specs/features/sp.md "top9"'
refused_above "spec: a member that edited a scenario line is refused when Revisions is appended above it" top9 .ant/work/sb sb specs/features/sp.md
member na 'apprev docs/notes.md "na"'
mkedit top10 'apprev docs/notes.md "top10"'
refused_above "spec: a file outside the features directories is refused even for a Revisions append" top10 .ant/work/na na docs/notes.md
member da 'apprev specs/features/sp.md "da"'
mkedit top11 addnote
refused_above "spec: a line appended outside Revisions above a member is refused" top11 .ant/work/da da specs/features/sp.md
member ea addnote
mkedit top12 'apprev specs/features/sp.md "top12"'
refused_above "spec: a member that appended outside Revisions is refused when Revisions is appended above it" top12 .ant/work/ea ea specs/features/sp.md
member fa 'apprev specs/features/sp.md "fa"'
mkedit top13 "awk '{ sub(/^- 2026-12-01 first\$/, \"- 2026-12-01 changed\") } 1' specs/features/sp.md > \"\$T/sp\" && cat \"\$T/sp\" > specs/features/sp.md"
refused_above "spec: an old Revisions line edited above a member is refused (append-only)" top13 .ant/work/fa fa specs/features/sp.md
# batchspec fix round 1 (review r1): text-only regular files, both sides; the
# features dirs of the member's from-point too; the gaps both reviews named.
unstack() {  # <path> -- put back the file as it was before the top's commit
  rm -f "$1"; mkdir -p "$(dirname "$1")"; git show "HEAD~1:$1" > "$1"; git add -- "$1"; git commit -q --no-verify -m "restore $1"
}
member ga 'apprev specs/features/sp.md "ga"'
mkedit top14 'ln -sfn "$(cat specs/features/sp.md; printf -- "- 2026-12-28 top14\n")" "$T/lnk" && mv -f "$T/lnk" specs/features/sp.md'
refused_above "spec: a spec turned into a symlink above a member is refused, whatever its target says" top14 .ant/work/ga ga specs/features/sp.md
unstack specs/features/sp.md
member ha 'apprev specs/features/sp.md "ha"'
mkedit top15 "perl -pi -e 's/Given /Given \\0/' specs/features/sp.md; apprev specs/features/sp.md top15"
refused_above "spec: a NUL byte put into a spec above a member is refused" top15 .ant/work/ha ha specs/features/sp.md
unstack specs/features/sp.md
member ia 'apprev specs/features/sp.md "ia"'
mkedit top16 'printf "a prose line\n" >> specs/features/sp.md'
refused_above "spec: a prose line added inside Revisions above a member is refused" top16 .ant/work/ia ia specs/features/sp.md
member ja 'apprev specs/features/sp.md "ja"'
mkedit top17 'git rm -q specs/features/sp.md'
refused_above "spec: a spec deleted above a member is refused" top17 .ant/work/ja ja specs/features/sp.md
unstack specs/features/sp.md
member ka 'printf "# sn\n\n## Revisions\n\n- 2026-12-28 ka\n" > specs/features/sn.md; git add specs/features/sn.md'
mkedit top18 'apprev specs/features/sn.md "top18"'
refused_above "spec: a spec the member created is refused when Revisions is appended above it" top18 .ant/work/ka ka specs/features/sn.md
printf '# sq\n\n## Revisions\n\n- 2026-12-01 first\n\n## Must NOT\n\n- @N-sq-001 never\n' > specs/features/sq.md
printf '# sx\n\n## Revisions\n\n- 2026-12-01 first\n' > specs/features/sx.txt
git add specs/features/sq.md specs/features/sx.txt; git commit -q --no-verify -m "sq, sx"
member la 'apprev specs/features/sq.md "la"'
mkedit top19 'apprev specs/features/sq.md "top19"'
refused_above "spec: lines appended to a section after Revisions are refused (only Revisions may grow)" top19 .ant/work/la la specs/features/sq.md
member ma 'apprev specs/features/sx.txt "ma"'
mkedit top20 'apprev specs/features/sx.txt "top20"'
refused_above "spec: a file in a features directory that is not .md is refused" top20 .ant/work/ma ma specs/features/sx.txt
mkdir -p docs/feat
printf '# pf\n\n## Revisions\n\n- 2026-12-01 first\n' > docs/feat/pf.md
sed -i.bak '/^features=/d' .ant/config && rm -f .ant/config.bak && printf 'features=specs/features docs/feat\n' >> .ant/config
git add .ant/config docs/feat; git commit -q --no-verify -m "features= docs/feat"
member pa 'apprev docs/feat/pf.md "pa"'
mkedit top21 'apprev docs/feat/pf.md "top21"'
check "spec: a spec under a features= directory other than the default is shared the same way" \
  'n1="$(runs)"; "$ANT" evidence top21 --tier 1 --batch .ant/work/pa > "$T/t10" 2>&1 && [ "$(runs)" = $((n1 + 1)) ] && grep -q "^verdict: PASS" .ant/work/pa/EVIDENCE.md || { cat "$T/mm-pa" "$T/t10"; false; }'
member qa 'apprev docs/notes.md "qa"'
mkedit top22 "sed -i.bak 's|^features=.*|features=specs/features docs/feat docs|' .ant/config && rm -f .ant/config.bak; apprev docs/notes.md top22"
refused_above "spec: a features dir the top adds to features= does not cover a member's file" top22 .ant/work/qa qa docs/notes.md

# batchidx (2026-12-29): the spec index (index=) is generated from the feature
# files, so every member that adds a scenario rewrites it; it is not a moved
# file. Each member adds its own feature and a test naming its scenario.
# @S-evidence-047
addfeat() {  # <slug> -- a feature with one scenario and a test tagging it
  mkdir -p specs/features test
  printf '# %s\n\n```gherkin\nFeature: %s\n  @S-%s-001\n  Scenario: one\n    Given x\n```\n\n## Revisions\n\n- 2026-12-29 +S-%s-001\n' "$1" "$1" "$1" "$1" > "specs/features/$1.md"
  printf '# @S-%s-001\ntrue\n' "$1" > "test/$1.test.sh"
  git add "specs/features/$1.md" "test/$1.test.sh"
}
git show HEAD:specs/README.md > "$T/idx0"
member xa 'addfeat ixa'
member xb 'addfeat ixb'
mkedit top23 'addfeat ixt'
check "index: members that each add a scenario (and so rewrite the spec index) batch, and the layers run once" \
  'n1="$(runs)"; "$ANT" evidence top23 --tier 1 --batch .ant/work/xa,.ant/work/xb > "$T/t11" 2>&1 && [ "$(runs)" = $((n1 + 1)) ] && grep -q "^verdict: PASS" .ant/work/xa/EVIDENCE.md && grep -q "^verdict: PASS" .ant/work/xb/EVIDENCE.md || { cat "$T/mm-xa" "$T/mm-xb" "$T/t11"; false; }'
check "index: the top's tree carries the index regenerated for the stacked tree (all three features)" \
  '! cmp -s "$T/idx0" specs/README.md && grep -q "| ixa |" specs/README.md && grep -q "| ixb |" specs/README.md && grep -q "| ixt |" specs/README.md && git diff --quiet HEAD -- specs/README.md'
member ya 'addfeat iya'
mkedit top24 'addfeat iyt'
printf 'hand edit\n' >> specs/README.md; git add specs/README.md; git commit -q --no-verify -m "index: hand edit"
# fix1 (review r1, sonnet L1 + opus L2): named for what it is, before the tree check.
check "index: a top whose committed index is not the one its specs produce is refused before any layer" \
  'n1="$(runs)"; ! "$ANT" evidence top24 --tier 1 --batch .ant/work/ya > "$T/t12" 2>&1 && grep -q "the spec index is not the one the stacked specs produce" "$T/t12" && [ "$(runs)" = "$n1" ] || { cat "$T/t12"; false; }'
git checkout -q -- specs/README.md
member za 'addfeat iza'
mkedit top25 'addfeat izt; ln -sfn "$T/idx-target" "$T/lnk" && mv -f "$T/lnk" specs/README.md; git add specs/README.md'
refused_above "index: an index turned into a symlink above a member is refused" top25 .ant/work/za za specs/README.md
unstack specs/README.md
member wa 'mkdir -p docs; echo wa > docs/other.md; git add docs/other.md'
mkedit top26 "sed -i.bak 's|^index=.*|index=docs/other.md|' .ant/config && rm -f .ant/config.bak"
refused_above "index: a file the top names as index= is not the index for a member below it" top26 .ant/work/wa wa docs/other.md
unstack .ant/config
member va 'addfeat iva'
mkedit top27 "sed -i.bak 's|^index=.*|index=docs/idx2.md|' .ant/config && rm -f .ant/config.bak; printf 'hand edit\\n' >> specs/README.md"
git add docs/idx2.md; git commit -q --no-verify -m "index: the new index= path"
refused_above "index: the old index, once the top moves index= away from it, is a plain file again" top27 .ant/work/va va specs/README.md
# fix1: unstack would put back HEAD~1's config, top27's own (index=docs/idx2.md).
sed -i.bak 's|^index=.*|index=specs/README.md|' .ant/config && rm -f .ant/config.bak
git add .ant/config; git commit -q --no-verify -m "index= back"
grep -qx 'index=specs/README.md' .ant/config || bad "index: the fixture's index= is specs/README.md again"
# fix1 (review r1, sonnet L1 + opus L2): an index the run cannot write leaves
# HEAD's stale copy unproven; the batch is refused, not let through.
member ua 'addfeat iua'
mkedit top28 'addfeat iut'
printf 'hand edit\n' >> specs/README.md; git add specs/README.md; git commit -q --no-verify -m "index: hand edit"
chmod 444 specs/README.md
check "index: a top whose spec index cannot be written is refused before any layer" \
  'n1="$(runs)"; ! "$ANT" evidence top28 --tier 1 --batch .ant/work/ua > "$T/t13" 2>&1 && grep -q "the spec index is not the one the stacked specs produce" "$T/t13" && [ "$(runs)" = "$n1" ] || { cat "$T/t13"; false; }'
chmod 644 specs/README.md
"$ANT" spec index >/dev/null 2>&1; git add specs/README.md; git commit -q --no-verify -m "index: regenerated"
# fix1 (review r1, opus L1): a from-point config with no index= line means
# specs/README.md, so an index= the top adds is no index for the member below.
cp .ant/config "$T/cfg0"
sed -i.bak '/^index=/d' .ant/config && rm -f .ant/config.bak; git add .ant/config; git commit -q --no-verify -m "no index= line"
member ta 'mkdir -p docs; echo ta > docs/other.md; git add docs/other.md'
mkedit top29 "printf 'index=docs/other.md\\n' >> .ant/config"
refused_above "index: an index= the top adds where the member's config had none is not the index for the member" top29 .ant/work/ta ta docs/other.md
cp "$T/cfg0" .ant/config; git add .ant/config; git commit -q --no-verify -m "index= back"
# fix1 (review r1, sonnet L2): the member's own copy must be a regular file too.
member oa 'addfeat ioa; ln -sfn "$T/idx-target2" "$T/lnk" && mv -f "$T/lnk" specs/README.md; git add specs/README.md'
mkedit top30 'rm -f specs/README.md; addfeat iot'
refused_above "index: an index that is a symlink in the member's tree is refused" top30 .ant/work/oa oa specs/README.md

# Review r2 (opus lens L4c): a member's records edited during its own run fail it.
# A find on PATH edits the notes on the digest's second walk lookup (the first is the start's).
mkchange e
mkdir -p "$T/shim2"
cat > "$T/shim2/find" <<SHIM
#!/bin/sh
case "\$*" in *walk.md*) if [ -e "$T/f1" ]; then [ -e "$T/f2" ] || { touch "$T/f2"; echo late >> "$R/.ant/work/e/notes.md"; }; else touch "$T/f1"; fi ;; esac
PATH="$PATH" exec find "\$@"
SHIM
chmod +x "$T/shim2/find"
check "member: records edited during its own run fail it" \
  '! PATH="$T/shim2:$PATH" "$ANT" evidence e --tier 1 --batch-member > "$T/m5" 2>&1 && [ -e "$T/f2" ] && grep -q "records changed during the run" "$T/m5" || { cat "$T/m5"; false; }'

# S-evidence-050/051: a red batch names the change its red lines point at.
# Members p (src/p.sh, test/p.test.sh) and q (lib/q.py) under top6 (web/t6.js).
mkpaths() {  # <name> <path>...
  local n="$1"; shift
  "$ANT" change new "$n" --outcome "a user sees $n" >/dev/null 2>&1
  printf 'Outcome: VERIFIED ran %s [outcome %s]\n' "$n" "$(git hash-object ".ant/work/$n/outcome")" > ".ant/work/$n/walk"
  for f in "$@"; do mkdir -p "$(dirname "$f")"; echo "$n" > "$f"; git add "$f"; done
  git commit -q --no-verify -m "feat: $n"
  "$ANT" change approve "$n" --by "approved" >/dev/null 2>&1
}
mkpaths p src/p.sh test/p.test.sh
"$ANT" evidence p --tier 1 --batch-member > "$T/m8" 2>&1
mkpaths q lib/q.py
"$ANT" evidence q --tier 1 --batch-member > "$T/m9" 2>&1
mkpaths top6 web/t6.js
EVP=.ant/work/p/EVIDENCE.md EVQ=.ant/work/q/EVIDENCE.md EV6=.ant/work/top6/EVIDENCE.md
cp "$EVP" "$T/evp.ready"; cp "$EVQ" "$T/evq.ready"
touch "$T/red"
blame() {  # <title> <expected hint> <red output> -- one red run of top6
  local t="$1" want="$2"
  printf '%b' "$3" > "$T/redout"
  if ! "$ANT" evidence top6 --tier 1 --batch .ant/work/p,.ant/work/q > "$T/b" 2>&1 \
     && grep -qxF -- "  ! batch attribution: suite: $want" "$T/b" && grep -qxF -- "- suite: $want" "$EV6" \
     && grep -qx "## Batch attribution" "$EV6" && [ "$(tail -n 1 "$T/b")" = "ant evidence: FAILED (1 layer(s) failed)" ] \
     && cmp -s "$EVP" "$T/evp.ready" && cmp -s "$EVQ" "$T/evq.ready"; then ok "$t"; else bad "$t"; cat "$T/b"; fi
}
# @S-evidence-050
blame "blame: a red line naming a test a member added names that member" \
  "likely p (test/p.test.sh)" 'FAIL test/p.test.sh: case 3 (exit 1)\n'
blame "blame: a bare file name names the member that changed it, in its own range only" \
  "likely q (lib/q.py)" '  ERROR in q.py: boom\n'
blame "blame: an absolute path whose tail is a changed path names its member; the top is a change too" \
  "likely top6 (web/t6.js)" "not ok 4 - $R/web/t6.js renders\n"
blame "blame: red lines naming two changes name both, bottom first" \
  "likely one of p, q (p: src/p.sh; q: lib/q.py)" 'FAIL lib/q.py\nFAIL ./src/p.sh.\n'
blame "blame: a red line naming no changed path is unattributed" \
  "unattributed (no red line names a path a change in the batch changed)" 'FAIL docs/other.md: lint\nFAIL something broke\n'
blame "blame: with no path in the red lines, a location line names the member" \
  "likely q (lib/q.py), from a location line" 'lib/q.py:12: in f\n    raise X\nFAIL the case\n'
blame "blame: a Python traceback location names the member" \
  "likely p (src/p.sh), from a location line" '  File "src/p.sh", line 3, in <module>\nFAIL t\n'
blame "blame: the shown path is git's, not the log's text" \
  "likely p (src/p.sh)" 'FAIL ./src/p.sh: token=hunter2\n'
check "blame: no log text reaches the attribution lines" \
  '! grep -q hunter2 <<<"$(grep "batch attribution" "$T/b")" && ! grep -q hunter2 <<<"$(sed -n "/^## Batch attribution/,/^## /p" "$EV6")"'
# Review r1 (sonnet L1): a relative word whose tail is a changed path is
# another file, not that one.
blame "blame: a relative path whose tail is a changed path is not that path" \
  "unattributed (no red line names a path a change in the batch changed)" 'FAIL vendor/other/lib/q.py: boom\n'
# Review r1 (security lens M1): a long location line costs linear time.
awk 'BEGIN { s = "FAIL something\n"; s = s "/"; for (i = 0; i < 100000; i++) s = s "a/"; printf "%sx.py:1\n", s }' > "$T/long"
check "blame: a 200 KB location line is skipped in linear time" \
  's0=$SECONDS; cp "$T/long" "$T/redout"; ! "$ANT" evidence top6 --tier 1 --batch .ant/work/p,.ant/work/q > "$T/b" 2>&1 && grep -qxF "  ! batch attribution: suite: unattributed (no red line names a path a change in the batch changed)" "$T/b" && [ $((SECONDS - s0)) -lt 20 ] || { tail -5 "$T/b"; false; }'
# Review r2 (security lens M2): a long run of spaces ending a line costs linear time.
awk 'BEGIN { s = "FAIL x"; for (i = 0; i < 80000; i++) s = s " "; printf "%sx \n", s }' > "$T/long"
check "blame: an 80 KB run of spaces in a red line is read in linear time" \
  's0=$SECONDS; cp "$T/long" "$T/redout"; ! "$ANT" evidence top6 --tier 1 --batch .ant/work/p,.ant/work/q > "$T/b" 2>&1 && grep -q "  ! batch attribution: suite: " "$T/b" && [ $((SECONDS - s0)) -lt 20 ] || { tail -5 "$T/b"; false; }'
# Review r3 (security lens M2): 200 lines of 4 KB mostly spaces cost linear time.
awk 'BEGIN { s = "FAIL x"; for (i = 0; i < 4085; i++) s = s " "; s = s "y z"; for (i = 0; i < 200; i++) print s i }' > "$T/long"
check "blame: 200 red lines of 4 KB mostly spaces are read in linear time" \
  's0=$SECONDS; cp "$T/long" "$T/redout"; ! "$ANT" evidence top6 --tier 1 --batch .ant/work/p,.ant/work/q > "$T/b" 2>&1 && grep -q "  ! batch attribution: suite: " "$T/b" && [ $((SECONDS - s0)) -lt 10 ] || { tail -5 "$T/b"; false; }'
# Review r2 (security lens M1): many red rows of runs.tsv on one tree cost linear time.
awk -v t=2222222222222222222222222222222222222222 'BEGIN { x = sprintf("%2000s", ""); gsub(/ /, "x", x); for (i = 0; i < 10000; i++) printf "%s\tr%d/1\tsuite\tFAIL\t1\t1\t1\tFAIL %s\n", t, i, x; printf "%s\tg/1\tsuite\tpass\t0\t1\t0\t\n", t }' > .ant/work/q/runs.tsv
check "flaky: 10000 red rows of 2000 characters on one tree are read in linear time" \
  's0=$SECONDS; printf "FAIL lib/q.py\n" > "$T/redout"; ! "$ANT" evidence top6 --tier 1 --batch .ant/work/p,.ant/work/q > "$T/b" 2>&1 && grep -qxF "  ! batch attribution: suite: likely q (lib/q.py)" "$T/b" && [ $((SECONDS - s0)) -lt 20 ] || { tail -5 "$T/b"; false; }'
rm -f .ant/work/q/runs.tsv
# @S-evidence-051
# Seeded: p's own runs.tsv saw this line red, then green, on one tree.
TX=1111111111111111111111111111111111111111
printf '%s\tr1/1\tsuite\tFAIL\t1\t3\t1\tFAIL test/p.test.sh: case 7 (exit 1)\n%s\tr2/2\tsuite\tpass\t0\t3\t0\t\n' "$TX" "$TX" > .ant/work/p/runs.tsv
blame "flaky: a red line seen red then green on one tree blames no member" \
  "flaky-or-unattributed (1 red line(s) were red, then green, on one tree in an earlier run)" 'FAIL test/p.test.sh: case 7 (exit 2)\n'
blame "flaky: the same test with another message is still not blamed, nor its location lines read" \
  "flaky-or-unattributed (1 red line(s) were red, then green, on one tree in an earlier run)" 'lib/q.py:9: in g\nFAIL test/p.test.sh: other text\n'
blame "flaky: another red line naming a member still names it" \
  "likely q (lib/q.py)" 'FAIL test/p.test.sh: case 7 (exit 1)\nFAIL lib/q.py\n'
printf '%s\tr1/1\tsuite\tFAIL\t1\t3\t1\tFAIL test/p.test.sh: case 7 (exit 1)\n' "$TX" > .ant/work/p/runs.tsv
blame "flaky: a line only ever red (no green on its tree) is not flaky" \
  "likely p (test/p.test.sh)" 'FAIL test/p.test.sh: case 7 (exit 1)\n'
printf '%s\tr1/1\tother\tFAIL\t1\t3\t1\tFAIL test/p.test.sh: case 7 (exit 1)\n%s\tr2/2\tother\tpass\t0\t3\t0\t\n' "$TX" "$TX" > .ant/work/p/runs.tsv
blame "flaky: a flip in another layer is not this layer's" \
  "likely p (test/p.test.sh)" 'FAIL test/p.test.sh: case 7 (exit 1)\n'
rm -f "$T/red" "$T/redout" .ant/work/p/runs.tsv

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
