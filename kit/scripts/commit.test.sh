#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# commit.sh + install-hook.sh: a commit lands only on a green gate.
#
# Twice a commit ran on a red gate because the gate and the commit were two
# commands joined by something other than `&&` (`| tail -3 &&`, then `;`). A
# note did not stop the second; this makes the commit itself refuse.
#
# Runs in a throwaway repo built from the scripts beside this file, so it proves
# the kit AS SHIPPED. --gate stands in for the repo's gate.
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
nskip=0 skipped=""
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# Each case is a string evaluated at check time.
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
gitc() { git -c user.email=t@example.invalid -c user.name=t "$@"; }

mkrepo() {
  local r="$T/$1"
  mkdir -p "$r/scripts"
  cp "$SRC/commit.sh" "$SRC/install-hook.sh" "$SRC/pre-commit.hook" "$r/scripts/"
  chmod +x "$r/scripts/commit.sh" "$r/scripts/install-hook.sh"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t ) >/dev/null 2>&1
  echo "$r"
}

R=$(mkrepo main)
cd "$R" || exit 2
n() { git rev-list --count HEAD 2>/dev/null || echo 0; }

# shellcheck disable=SC2016
check "install-hook: last line is the verdict" \
  'scripts/install-hook.sh > "$T/h1" 2>&1 && tail -1 "$T/h1" | grep -q "^install-hook: OK"'
check "install-hook: running it again is fine" 'scripts/install-hook.sh >/dev/null 2>&1'

echo a > a; git add a
check "a bare git commit is refused" '! git commit -q -m bare 2>"$T/e1" && [ "$(n)" = 0 ]'
check "and the refusal says how to commit" 'grep -q "scripts/commit.sh" "$T/e1"'
check "a red gate commits nothing" '! scripts/commit.sh --gate false -q -m "feat: x" -- a >/dev/null 2>&1 && [ "$(n)" = 0 ]'
check "without paths nothing is committed, and it says to name them" \
  '! scripts/commit.sh --gate true -q -m "feat: x" >/dev/null 2>"$T/e2" && [ "$(n)" = 0 ] && grep -q "name what to commit" "$T/e2"'
# @N-commit-001
check "a green gate commits" 'scripts/commit.sh --gate true -q -m "feat: x" -- a >/dev/null 2>&1 && [ "$(n)" = 1 ]'
# @S-commit-010
check "a gate named by --gate leaves no record of a green gate" '[ ! -e .ant/work/logs/ant/last-gate ]'

# The gate comes from .ant/config when --gate is not given: the kit's files
# stay identical to the template, and the repo's choice lives in the repo.
mkdir -p .ant
printf 'gate=echo config-gate-ran; false\n' > .ant/config
echo b > b
check "the gate named in .ant/config is the one that runs" \
  '! scripts/commit.sh -q -m "feat: b" -- b >"$T/o1" 2>&1 && [ "$(n)" = 1 ] && grep -q config-gate-ran .ant/work/logs/commit-gate.*.log "$T/o1" 2>/dev/null'
printf 'gate=true\n' > .ant/config
check "and a green one from there commits" 'scripts/commit.sh -q -m "feat: b" -- b >/dev/null 2>&1 && [ "$(n)" = 2 ]'
check "a green gate leaves a record of what it cleared" \
  '[ -f .ant/work/logs/ant/last-gate ] && grep -q "^tree $(git rev-parse "HEAD^{tree}")$" .ant/work/logs/ant/last-gate && [ ! -e logs ]'
# @S-antchup-013
# A .ant/config that is there and not read is never "no config" (review E r2,
# OE2-M2): commit.sh followed a link the plugin no longer reads. Nothing is
# committed; why and the fix are named.
echo x > cfgc; mkdir -p cfgdir; printf 'gate=true\n' > cfgdir/ant.conf
mv .ant/config "$T/cfgk"; ln -s ../cfgdir/ant.conf .ant/config
nr() { ! scripts/commit.sh --gate true -q -m "feat: cfgc" -- cfgc >/dev/null 2>"$T/$1" && [ "$(n)" = 2 ] && grep -q "^commit.sh: .ant/config is not read: $2" "$T/$1" || { cat "$T/$1"; false; }; }
check "a .ant/config that is a link (to a file of the same repository) commits nothing, naming the fix" 'nr cn1 "it is a link -- replace the link with the file"'
rm .ant/config; mkdir .ant/config
check "one that is not a regular file commits nothing" 'nr cn2 "it is not a regular file"'
rmdir .ant/config; cp "$T/cfgk" .ant/config; chmod 000 .ant/config
check "one that cannot be read commits nothing" 'nr cn3 "it cannot be read"'
chmod 644 .ant/config; { cat "$T/cfgk"; head -c 1100000 /dev/zero | tr '\0' '#'; echo; } > .ant/config
check "one over 1 MiB commits nothing" 'nr cn4 "it is over 1 MiB"'
cp "$T/cfgk" .ant/config; mv .ant "$T/antout"; ln -s "$T/antout" .ant
check "one in a .ant directory outside the repository commits nothing" 'nr cn5 "its directory is outside this repository"'
rm .ant; mv "$T/antout" .ant; rm -rf cfgdir cfgc
rm -rf .ant

echo c > c; git add c
check "the pass is one-shot: the next bare commit is refused" '! git commit -q -m "bare again" 2>/dev/null && [ "$(n)" = 2 ]'
check "--red without (red) in the subject is refused" '! scripts/commit.sh --gate false --red -q -m "test: x" -- c >/dev/null 2>&1 && [ "$(n)" = 2 ]'
check "--red with (red) commits without running the gate" \
  'printf "test: y (red)\n\nbody\n" | scripts/commit.sh --gate false --red -q -F - -- c >/dev/null 2>&1 && [ "$(n)" = 3 ] && git log -1 --format=%s | grep -q "(red)"'

echo d > d; git add d
printf 'green\n' > "$(git rev-parse --git-dir)/precommit-ok.deadbeef"
check "a pass recorded for another tree does not open this one" '! git commit -q -m "stale pass" 2>/dev/null && [ "$(n)" = 3 ]'
rm -f "$(git rev-parse --git-dir)"/precommit-ok.*
git reset -q d; rm -f d

echo e1 > e; git add e; echo e2 > e
check "a named file edited after staging is committed as the gate read it" \
  'scripts/commit.sh --gate true -q -m "feat: e" -- e >/dev/null 2>&1 && [ "$(n)" = 4 ] && [ "$(git show HEAD:e)" = e2 ]'
echo unrelated > u
echo f > f
check "an untracked named file is committed" \
  'scripts/commit.sh --gate true -q -m "feat: f" -- f >/dev/null 2>&1 && [ "$(n)" = 5 ] && git cat-file -e HEAD:f'
git rm -q f 2>/dev/null || rm -f f
check "a deleted named file is committed as a deletion" \
  'scripts/commit.sh --gate true -q -m "chore: rm f" -- f >/dev/null 2>&1 && [ "$(n)" = 6 ] && ! git cat-file -e HEAD:f 2>/dev/null'

# Two sessions can share one working tree. Their staged work stays theirs.
echo theirs > o; git add o
echo mine > m
check "another session's staged file is not committed" \
  'scripts/commit.sh --gate true -q -m "feat: m" -- m >/dev/null 2>&1 && [ "$(n)" = 7 ] && ! git cat-file -e HEAD:o 2>/dev/null'
check "and it is still staged afterwards" '[ "$(git diff --cached --name-only)" = o ]'
check "a named path with nothing to commit commits nothing" \
  '! scripts/commit.sh --gate true -q -m "feat: none" -- m >/dev/null 2>&1 && [ "$(n)" = 7 ]'
check "the unrelated untracked file was never touched" '[ "$(git status --porcelain u)" = "?? u" ]'
git reset -q o; rm -f o

# Another session commits while this gate runs (a gate can take minutes).
echo theirs2 > p; echo mine2 > q
check "a commit by someone else during the gate does not void this one" \
  'scripts/commit.sh --gate "git add p && git commit -q --no-verify -m other -- p" -q -m "feat: q" -- q >/dev/null 2>&1 && [ "$(n)" = 9 ] && git cat-file -e HEAD:q && git cat-file -e HEAD~1:p'

# --change: what leaves with the commit. The feature specs are versioned
# (specs/features/); the change's approval and EVIDENCE live in .ant/work/
# (ignored) and leave as trailers, refused when missing or stale. Fixtures are
# written by hand: commit.sh must work without the plugin, from the files
# alone (the formats `ant change` and `ant evidence` write; test/ant.test.sh
# runs the real pair end to end).
# @N-commit-002
S="$T/change"; mkdir -p "$S/scripts"
cp "$SRC/commit.sh" "$SRC/install-hook.sh" "$SRC/pre-commit.hook" "$S/scripts/"
cd "$S" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
printf '.ant/work/\nlogs/\n' > .gitignore; echo seed > seed
mkdir -p .ant specs/features specs/decisions; printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
git add .gitignore seed .ant && git commit -q --no-verify -m seed
scripts/install-hook.sh >/dev/null 2>&1
start() { mkdir -p ".ant/work/$1"; git rev-parse HEAD > ".ant/work/$1/base"; }
feature() {  # <slug> <scenario ids, space separated> <revisions lines, newline separated>
  local f="specs/features/$1.md" id
  { printf '# Feature: %s\n\n```gherkin\nFeature: %s\n' "$1" "$1"
    for id in $2; do printf '  @%s\n  Scenario: %s\n    Then it holds\n' "$id" "$id"; done
    printf '```\n\n## Revisions\n%s\n' "$3"; } > "$f"
}
changed_features() {  # <change>
  { git diff --name-only "$(cat ".ant/work/$1/base")" -- specs/features; git ls-files --others --exclude-standard -- specs/features; } | sort -u
}
approve() {  # <change> <mode> [words]
  local c="$1" f
  { echo "mode $2"; [ -n "${3:-}" ] && echo "by $3"; echo "time x"
    echo "gauntlet $(git hash-object .ant/gauntlet.conf)"
    for f in $(changed_features "$c"); do [ -f "$f" ] && echo "feature $f $(git hash-object "$f")" || echo "feature $f deleted"; done
  } > ".ant/work/$c/approval"
}
evidence() {  # <change> <verdict> <scenarios> [report path] -- EVIDENCE.md bound to the working tree as it is now
  local idx tree; idx="$(mktemp)"
  GIT_INDEX_FILE="$idx" git read-tree HEAD && GIT_INDEX_FILE="$idx" git add -A -- . && tree="$(GIT_INDEX_FILE="$idx" git write-tree)"
  rm -f "$idx"
  { printf '# EVIDENCE: %s\n\n- run: 2026-10-18T00:00:00Z, tier 2, `ant evidence %s --tier 2`\n- source tree %s (HEAD x)\n' "$1" "$1" "$tree"
    printf -- '- scenarios: %s\n' "$3"
    [ -n "${4:-}" ] && printf -- '- report: %s\n' "$4"
    printf '\n| layer | tier | expect | result | rc | time | log |\n|---|---|---|---|---|---|---|\n'
    printf '| suite | 1 | pass | pass | 0 | 0s | logs/ant/x/suite.log |\n'
    printf '| e2e | 2 | pass | unavailable: no browser on this host | | | |\n\n'
    printf 'verdict: %s (1 run, 1 not run)\n' "$2"; } > ".ant/work/$1/EVIDENCE.md"
}
body() { git log -1 --format=%B; }
count() { git rev-list --count HEAD; }
refused() {  # <name> <change> <message ERE> <paths...> -- nothing committed, the reason named
  local name="$1" c="$2" re="$3"; shift 3
  local before; before="$(count)"
  if ! scripts/commit.sh --gate true --change "$c" -q -m "feat: $c" -- "$@" >/dev/null 2>"$T/rf" && [ "$(count)" = "$before" ] && grep -qE -- "$re" "$T/rf"; then ok "$name"
  else bad "$name"; grep -v "^  \|staged but not named" "$T/rf" | sed 's/^/     /'; fi
}
REV1='- 2026-10-18 · +S-login-001 · decision: none -- tooling only'

# @S-commit-001
start one; echo s1 > s1; feature login "S-login-001" "$REV1"
approve one human "yes, ship it"; evidence one PASS "+S-login-001"
check "--change: approval, scenarios and evidence leave as trailers (-m)" \
  'scripts/commit.sh --gate true --change one -q -m "feat: s1" -- s1 specs >/dev/null 2>"$T/c1" && body > "$T/b1" && grep -qx "Change: one" "$T/b1" && grep -qE "^Spec-approval: human \"yes, ship it\" \(specs [0-9a-f]{12}, gauntlet [0-9a-f]{12}\)$" "$T/b1" && grep -qx "Spec-scenarios: +S-login-001" "$T/b1" && grep -qx "Evidence: PASS tier 2, 1 run 1 not run" "$T/b1" && grep -qx "Evidence-not-run: e2e -- unavailable -- no browser on this host" "$T/b1" && grep -qx "Decision: none -- tooling only" "$T/b1" || { cat "$T/c1"; false; }'
check "--change: the subject is unchanged" '[ "$(git log -1 --format=%s)" = "feat: s1" ]'
start two; echo s2 > s2; feature login "S-login-001" "$REV1
- 2026-10-18 · ~S-login-001 · decision: none -- wording"
approve two auto; evidence two PASS "~S-login-001"
check "--change: an auto approval says so, and -F - keeps the body" \
  'printf "feat: s2\n\nthe body\n" | scripts/commit.sh --gate true --change two -q -F - -- s2 specs >/dev/null 2>"$T/c2" && body | grep -qx "the body" && body | grep -qE "^Spec-approval: auto \(specs [0-9a-f]{12}, gauntlet" || { grep -v "^  \|staged but" "$T/c2"; false; }'

# @S-commit-002
REV3="$REV1
- 2026-10-18 · ~S-login-001 · decision: none -- wording
- 2026-10-18 · +S-login-002 · decision: none -- one more"
start three; echo s3 > s3; feature login "S-login-001 S-login-002" "$REV3"
evidence three PASS "+S-login-002"
refused "--change: an unapproved change commits nothing" three "three is not approved" s3 specs
approve three human "yes"; echo "  extra" >> specs/features/login.md
refused "--change: a feature edited after approval commits nothing" three "drifted since approval" s3 specs
feature login "S-login-001 S-login-002" "$REV3"; approve three human "yes"
printf 'suite | 1 | pass | true\nmore | 1 | pass | true\n' > .ant/gauntlet.conf
refused "--change: a gauntlet changed after approval commits nothing" three "drifted since approval" s3 specs
git checkout -q -- .ant/gauntlet.conf; feature other "S-other-001" "- 2026-10-18 · +S-other-001 · decision: none -- x"
refused "--change: a feature changed after approval and not in it commits nothing" three "drifted since approval" s3 specs
rm -f specs/features/other.md; approve three human "yes"
# A recorded base is a commit id, never an option to git (review CD r2: --output= wrote a file).
cp .ant/work/three/base "$T/three.base"; printf 'keep\n' > "$T/precious"; printf -- '--output=%s\n' "$T/precious" > .ant/work/three/base
refused "--change: a recorded base that names no commit is refused" three "base .*names no commit" s3 specs
if [ "$(cat "$T/precious")" = keep ]; then ok "--change: a recorded base is never handed to git as an option"; else bad "--change: a recorded base is never handed to git as an option"; fi
cp "$T/three.base" .ant/work/three/base
evidence three FAILED "+S-login-002"
refused "--change: a failed EVIDENCE commits nothing" three "no passing EVIDENCE" s3 specs
rm -f .ant/work/three/EVIDENCE.md
refused "--change: no EVIDENCE commits nothing" three "no passing EVIDENCE" s3 specs
evidence three PASS "+S-login-002"; echo s3-edited > s3
refused "--change: a named path changed since the EVIDENCE run commits nothing" three "EVIDENCE is stale for: s3" s3 specs
evidence three PASS "+S-login-002"
refused "--change: a changed feature must be committed with the change" three "specs/features/login.md.*not among the paths" s3
check "--change: a path not named (another session) does not make it stale" \
  'echo theirs > other-session-file && scripts/commit.sh --gate true --change three -q -m "feat: s3" -- s3 specs >/dev/null 2>"$T/c3" && git cat-file -e HEAD:s3 && ! git cat-file -e HEAD:other-session-file 2>/dev/null || { cat "$T/c3"; false; }'
start four; echo s4 > s4; feature login "S-login-001 S-login-002" "$REV3
- 2026-10-18 · ~S-login-002"
approve four auto; evidence four PASS "~S-login-002"
refused "--change: a Revisions line must name its decision" four "D-<n> or .decision: none -- <reason>." s4 specs
feature login "S-login-001 S-login-002 S-login-003" "$REV3"; approve four auto; evidence four PASS "+S-login-003"
refused "--change: a changed feature needs a new Revisions line" four "no new Revisions line" s4 specs
feature login "S-login-001" "$REV3
- 2026-10-18 · ~S-login-001 · decision: none -- dropped two"; approve four auto; evidence four PASS "~S-login-001 -S-login-002"
refused "--change: a removed scenario is recorded in Revisions" four "S-login-002 was removed" s4 specs
feature login "S-login-001" "$REV3
- 2026-10-18 · -S-login-002 · D-7"; approve four auto; evidence four PASS "-S-login-002"
refused "--change: a named decision must be in the commit" four "D-7" s4 specs
printf '# D-70\n' > specs/decisions/D-70-other.md; evidence four PASS "-S-login-002"
refused "--change: D-7 is not D-70" four "D-7" s4 specs
printf '# D-7\n' > specs/decisions/D-7-the-choice.md; evidence four PASS "-S-login-002"
check "--change: a decision record in the commit becomes a trailer" \
  'scripts/commit.sh --gate true --change four -q -m "feat: s4" -- s4 specs >/dev/null 2>"$T/c4" && body | grep -qx "Decision: D-7" && body | grep -qx "Spec-scenarios: -S-login-002" || { grep -v "^  \|staged but" "$T/c4"; body; false; }'
start five; echo s5 > s5; feature login "S-login-001" "$REV3
- 2026-10-18 · -S-login-002 · D-7
- 2026-10-18 · ~S-login-001 · decision: none -- report kept"
approve five auto; mkdir -p specs/evidence; echo report > specs/evidence/2026-10-18-five.md
evidence five PASS "~S-login-001" specs/evidence/2026-10-18-five.md
refused "--change: evidence=commit and the report not among the paths" five "specs/evidence/2026-10-18-five.md" s5 specs/features
# @S-commit-008 -- reversed 2026-10-27: "--change: --red is refused outright".
# A red commit names its change, so push-scope can credit it to the change's
# evidence commit; it carries no evidence of its own.
mkdir -p tests; echo t > tests/red_t5
check "--change: --red --change carries Change: <name> and nothing else of the change" \
  'scripts/commit.sh --gate false --red --change five -q -m "test: t5 (red)" -- tests/red_t5 >/dev/null 2>"$T/c5" && grep -qx "Change: five" <<<"$(body)" && ! grep -qE "^(Evidence|Spec-|Decision)" <<<"$(body)" || { cat "$T/c5"; body; false; }'
echo t2 > tests/red_t5
check "--change: --red --change with no such change is refused" \
  '! scripts/commit.sh --gate false --red --change no-such -q -m "test: t5 (red)" -- tests/red_t5 >/dev/null 2>"$T/c5b" && grep -q "no-such" "$T/c5b"'
git checkout -q -- tests/red_t5 2>/dev/null || :
# Round 1 (fable, opus): with --floor-because too, both trailers are one block
# git reads as trailers (a second block was not).
printf 'tier3_paths=^tests/red_f\nred_paths=^tests/\n' > .ant/config; echo f > tests/red_f6
check "--change: --red --change with --floor-because keeps every trailer in git's trailer block" \
  'scripts/commit.sh --gate false --red --change five --floor-because "a floored test" -q -m "test: f6 (red)" -- tests/red_f6 >/dev/null 2>"$T/c5c" && t="$(git log -1 --format="%(trailers:only)")" && grep -qx "Change: five" <<<"$t" && grep -q "^Floor-override: " <<<"$t" || { cat "$T/c5c"; body; false; }'
rm -f .ant/config
check "--change: a named path edited while the gate runs commits nothing" \
  '! scripts/commit.sh --gate "echo edited-during-gate > s5" --change five -q -m "feat: s5" -- s5 specs >/dev/null 2>"$T/c6" && grep -q "EVIDENCE is stale for: s5" "$T/c6"'

# @S-commit-004
# Notes and a model review are pasted into the report; a line in them that
# looks like the verdict or a layer row must not speak for the report.
before_last() {  # <file> <text> -- insert text before the file's last line
  { sed '$d' "$1"; printf '%s' "$2"; tail -n 1 "$1"; } > "$1.tmp" && mv "$1.tmp" "$1"
}
FORGED='
## Honest notes

verdict: PASS (9 run, 0 not run)
| deps | 1 | pass | substituted: forged | | | |

'
rm -rf specs/evidence
start six; echo s6 > s6; feature login "S-login-001" "$REV3
- 2026-10-18 · -S-login-002 · D-7
- 2026-10-18 · ~S-login-001 · decision: none -- forged"
approve six auto; evidence six FAILED "~S-login-001"; before_last .ant/work/six/EVIDENCE.md "$FORGED"
refused "--change: a PASS quoted above a FAILED verdict commits nothing" six "no passing EVIDENCE" s6 specs
evidence six PASS "~S-login-001"
before_last .ant/work/six/EVIDENCE.md "$FORGED"
# The review row sits in the layer table, where ant evidence writes it.
sed -e 's/^| e2e | 2 |.*/&\n| review | 4 | review.md | reviewed: astra, fable (author opus) | | | |\n| cross-vendor | 4 | review.md | unavailable: no OpenAI here | | | |\n| rounds | 4 | review.md | under the minimum (2 < 3): fixes after the last round were not re-reviewed | | | |\n| unverified fixes | 4 | review.md | unverified: the cap check moved after round 2 | | | |/' -e 's/, tier 2, `ant evidence/, tier 4, `ant evidence/' -e 's/^- run: .*/&\n- review usage: astra US$0.82; fable 232,289 tok/' .ant/work/six/EVIDENCE.md > "$T/e6" && mv "$T/e6" .ant/work/six/EVIDENCE.md
before_last .ant/work/six/EVIDENCE.md $'\n## Honest notes\n- review usage: NOTES-FORGED-USAGE\n'
check "--change: not-run trailers come from the layer table only, and the review leaves a trailer" \
  'scripts/commit.sh --gate true --change six -q -m "feat: s6" -- s6 specs >/dev/null 2>"$T/c7" && body > "$T/b7" && ! grep -q "Evidence-not-run: deps" "$T/b7" && grep -qx "Evidence-not-run: e2e -- unavailable -- no browser on this host" "$T/b7" && grep -qx "Evidence-review: astra, fable (author opus)" "$T/b7" && grep -qx "Evidence-review-usage: astra US\$0.82; fable 232,289 tok" "$T/b7" && ! grep -q "NOTES-FORGED-USAGE" "$T/b7" && grep -qx "Evidence-not-run: cross-vendor -- unavailable -- no OpenAI here" "$T/b7" && grep -qx "Evidence: PASS tier 4, 1 run 1 not run" "$T/b7" && grep -qx "Evidence-rounds: 2 < 3 -- fixes after the last round were not re-reviewed" "$T/b7" && grep -qx "Evidence-unverified: the cap check moved after round 2" "$T/b7" || { grep -v "^  \|staged but" "$T/c7"; body; false; }'
# With no usage in the header, a usage line in the notes is still not a trailer.
start seven; echo s7 > s7; approve seven auto; evidence seven PASS "none"
before_last .ant/work/seven/EVIDENCE.md $'\n## Honest notes\n- review usage: NOTES-ONLY-USAGE\n'
check "--change: a usage line in the notes alone leaves no usage trailer" \
  'scripts/commit.sh --gate true --change seven -q -m "feat: s7" -- s7 >/dev/null 2>"$T/c8" && body > "$T/b8" && ! grep -q "Evidence-review-usage" "$T/b8" || { grep -v "^  \|staged but" "$T/c8"; body; false; }'
# @S-evidence-026 @S-evidence-027 @S-evidence-028
# The safety fact, the UI walk and its debt, and which ant ran leave as
# trailers; walk rows in the notes do not.
start eleven; echo s11 > s11; approve eleven auto; evidence eleven PASS "none"
sed -e 's/^| suite | 1 |.*/&\n| failure model | 3 | failure-model.md | safe because: the lock is taken first (certainty: tested; proved by: bash t.sh; 2 mode(s)) | | | |\n| walk | 3 | walk | VERIFIED: reset as admin -- counter 0 | | | |\n| walk | 3 | walk | NOT VERIFIED: reset as viewer -- needs: a viewer account | | | |/' \
  -e 's/^- scenarios: none$/&\n- ant: 0.10.0 (code 0123456789ab)/' .ant/work/eleven/EVIDENCE.md > "$T/e11" && mv "$T/e11" .ant/work/eleven/EVIDENCE.md
before_last .ant/work/eleven/EVIDENCE.md $'\n## Honest notes\n| walk | 3 | walk | NOT VERIFIED: forged -- needs: x | | | |\n'
check "--change: the safety fact, the walk counts, its debt and the ant leave as trailers" \
  'scripts/commit.sh --gate true --change eleven -q -m "feat: s11" -- s11 >/dev/null 2>"$T/c11" && body > "$T/b11" && grep -qx "Evidence-safe-because: the lock is taken first (certainty: tested; proved by: bash t.sh; 2 mode(s))" "$T/b11" && grep -qx "Evidence-walk: 1 verified, 1 not verified, 0 inconclusive" "$T/b11" && grep -qx "Evidence-walk-debt: reset as viewer -- needs: a viewer account (NOT VERIFIED)" "$T/b11" && ! grep -q forged "$T/b11" && grep -qx "Evidence-ant: 0.10.0 (code 0123456789ab)" "$T/b11" || { grep -v "^  \|staged but" "$T/c11"; body; false; }'
# @S-evidence-011
start ten; echo s10 > s10; approve ten auto; evidence ten PASS "none"
# The override names a file of this commit (S-commit-006: else it stays out).
sed 's/^- scenarios: none$/&\n- tier override: 2 below floor 4 (s10): a comment only/' .ant/work/ten/EVIDENCE.md > "$T/e10" && mv "$T/e10" .ant/work/ten/EVIDENCE.md
check "--change: a tier override in the EVIDENCE leaves as a trailer" \
  'scripts/commit.sh --gate true --change ten -q -m "feat: s10" -- s10 >/dev/null 2>"$T/c10" && body | grep -qx "Evidence-tier-override: 2 below floor 4 (s10): a comment only" || { cat "$T/c10"; body; false; }'

start ten2; echo s10b > s10b; approve ten2 auto; evidence ten2 PASS "none"
sed 's/^- scenarios: none$/&\n- tier override: 2 below floor 4 (theirs\/auth.py): another session/' .ant/work/ten2/EVIDENCE.md > "$T/e10b" && mv "$T/e10b" .ant/work/ten2/EVIDENCE.md
check "--change: an override naming a file this commit does not carry stays out" \
  'scripts/commit.sh --gate true --change ten2 -q -m "feat: s10b" -- s10b >/dev/null 2>"$T/c10b" && ! body | grep -q "Evidence-tier-override" && grep -q "does not carry" "$T/c10b" || { cat "$T/c10b"; body; false; }'

# @S-evidence-014
start sec1; echo sec1 > sec1; approve sec1 auto; evidence sec1 PASS "none"
sed 's/^| e2e | 2 |.*/&\n| security | 3 | review.md | checked: security-review (classes: authz) | | | |/' .ant/work/sec1/EVIDENCE.md > "$T/esec" && mv "$T/esec" .ant/work/sec1/EVIDENCE.md
check "--change: the security lens leaves as a trailer" \
  'scripts/commit.sh --gate true --change sec1 -q -m "feat: sec1" -- sec1 >/dev/null 2>"$T/csec" && body | grep -qx "Evidence-security: security-review (classes: authz)" || { cat "$T/csec"; body; false; }'
start sec2; echo sec2 > sec2; approve sec2 auto; evidence sec2 PASS "none"
sed 's/^| e2e | 2 |.*/&\n| security | 3 | review.md | checked: opus-lens (classes: authz) | | | |/' .ant/work/sec2/EVIDENCE.md > "$T/esec2" && mv "$T/esec2" .ant/work/sec2/EVIDENCE.md
check "--change: a repo lens (security_lens_names=) leaves under its own name" \
  'scripts/commit.sh --gate true --change sec2 -q -m "feat: sec2" -- sec2 >/dev/null 2>"$T/csec2" && grep -qx "Evidence-security: opus-lens (classes: authz)" <<<"$(body)" || { cat "$T/csec2"; body; false; }'

# @S-commit-015 -- a change to security_lens_names= is flagged at commit time
# (review r2, opus M1; operator 2026-12-20: flag it, a human reads it).
cp .ant/config "$T/cfl" 2>/dev/null || : > "$T/cfl"
start lens1; printf 'security_lens_names=x-lens\n' >> .ant/config; approve lens1 auto; evidence lens1 PASS "none"
check "--change: a commit that changes security_lens_names= is refused, naming the line and the flag" \
  'c0="$(count)"; ! scripts/commit.sh --gate true --change lens1 -q -m "feat: lens1" -- .ant/config >/dev/null 2>"$T/cl1" && [ "$(count)" = "$c0" ] && grep -q "security_lens_names=x-lens" "$T/cl1" && grep -q -- "--lens-because" "$T/cl1" || { cat "$T/cl1"; false; }'
check "--change: with --lens-because it commits, Lens-override in the one trailer block" \
  'scripts/commit.sh --gate true --change lens1 --lens-because "the operator named the lens" -q -m "feat: lens1" -- .ant/config >/dev/null 2>"$T/cl2" && t="$(git log -1 --format="%(trailers:only)")" && grep -qx "Lens-override: the operator named the lens" <<<"$t" && grep -qx "Change: lens1" <<<"$t" || { cat "$T/cl2"; body; false; }'
\cp -f "$T/cfl" .ant/config
check "plain: removing security_lens_names= is refused too" \
  'c0="$(count)"; ! scripts/commit.sh --gate true -q -m "chore: drop lens" -- .ant/config >/dev/null 2>"$T/cl3" && [ "$(count)" = "$c0" ] && grep -q "security_lens_names=x-lens" "$T/cl3" || { cat "$T/cl3"; false; }'
check "plain: --lens-because takes one line" \
  '! scripts/commit.sh --gate true --lens-because "$(printf "a\nb")" -q -m "chore: drop lens" -- .ant/config >/dev/null 2>"$T/cl3b" && grep -q "one line" "$T/cl3b" || { cat "$T/cl3b"; false; }'
check "plain: with --lens-because it commits and leaves Lens-override" \
  'scripts/commit.sh --gate true --lens-because "lens retired" -q -m "chore: drop lens" -- .ant/config >/dev/null 2>"$T/cl4" && grep -qx "Lens-override: lens retired" <<<"$(body)" || { cat "$T/cl4"; body; false; }'
echo lensx > lensx
check "plain: --lens-because on a commit that changes no security_lens_names= line is refused" \
  '! scripts/commit.sh --gate true --lens-because "x" -q -m "chore: lensx" -- lensx >/dev/null 2>"$T/cl5" && grep -q "changes no security_lens_names= line" "$T/cl5" || { cat "$T/cl5"; false; }'
check "plain: a commit that leaves security_lens_names= alone is not asked" \
  'scripts/commit.sh --gate true -q -m "chore: lensx" -- lensx >/dev/null 2>"$T/cl6" && ! grep -q "Lens-override" <<<"$(body)" || { cat "$T/cl6"; false; }'
printf '  security_lens_names = z-lens\n' >> .ant/config
check "plain: an indented security_lens_names line, which ant evidence ignores, is not asked (review r3 L1)" \
  'scripts/commit.sh --gate true -q -m "chore: indented lens" -- .ant/config >/dev/null 2>"$T/cl7" && ! grep -q "Lens-override" <<<"$(body)" || { cat "$T/cl7"; false; }'

# @S-evidence-024
# Earlier runs on the same source tree leave with the commit; a line in the
# notes, pasted below the header, does not speak for the report.
RR='1 earlier run on this source tree, 712s in all: 2026-11-24T03:10:22Z 712s ci red (3 red lines)'
start rr1; echo rr1 > rr1; approve rr1 auto; evidence rr1 PASS "none"
sed "s/^- scenarios: none\$/&\n- reruns: $RR/" .ant/work/rr1/EVIDENCE.md > "$T/err1" && mv "$T/err1" .ant/work/rr1/EVIDENCE.md
before_last .ant/work/rr1/EVIDENCE.md $'\n## Honest notes\n- reruns: NOTES-FORGED-RERUNS\n'
check "--change: the reruns in the EVIDENCE's header leave as a trailer" \
  'scripts/commit.sh --gate true --change rr1 -q -m "feat: rr1" -- rr1 >/dev/null 2>"$T/crr1" && body > "$T/brr1" && grep -qxF "Evidence-reruns: $RR" "$T/brr1" && ! grep -q "NOTES-FORGED-RERUNS" "$T/brr1" || { cat "$T/crr1"; body; false; }'
start rr2; echo rr2 > rr2; approve rr2 auto; evidence rr2 PASS "none"
before_last .ant/work/rr2/EVIDENCE.md $'\n## Honest notes\n- reruns: NOTES-ONLY-RERUNS\n'
check "--change: a reruns line in the notes alone leaves no trailer" \
  'scripts/commit.sh --gate true --change rr2 -q -m "feat: rr2" -- rr2 >/dev/null 2>"$T/crr2" && body > "$T/brr2" && ! grep -q "Evidence-reruns" "$T/brr2" || { cat "$T/crr2"; body; false; }'

# @S-commit-006
# The commit's own files decide its floor, read from the working .ant/config
# and HEAD's; an EVIDENCE run at a lower tier needs the override line.
cp .ant/config "$T/cfg6" 2>/dev/null || : > "$T/cfg6"
printf 'tier4_paths=^auth/\n' >> .ant/config
start eleven; mkdir -p auth; echo s11 > auth/s11; approve eleven auto; evidence eleven PASS "none"
refused "--change: an EVIDENCE below the floor of a named path commits nothing" eleven "EVIDENCE tier 2 is below the floor 4 set by auth/s11" auth/s11
sed 's/^- scenarios: none$/&\n- tier override: 2 below floor 4 (auth\/s11): a comment only/' .ant/work/eleven/EVIDENCE.md > "$T/e11" && mv "$T/e11" .ant/work/eleven/EVIDENCE.md
check "--change: with the override line it commits" \
  'scripts/commit.sh --gate true --change eleven -q -m "feat: s11" -- auth/s11 >/dev/null 2>"$T/c11" && body | grep -qx "Evidence-tier-override: 2 below floor 4 (auth/s11): a comment only" || { cat "$T/c11"; false; }'
# Without --change a floored file needs a named override; --red names tests only.
printf 'tests=^tests/\n' >> .ant/config
echo s12 > auth/s12
check "plain: a named path with a floor of 3 or more needs --change" \
  '! scripts/commit.sh --gate true -q -m "chore: s12" -- auth/s12 >/dev/null 2>"$T/c12" && grep -q "needs --change" "$T/c12" && ! git cat-file -e HEAD:auth/s12 2>/dev/null'
check "plain: --floor-because commits it and leaves a Floor-override trailer" \
  'scripts/commit.sh --gate true --floor-because "typo in a comment" -q -m "chore: s12" -- auth/s12 >/dev/null 2>"$T/c13" && body | grep -qx "Floor-override: 4 (auth/s12): typo in a comment" || { cat "$T/c13"; body; false; }'
echo s14 > auth/s14
check "red: a --red commit naming a file outside tests= is refused" \
  '! scripts/commit.sh --gate false --red -q -m "test: x (red)" -- auth/s14 >/dev/null 2>"$T/c14" && grep -q "tests=" "$T/c14"'
mkdir -p tests; echo t > tests/t14
check "red: a --red commit of test files still lands without the gate" \
  'scripts/commit.sh --gate false --red -q -m "test: t14 (red)" -- tests/t14 >/dev/null 2>"$T/c15" || { cat "$T/c15"; false; }'
rm -f auth/s14
# Round 3: --red is floored too; it may carry specs and the spec index; tests=
# unset falls back to the plugin's default; the floor is checked again on the
# tree actually committed; an override for a lower floor does not count.
printf 'tests=^tests/\ntier4_paths=^auth/|^tests/secure|^zone/secret\n' > .ant/config
echo t > tests/secure_t
check "red: a floored test file needs --floor-because" \
  '! scripts/commit.sh --gate false --red -q -m "test: secure (red)" -- tests/secure_t >/dev/null 2>"$T/c16" && grep -q -- "--floor-because" "$T/c16" && scripts/commit.sh --gate false --red --floor-because "mod tests in a floored file" -q -m "test: secure (red)" -- tests/secure_t >/dev/null 2>&1'
mkdir -p specs/features; echo f > specs/features/red.md; echo t2 > tests/t16
check "red: a failing-test commit may carry its feature spec" \
  'scripts/commit.sh --gate false --red -q -m "test: t16 (red)" -- tests/t16 specs/features/red.md >/dev/null 2>"$T/c17" || { cat "$T/c17"; false; }'
printf 'tier4_paths=^auth/|^zone/secret\n' > .ant/config
mkdir -p src; echo a > src/app.py; echo b > src/app_test.py
check "red: with tests= unset the plugin's default applies, not anything" \
  '! scripts/commit.sh --gate false --red -q -m "test: x (red)" -- src/app.py >/dev/null 2>"$T/c18" && scripts/commit.sh --gate false --red -q -m "test: y (red)" -- src/app_test.py >/dev/null 2>&1'
rm -f src/app.py; echo s19 > auth/s19
check "plain: --floor-because with an empty message is refused" \
  '! scripts/commit.sh --gate true --floor-because "typo" -q -m "" -- auth/s19 >/dev/null 2>"$T/c19" && ! git cat-file -e HEAD:auth/s19 2>/dev/null'
rm -f auth/s19; mkdir -p zone; echo z > zone/plain
check "plain: a floored file that appears while the gate runs is caught on the committed tree" \
  '! scripts/commit.sh --gate "echo x > zone/secret" -q -m "chore: zone" -- zone >/dev/null 2>"$T/c20" && grep -q "needs --change" "$T/c20" && ! git cat-file -e HEAD:zone/secret 2>/dev/null'
rm -rf zone
printf 'tier3_content=require_admin\\(\ncontent_scope=\\.py$\n' > .ant/config; mkdir -p api; printf 'require_admin(user)\n' > api/r.py
check "plain: an inherited _floor_revs does not silence the content floor" \
  '! _floor_revs=4b825dc642cb6eb9a060e54bf8d69288fbee4904 scripts/commit.sh --gate true -q -m "feat: r" -- api/r.py >/dev/null 2>"$T/c30" && grep -q "tier floor" "$T/c30"'
rm -rf api; printf 'tier4_paths=^auth/|^zone/secret\n' > .ant/config
start twelve; echo s20 > auth/s20; approve twelve auto; evidence twelve PASS "none"
sed 's/^- scenarios: none$/&\n- tier override: 2 below floor 3 (auth\/s20): an old floor/' .ant/work/twelve/EVIDENCE.md > "$T/e20" && mv "$T/e20" .ant/work/twelve/EVIDENCE.md
refused "--change: an override granted for a lower floor does not count" twelve "below the floor 4" auth/s20
rm -f auth/s20
# Round 4.
git add .ant/config 2>/dev/null; printf 'tier4_paths=^auth/|^zone/secret\ntier3_paths=^zone/\nred_paths=^tests/\n' > .ant/config
git add .ant/config && git commit -q --no-verify -m "policy in HEAD"
mkdir -p src; echo a > src/app2_test.py
sed 's/^red_paths=.*/red_paths=./' .ant/config > "$T/cf" && cp "$T/cf" .ant/config
check "red: an uncommitted red_paths cannot widen what HEAD allows" \
  '! scripts/commit.sh --gate false --red -q -m "test: w (red)" -- src/app2_test.py >/dev/null 2>"$T/c21" && ! git cat-file -e HEAD:src/app2_test.py 2>/dev/null'
git checkout -q -- .ant/config; rm -f src/app2_test.py
echo a > src/app3_spec.rs
check "red: a file outside red_paths is refused even with --floor-because" \
  '! scripts/commit.sh --gate false --red --floor-because "it has a mod tests" -q -m "test: r (red)" -- src/app3_spec.rs >/dev/null 2>"$T/c22"'
rm -f src/app3_spec.rs
mkdir -p zone; echo p > zone/plain; git add zone/plain; git commit -q --no-verify -m zone; echo p2 > zone/plain
echo s0 > zone/secret; git add zone/secret; git commit -q --no-verify -m secret
check "plain: a floor that rises during the gate stops the commit (no stale trailer)" \
  '! scripts/commit.sh --gate "echo s1 > zone/secret" --floor-because "typo in a comment" -q -m "chore: zone" -- zone >/dev/null 2>"$T/c23" && grep -q "while the gate ran" "$T/c23" || { cat "$T/c23"; false; }'
git checkout -q -- zone
# Round 5.
git checkout -q HEAD -- zone; echo s3 > zone/secret
check "plain: a floor that drops to none during the gate stops the commit (no stale trailer)" \
  '! scripts/commit.sh --gate "git checkout -q HEAD -- zone/secret" --floor-because "typo in a comment" -q -m "chore: zone" -- zone >/dev/null 2>"$T/c25" && grep -q "while the gate ran" "$T/c25" || { cat "$T/c25"; false; }'
git checkout -q -- zone
mkdir -p tests; echo t > tests/secure_t2; printf 'tier4_paths=^auth/|^tests/secure|^zone/secret\ntier3_paths=^zone/\nred_paths=^tests/\n' > .ant/config
check "red: a floored red file is told about --floor-because, not --change" \
  '! scripts/commit.sh --gate false --red -q -m "test: s (red)" -- tests/secure_t2 >/dev/null 2>"$T/c26" && grep -q -- "--floor-because" "$T/c26" && ! grep -q -- "--change" "$T/c26"'
sed 's/^red_paths=.*/red_paths=(/' .ant/config > "$T/cf" && cp "$T/cf" .ant/config
check "red: a red_paths that does not compile says so" \
  '! scripts/commit.sh --gate false --red -q -m "test: s (red)" -- tests/secure_t2 >/dev/null 2>"$T/c27" && grep -q "red_paths .*does not compile" "$T/c27"'
git checkout -q -- .ant/config; rm -f tests/secure_t2
start thirteen; mkdir -p auth; echo a > auth/a13; echo b > auth/b13; approve thirteen auto; evidence thirteen PASS "none"
sed 's/^- scenarios: none$/&\n- tier override: 2 below floor 4 (auth\/a13): a comment only/' .ant/work/thirteen/EVIDENCE.md > "$T/e13" && mv "$T/e13" .ant/work/thirteen/EVIDENCE.md
refused "--change: an override for a file the commit does not carry does not count" thirteen "below the floor 4" auth/b13
rm -f auth/a13 auth/b13
check "plain: --floor-because with no reason says so" \
  '! scripts/commit.sh -q -m x --floor-because >/dev/null 2>"$T/c24" && grep -q -- "--floor-because" "$T/c24"'
# A floor introduced while the gate runs is caught too.
printf 'gate=true\n' > .ant/config; git add .ant/config; git commit -q --no-verify -m "no floors"
mkdir -p auth; echo i > auth/intro; git add auth/intro; git commit -q --no-verify -m intro; echo i2 > auth/intro
check "plain: a floor set while the gate runs is checked after it" \
  '! scripts/commit.sh --gate "echo tier4_paths=^auth/ >> .ant/config" -q -m "chore: intro" -- auth/intro >/dev/null 2>"$T/c28" && ! git log -1 --format=%s | grep -q "chore: intro" || { cat "$T/c28"; false; }'
git checkout -q -- auth/intro .ant/config
check "plain: --floor-because where no floor is set says that" \
  '! scripts/commit.sh --gate true --floor-because why -q -m x -- auth/intro >/dev/null 2>"$T/c29" && grep -q "no tier floor" "$T/c29"'
cp "$T/cfg6" .ant/config

# @S-commit-005
# The EVIDENCE's ci layer already ran the gate's checks on this exact tree. The
# gate is `false`, named in .ant/config as a repo's gate is, so a commit that
# lands proves the gate did not run. Earlier cases leave files behind; the
# EVIDENCE tree is the whole working tree, so settle it first or no tree could
# equal it.
printf 'gate=false\ngate_covered_by=suite\n' > .ant/config; git add -A . && git commit -q --no-verify -m "settle the fixture"
start eight; echo s8 > s8; approve eight auto; evidence eight PASS "none"
check "--change: a gate the EVIDENCE ran on this tree is not run again" \
  'scripts/commit.sh --change eight -q -m "feat: s8" -- s8 >"$T/o8" 2>&1 && git cat-file -e HEAD:s8 && grep -q "gate covered by EVIDENCE layer suite on this tree" "$T/o8" || { cat "$T/o8"; false; }'
# @S-commit-017
start eightb; echo s8b > s8b; approve eightb auto; evidence eightb PASS "none"
TOPT="$(git hash-object -t tree /dev/null)"
BL="- batch: member 1 of 2 (eightb, top8) -- layers ran on tree $TOPT in the run of top8 at 2026-12-26T00:00:00Z"
cp .ant/work/eightb/EVIDENCE.md "$T/ev8b"
{ sed -n '1,/^- source tree /p' "$T/ev8b"; printf '%s\033[31m\n' "$BL"; sed '1,/^- source tree /d' "$T/ev8b"; } > .ant/work/eightb/EVIDENCE.md
refused "--change: a batch line not in the shape ant evidence writes commits nothing" eightb "batch line is not one ant evidence writes" s8b
{ sed -n '1,/^- source tree /p' "$T/ev8b"; printf '%s\n' "$BL"; sed '1,/^- source tree /d' "$T/ev8b"; } > .ant/work/eightb/EVIDENCE.md
# Its top's report, as a passing batch leaves it (S-commit-018).
mkdir -p .ant/work/top8; { printf '# EVIDENCE: top8\n\n- run: 2026-12-26T00:00:00Z, tier 2, x\n- source tree %s (HEAD x)\n- batch: top of 2 (eightb, top8)\n' "$TOPT"
  printf -- '- batch member: eightb tree %s\n\n| layer | tier | expect | result | rc | time | log |\n|---|---|---|---|---|---|---|\n| suite | 1 | pass | pass | 0 | 0s | x |\n\nverdict: PASS (1 run, 0 not run)\n' "$(sed -n 's/^- source tree \([0-9a-f]*\).*/\1/p' "$T/ev8b")"; } > .ant/work/top8/EVIDENCE.md
check "--change: a batch member's commit carries Evidence-batch" \
  'scripts/commit.sh --change eightb -q -m "feat: s8b" -- s8b >"$T/o8b" 2>&1 && grep -qxF "Evidence-batch: ${BL#- batch: }" <<<"$(git log -1 --format="%(trailers:only)")" || { cat "$T/o8b"; body; false; }'
check "--change: a batch member's gate cover names the batch run's tree" \
  'grep -q "gate covered by the batch run on ${TOPT:0:12} (EVIDENCE layer suite)" "$T/o8b" || { cat "$T/o8b"; false; }'
# @S-commit-018
# A member's batch line covers the gate only on its top's passing report: on
# a tree in this repository, in a worktree of it, naming this member; and,
# where .ant/config names one, inside the land wrapper. Otherwise the gate
# (false here) runs. The lens repro of the 0.18.0 pin bump is the first case.
AT=2026-12-26T00:00:00Z
mbev() {  # <member> -- its EVIDENCE again on the tree as it is now; MT its source tree
  evidence "$1" PASS "none"; cp ".ant/work/$1/EVIDENCE.md" "$T/ev-$1"
  MT="$(sed -n 's/^- source tree \([0-9a-f]*\).*/\1/p' "$T/ev-$1")"
}
mline() {  # <member> <batch line text>
  { sed -n '1,/^- source tree /p' "$T/ev-$1"; printf -- '- batch: %s\n' "$2"; sed '1,/^- source tree /d' "$T/ev-$1"; } > ".ant/work/$1/EVIDENCE.md"
}
topev() {  # <worktree> <top> <member> -- the top's report; TV_* override one part each
  local d="$1/.ant/work/$2"; mkdir -p "$d"
  { printf '# EVIDENCE: %s\n\n- run: %s, tier 2, `ant evidence %s --tier 2 --batch %s`\n- source tree %s (HEAD x)\n' "$2" "${TV_AT:-$AT}" "$2" "$3" "${TV_TREE:-$TT}"
    printf -- '- batch: %s\n- batch member: %s\n- scenarios: none\n\n' "${TV_LINE:-top of 2 ($3, $2)}" "${TV_MEM:-$3 tree $MT}"
    printf '| layer | tier | expect | result | rc | time | log |\n|---|---|---|---|---|---|---|\n| suite | 1 | pass | %s | 0 | 0s | logs/x.log |\n\n' "${TV_SUITE:-pass}"
    [ -z "${TV_NOTES:-}" ] || printf '%s\n\n' "$TV_NOTES"
    printf 'verdict: %s\n' "${TV_V:-PASS (1 run, 0 not run)}"; } > "$d/EVIDENCE.md"
}
notcov() {  # <case> <member> <why ERE> -- not covered: the gate runs (red), nothing committed
  local before; before="$(count)"
  if ! scripts/commit.sh --change "$2" -q -m "feat: $2" -- "s$2" >"$T/nc" 2>&1 && [ "$(count)" = "$before" ] \
     && grep -qE -- "^commit.sh: batch cover not taken -- $3; running the gate" "$T/nc" && grep -q "gate RED" "$T/nc"
  then ok "$1"; else bad "$1"; sed 's/^/     /' "$T/nc"; fi
}
start mb; echo smb > smb; approve mb auto; mbev mb
TT="$(git rev-parse 'HEAD^{tree}')"
GOOD="member 1 of 2 (mb, topb) -- layers ran on tree $TT in the run of topb at $AT"
FAKE=0123456789abcdef0123456789abcdef01234567
mline mb "member 1 of 2 (mb, topb) -- layers ran on tree $FAKE in the run of topb at $AT"; TV_TREE=$FAKE topev . topb mb
notcov "batch: a top tree that is not in this repository runs the gate" mb "tree ${FAKE:0:12} is not a tree in this repository"
rm -rf .ant/work/topb; mline mb "$GOOD"
notcov "batch: no top report in any worktree runs the gate" mb "no report of topb in a worktree of this repository"
topev . topb mb
mline mb "member 1 of 3 (mb, topb) -- layers ran on tree $TT in the run of topb at $AT"
notcov "batch: member k of n with other than n names runs the gate" mb "member 1 of 3 lists 2 names"
mline mb "member 2 of 2 (mb, topb) -- layers ran on tree $TT in the run of topb at $AT"
notcov "batch: member n of n (the top's place) runs the gate" mb "member 2 of 2 is not below 2"
mline mb "member 1 of 2 (zz, topb) -- layers ran on tree $TT in the run of topb at $AT"
notcov "batch: a member line naming another change in its place runs the gate" mb "name 1 is zz, not mb"
mline mb "member 1 of 3 (mb, mb, topb) -- layers ran on tree $TT in the run of topb at $AT"
notcov "batch: a name listed twice runs the gate" mb "a name is listed twice"
mline mb "member 1 of 2 (mb, topb) -- layers ran on tree $TT in the run of zz at $AT"
notcov "batch: a top that is not the last name runs the gate" mb "the last name is topb, not zz"
mline mb "$GOOD"
TV_V="FAILED (1 run)" topev . topb mb
notcov "batch: a top report that is not a PASS runs the gate" mb "topb's report is not a PASS"
TV_TREE="$MT" topev . topb mb
notcov "batch: a top report on another tree runs the gate" mb "topb's report ran on tree ${MT:0:12}, not ${TT:0:12}"
TV_AT=2026-12-25T00:00:00Z topev . topb mb
notcov "batch: a top report of another run runs the gate" mb "topb's report is not the run at $AT"
TV_LINE="top of 2 (zz, topb)" topev . topb mb
notcov "batch: a top report of another batch runs the gate" mb "topb's report is not the top of 2 \(mb, topb\)"
TV_MEM="mb tree $TT" topev . topb mb
notcov "batch: a top report naming the member on another tree runs the gate" mb "topb's report does not name mb on tree ${MT:0:12}"
TV_MEM="zz tree $MT" TV_NOTES="## Notes
- batch member: mb tree $MT" topev . topb mb
notcov "batch: a member line quoted in the top's notes does not count" mb "topb's report does not name mb on tree ${MT:0:12}"
TV_SUITE=fail topev . topb mb
notcov "batch: a covering layer the top did not pass runs the gate" mb "topb's report did not pass layer suite"
mkdir -p "$T/linked/topb"; rm -rf .ant/work/topb; topev "$T/linked" topb mb; mv "$T/linked/.ant/work/topb" "$T/linked/topbdir"; ln -s "$T/linked/topbdir" .ant/work/topb
notcov "batch: a top record directory that is a link runs the gate" mb "no report of topb in a worktree of this repository"
rm .ant/work/topb; topev . topb mb; mv .ant/work/topb/EVIDENCE.md "$T/topb-ev"; ln -s "$T/topb-ev" .ant/work/topb/EVIDENCE.md
notcov "batch: a top report that is a link runs the gate" mb "no report of topb in a worktree of this repository"
rm -rf .ant/work/topb
# Review r1 (opus lens M1): a promoted member's report, its batch line edited
# to the top's or removed, still says so in its verdict; the cover is not taken.
mline mb "top of 2 (mb, topb)"; sed -i '$s/.*/verdict: PASS (batch topb: 1 run, 0 not run)/' .ant/work/mb/EVIDENCE.md
notcov "batch: a member's report relabelled as the top's runs the gate" mb "the verdict says batch topb, but its batch line is not a member line of topb"
cp "$T/ev-mb" .ant/work/mb/EVIDENCE.md; sed -i '$s/.*/verdict: PASS (batch topb: 1 run, 0 not run)/' .ant/work/mb/EVIDENCE.md
notcov "batch: a member's report with its batch line removed runs the gate" mb "the verdict says batch topb, but its batch line is not a member line of topb"
mline mb "member 1 of 2 (mb, zz) -- layers ran on tree $TT in the run of zz at $AT"; sed -i '$s/.*/verdict: PASS (batch topb: 1 run, 0 not run)/' .ant/work/mb/EVIDENCE.md
notcov "batch: a member line of another top than the verdict's runs the gate" mb "the verdict says batch topb, but its batch line is not a member line of topb"
# The land marker: named in the committed .ant/config, it must be set.
printf 'gate=false\ngate_covered_by=suite\nbatch_land_env=ANT_TEST_LAND\n' > .ant/config; git commit -q --no-verify -m "fixture: marker" -- .ant/config
mbev mb; mline mb "$GOOD"; topev . topb mb
notcov "batch: with batch_land_env= set and its variable unset, the gate runs" mb "batch_land_env= names ANT_TEST_LAND, which is not set"
# pin181 L2: the marker is the owner line of the main-busy claim the land holds.
# Review r1 M2: the line must be the land wrapper's ("wt-land-batch pid <pid> ...")
# and <pid> a running ancestor of commit.sh: here the test shell ($$).
MBC="$(git rev-parse --show-toplevel)/.ant/work/logs/detach/main-busy.d"
WLB="wt-land-batch pid $$ x"
export ANT_TEST_LAND="$WLB"
notcov "batch: a marker set with no main-busy claim held runs the gate" mb "ANT_TEST_LAND is not the owner of the main-busy claim"
mkdir -p "$MBC"; printf 'someone else\n' > "$MBC/owner"
notcov "batch: a marker that is not the main-busy owner line runs the gate" mb "ANT_TEST_LAND is not the owner of the main-busy claim"
NOLAND="the main-busy owner is not a batch land running above this commit"
printf 'z\n' > "$MBC/owner"
ANT_TEST_LAND=z notcov "batch: a claim taken by hand (not a batch land's owner line) runs the gate" mb "$NOLAND"
sleep 0 & dead=$!; wait "$dead"
printf 'wt-land-batch pid %s x\n' "$dead" > "$MBC/owner"
ANT_TEST_LAND="wt-land-batch pid $dead x" notcov "batch: a stale claim of a land no longer running runs the gate" mb "$NOLAND"
printf 'wt-land-batch pid 1 x\n' > "$MBC/owner"
ANT_TEST_LAND="wt-land-batch pid 1 x" notcov "batch: a land pid that is not an ancestor of this commit runs the gate" mb "$NOLAND"
# Review r1 L1/L3: a linked claim directory or owner file is not the claim.
mkdir -p "$T/mbl"; printf '%s\n' "$WLB" > "$T/mbl/owner"; rm -rf "$MBC"; ln -s "$T/mbl" "$MBC"
notcov "batch: a main-busy.d that is a link runs the gate" mb "ANT_TEST_LAND is not the owner of the main-busy claim"
rm "$MBC"; mkdir -p "$MBC"; ln -s "$T/mbl/owner" "$MBC/owner"
notcov "batch: a main-busy owner that is a link runs the gate" mb "ANT_TEST_LAND is not the owner of the main-busy claim"
# Review r1 M1: an uncommitted logs_dir= does not move the claim that is read.
rm -rf "$MBC"; mkdir -p "$T/forge/detach/main-busy.d"; printf '%s\n' "$WLB" > "$T/forge/detach/main-busy.d/owner"
cp .ant/config "$T/cfg-mk"; printf 'logs_dir=%s\n' "$T/forge" >> .ant/config
notcov "batch: an uncommitted logs_dir= does not move the claim the marker is checked against" mb "ANT_TEST_LAND is not the owner of the main-busy claim"
cp "$T/cfg-mk" .ant/config
unset ANT_TEST_LAND
mkdir -p "$MBC"; printf '%s\n' "$WLB" > "$MBC/owner"
check "batch: with the marker set to the claim's owner, a top's passing report covers the gate" \
  'ANT_TEST_LAND="$WLB" scripts/commit.sh --change mb -q -m "feat: mb" -- smb >"$T/omb" 2>&1 && git cat-file -e HEAD:smb && grep -q "^commit.sh: gate covered by the batch run on ${TT:0:12} (EVIDENCE layer suite)" "$T/omb" || { cat "$T/omb"; false; }'
check "batch: a covered member keeps its Evidence-batch trailer" \
  'grep -qxF "Evidence-batch: $GOOD" <<<"$(git log -1 --format="%(trailers:only)")"'
rm -rf .ant/work/topb "$MBC"
# Review r1 L3 / sonnet LOW-1: the real path -- a member committed from a linked
# worktree, logs_dir=logs committed, the claim held in the main checkout.
printf 'gate=false\ngate_covered_by=suite\nbatch_land_env=ANT_TEST_LAND\nlogs_dir=logs\n' > .ant/config; git commit -q --no-verify -m "fixture: marker, logs_dir" -- .ant/config
git worktree add -q --detach "$T/wt-ml" HEAD; cd "$T/wt-ml" || exit 2
start ml; echo sml > sml; approve ml auto; mbev ml; TL="$(git rev-parse 'HEAD^{tree}')"
mline ml "member 1 of 2 (ml, topl) -- layers ran on tree $TL in the run of topl at $AT"; TT="$TL" topev . topl ml
mkdir -p logs/detach/main-busy.d; printf '%s\n' "$WLB" > logs/detach/main-busy.d/owner
ANT_TEST_LAND="$WLB" notcov "batch: a claim in the linked worktree, not the main checkout, runs the gate" ml "ANT_TEST_LAND is not the owner of the main-busy claim"
rm -rf logs; mkdir -p "$S/logs/detach/main-busy.d"; printf '%s\n' "$WLB" > "$S/logs/detach/main-busy.d/owner"
check "batch: from a linked worktree, logs_dir=logs and the claim in the main checkout cover the gate" \
  'ANT_TEST_LAND="$WLB" scripts/commit.sh --change ml -q -m "feat: ml" -- sml >"$T/oml" 2>&1 && git cat-file -e HEAD:sml && grep -q "^commit.sh: gate covered by the batch run on ${TL:0:12}" "$T/oml" || { cat "$T/oml"; false; }'
cd "$S" || exit 2; git worktree remove --force "$T/wt-ml"; rm -rf "$S/logs"
printf 'gate=false\ngate_covered_by=suite\n' > .ant/config; git commit -q --no-verify -m "fixture: no marker" -- .ant/config
# The top's report lives in its own worktree, as a batch land finds it.
start mc; echo smc > smc; approve mc auto; mbev mc
git worktree add -q --detach "$T/wt-topc" HEAD
mline mc "member 1 of 2 (mc, topc) -- layers ran on tree $TT in the run of topc at $AT"; topev "$T/wt-topc" topc mc
check "batch: a top's passing report in another worktree covers the gate" \
  'scripts/commit.sh --change mc -q -m "feat: mc" -- smc >"$T/omc" 2>&1 && git cat-file -e HEAD:smc && grep -q "gate covered by the batch run on ${TT:0:12}" "$T/omc" || { cat "$T/omc"; false; }'
git worktree remove --force "$T/wt-topc"
start md; echo smd > smd; approve md auto; mbev md
mline md "member 1 of 2 (md, topd) -- layers ran on tree $TT in the run of topd at $AT"
d="$T/stranger"; git init -q "$d"; topev "$d" topd md
notcov "batch: a top report in a repository that is not a worktree of this one does not count" md "no report of topd in a worktree of this repository"
git worktree add -q --detach "$T/wt-lk" HEAD; mkdir -p "$T/elsewhere"; topev "$T/elsewhere" topd md; rm -rf "$T/wt-lk/.ant"; ln -s "$T/elsewhere/.ant" "$T/wt-lk/.ant"
notcov "batch: a top report behind a link above its record does not count" md "no report of topd in a worktree of this repository"
git worktree remove --force "$T/wt-lk"
rm -rf "$d" .ant/work/md smd
start nine; echo s9 > s9; echo theirs9 > other9; approve nine auto; evidence nine PASS "none"
check "--change: a committed tree other than the EVIDENCE's runs the gate" \
  '! scripts/commit.sh --change nine -q -m "feat: s9" -- s9 >/dev/null 2>"$T/o9" && grep -q "gate RED" "$T/o9" && ! git cat-file -e HEAD:s9 2>/dev/null'
rm -f other9; evidence nine PASS "none"
check "--change: a gate named by --gate is not the one the layers cover, so it runs" \
  '! scripts/commit.sh --gate false --change nine -q -m "feat: s9" -- s9 >/dev/null 2>"$T/o14" && grep -q "gate RED" "$T/o14"'
# The gate keys are read only when they match HEAD's (S-commit-011), so each
# case commits its config as a fixture, and the EVIDENCE is taken again on
# the tree that now carries it.
setconf(){ printf "$1" > .ant/config; git commit -q --no-verify -m "fixture: config" -- .ant/config; }
setconf 'gate=false\ngate_covered_by=e2e\n'; evidence nine PASS "none"
check "--change: a covering layer that did not pass runs the gate" \
  '! scripts/commit.sh --change nine -q -m "feat: s9" -- s9 >/dev/null 2>"$T/o10" && grep -q "gate RED" "$T/o10"'
cp .ant/work/nine/EVIDENCE.md "$T/e9"
before_last .ant/work/nine/EVIDENCE.md $'\n## Notes\n\n| layer | tier | expect | result | rc | time | log |\n|---|---|---|---|---|---|---|\n| e2e | 2 | pass | pass | 0 | 1s | old-e2e.log |\n\n'
check "--change: a layer table quoted in the notes cannot cover the gate" \
  '! scripts/commit.sh --change nine -q -m "feat: s9" -- s9 >/dev/null 2>"$T/o15" && grep -q "gate RED" "$T/o15"'
cp "$T/e9" .ant/work/nine/EVIDENCE.md
setconf 'gate=false\ngate_covered_by=suite e2e\n'; evidence nine PASS "none"
check "--change: with several covering layers, one that did not pass runs the gate" \
  '! scripts/commit.sh --change nine -q -m "feat: s9" -- s9 >/dev/null 2>"$T/o12" && grep -q "gate RED" "$T/o12"'
setconf 'gate=false\ngate_covered_by=suite suite\n'; evidence nine PASS "none"
check "--change: with several covering layers, all passed, the gate is not run" \
  'scripts/commit.sh --change nine -q -m "feat: s9" -- s9 >"$T/o13" 2>&1 && grep -q "gate covered by EVIDENCE layer suite suite on this tree" "$T/o13" || { cat "$T/o13"; false; }'
git reset -q --soft HEAD~1 && git reset -q && evidence nine PASS "none"
setconf 'gate=false\n'; evidence nine PASS "none"
check "--change: without gate_covered_by the gate runs" \
  '! scripts/commit.sh --change nine -q -m "feat: s9" -- s9 >/dev/null 2>"$T/o11" && grep -q "gate RED" "$T/o11"'
git checkout -q -- .ant/config

cd "$R" || exit 2

# install-hook: the hook must RUN. Written by hand it did not: without chmod +x
# git skips it with a hint and the commit exits 0; in a worktree `.git` is a
# file; under core.hooksPath git never looks in .git/hooks at all.
refused_by_hook() {  # $1 = dir, $2 = file -- prints 1 when the hook said no
  ( cd "$1" && echo x > "$2" && git add "$2" && gitc commit -qm "$2" ) > "$T/rh" 2>&1 && { echo 0; return; }
  grep -c "commit refused" "$T/rh"
}
( gitc worktree add -q "$T/wt" ) >/dev/null 2>&1
cp -p scripts/* "$T/wt/scripts/" 2>/dev/null || { mkdir -p "$T/wt/scripts"; cp -p scripts/* "$T/wt/scripts/"; }
check "install-hook: installs from a worktree (.git is a file there)" '( cd "$T/wt" && scripts/install-hook.sh >/dev/null 2>&1 )'
check "and the worktree's bare commit is refused by it" '[ "$(refused_by_hook "$T/wt" w)" = 1 ]'
git config core.hooksPath .githooks
check "install-hook: installs under core.hooksPath" 'scripts/install-hook.sh >/dev/null 2>&1 && [ -x .githooks/pre-commit ]'
check "and that bare commit is refused by it" '[ "$(refused_by_hook "$R" h)" = 1 ]'
git config --unset core.hooksPath
printf '#!/bin/sh\necho theirs\n' > "$(git rev-parse --git-path hooks)/pre-commit"
check "install-hook: will not overwrite a hook it did not write" '! scripts/install-hook.sh >/dev/null 2>&1'
check "and leaves it as it was" '[ "$(sed -n 2p "$(git rev-parse --git-path hooks)/pre-commit")" = "echo theirs" ]'

# @N-commit-003
# Retroactive security review (opus, 2026-10-27): an exported MAKEFLAGS=i
# made make ignore every failing recipe, so a red make-based gate passed.
printf 'gate:\n\tfalse\n' > gate.mk; echo m > mf
check "an exported MAKEFLAGS does not turn a red make gate green" \
  '! MAKEFLAGS=i scripts/commit.sh --gate "make -s -f gate.mk gate" -q -m "feat: mf" -- mf >/dev/null 2>&1 && ! git log -1 --format=%s | grep -q "feat: mf"'
rm -f gate.mk mf
echo g > gf; printf 'gate:\n\tfalse\n' > gate.mk
check "an exported GNUMAKEFLAGS does not turn a red make gate green" \
  '! GNUMAKEFLAGS=i scripts/commit.sh --gate "make -s -f gate.mk gate" -q -m "feat: gf" -- gf >/dev/null 2>&1 && ! git log -1 --format=%s | grep -q "feat: gf"'
check "a variable the allow-list does not name never reaches the gate" \
  'PROBE_GATE_ENV=1 scripts/commit.sh --gate "[ -z \"\${PROBE_GATE_ENV:-}\" ]" -q -m "feat: gf" -- gf >/dev/null 2>&1 && git log -1 --format=%s | grep -q "feat: gf"'
rm -f gate.mk

# @S-commit-009
# Backlog P3 (2026-10-27): red_paths admits every *.test.sh, so a gate's own
# test changed to `exit 0` could leave as (red) -- nothing ran it.
R9=$(mkrepo red9); cd "$R9" || exit 2
mkdir -p tests; echo a > a; scripts/commit.sh --gate true -q -m "chore: base" -- a >/dev/null 2>&1
printf 'red_paths=^tests/\nred_run=\\.test\\.sh$\n' > .ant/config
scripts/commit.sh --gate true -q -m "chore: config" -- .ant/config >/dev/null 2>&1
nr() { git rev-list --count HEAD; }
printf 'exit 0\n' > tests/g.test.sh
check "red: a red_run test that passes commits nothing, and says so" \
  'b="$(nr)"; ! scripts/commit.sh --gate true --red -q -m "test: g (red)" -- tests/g.test.sh >/dev/null 2>"$T/r9a" && [ "$(nr)" = "$b" ] && grep -q "tests/g.test.sh passes" "$T/r9a"'
printf 'exit 1\n' > tests/g.test.sh
check "red: a red_run test that fails commits as before" \
  'scripts/commit.sh --gate true --red -q -m "test: g (red)" -- tests/g.test.sh >/dev/null 2>"$T/r9b" || { cat "$T/r9b"; false; }'
printf '[ -z "${PROBE_RED_ENV:-}" ]\n' > tests/e.test.sh
check "red: the test runs in the gate's environment, not the caller's" \
  'b="$(nr)"; ! PROBE_RED_ENV=1 scripts/commit.sh --gate true --red -q -m "test: e (red)" -- tests/e.test.sh >/dev/null 2>&1 && [ "$(nr)" = "$b" ]'
printf 'exit 0\n' > tests/other_test.py
check "red: a file red_run does not name is not run" \
  'scripts/commit.sh --gate true --red -q -m "test: p (red)" -- tests/other_test.py >/dev/null 2>&1'
git rm -q --cached tests/g.test.sh; rm -f tests/g.test.sh
check "red: a red commit removes no test" \
  'b="$(nr)"; ! scripts/commit.sh --gate true --red -q -m "test: rm (red)" -- tests/g.test.sh >/dev/null 2>"$T/r9c" && [ "$(nr)" = "$b" ] && grep -q "tests/g.test.sh is removed" "$T/r9c"'
git reset -q HEAD -- tests/g.test.sh; git checkout -q -- tests/g.test.sh
printf 'red_paths=^tests/\n' > .ant/config; printf 'exit 0\n' > tests/g.test.sh
check "red: an uncommitted edit that drops red_run does not stop HEAD's from running" \
  'b="$(nr)"; ! scripts/commit.sh --gate true --red -q -m "test: g2 (red)" -- tests/g.test.sh >/dev/null 2>&1 && [ "$(nr)" = "$b" ]'
printf 'cat >/dev/null; exit 1\n' > tests/a.test.sh; printf 'exit 0\n' > tests/z.test.sh
check "red: a test that reads stdin does not hide the files after it" \
  'b="$(nr)"; ! scripts/commit.sh --gate true --red -q -m "test: az (red)" -- tests/a.test.sh tests/z.test.sh >/dev/null 2>"$T/r9d" </dev/null && [ "$(nr)" = "$b" ] && grep -q "tests/z.test.sh passes" "$T/r9d"'
ln -s missing-target tests/dangling.test.sh
check "red: a symlink whose target is missing is not read as a removal" \
  '! scripts/commit.sh --gate true --red -q -m "test: l (red)" -- tests/dangling.test.sh >/dev/null 2>"$T/r9e"; ! grep -q "is removed" "$T/r9e"'
rm -f tests/dangling.test.sh tests/a.test.sh tests/z.test.sh
printf 'printf "exit 0\\n" > "$0"\nexit 1\n' > tests/s.test.sh
check "red: a test that rewrites itself while it runs commits nothing" \
  'b="$(nr)"; ! scripts/commit.sh --gate true --red -q -m "test: s (red)" -- tests/s.test.sh >/dev/null 2>"$T/r9f" && [ "$(nr)" = "$b" ] && grep -q "changed while" "$T/r9f"'
rm -f tests/s.test.sh
printf 'red_paths=^tests/|\\.test\\.sh$\nred_run=\\.test\\.sh$\n' > .ant/config
scripts/commit.sh --gate true -q -m "chore: top-level tests" -- .ant/config >/dev/null 2>&1
printf 'exit 0\n' > ./-x.test.sh
check "red: a name that starts with a dash is run as a file, not an option" \
  'b="$(nr)"; ! scripts/commit.sh --gate true --red -q -m "test: d (red)" -- ./-x.test.sh >/dev/null 2>"$T/r9g" && [ "$(nr)" = "$b" ] && grep -q "passes" "$T/r9g"'
cd "$R" || exit 2

# @S-commit-010
# The gate used to come from COMMIT_GATE first: one `export COMMIT_GATE=true`
# and every later commit skipped the gate, with nothing in the command to say so.
R10=$(mkrepo gate10)
cd "$R10" || exit 2
scripts/install-hook.sh >/dev/null 2>&1
mkdir -p .ant; printf 'gate=false\n' > .ant/config
echo g1 > g1
check "--gate names the gate on the command line, in place of gate=" \
  'scripts/commit.sh --gate true -q -m "feat: g1" -- g1 >/dev/null 2>"$T/g1" && git cat-file -e HEAD:g1 || { cat "$T/g1"; false; }'
printf 'gate=true\n' > .ant/config; echo g2 > g2
check "--gate with a red gate commits nothing, though gate= is green" \
  '! scripts/commit.sh --gate false -q -m "feat: g2" -- g2 >/dev/null 2>&1 && ! git cat-file -e HEAD:g2 2>/dev/null'
printf 'gate=touch gate-ran\n' > .ant/config; echo g3 > g3
check "an exported COMMIT_GATE is refused, and no gate runs" \
  '! COMMIT_GATE=true scripts/commit.sh -q -m "feat: g3" -- g3 >/dev/null 2>"$T/g3" && ! git cat-file -e HEAD:g3 2>/dev/null && [ ! -e gate-ran ] && grep -q "COMMIT_GATE is not read -- name the gate with --gate" "$T/g3"'
check "an exported COMMIT_GATE that is empty is refused too" \
  '! COMMIT_GATE= scripts/commit.sh -q -m "feat: g3" -- g3 >/dev/null 2>"$T/g4" && ! git cat-file -e HEAD:g3 2>/dev/null && [ ! -e gate-ran ] && grep -q "COMMIT_GATE is not read" "$T/g4"'

# @S-commit-011
# An uncommitted gate=true replaced the gate on every later commit, unseen in
# the command -- the same shape as COMMIT_GATE, from a file instead.
R11=$(mkrepo gate11)
cd "$R11" || exit 2
scripts/install-hook.sh >/dev/null 2>&1
mkdir -p .ant; printf 'gate=touch gate-ran; false\n' > .ant/config
git add .ant/config; git commit -q --no-verify -m "chore: config"
echo h1 > h1
printf 'gate=true\n' > .ant/config
check "an uncommitted gate= is refused, and no gate runs" \
  '! scripts/commit.sh -q -m "feat: h1" -- h1 >/dev/null 2>"$T/h1" && ! git cat-file -e HEAD:h1 2>/dev/null && [ ! -e gate-ran ] && grep -q "uncommitted gate=" "$T/h1"'
check "with --gate it commits, the config change included" \
  'scripts/commit.sh --gate true -q -m "chore: gate" -- .ant/config h1 >/dev/null 2>"$T/h2" && git cat-file -e HEAD:h1 || { cat "$T/h2"; false; }'
check "the committed gate= is then read as before" \
  'echo h3 > h3 && scripts/commit.sh -q -m "feat: h3" -- h3 >/dev/null 2>&1 && git cat-file -e HEAD:h3'
for k in gate_covered_by=ci batch_land_env=WT_X gate_env=LD_PRELOAD secret_scan=true secret_scan_found_rc=7; do
  printf 'gate=true\n%s\n' "$k" > .ant/config; echo "$k" > h4
  check "an uncommitted ${k%%=*}= is refused" \
    '! scripts/commit.sh -q -m "feat: h4" -- h4 >/dev/null 2>"$T/h4" && ! git cat-file -e HEAD:h4 2>/dev/null && grep -q "uncommitted ${k%%=*}=" "$T/h4"'
done
# pin181 L3: the values come from a file; the refusal prints them clean.
printf 'gate=true\ngate_env=A\033[31mB\xe2\x80\xaeC\n' > .ant/config; echo hx > h4
# shellcheck disable=SC2034  # read in the check string below
ESC=$'\033' RLO=$'\xe2\x80\xae'
check "an uncommitted key's refusal prints its value without control or bidi characters" \
  '! scripts/commit.sh -q -m "feat: h4" -- h4 >/dev/null 2>"$T/h4x" && grep -q "uncommitted gate_env= (.A\[31mBC., HEAD" "$T/h4x" && ! LC_ALL=C grep -qF -e "$ESC" -e "$RLO" "$T/h4x" || { cat -v "$T/h4x"; false; }'
for k in gate_env=LD_PRELOAD secret_scan=true; do
  printf 'gate=true\n%s\n' "$k" > .ant/config; echo "$k" > h4
  check "with --gate an uncommitted ${k%%=*}= is still refused" \
    '! scripts/commit.sh --gate true -q -m "feat: h4" -- h4 >/dev/null 2>"$T/h5" && ! git cat-file -e HEAD:h4 2>/dev/null && grep -q "uncommitted ${k%%=*}=.*among the named paths" "$T/h5"'
done
printf 'gate=true\ngate_env=PROBE_X\n' > .ant/config; echo h6 > h6
check "an uncommitted gate_env= commits when .ant/config is named" \
  'scripts/commit.sh -q -m "chore: gate_env" -- .ant/config h6 >/dev/null 2>"$T/h6" && git cat-file -e HEAD:h6 || { cat "$T/h6"; false; }'
printf 'gate=true\nsecret_scan=! grep -q SECRET[X]\n' > .ant/config
scripts/commit.sh --gate true -q -m "chore: scan" -- .ant/config >/dev/null 2>&1
mkdir -p .git/info; printf '* diff=nul\n' > .git/info/attributes; git config diff.nul.textconv true
echo SECRETX > h7
check "a textconv driver does not hide a file from the secret scan" \
  '! scripts/commit.sh -q -m "feat: h7" -- h7 >/dev/null 2>"$T/h7" && ! git cat-file -e HEAD:h7 2>/dev/null && grep -q "found a secret" "$T/h7"'
git config --unset diff.nul.textconv; printf '* -diff\n' > .git/info/attributes
check "a -diff attribute does not hide a file from the secret scan" \
  '! scripts/commit.sh -q -m "feat: h7" -- h7 >/dev/null 2>"$T/h7" && ! git cat-file -e HEAD:h7 2>/dev/null && grep -q "found a secret" "$T/h7"'
rm -f .git/info/attributes
printf 'exit 0\n' > "$T/be0.sh"
check "BASH_ENV does not reach the secret scan" \
  '! BASH_ENV="$T/be0.sh" scripts/commit.sh -q -m "feat: h7" -- h7 >/dev/null 2>&1 && ! git cat-file -e HEAD:h7 2>/dev/null'
check "an exported function does not reach the secret scan" \
  '! bash -c '"'"'grep(){ cat >/dev/null; return 1; }; export -f grep; exec scripts/commit.sh -q -m "feat: h7" -- h7'"'"' >/dev/null 2>&1 && ! git cat-file -e HEAD:h7 2>/dev/null'
rm -f h7
# @S-secret-scan-005 -- the plugin's half: a scanner reading whole files reads
# them from SECRET_SCAN_REV; a repo's own scanner tests the rest.
printf 'gate=true\nsecret_scan=grep -q SECRET[X] <<<"$(git cat-file blob "$SECRET_SCAN_REV:h8")" && exit 1; exit 0\n' > .ant/config
scripts/commit.sh --gate true -q -m "chore: blob scan" -- .ant/config >/dev/null 2>&1
echo SECRETX-8 > h8; git replace "$(git hash-object -w h8)" "$(echo clean | git hash-object -w --stdin)"
check "a replace ref does not show the scanner a clean blob" \
  '! scripts/commit.sh -q -m "feat: h8" -- h8 >/dev/null 2>&1 && ! git cat-file -e HEAD:h8 2>/dev/null'
git replace -d "$(git hash-object h8)" >/dev/null; rm -f h8
git show HEAD:.ant/config > .ant/config; printf 'logs_dir=.ant/work/logs\n' >> .ant/config
# Red once under load (2026-11-24) with its output discarded, green on every
# rerun: it now prints what commit.sh said, so the next red names its reason.
check "a key that does not choose the gate may differ" \
  'scripts/commit.sh -q -m "feat: h4" -- h4 >"$T/h4k" 2>&1 && git cat-file -e HEAD:h4 || { sed "s/^/     /" "$T/h4k"; false; }'
git checkout -q -- .ant/config

# @S-commit-012
# The caller's bash ran first: an exported function or BASH_ENV rewrote
# commit.sh before its first line, and a red gate committed.
printf 'gate=false\n' > .ant/config; git add .ant/config; git commit -q --no-verify -m "chore: red gate"
printf 'echo ran-bash-env >&2\n' > "$T/be.sh"
echo i1 > i1
check "an exported function named sed does not reach commit.sh" \
  '! bash -c '"'"'sed(){ if [ "$2" = "s/^gate=//p" ]; then echo true; else command sed "$@"; fi; }; export -f sed; exec scripts/commit.sh -q -m "feat: i1" -- i1'"'"' >/dev/null 2>&1 && ! git cat-file -e HEAD:i1 2>/dev/null'
check "an exported function named env does not reach commit.sh" \
  '! bash -c '"'"'env(){ true; }; export -f env; exec scripts/commit.sh -q -m "feat: i1" -- i1'"'"' >/dev/null 2>&1 && ! git cat-file -e HEAD:i1 2>/dev/null'
check "BASH_ENV is not read" \
  '! BASH_ENV="$T/be.sh" scripts/commit.sh -q -m "feat: i1" -- i1 >/dev/null 2>"$T/i1" && ! grep -q ran-bash-env "$T/i1"'
check "run as bash scripts/commit.sh, it restarts under bash -p (best effort)" \
  '! bash -c '"'"'env(){ true; }; export -f env; exec bash scripts/commit.sh -q -m "feat: i1" -- i1'"'"' >/dev/null 2>&1 && ! git cat-file -e HEAD:i1 2>/dev/null'
for v in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_EXEC_PATH LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH; do
  # macOS removes DYLD_* from the environment of a system binary such as bash
  # before the script starts: there the variable cannot reach commit.sh at all,
  # so there is nothing to refuse and nothing to test.
  if ! env "$v=x" bash -c 'eval "[ -n \"\${$1+x}\" ]"' _ "$v" 2>/dev/null; then
    skipped="${skipped:+$skipped, }$v (this system strips it before a script runs)"; nskip=$((nskip + 1)); continue
  fi
  check "an exported $v is refused, and no gate runs" \
    '! env "$v=$PWD/.git" scripts/commit.sh --gate "touch gate-ran" -q -m "feat: i1" -- i1 >/dev/null 2>"$T/i2" && [ ! -e gate-ran ] && ! git cat-file -e HEAD:i1 2>/dev/null && grep -q "$v is set" "$T/i2"'
done
cd "$R" || exit 2

# @S-commit-013
# A change that lands after others landed (a worktree rebased, then applied to
# the mainline): the base its EVIDENCE ran against stands for the recorded
# one, so another change's feature, Revisions line and decision stay out.
L="$T/land"; mkdir -p "$L/scripts"
cp "$SRC/commit.sh" "$SRC/install-hook.sh" "$SRC/pre-commit.hook" "$L/scripts/"
cd "$L" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
printf '.ant/work/\n' > .gitignore; echo seed > seed
mkdir -p .ant specs/features specs/decisions; printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
git add .gitignore seed .ant && git commit -q --no-verify -m seed
scripts/install-hook.sh >/dev/null 2>&1
mkdir -p .ant/work/landed; git rev-parse HEAD > .ant/work/landed/base
lf() {  # <slug> <id> <revision>
  printf '# Feature: %s\n\n```gherkin\nFeature: %s\n  @%s\n  Scenario: %s\n    Then it holds\n```\n\n## Revisions\n%s\n' "$1" "$1" "$2" "$2" "$3" > "specs/features/$1.md"
}
lf other S-other-001 "- 2026-11-30 · +S-other-001 · D-9"; echo d > specs/decisions/D-9-other.md
git add -A; git commit -q --no-verify -m "another change lands"; M1="$(git rev-parse HEAD)"
echo w > w; lf mine S-mine-001 "- 2026-11-30 · +S-mine-001 · decision: none -- mine"
# What ant change approve writes against the change's base (M1 after the rebase).
{ echo "mode auto"; echo "time x"; echo "gauntlet $(git hash-object .ant/gauntlet.conf)"; echo "feature specs/features/mine.md $(git hash-object specs/features/mine.md)"; } > .ant/work/landed/approval
lev() {  # <base line or nothing>
  local idx tree; idx="$(mktemp)"
  GIT_INDEX_FILE="$idx" git read-tree HEAD && GIT_INDEX_FILE="$idx" git add -A -- . && tree="$(GIT_INDEX_FILE="$idx" git write-tree)"; rm -f "$idx"
  { printf '# EVIDENCE: landed\n\n- run: 2026-11-30T00:00:00Z, tier 2, `ant evidence landed --tier 2`\n- source tree %s (HEAD x)\n' "$tree"
    [ -z "$1" ] || printf '%s\n' "$1"
    printf -- '- scenarios: +S-mine-001\n\n| layer | tier | expect | result | rc | time | log |\n|---|---|---|---|---|---|---|\n'
    printf '| suite | 1 | pass | pass | 0 | 0s | logs/ant/x/suite.log |\n\nverdict: PASS (1 run, 0 not run)\n'; } > .ant/work/landed/EVIDENCE.md
}
lev "- base: $(git commit-tree "$(git hash-object -t tree /dev/null)" -m unrelated) (merge-base with main; recorded x; branch)"
check "--change: a base line that is not a descendant of the recorded base is ignored" \
  '! scripts/commit.sh --gate true --change landed -q -m "feat: mine" -- w specs/features/mine.md >/dev/null 2>"$T/l0" && grep -q "drifted since approval" "$T/l0" || { cat "$T/l0"; false; }'
lev "- base: $M1 (merge-base with main; recorded $(cut -c1-12 .ant/work/landed/base); branch)"
check "--change: the EVIDENCE's base stands for the recorded one; another change's decision stays out" \
  'scripts/commit.sh --gate true --change landed -q -m "feat: mine" -- w specs/features/mine.md >/dev/null 2>"$T/l1" && git log -1 --format=%B > "$T/lb" && grep -qx "Decision: none -- mine" "$T/lb" && ! grep -q "D-9" "$T/lb" && grep -qx "Spec-scenarios: +S-mine-001" "$T/lb" || { cat "$T/l1" "$T/lb"; false; }'
# @S-commit-014
check "--change: an approval with no outcome line leaves no Outcome trailer" '! grep -q "^Outcome" "$T/lb"'
mkdir -p .ant/work/aim; git rev-parse HEAD > .ant/work/aim/base
echo a > a; lf aim S-aim-001 "- 2026-12-07 · +S-aim-001 · decision: none -- aim"
printf 'Outcome: an admin sees the export finish\nNot: no new format\n' > .ant/work/aim/outcome
{ echo "mode auto"; echo "time x"; echo "gauntlet $(git hash-object .ant/gauntlet.conf)"; echo "feature specs/features/aim.md $(git hash-object specs/features/aim.md)"; echo "outcome $(git hash-object .ant/work/aim/outcome)"; } > .ant/work/aim/approval
aev() {
  local idx tree; idx="$(mktemp)"
  GIT_INDEX_FILE="$idx" git read-tree HEAD && GIT_INDEX_FILE="$idx" git add -A -- . && tree="$(GIT_INDEX_FILE="$idx" git write-tree)"; rm -f "$idx"
  { printf '# EVIDENCE: aim\n\n- run: 2026-12-07T00:00:00Z, tier 2, `ant evidence aim --tier 2`\n- source tree %s (HEAD x)\n' "$tree"
    printf -- '- scenarios: +S-aim-001\n\n| layer | tier | expect | result | rc | time | log |\n|---|---|---|---|---|---|---|\n'
    printf '| suite | 1 | pass | pass | 0 | 0s | logs/ant/x/suite.log |\n'
    [ "$1" = - ] || printf '| outcome | 2 | walk | INCONCLUSIVE: needs: an admin account on dev | | | %s |\n' "$1"
    printf '\nverdict: PASS (1 run, 0 not run)\n'; } > .ant/work/aim/EVIDENCE.md
}
AH="outcome $(git hash-object .ant/work/aim/outcome)"
aev "outcome 0123456789012345678901234567890123456789"
check "--change: an EVIDENCE that walked another outcome commits nothing" \
  '! scripts/commit.sh --gate true --change aim -q -m "feat: aim" -- a specs/features/aim.md >/dev/null 2>"$T/o2" && grep -q "walked another outcome" "$T/o2" || { cat "$T/o2"; false; }'
aev -
check "--change: an approved outcome with no walk row in the EVIDENCE commits nothing" \
  '! scripts/commit.sh --gate true --change aim -q -m "feat: aim" -- a specs/features/aim.md >/dev/null 2>"$T/o3" && grep -q "no outcome row" "$T/o3" || { cat "$T/o3"; false; }'
cp .ant/work/aim/outcome "$T/aim.outcome"; head -c 5000 /dev/zero | tr "\0" a >> .ant/work/aim/outcome
check "--change: an outcome file over 4096 bytes commits nothing" \
  '! scripts/commit.sh --gate true --change aim -q -m "feat: aim" -- a specs/features/aim.md >/dev/null 2>"$T/o4" && grep -q "outcome.*not read" "$T/o4" || { cat "$T/o4"; false; }'
\cp -f "$T/aim.outcome" .ant/work/aim/outcome
aev "$AH"; cp .ant/work/aim/outcome "$T/aim.outcome"; echo "Not: changed" >> .ant/work/aim/outcome
check "--change: an outcome edited after approval commits nothing" \
  '! scripts/commit.sh --gate true --change aim -q -m "feat: aim" -- a specs/features/aim.md >/dev/null 2>"$T/o0" && grep -q "drifted since approval (its outcome" "$T/o0" || { cat "$T/o0"; false; }'
\cp -f "$T/aim.outcome" .ant/work/aim/outcome
check "--change: the outcome, its Not and its walk leave as trailers; an unverified walk is debt" \
  'scripts/commit.sh --gate true --change aim -q -m "feat: aim" -- a specs/features/aim.md >/dev/null 2>"$T/o1" && t="$(git log -1 --format="%(trailers:only)")" && grep -qx "Outcome: an admin sees the export finish" <<<"$t" && grep -qx "Outcome-not: no new format" <<<"$t" && grep -qx "Outcome-walk: INCONCLUSIVE needs: an admin account on dev" <<<"$t" && grep -qx "Evidence-walk-debt: outcome -- needs: an admin account on dev (INCONCLUSIVE)" <<<"$t" || { cat "$T/o1"; git log -1 --format=%B; false; }'
# @S-commit-016 -- the land path: --change with commit_msg_ascii=on and an ASCII
# --trailer, as a worktree script passes "Worktree: <name>".
mkdir -p .ant/work/tra; git rev-parse HEAD > .ant/work/tra/base
echo t > t; lf tra S-tra-001 "- 2026-12-26 · +S-tra-001 · decision: none -- tra"
printf 'commit_msg_ascii=on\n' >> .ant/config
{ echo "mode auto"; echo "time x"; echo "gauntlet $(git hash-object .ant/gauntlet.conf)"; echo "feature specs/features/tra.md $(git hash-object specs/features/tra.md)"; } > .ant/work/tra/approval
idx="$(mktemp)"; GIT_INDEX_FILE="$idx" git read-tree HEAD && GIT_INDEX_FILE="$idx" git add -A -- . && ttree="$(GIT_INDEX_FILE="$idx" git write-tree)"; rm -f "$idx"
{ printf '# EVIDENCE: tra\n\n- run: 2026-12-26T00:00:00Z, tier 2, `ant evidence tra --tier 2`\n- source tree %s (HEAD x)\n' "$ttree"
  printf -- '- scenarios: +S-tra-001\n\n| layer | tier | expect | result | rc | time | log |\n|---|---|---|---|---|---|---|\n'
  printf '| suite | 1 | pass | pass | 0 | 0s | logs/ant/x/suite.log |\n\nverdict: PASS (1 run, 0 not run)\n'; } > .ant/work/tra/EVIDENCE.md
printf 'feat: \303\251 smuggled\n' > "$T/trbad"
# shellcheck disable=SC2034  # trh is read inside the check's quoted command
trh="$(git rev-parse HEAD)"
check "commit_msg_ascii=on: --change with a --trailer whose value is -F never reads the next word as a message file" \
  '! scripts/commit.sh --gate true --change tra -F - --trailer -F "$T/trbad" --no-verify -- t specs/features/tra.md .ant/config <<<"feat: tra" >/dev/null 2>"$T/tr0"; [ "$(git rev-parse HEAD)" = "$trh" ] || { cat "$T/tr0"; git log -1 --format=%B; false; }'
check "commit_msg_ascii=on: --change with an ASCII --trailer commits, the trailer in the trailer block" \
  'scripts/commit.sh --gate true --change tra -F - --trailer "Worktree: tra" -- t specs/features/tra.md .ant/config <<<"feat: tra" >/dev/null 2>"$T/tr1" && t="$(git log -1 --format="%(trailers:only)")" && grep -qx "Worktree: tra" <<<"$t" && grep -qx "Change: tra" <<<"$t" || { cat "$T/tr1"; git log -1 --format=%B; false; }'
cd "$R" || exit 2

# @S-commit-016 -- commit_msg_ascii=on: a message with a non-ASCII byte, or one
# commit.sh cannot read before the commit, commits nothing and runs no gate.
A=$(mkrepo ascii)
cd "$A" || exit 2
mkdir -p .ant; printf 'gate=touch gate-ran\n' > .ant/config
echo x > x; gitc add -A; gitc commit -q --no-verify -m "init"
an() { git rev-list --count HEAD; }
check "commit_msg_ascii unset: a non-ASCII message commits as before" \
  'echo 1 > x && scripts/commit.sh -q -m "feat: café" -- x >/dev/null 2>&1 && [ "$(an)" = 2 ]'
printf 'gate=touch gate-ran\ncommit_msg_ascii=on\n' > .ant/config; gitc add .ant/config; gitc commit -q --no-verify -m "ascii on"
rm -f gate-ran; echo 2 > x
check "commit_msg_ascii=on: an em-dash in -m commits nothing, runs no gate, names the line" \
  '! scripts/commit.sh -q -m "feat: one" -m "body — dash" -- x >/dev/null 2>"$T/as1" && [ "$(an)" = 3 ] && [ ! -e gate-ran ] && grep -q "commit_msg_ascii=on: the message has non-ASCII bytes" "$T/as1" && grep -q "line 3: body M-bM-^@M-^T dash" "$T/as1" || { cat "$T/as1"; false; }'
check "commit_msg_ascii=on: a non-ASCII -F - message commits nothing" \
  '! printf "feat: two\n\n\xe2\x86\x92 arrow\n" | scripts/commit.sh -q -F - -- x >/dev/null 2>"$T/as2" && [ "$(an)" = 3 ] && grep -q "line 3:" "$T/as2" || { cat "$T/as2"; false; }'
check "commit_msg_ascii=on: at most the first 5 such lines are shown" \
  '! scripts/commit.sh -q -m "feat: many" -m "$(printf "é%s\n" 1 2 3 4 5 6 7)" -- x >/dev/null 2>"$T/as7" && [ "$(grep -c "^  line " "$T/as7")" = 5 ] && grep -q "line 7: M-CM-)5" "$T/as7" || { cat "$T/as7"; false; }'
mkdir -p "$T/tmpd"
check "commit_msg_ascii=on: a refused -F - message leaves no copy in TMPDIR" \
  '! printf "feat: \xe2\x86\x92\n" | TMPDIR="$T/tmpd" scripts/commit.sh -q -F - -- x >/dev/null 2>&1 && [ "$(an)" = 3 ] && [ -z "$(ls -A "$T/tmpd")" ]'
check "commit_msg_ascii=on: a non-ASCII --floor-because is message text too" \
  '! scripts/commit.sh -q -m "feat: f" --floor-because "因為" -- x >/dev/null 2>"$T/as10" && [ "$(an)" = 3 ] && grep -q "Floor-override: " "$T/as10" || { cat "$T/as10"; false; }'
check "commit_msg_ascii=on: a CR byte is not ASCII text either" \
  '! scripts/commit.sh -q -m "$(printf "feat: cr\r")" -- x >/dev/null 2>&1 && [ "$(an)" = 3 ]'
check "commit_msg_ascii=on: --red is checked too" \
  '! scripts/commit.sh --red -q -m "test: é (red)" -- x >/dev/null 2>&1 && [ "$(an)" = 3 ] && [ ! -e gate-ran ]'
check "commit_msg_ascii=on: a message not given as -m or -F commits nothing, naming them" \
  '! scripts/commit.sh -q --message=feat:x -- x >/dev/null 2>"$T/as3" && ! scripts/commit.sh -q -mfeat:x -- x >/dev/null 2>&1 && ! scripts/commit.sh -q -C HEAD -- x >/dev/null 2>&1 && ! GIT_EDITOR=true scripts/commit.sh -q -- x >/dev/null 2>&1 && [ "$(an)" = 3 ] && grep -q "as -m <text> or -F <file>" "$T/as3" || { cat "$T/as3"; false; }'
check "commit_msg_ascii=on: an abbreviated long option, --trailer or --signoff next to an ASCII -m commits nothing" \
  '! scripts/commit.sh -q -m ok --mess="feat: é" -- x >/dev/null 2>"$T/as8" && ! scripts/commit.sh -q -m ok --trailer "Foo: →" -- x >/dev/null 2>&1 && ! scripts/commit.sh -q -m ok -s -- x >/dev/null 2>&1 && ! scripts/commit.sh -q -m ok --fix=HEAD -- x >/dev/null 2>&1 && [ "$(an)" = 3 ] && grep -qF -- "--mess=" "$T/as8" || { cat "$T/as8"; false; }'
check "commit_msg_ascii=on: a non-ASCII --trailer=, a non-ASCII second trailer, an abbreviated or valueless --trailer commit nothing, run no gate" \
  'rm -f gate-ran && ! scripts/commit.sh -q -m ok "--trailer=Foo: é" -- x >/dev/null 2>"$T/tt1" && ! scripts/commit.sh -q -m ok --trailer "Foo: ok" --trailer "Bar: →" -- x >/dev/null 2>"$T/tt2" && ! scripts/commit.sh -q -m ok --trai "Foo: ok" -- x >/dev/null 2>"$T/tt3" && ! scripts/commit.sh -q -m ok --trailer -- x >/dev/null 2>"$T/tt4" && [ "$(an)" = 3 ] && [ ! -e gate-ran ] && grep -q "line 3: Foo: M-CM-)" "$T/tt1" && grep -q "Bar: M-bM-^FM-^R" "$T/tt2" && grep -qF -- "--trai" "$T/tt3" && grep -qF -- "--trailer" "$T/tt4" || { cat "$T/tt1" "$T/tt2" "$T/tt3" "$T/tt4"; false; }'
check "commit_msg_ascii=on: ASCII --trailer values, separate, joined and repeated, commit as trailers" \
  'echo y > y && scripts/commit.sh -q -m "feat: tr" --trailer "Worktree: w1" "--trailer=Foo: bar" -- y >/dev/null 2>"$T/tt5" && [ "$(an)" = 4 ] && [ -e gate-ran ] && t="$(git log -1 --format="%(trailers:only)")" && grep -qx "Worktree: w1" <<<"$t" && grep -qx "Foo: bar" <<<"$t" || { cat "$T/tt5"; git log -1 --format=%B; false; }'
printf 'feat: checked\n' > "$T/msgf"
check "commit_msg_ascii=on: the -F file checked is the one committed, though the gate rewrites it" \
  'scripts/commit.sh -q --gate "printf \"feat: \\303\\251\\n\" > $T/msgf" -F "$T/msgf" -- x >/dev/null 2>"$T/as9" && [ "$(an)" = 5 ] && [ "$(git log -1 --format=%s)" = "feat: checked" ] || { cat "$T/as9"; git log -1 --format=%B; false; }'
echo 2b > x
check "commit_msg_ascii=on: an ASCII message commits, a dash value after -m is a message, not an option" \
  'scripts/commit.sh -q -m "feat: plain - ascii" -m "-C body" -- x >/dev/null 2>"$T/as4" && [ "$(an)" = 6 ] && [ -e gate-ran ] || { cat "$T/as4"; false; }'
printf 'gate=touch gate-ran\ncommit_msg_ascii=yes\n' > .ant/config; echo 3 > x
check "commit_msg_ascii=yes (not on or off) commits nothing, naming the key" \
  '! scripts/commit.sh -q -m "feat: y" -- x .ant/config >/dev/null 2>"$T/as5" && [ "$(an)" = 6 ] && grep -q "commit_msg_ascii= takes on or off" "$T/as5" || { cat "$T/as5"; false; }'
printf 'gate=touch gate-ran\ncommit_msg_ascii=off\n' > .ant/config
check "an uncommitted commit_msg_ascii= commits nothing unless .ant/config is named" \
  '! scripts/commit.sh -q -m "feat: é" -- x >/dev/null 2>"$T/as6" && [ "$(an)" = 6 ] && grep -q "uncommitted commit_msg_ascii=" "$T/as6" && scripts/commit.sh -q -m "feat: off é" -- x .ant/config >/dev/null 2>&1 && [ "$(an)" = 7 ] || { cat "$T/as6"; false; }'
cd "$R" || exit 2

# @S-commit-019 -- commit_msg_conventional=on: a subject that is not Conventional
# Commits commits nothing and runs no gate; commit_msg_subject_allow= adds shapes.
C=$(mkrepo conv)
cd "$C" || exit 2
mkdir -p .ant; printf 'gate=touch gate-ran\n' > .ant/config
echo x > x; gitc add -A; gitc commit -q --no-verify -m "init"
check "commit_msg_conventional unset: any subject commits as before" \
  'echo 1 > x && scripts/commit.sh -q -m "Update things" -- x >/dev/null 2>&1 && [ "$(an)" = 2 ]'
printf 'gate=touch gate-ran\ncommit_msg_conventional=on\n' > .ant/config; gitc add .ant/config; gitc commit -q --no-verify -m "conv on"
rm -f gate-ran; echo 2 > x
check "commit_msg_conventional=on: a plain subject commits nothing, runs no gate, names the subject and the form" \
  '! scripts/commit.sh -q -m "Update things" -m "body" -- x >/dev/null 2>"$T/cv1" && [ "$(an)" = 3 ] && [ ! -e gate-ran ] && grep -q "commit_msg_conventional=on: the subject is not a Conventional Commits subject" "$T/cv1" && grep -qx "  subject: Update things" "$T/cv1" && grep -qF "<type>[(<scope>)][!]: <description>" "$T/cv1" || { cat "$T/cv1"; false; }'
check "commit_msg_conventional=on: a wrong type, case, colon, scope or empty description commits nothing" \
  'for s in "feature: x" "Feat: x" "feat:x" "feat: " "feat(): x" "feat(a(b)): x" " feat: x" "feat!!: x" "wip"; do ! scripts/commit.sh -q -m "$s" -- x >/dev/null 2>&1 || { echo "committed: $s"; exit 1; }; done; [ "$(an)" = 3 ] && [ ! -e gate-ran ]'
check "commit_msg_conventional=on: the subject is the first non-blank line of the whole message" \
  '! scripts/commit.sh -q -m "" -m "Bad subject" -- x >/dev/null 2>"$T/cv2" && ! printf "\n\nbad\n\nfeat: hidden\n" | scripts/commit.sh -q -F - -- x >/dev/null 2>&1 && [ "$(an)" = 3 ] && grep -qF "Bad subject" "$T/cv2" || { cat "$T/cv2"; false; }'
check "commit_msg_conventional=on: --red is checked too" \
  '! scripts/commit.sh --red -q -m "oops (red)" -- x >/dev/null 2>&1 && [ "$(an)" = 3 ] && [ ! -e gate-ran ]'
check "commit_msg_conventional=on: a message not given as -m or -F commits nothing, naming them" \
  '! scripts/commit.sh -q -C HEAD -- x >/dev/null 2>"$T/cv3" && ! scripts/commit.sh -q --message=feat:x -- x >/dev/null 2>&1 && [ "$(an)" = 3 ] && grep -q "as -m <text> or -F <file>" "$T/cv3" || { cat "$T/cv3"; false; }'
check "commit_msg_conventional=on: Conventional subjects commit, scope, bang and leading blank lines included" \
  'scripts/commit.sh -q -m "feat: one" -- x >/dev/null 2>"$T/cv4" && echo 3 > x && scripts/commit.sh -q -m "fix(api-v2/x.y, ui core)!: two" -- x >/dev/null 2>>"$T/cv4" && echo 4 > x && printf "\n\nrefactor(core): three  \n\nbody\n" | scripts/commit.sh -q -F - -- x >/dev/null 2>>"$T/cv4" && [ "$(an)" = 6 ] && [ -e gate-ran ] || { cat "$T/cv4"; false; }'
printf 'gate=touch gate-ran\ncommit_msg_conventional=on\ncommit_msg_subject_allow=^Merge [a-z0-9][a-z0-9-]*: [^ ]\n' > .ant/config; gitc add .ant/config; gitc commit -q --no-verify -m "allow merge"
echo 5 > x
check "commit_msg_subject_allow=: a subject it matches commits, one it does not commits nothing" \
  '! scripts/commit.sh -q -m "Merge Wt1 land" -- x >/dev/null 2>&1 && [ "$(an)" = 7 ] && scripts/commit.sh -q -m "Merge wt-1: land it" -- x >/dev/null 2>"$T/cv5" && [ "$(an)" = 8 ] || { cat "$T/cv5"; false; }'
printf 'gate=touch gate-ran\ncommit_msg_conventional=on\ncommit_msg_subject_allow=(\n' > .ant/config; echo 6 > x
check "commit_msg_subject_allow= with an ERE grep cannot read commits nothing, naming the key" \
  '! scripts/commit.sh -q -m "feat: z" -- x .ant/config >/dev/null 2>"$T/cv6" && [ "$(an)" = 8 ] && grep -q "commit_msg_subject_allow=" "$T/cv6" || { cat "$T/cv6"; false; }'
printf 'gate=touch gate-ran\ncommit_msg_conventional=yes\n' > .ant/config
check "commit_msg_conventional=yes (not on or off) commits nothing, naming the key" \
  '! scripts/commit.sh -q -m "feat: y" -- x .ant/config >/dev/null 2>"$T/cv7" && [ "$(an)" = 8 ] && grep -q "commit_msg_conventional= takes on or off" "$T/cv7" || { cat "$T/cv7"; false; }'
printf 'gate=touch gate-ran\ncommit_msg_conventional=off\n' > .ant/config
check "an uncommitted commit_msg_conventional= or commit_msg_subject_allow= commits nothing unless .ant/config is named" \
  '! scripts/commit.sh -q -m "Plain" -- x >/dev/null 2>"$T/cv8" && grep -q "uncommitted commit_msg_conventional=" "$T/cv8" && printf "gate=touch gate-ran\ncommit_msg_conventional=on\n" > .ant/config && ! scripts/commit.sh -q -m "feat: q" -- x >/dev/null 2>"$T/cv9" && grep -q "uncommitted commit_msg_subject_allow=" "$T/cv9" && [ "$(an)" = 8 ] && printf "gate=touch gate-ran\ncommit_msg_conventional=off\n" > .ant/config && scripts/commit.sh -q -m "Plain off" -- x .ant/config >/dev/null 2>&1 && [ "$(an)" = 9 ] || { cat "$T/cv8" "$T/cv9"; false; }'
cd "$R" || exit 2

# @S-gate-stdout-005 -- gate_refuse_pipe=on: commit.sh's own status is the
# verdict (a --red commit runs no gate), so its stdout in a pipe is refused
# before anything is read or run; a file, logged.sh, detach.sh and a pipe into
# stdin commit as before. PIPESTATUS[0] is commit.sh's own rc.
P=$(mkrepo pipe)
cp "$SRC/logged.sh" "$SRC/detach.sh" "$SRC/lib-job-output.sh" "$P/scripts/"
cd "$P" || exit 2
pn() { git rev-list --count HEAD 2>/dev/null || echo 0; }
mkdir -p .ant; printf 'gate=touch gate-ran\ngate_refuse_pipe=on\nlogs_dir=%s\n' "$T/pipelogs" > .ant/config
echo 0 > p; gitc add .ant/config p; gitc commit -q --no-verify -m "chore: pipe repo"
echo 1 > p
check "gate_refuse_pipe=on: commit.sh | cat commits nothing, runs no gate, exits 2 naming commit.sh and logged.sh" \
  'scripts/commit.sh -q -m "feat: p1" -- p 2>"$T/pp1" | cat >/dev/null; rc=${PIPESTATUS[0]}; [ "$rc" = 2 ] && [ "$(pn)" = 1 ] && [ ! -e gate-ran ] && grep -q "scripts/commit.sh" "$T/pp1" && grep -q "scripts/logged.sh" "$T/pp1" || { echo "rc=$rc"; cat "$T/pp1"; false; }'
check "gate_refuse_pipe=on: a --red commit piped into tail commits nothing, exits 2" \
  'printf "test: p (red)\n" | scripts/commit.sh --red -q -F - -- p 2>"$T/pp2" | tail -1 >/dev/null; rc=${PIPESTATUS[1]}; [ "$rc" = 2 ] && [ "$(pn)" = 1 ] || { echo "rc=$rc"; cat "$T/pp2"; false; }'
check "gate_refuse_pipe=on: a command substitution commits nothing, exits 2" \
  'o="$(scripts/commit.sh -q -m "feat: p3" -- p 2>"$T/pp3")"; rc=$?; [ "$rc" = 2 ] && [ "$(pn)" = 1 ] && [ -z "$o" ] || { echo "rc=$rc"; cat "$T/pp3"; false; }'
check "gate_refuse_pipe=on: stdout to a file commits, with the message read from a pipe into stdin" \
  'printf "feat: p4\n" | scripts/commit.sh -q -F - -- p >"$T/pp4" 2>&1 && [ "$(pn)" = 2 ] && [ -e gate-ran ] || { cat "$T/pp4"; false; }'
echo 2 > p
check "gate_refuse_pipe=on: under scripts/logged.sh it commits" \
  'scripts/logged.sh pipecommit -- scripts/commit.sh -q -m "feat: p5" -- p >"$T/pp5" 2>&1 && [ "$(pn)" = 3 ] || { cat "$T/pp5" "$T/pipelogs/logged/pipecommit.log"; false; }'
echo 3 > p
check "gate_refuse_pipe=on: under scripts/detach.sh run it commits" \
  'scripts/detach.sh run pipecommit -- scripts/commit.sh -q -m "feat: p6" -- p >"$T/pp6" 2>&1 && scripts/detach.sh wait pipecommit 60 >>"$T/pp6" 2>&1 && [ "$(pn)" = 4 ] || { cat "$T/pp6"; false; }'
echo 4 > p
printf 'gate=touch gate-ran\nlogs_dir=%s\n' "$T/pipelogs" > .ant/config; gitc add .ant/config; gitc commit -q --no-verify -m "chore: key absent"
check "gate_refuse_pipe absent: commit.sh | cat commits as before" \
  'scripts/commit.sh -q -m "feat: p7" -- p 2>"$T/pp7" | cat >/dev/null; rc=${PIPESTATUS[0]}; [ "$rc" = 0 ] && [ "$(pn)" = 6 ] || { echo "rc=$rc"; cat "$T/pp7"; false; }'
echo 5 > p
printf 'gate=touch gate-ran\ngate_refuse_pipe=off\nlogs_dir=%s\n' "$T/pipelogs" > .ant/config
check "gate_refuse_pipe=off: commit.sh | cat commits as before" \
  'scripts/commit.sh -q -m "feat: p8" -- p .ant/config 2>"$T/pp8" | cat >/dev/null; rc=${PIPESTATUS[0]}; [ "$rc" = 0 ] && [ "$(pn)" = 7 ] || { echo "rc=$rc"; cat "$T/pp8"; false; }'
echo 6 > p
printf 'gate=touch gate-ran\ngate_refuse_pipe=yes\nlogs_dir=%s\n' "$T/pipelogs" > .ant/config
check "gate_refuse_pipe=yes (not on or off) commits nothing, exits 2 naming the key" \
  'scripts/commit.sh -q -m "feat: p9" -- p .ant/config >"$T/pp9" 2>&1; rc=$?; [ "$rc" = 2 ] && [ "$(pn)" = 7 ] && grep -q "gate_refuse_pipe= takes on or off" "$T/pp9" || { echo "rc=$rc"; cat "$T/pp9"; false; }'
cd "$R" || exit 2

# A skip must never read as a pass: it is on the last line, with its reason.
if [ "$nskip" -gt 0 ]; then echo "$pass passed, $fail failed, $nskip SKIPPED ($skipped)"; else echo "$pass passed, $fail failed"; fi
[ "$fail" -eq 0 ]
