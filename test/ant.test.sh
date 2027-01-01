#!/usr/bin/env bash
# bin/ant, every subcommand, in throwaway repos. Each command's last line is
# its verdict, so most cases read that line and the exit status.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A heavy slot of this suite's own (S-evidence-039): its fixtures' ant evidence
# never waits on, or holds up, a real run on this host.
export ANT_HEAVY_DIR="$T/heavy"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
# A change that states its outcome and has walked it (S-change-006, S-evidence-038).
newch() { "$ANT" change new "$1" --outcome "a user sees $1 work" >/dev/null 2>&1 && printf 'Outcome: VERIFIED ran %s in the fixture [outcome %s]\n' "$1" "$(git hash-object ".ant/work/$1/outcome")" > ".ant/work/$1/walk"; }

mkrepo() {
  local r="$T/$1"
  mkdir -p "$r"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t \
      && echo seed > seed && git add seed && git commit -q --no-verify -m seed ) >/dev/null 2>&1
  echo "$r"
}

# ---------------------------------------------------------------- help
check "no subcommand prints usage and exits 2" '"$ANT" > "$T/h" 2>&1; [ $? -eq 2 ] && grep -q "ant init" "$T/h"'
check "an unknown subcommand exits 2" '"$ANT" frobnicate >/dev/null 2>&1; [ $? -eq 2 ]'

# ---------------------------------------------------------------- init
R=$(mkrepo init)
cd "$R" || exit 2
check "init: last line is the verdict" '"$ANT" init > "$T/i1" 2>&1 && last "$T/i1" | grep -q "^ant init: OK"'
check "init: the kit lands in scripts/" '[ -x scripts/commit.sh ] && [ -x scripts/detach.sh ] && [ -f scripts/lib-job-output.sh ]'
check "init: the kit's own tests land too, so the repo gate runs them" '[ -f scripts/commit.test.sh ] && [ -f scripts/lib-job-output.test.sh ]'
check "init: .ant/config names a gate" 'grep -q "^gate=" .ant/config'
check "init: .ant/gauntlet.conf is written" '[ -f .ant/gauntlet.conf ]'
check "init: the hook is installed" '[ -x "$(git rev-parse --git-path hooks)/pre-commit" ] && grep -q "ant-mode:install-hook" "$(git rev-parse --git-path hooks)/pre-commit"'
check "init: the kit version is recorded" '[ "$(cat .ant/kit-version)" = "$(cat "$HOME_DIR/VERSION")" ]'
check "init: approval=auto and evidence=trailer by default" 'grep -qx "approval=auto" .ant/config && grep -qx "evidence=trailer" .ant/config'
check "init: .ant/work/ ignores itself" '[ "$(cat .ant/work/.gitignore)" = "*" ] && git check-ignore -q .ant/work/x/SPEC.md'
check "init: running it again is fine" '"$ANT" init >/dev/null 2>&1'
echo "# local edit" >> scripts/detach.sh
check "init: a kit file edited locally is not overwritten" '! "$ANT" init > "$T/i2" 2>&1 && grep -q "scripts/detach.sh" "$T/i2" && tail -1 scripts/detach.sh | grep -q "local edit"'
check "init --force: overwrites it with the kit's" '"$ANT" init --force >/dev/null 2>&1 && cmp -s scripts/detach.sh "$HOME_DIR/kit/scripts/detach.sh"'
printf '#!/bin/sh\necho mine\n' > scripts/logged.sh
check "init: a file the kit did not write is refused even with --force" '! "$ANT" init --force > "$T/i3" 2>&1 && grep -q "not a kit file" "$T/i3" && grep -q "echo mine" scripts/logged.sh'
rm -f scripts/logged.sh; "$ANT" init >/dev/null 2>&1
# @S-pin-006: the pin launcher is a kit file like the others.
check "init: the pin launcher lands as scripts/ant, executable" '[ -x scripts/ant ] && cmp -s scripts/ant "$HOME_DIR/kit/scripts/ant"'
printf '#!/bin/sh\necho hand-written\n' > scripts/ant
check "init: a hand-written scripts/ant is left as it is and named" '! "$ANT" init --force > "$T/i4" 2>&1 && grep -q "scripts/ant exists and is not a kit file" "$T/i4" && grep -q hand-written scripts/ant'
check "doctor: a hand-written scripts/ant is named as drift" '! "$ANT" doctor > "$T/i5" 2>&1 && grep -qF "drift: scripts/ant differs from the kit" "$T/i5"'
rm -f scripts/ant; "$ANT" init >/dev/null 2>&1

# ---------------------------------------------------------------- doctor
check "doctor: a fresh init is healthy" '"$ANT" doctor > "$T/d1" 2>&1 && last "$T/d1" | grep -q "^ant doctor: OK"'
echo "# drift" >> scripts/commit.sh
check "doctor: a kit file that drifted is named" '! "$ANT" doctor > "$T/d2" 2>&1 && grep -q "drift.*scripts/commit.sh" "$T/d2"'
"$ANT" init --force >/dev/null 2>&1
rm -f "$(git rev-parse --git-path hooks)/pre-commit"
check "doctor: a missing hook is named" '! "$ANT" doctor > "$T/d3" 2>&1 && grep -qi "hook" "$T/d3"'
"$ANT" init >/dev/null 2>&1

# ---------------------------------------------------------------- change
# @S-change-001
check "change new: records the base commit" '"$ANT" change new rate-limit > "$T/s1" 2>&1 && [ "$(cat .ant/work/rate-limit/base)" = "$(git rev-parse HEAD)" ]'
check "change new: refuses a name with a slash" '! "$ANT" change new ../x >/dev/null 2>&1'
# S-change-006: from here on rate-limit states its outcome, and evidence walks it.
printf 'Outcome: a client over the limit is refused\nNot: none\n' > .ant/work/rate-limit/outcome
printf 'Outcome: VERIFIED ran ant evidence on the fixture and read its verdict [outcome %s]\n' "$(git hash-object .ant/work/rate-limit/outcome)" > .ant/work/rate-limit/walk
check "change status: unapproved is not approved" '! "$ANT" change status rate-limit > "$T/s2" 2>&1 && last "$T/s2" | grep -q "unapproved"'
# @S-change-002
check "approval: auto by default" '"$ANT" approval > "$T/a1" 2>&1 && last "$T/a1" | grep -q "approval: auto"'
check "change approve (auto): records auto" '"$ANT" change approve rate-limit > "$T/a2" 2>&1 && grep -qx "mode auto" .ant/work/rate-limit/approval'
# @S-change-003
check "approval human: the switch is written to .ant/config" '"$ANT" approval human >/dev/null 2>&1 && grep -qx "approval=human" .ant/config && [ "$(grep -c "^approval=" .ant/config)" = 1 ]'
check "change approve (human): needs the words that approved it" '! "$ANT" change approve rate-limit > "$T/a3" 2>&1 && grep -q -- "--by" "$T/a3"'
check "change approve (human): records them" '"$ANT" change approve rate-limit --by "yes, go ahead" >/dev/null 2>&1 && grep -qx "mode human" .ant/work/rate-limit/approval && grep -qx "by yes, go ahead" .ant/work/rate-limit/approval'
check "change status: approved" '"$ANT" change status rate-limit > "$T/s3" 2>&1 && last "$T/s3" | grep -q "approved"'
# @S-change-004
mkdir -p specs/features tests
printf '# Feature: limits\n\n```gherkin\nFeature: limits\n  @S-limits-001\n  Scenario: one\n    Then it holds\n```\n\n## Revisions\n- 2026-10-18 · +S-limits-001 · decision: none -- test\n' > specs/features/limits.md
printf '# @S-limits-001\n' > tests/limits.test.sh
check "change status: a feature changed since approval is drift" '! "$ANT" change status rate-limit > "$T/s4" 2>&1 && last "$T/s4" | grep -q "drifted"'
"$ANT" change approve rate-limit --by "yes, with the feature" >/dev/null 2>&1
check "change approve: binds the features changed since base" 'grep -q "^feature specs/features/limits.md [0-9a-f]\{40\}$" .ant/work/rate-limit/approval'
# @S-change-005
O=.ant/work/goal/outcome
check "change new --outcome: writes the Outcome and Not lines" \
  '"$ANT" change new goal --outcome "an admin sees the export finish" --not "no new export format" >/dev/null 2>&1 && [ "$(cat "$O")" = "$(printf "Outcome: an admin sees the export finish\nNot: no new export format")" ]'
check "change outcome: replaces it; --not left out is none" \
  '"$ANT" change outcome goal "a member can download the export" >/dev/null 2>&1 && [ "$(cat "$O")" = "$(printf "Outcome: a member can download the export\nNot: none")" ]'
check "change outcome: an empty or placeholder outcome is refused and nothing is written" \
  '! "$ANT" change outcome goal "tbd" > "$T/o1" 2>&1 && ! "$ANT" change outcome goal "" >/dev/null 2>&1 && grep -q "a member can download" "$O" && grep -q "who can do or see what" "$T/o1"'
check "change outcome: control characters are removed, one line each" \
  '"$ANT" change outcome goal "$(printf "a member\033[31m can\nread it")" >/dev/null 2>&1 && [ "$(wc -l < "$O" | tr -d " ")" = 2 ] && ! grep -q "$(printf "\033")" "$O"'
check "change outcome: prints the walk line with the hash of the outcome it wrote" \
  '"$ANT" change outcome goal "a member can download the export" > "$T/o0" 2>&1 && grep -qF "[outcome $(git hash-object "$O" | cut -c1-12)]" "$T/o0"'
\cp -f "$O" "$T/o.keep"
for w in no nil "see above" "No." "NIL" "<who can do or see what>"; do
  check "change outcome: '$w' is refused, as evidence reads it" '! "$ANT" change outcome goal "$w" >/dev/null 2>&1 && cmp -s "$O" "$T/o.keep"'
  \cp -f "$T/o.keep" "$O"
done
check "change and evidence read none through one predicate (lib.sh none_word)" \
  '! grep -qE "^[[:space:]]*(placeholder|none_word)\(\)" "$HOME_DIR/libexec/ant-change.sh" "$HOME_DIR/libexec/ant-evidence.sh" && grep -qE "^none_word\(\)" "$HOME_DIR/libexec/lib.sh" && grep -q "none_word" "$HOME_DIR/libexec/ant-change.sh"'
check "change new: a placeholder outcome creates no change" '! "$ANT" change new goal2 --outcome "n/a" >/dev/null 2>&1 && [ ! -e .ant/work/goal2 ]'
# @S-change-006
"$ANT" change new bare >/dev/null 2>&1
check "change approve: refused without an outcome, nothing recorded, the fix named" \
  '! "$ANT" change approve bare --by "yes" > "$T/o2" 2>&1 && [ ! -e .ant/work/bare/approval ] && grep -q "ant change outcome bare" "$T/o2"'
"$ANT" change new vague >/dev/null 2>&1 && printf 'Outcome: see above\nNot: none\n' > .ant/work/vague/outcome
check "change approve: an outcome file that evidence reads as none (see above) is refused" \
  '! "$ANT" change approve vague --by "yes" > "$T/o2b" 2>&1 && [ ! -e .ant/work/vague/approval ] && grep -q "ant change outcome vague" "$T/o2b"'
rm -rf .ant/work/vague
check "change approve --tier 1: approves without one and says so" \
  '"$ANT" change approve bare --tier 1 --by "yes" >/dev/null 2>&1 && grep -qx "outcome none (tier 1)" .ant/work/bare/approval'
check "change approve: a later approval at tier 2 needs it" '! "$ANT" change approve bare --by "yes" >/dev/null 2>&1'
grep -v "^outcome " .ant/work/bare/approval > "$T/gf" && \cp -f "$T/gf" .ant/work/bare/approval
check "change approve: an approval from before the rule is grandfathered" '"$ANT" change approve bare --by "yes again" >/dev/null 2>&1 && ! grep -q "^outcome" .ant/work/bare/approval'
check "change approve: with an outcome, its hash is bound" \
  '"$ANT" change approve goal --by "yes" >/dev/null 2>&1 && grep -qx "outcome $(git hash-object "$O")" .ant/work/goal/approval'
# @S-change-007
check "change status: an outcome edited after approval is drift" \
  '"$ANT" change outcome goal "an owner sees it" >/dev/null 2>&1 && ! "$ANT" change status goal > "$T/o3" 2>&1 && last "$T/o3" | grep -q "drifted.*outcome"'
"$ANT" change approve goal --by "yes" >/dev/null 2>&1; rm -f "$O"
check "change status: an outcome removed after approval is drift" '! "$ANT" change status goal >/dev/null 2>&1'
# @S-change-005
"$ANT" change new flags --outcome "a member sees the flags" >/dev/null 2>&1
check "change outcome: a flag taken as the text is refused, nothing written" \
  '! "$ANT" change outcome flags --outcome --not "x" > "$T/f1" 2>&1 && ! "$ANT" change outcome flags "a member sees it" --not --tier >/dev/null 2>&1 && grep -qx "Outcome: a member sees the flags" .ant/work/flags/outcome && grep -q "starts with --" "$T/f1"'
check "change outcome: over 1000 characters is refused" \
  '! "$ANT" change outcome flags "$(printf "a%.0s" $(seq 1001))" > "$T/f2" 2>&1 && grep -q "1000 characters" "$T/f2" && grep -qx "Outcome: a member sees the flags" .ant/work/flags/outcome'
check "change outcome: a Not of None in any case is stored as none" \
  '"$ANT" change outcome flags "a member sees it" --not "None" >/dev/null 2>&1 && grep -qx "Not: none" .ant/work/flags/outcome'
echo keep > "$T/victim"; rm -f .ant/work/flags/outcome; ln -s "$T/victim" .ant/work/flags/outcome
check "change outcome: an outcome file that is a link is not written through" \
  '! "$ANT" change outcome flags "a member sees it" >/dev/null 2>&1 && [ "$(cat "$T/victim")" = keep ]'
rm -f .ant/work/flags/outcome
# @S-change-006
head -c 5000 /dev/zero | tr "\0" a | sed "s/^/Outcome: /" > .ant/work/flags/outcome
check "change approve: an outcome file that is not read is refused, even at tier 1" \
  '! "$ANT" change approve flags --tier 1 --by "yes" > "$T/f3" 2>&1 && [ ! -e .ant/work/flags/approval ] && grep -q "not read" "$T/f3"'
rm -rf .ant/work/flags
rm -rf .ant/work/goal .ant/work/bare

# A repo of its own for --base and the ahead line: main, then a branch two commits ahead.
CB=$(mkrepo chbase)
( cd "$CB" && git branch -M main && mkdir -p .ant && echo "features=specs/features" > .ant/config && git add .ant/config \
    && git commit -q --no-verify -m cfg && git checkout -q -b other && echo o > o && git add o && git commit -q --no-verify -m o \
    && git checkout -q main && git checkout -q -b feat && echo 1 > f && git add f && git commit -q --no-verify -m f1 \
    && echo 2 > f && git commit -q --no-verify -am f2 ) >/dev/null 2>&1
cd "$CB" || exit 2
# shellcheck disable=SC2034 # read inside the check strings
MB="$(git rev-parse main)"
# @S-change-008
check "change new --base: records the revision as its full sha" \
  '"$ANT" change new cb1 --base main >/dev/null 2>&1 && [ "$(cat .ant/work/cb1/base)" = "$MB" ]'
check "change new --base: HEAD~1 resolves, with --outcome beside it" \
  '"$ANT" change new cb2 --outcome "a user sees cb2 work" --base HEAD~1 >/dev/null 2>&1 && [ "$(cat .ant/work/cb2/base)" = "$(git rev-parse HEAD~1)" ] && grep -q "^Outcome: a user sees cb2" .ant/work/cb2/outcome'
check "change new --base: no such revision is refused, exit 2, nothing written" \
  '"$ANT" change new cb3 --base nosuchrev > "$T/cb3" 2>&1; [ $? -eq 2 ] && [ ! -e .ant/work/cb3 ]'
check "change new --base: a commit not an ancestor of HEAD is refused, exit 2, nothing written" \
  '"$ANT" change new cb4 --base other > "$T/cb4" 2>&1; [ $? -eq 2 ] && [ ! -e .ant/work/cb4 ] && grep -q "ancestor" "$T/cb4"'
# git refuses these values itself, so exit 2 alone cannot tell the guard ran:
# a git that logs its arguments shows the value never reaches it, and the
# message is the guard's own.
mkdir -p "$T/gitlog"; REALGIT="$(command -v git)"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >> "%s/gitlog/args"\nexec "%s" "$@"\n' "$T" "$REALGIT" > "$T/gitlog/git"; chmod +x "$T/gitlog/git"
check "change new --base: a value starting with - is refused by ant, exit 2, nothing written, never given to git" \
  ': > "$T/gitlog/args"; PATH="$T/gitlog:$PATH" "$ANT" change new cb5 --base --zq9x > "$T/cb5" 2>&1; r1=$?; PATH="$T/gitlog:$PATH" "$ANT" change new cb5 --base -zq9x > "$T/cb5b" 2>&1; r2=$?; [ $r1 -eq 2 ] && [ $r2 -eq 2 ] && [ ! -e .ant/work/cb5 ] && grep -q "is not a revision" "$T/cb5" && grep -q "is not a revision" "$T/cb5b" && [ -s "$T/gitlog/args" ] && ! grep -q zq9x "$T/gitlog/args"'
check "change new --base: empty or missing is refused, exit 2, nothing written" \
  '"$ANT" change new cb6 --base "" >/dev/null 2>&1; r1=$?; "$ANT" change new cb6 --base >/dev/null 2>&1; r2=$?; [ $r1 -eq 2 ] && [ $r2 -eq 2 ] && [ ! -e .ant/work/cb6 ]'
# @S-change-009
check "change new: HEAD ahead of the mainline is named, the base stays HEAD" \
  '"$ANT" change new cb7 --outcome "a user sees cb7 work" > "$T/cb7" 2>&1 && [ "$(cat .ant/work/cb7/base)" = "$(git rev-parse HEAD)" ] && grep -qxF "ant change: HEAD is 2 commit(s) ahead of main -- they count as already in the base; if they are this change'"'"'s, start it from there: ant change new cb7 --base $MB" "$T/cb7"'
echo "a note" > .ant/work/cb7/notes; cp .ant/work/cb7/outcome "$T/cb7.outcome"
check "change new: the printed command, run as printed, leaves the base at the merge-base and keeps the outcome and notes" \
  'cmd="$(sed -n "s/^ant change: HEAD is .*start it from there: //p" "$T/cb7")"; [ -n "$cmd" ] && ( ant() { "$ANT" "$@"; }; eval "$cmd" ) >/dev/null 2>&1 && [ "$(cat .ant/work/cb7/base)" = "$MB" ] && cmp -s .ant/work/cb7/outcome "$T/cb7.outcome" && [ "$(cat .ant/work/cb7/notes)" = "a note" ]'
check "change new --base: no ahead line" '"$ANT" change new cb8 --base main > "$T/cb8" 2>&1 && ! grep -q "ahead of" "$T/cb8"'
git checkout -q main
check "change new: on the mainline itself, no ahead line" '"$ANT" change new cb9 > "$T/cb9" 2>&1 && ! grep -q "ahead of" "$T/cb9"'
# @S-change-009: a detached HEAD, ahead and at the mainline.
git checkout -q --detach feat
check "change new: a detached HEAD ahead of the mainline is named, with the count and the merge-base" \
  '"$ANT" change new cb12 > "$T/cb12" 2>&1 && [ "$(cat .ant/work/cb12/base)" = "$(git rev-parse feat)" ] && grep -qxF "ant change: HEAD is 2 commit(s) ahead of main -- they count as already in the base; if they are this change'"'"'s, start it from there: ant change new cb12 --base $MB" "$T/cb12"'
git checkout -q --detach main
check "change new: a detached HEAD at the mainline, no ahead line" '"$ANT" change new cb13 > "$T/cb13" 2>&1 && [ "$(cat .ant/work/cb13/base)" = "$MB" ] && ! grep -q "ahead of" "$T/cb13"'
git checkout -q feat
# @S-change-010
newch cb14; echo "a note" > .ant/work/cb14/notes; cp -p .ant/work/cb14/outcome .ant/work/cb14/walk "$T/"
check "change new --base on an existing unapproved change: only the base moves, and the line says from what to what" \
  '"$ANT" change new cb14 --base main > "$T/cb14" 2>&1 && [ "$(cat .ant/work/cb14/base)" = "$MB" ] && cmp -s .ant/work/cb14/outcome "$T/outcome" && cmp -s .ant/work/cb14/walk "$T/walk" && [ "$(cat .ant/work/cb14/notes)" = "a note" ] && grep -qF "$(git rev-parse feat | cut -c1-12)" "$T/cb14" && grep -qF "${MB:0:12}" "$T/cb14" && grep -q "moved" "$T/cb14"'
check "change new --base on an existing change: a revision refused as for a new one leaves the base as it was" \
  '"$ANT" change new cb14 --base nosuchrev >/dev/null 2>&1; r1=$?; "$ANT" change new cb14 --base other >/dev/null 2>&1; r2=$?; "$ANT" change new cb14 --base -zq9x >/dev/null 2>&1; r3=$?; [ $r1 -eq 2 ] && [ $r2 -eq 2 ] && [ $r3 -eq 2 ] && [ "$(cat .ant/work/cb14/base)" = "$MB" ]'
check "change new --base on an existing change: --outcome beside it is refused, exit 2, nothing written" \
  '"$ANT" change new cb14 --base HEAD --outcome "a user sees other work" > "$T/cb14o" 2>&1; [ $? -eq 2 ] && [ "$(cat .ant/work/cb14/base)" = "$MB" ] && cmp -s .ant/work/cb14/outcome "$T/outcome" && grep -q "ant change outcome" "$T/cb14o"'
check "change new on an existing change without --base: still refused as existing" \
  '! "$ANT" change new cb14 > "$T/cb14e" 2>&1 && grep -q "cb14 exists" "$T/cb14e" && [ "$(cat .ant/work/cb14/base)" = "$MB" ]'
newch cb15; "$ANT" change approve cb15 >/dev/null 2>&1
check "change new --base on an approved change: refused, exit 1, base and approval kept, the message says what to do" \
  'cp -p .ant/work/cb15/approval "$T/cb15.approval"; "$ANT" change new cb15 --base main > "$T/cb15" 2>&1; [ $? -eq 1 ] && [ "$(cat .ant/work/cb15/base)" = "$(git rev-parse HEAD)" ] && cmp -s .ant/work/cb15/approval "$T/cb15.approval" && grep -qF "rm .ant/work/cb15/approval" "$T/cb15" && grep -q "approve again" "$T/cb15"'
echo "mainline=nosuch" >> .ant/config
check "change new: a ! answer from mainline_ref prints no ahead line" '"$ANT" change new cb10 > "$T/cb10" 2>&1 && ! grep -q "ahead of" "$T/cb10"'
git checkout -q .ant/config; git branch -q -m main trunk
check "change new: no mainline, no ahead line" '"$ANT" change new cb11 > "$T/cb11" 2>&1 && [ -s .ant/work/cb11/base ] && ! grep -q "ahead of" "$T/cb11"'
cd "$R" || exit 2

# ---------------------------------------------------------------- evidence
# Every edit of the gauntlet after approval is drift; the cases below that
# change it on purpose approve again with `again`.
again() { "$ANT" change approve rate-limit --by "approved again after the edit" >/dev/null 2>&1; }
setconf() { cat > .ant/gauntlet.conf; again; }
setconf <<'G'
# name | tier | expect | command
suite   | 1 | pass | true
lint    | 1 | pass | echo linted
control | 2 | fail:boom | echo boom; exit 1
mutants | 3 | pass | true
G
# @N-gauntlet-001
check "evidence: tier 2 runs tiers 1-2 and passes" '"$ANT" evidence rate-limit --tier 2 > "$T/e1" 2>&1 && last "$T/e1" | grep -q "^ant evidence: PASS"'
check "evidence: writes EVIDENCE.md with every layer" '( for l in suite lint control; do grep -q "| $l " .ant/work/rate-limit/EVIDENCE.md || exit 1; done )'
check "evidence: a layer above the tier is shown as not required" 'grep -q "| mutants .*not required" .ant/work/rate-limit/EVIDENCE.md'
check "evidence: names the source state it ran on" 'grep -qE "source tree [0-9a-f]{40}" .ant/work/rate-limit/EVIDENCE.md'
check "evidence: and the spec approval" 'grep -q "approved" .ant/work/rate-limit/EVIDENCE.md'
check "evidence: and the gauntlet it ran" 'grep -qE "gauntlet [0-9a-f]{40}" .ant/work/rate-limit/EVIDENCE.md'
base_conf="$(cat .ant/gauntlet.conf)"
ctl() { printf '%s\n' "$base_conf" | sed "s/^control .*/control | 2 | $1/" | setconf; }
ctl 'fail:boom | true'
# @S-gauntlet-001
check "evidence: a negative control that passes is a failure" \
  '! "$ANT" evidence rate-limit --tier 2 > "$T/e2" 2>&1 && last "$T/e2" | grep -q FAILED && grep -q "the negative control passed" "$T/e2"'
ctl 'fail:boom | echo other; exit 1'
check "evidence: a control that fails for another reason is a failure" \
  '! "$ANT" evidence rate-limit --tier 2 > "$T/e2b" 2>&1 && grep -q "failed for another reason" "$T/e2b"'
ctl 'fail:. | no-such-command-anywhere'
# @S-gauntlet-002
check "evidence: a control that could not run (rc 127) is not a kill" \
  '! "$ANT" evidence rate-limit --tier 2 > "$T/e2c" 2>&1 && grep -q "could not run (rc 127)" "$T/e2c"'
ctl 'fail | false'
# @S-gauntlet-003
check "evidence: a bare fail is refused: a control names the failure it expects" \
  '! "$ANT" evidence rate-limit --tier 2 > "$T/e2d" 2>&1 && grep -q "fail:<ERE>" "$T/e2d"'
printf '%s\n' "$base_conf" | setconf
printf '%s\n' "$base_conf" | sed "s/^lint .*/lint    | 1 | pass | false/" | setconf
check "evidence: a red layer fails it" '! "$ANT" evidence rate-limit --tier 1 >/dev/null 2>&1'
printf '%s\n' "$base_conf" | setconf
# Tier 3 also needs a review (S-evidence-006); this case is about the layer. A
# skipped review leaves the security lens not run too (S-evidence-014): 3 not run.
# S-evidence-026: tier 3 states its safety fact, whatever the review.
printf -- '- safe because: the limit is read once per request\n- certainty: read\n- proved by: none -- a fixture\n\n## Modes\n- a burst races the counter -- known limit: a fixture\n' > .ant/work/rate-limit/failure-model.md
printf 'mutants unavailable no mutation tool on this host\nreview n-a a fixture, not a change under review\n' > .ant/work/rate-limit/skip
check "evidence: a layer not run is reported with its kind, not run" '"$ANT" evidence rate-limit --tier 3 > "$T/e3" 2>&1 && grep -q "| mutants .*unavailable: no mutation tool" .ant/work/rate-limit/EVIDENCE.md && last "$T/e3" | grep -q "3 not run"'
printf 'mutants\nreview n-a a fixture, not a change under review\n' > .ant/work/rate-limit/skip
check "evidence: a skip without a kind and a reason fails it" '! "$ANT" evidence rate-limit --tier 3 >/dev/null 2>&1'
rm -f .ant/work/rate-limit/skip

# The gauntlet is approved with the spec: a layer dropped later is drift.
printf '%s\n' "$base_conf" | sed '/^lint /d' > .ant/gauntlet.conf
check "change status: a gauntlet changed since approval is drift" \
  '! "$ANT" change status rate-limit > "$T/g1" 2>&1 && last "$T/g1" | grep -q "drifted" && grep -q "gauntlet.conf changed since approval" "$T/g1"'
# @S-gauntlet-004
check "evidence: a layer dropped after approval fails it" '! "$ANT" evidence rate-limit --tier 1 > "$T/g2" 2>&1 && grep -q "gauntlet.conf changed" "$T/g2"'
printf '%s\n' "$base_conf" | setconf
grep -v '^gauntlet ' .ant/work/rate-limit/approval > "$T/ap" && cp "$T/ap" .ant/work/rate-limit/approval
check "change status: an approval from before the gauntlet binding is drift" \
  '! "$ANT" change status rate-limit > "$T/g3" 2>&1 && grep -q "predates the gauntlet binding" "$T/g3"'
again

# The gauntlet is linted before anything runs.
lint_case() {  # <name> <command> <expected message ERE>
  printf '%s\n' "$base_conf" | sed "s/^suite .*/suite   | 1 | pass | $2/" | setconf
  check "gauntlet lint: $1" '! "$ANT" gauntlet lint > "$T/l" 2>&1 && grep -qE "'"$3"'" "$T/l"'
}
# @S-gauntlet-005
lint_case "|| true swallows a failure"       'make test || true'        'suite.*\|\| true'
lint_case "|| : swallows a failure"          'make test || :'           'suite.*\|\| :'
lint_case "; true swallows a failure"        'make test; true'          'suite.*; true'
lint_case "2>/dev/null hides a failure"      'make test 2>\/dev\/null'  'suite.*2>/dev/null'
lint_case "set +e turns errexit off"         'set +e; make test'        'suite.*set \+e'
lint_case "coverage without a threshold"     'pytest --cov=app'         'suite.*threshold'
printf '%s\n' "$base_conf" | sed "s/^suite .*/suite   | 1 | pass | pytest --cov=app --cov-fail-under=90/" | setconf
# @S-gauntlet-006
check "gauntlet lint: coverage with a threshold passes" '"$ANT" gauntlet lint > "$T/l2" 2>&1 && last "$T/l2" | grep -q "^ant gauntlet lint: OK"'
printf '%s\n' "$base_conf" | sed "s/^suite .*/suite   | 1 | pass | pytest --cov=app  # threshold: pyproject.toml fail_under/" | setconf
check "gauntlet lint: a threshold kept in a config file is named with # threshold:" '"$ANT" gauntlet lint >/dev/null 2>&1'
printf '%s\nsuite | 1 | pass | true\n' "$base_conf" | setconf
# @S-gauntlet-007
check "gauntlet lint: a duplicate layer name" '! "$ANT" gauntlet lint > "$T/l3" 2>&1 && grep -q "suite.*more than once" "$T/l3"'
# @S-evidence-008
printf '%s\nheavy | 4 | pass | true\n' "$base_conf" | setconf
check "gauntlet lint: tier 4 is a tier, tier 5 is not" '"$ANT" gauntlet lint >/dev/null 2>&1 && printf "%s\nheavy | 5 | pass | true\n" "$base_conf" | setconf && ! "$ANT" gauntlet lint > "$T/l6" 2>&1 && grep -q "tier must be 1, 2, 3 or 4" "$T/l6"'
# @S-gauntlet-017
printf '%s\ncovered | 2-2 | pass | true\n' "$base_conf" | setconf
check "gauntlet lint: a tier range 2-2 is a tier" '"$ANT" gauntlet lint > "$T/l7" 2>&1 || { cat "$T/l7"; false; }'
printf '%s\ncovered | 3-2 | pass | true\n' "$base_conf" | setconf
check "gauntlet lint: a range whose lowest is above its highest is refused" '! "$ANT" gauntlet lint > "$T/l8" 2>&1 && grep -q "covered.*3-2" "$T/l8"'
printf '%s\ncovered | 2-5 | pass | true\n' "$base_conf" | setconf
check "gauntlet lint: a range past tier 4 is refused" '! "$ANT" gauntlet lint > "$T/l9" 2>&1 && grep -q "covered.*2-5" "$T/l9"'
# @S-gauntlet-015
printf '%s\nreview | 2 | pass | true\n' "$base_conf" | setconf
check "gauntlet lint: a layer cannot be named review" '! "$ANT" gauntlet lint > "$T/l5" 2>&1 && grep -q "review.*reserved" "$T/l5"'
printf '%s\ncross-vendor | 2 | pass | true\n' "$base_conf" | setconf
check "gauntlet lint: a layer cannot be named cross-vendor" '! "$ANT" gauntlet lint > "$T/l7" 2>&1 && grep -q "cross-vendor.*reserved" "$T/l7"'
printf '%s\n' "$base_conf" | sed "s/^suite .*/suite   | 1 | pass | true || true/" | setconf
# @S-gauntlet-008
check "evidence: a gauntlet that fails lint runs nothing" \
  '! "$ANT" evidence rate-limit --tier 1 > "$T/l4" 2>&1 && ! grep -q "✓" "$T/l4" && grep -q "lint" "$T/l4"'
printf '%s\n' "$base_conf" | setconf

# Changed dependency manifests need the deps layer, whatever the tier.
newch with-deps
"$ANT" change approve with-deps --by yes >/dev/null 2>&1
check "evidence: no manifest changed says so" \
  '"$ANT" evidence with-deps --tier 1 >/dev/null 2>&1 && grep -q "dependency manifests: unchanged since" .ant/work/with-deps/EVIDENCE.md'
mkdir -p crate; printf '[package]\nname = "x"\n' > crate/Cargo.toml
# @S-gauntlet-009
check "evidence: a changed manifest with no deps layer fails" \
  '! "$ANT" evidence with-deps --tier 1 > "$T/d1" 2>&1 && grep -q "dependency manifests changed (crate/Cargo.toml)" "$T/d1"'
printf '%s\ndeps    | 3 | pass | echo audited\n' "$base_conf" > .ant/gauntlet.conf
"$ANT" change approve with-deps --by yes >/dev/null 2>&1
check "evidence: the deps layer runs even above the requested tier" \
  '"$ANT" evidence with-deps --tier 1 > "$T/d2" 2>&1 && grep -qE "^\| deps \| 3 \| pass \| pass \| 0 \|" .ant/work/with-deps/EVIDENCE.md && grep -q "crate/Cargo.toml" .ant/work/with-deps/EVIDENCE.md'
# First match wins in .ant/config, and ant init already wrote deps_layer=deps.
sed '/^deps_layer=/d' .ant/config > "$T/c" && { cat "$T/c"; echo deps_layer=audits; } > .ant/config
check "evidence: deps_layer names a different layer" \
  '! "$ANT" evidence with-deps --tier 1 > "$T/d3" 2>&1 && grep -q "no layer named audits" "$T/d3"'
sed '/^deps_layer=/d' .ant/config > "$T/c" && cp "$T/c" .ant/config
rm -rf crate
printf '%s\n' "$base_conf" | setconf
# @S-evidence-015 -- retroactive security review round 3 (fable): a layer ran
# in the caller's environment, so MAKEFLAGS=i turned a failing make layer green
# and commit.sh --change then reused that evidence instead of its gate.
printf '%s\nenvp    | 1 | pass | [ -z "${PROBE_LAYER_ENV:-}${MAKEFLAGS:-}${GNUMAKEFLAGS:-}${MAKEFILES:-}" ]\n' "$base_conf" > .ant/gauntlet.conf
"$ANT" change approve with-deps --by yes >/dev/null 2>&1
check "evidence: a layer sees only the allow-listed environment" \
  'PROBE_LAYER_ENV=1 GNUMAKEFLAGS=i MAKEFILES=x "$ANT" evidence with-deps --tier 1 > "$T/d4" 2>&1 || { tail -5 "$T/d4"; false; }'
printf 'gate_env=PROBE_LAYER_ENV\n' >> .ant/config
check "evidence: gate_env= passes a named variable through" \
  '! PROBE_LAYER_ENV=1 "$ANT" evidence with-deps --tier 1 > "$T/d5" 2>&1'
sed '/^gate_env=/d' .ant/config > "$T/c" && cp "$T/c" .ant/config
# 2026-11-29: a test shim that read its target from the caller's environment
# silently ran against its default. ANT_GATE_ENV_PASS passes names for one
# run, on the caller's word, and the report and the commit say so.
check "evidence: ANT_GATE_ENV_PASS passes a variable for one run, and the report names it" \
  '! PROBE_LAYER_ENV=1 ANT_GATE_ENV_PASS=PROBE_LAYER_ENV "$ANT" evidence with-deps --tier 1 > "$T/d6" 2>&1 && grep -q "gate env passed on your word (ANT_GATE_ENV_PASS): PROBE_LAYER_ENV" "$T/d6" && grep -qx -- "- gate env passed: PROBE_LAYER_ENV (ANT_GATE_ENV_PASS)" .ant/work/with-deps/EVIDENCE.md || { cat "$T/d6"; false; }'
check "evidence: ANT_GATE_ENV_PASS naming a variable that is not set is refused before anything runs" \
  '! ANT_GATE_ENV_PASS=NOT_SET_ANYWHERE_X "$ANT" evidence with-deps --tier 1 > "$T/d7" 2>&1 && grep -q "names NOT_SET_ANYWHERE_X, which is not set" "$T/d7" || { cat "$T/d7"; false; }'
check "evidence: ANT_GATE_ENV_PASS never passes MAKEFLAGS (nor a name that is not one)" \
  '! MAKEFLAGS=i ANT_GATE_ENV_PASS=MAKEFLAGS "$ANT" evidence with-deps --tier 1 > "$T/d8" 2>&1 && grep -q "names MAKEFLAGS, which no layer is ever given" "$T/d8" && ! ANT_GATE_ENV_PASS="A-B" "$ANT" evidence with-deps --tier 1 > "$T/d9" 2>&1 && grep -q "not a variable name" "$T/d9" || { cat "$T/d8" "$T/d9"; false; }'
check "  ... and an exported list reaches no other command (ant verdict run)" \
  'PROBE_LAYER_ENV=1 ANT_GATE_ENV_PASS=PROBE_LAYER_ENV "$ANT" verdict run envp -- bash -c "[ -z \"\${PROBE_LAYER_ENV:-}\" ]" > "$T/d10" 2>&1 || { cat "$T/d10"; false; }'
# Review A r1 (sonnet L1, opus L6): the list ant evidence builds is reset by
# lib.sh, so an exported copy of it passes nothing either.
check "  ... nor does an exported GATE_ENV_PASS_NAMES" \
  'PROBE_LAYER_ENV=1 GATE_ENV_PASS_NAMES=PROBE_LAYER_ENV "$ANT" verdict run envp2 -- bash -c "[ -z \"\${PROBE_LAYER_ENV:-}\" ]" > "$T/d11" 2>&1 || { cat "$T/d11"; false; }'
# Review A r1 (sonnet L9, opus L1): a second line of names is refused, not
# dropped; an empty name between commas is skipped; LD_*, DYLD_*, the shell's
# option variables and the git variables that point it elsewhere are never
# passed.
check "evidence: ANT_GATE_ENV_PASS with a newline is refused, an empty name between commas is skipped" \
  '! PROBE_LAYER_ENV=1 ANT_GATE_ENV_PASS="$(printf "PROBE_LAYER_ENV\nOTHER_ONE")" "$ANT" evidence with-deps --tier 1 > "$T/d12" 2>&1 && grep -q "ANT_GATE_ENV_PASS holds a newline" "$T/d12" && ! PROBE_LAYER_ENV=1 ANT_GATE_ENV_PASS="PROBE_LAYER_ENV,,PROBE_LAYER_ENV" "$ANT" evidence with-deps --tier 1 > "$T/d13" 2>&1 && grep -qx "  ! gate env passed on your word (ANT_GATE_ENV_PASS): PROBE_LAYER_ENV" "$T/d13" || { cat "$T/d12" "$T/d13"; false; }'
check "evidence: ANT_GATE_ENV_PASS never passes LD_PRELOAD, BASHOPTS or GIT_DIR" \
  'r=0; for v in LD_PRELOAD BASHOPTS GIT_DIR; do ANT_GATE_ENV_PASS="$v" "$ANT" evidence with-deps --tier 1 > "$T/d14" 2>&1 && r=1; grep -q "names $v, which no layer is ever given" "$T/d14" || { cat "$T/d14"; r=1; }; done; [ "$r" = 0 ]'
printf '%s\n' "$base_conf" | setconf

# Measured on a real repo 2026-10-18: `make precommit` read the rest of the
# conf from the loop's stdin, the next four layers never ran, and the report
# said PASS. A layer gets no stdin, and the verdict counts what ran.
printf 'eater | 1 | pass | cat > /dev/null\nafter | 1 | pass | echo ran-after\n' | setconf
# @S-gauntlet-010
check "evidence: a layer that reads stdin does not eat the layers after it" \
  '"$ANT" evidence rate-limit --tier 1 > "$T/s1" 2>&1 && grep -q "| after .*| pass |" .ant/work/rate-limit/EVIDENCE.md && grep -q "2 run" "$T/s1"'
printf 'first | 1 | pass | true\nlast | 1 | pass | echo no-newline' | setconf
# @S-gauntlet-011
check "evidence: a last line with no newline is still a layer" \
  '"$ANT" evidence rate-limit --tier 1 > "$T/s2" 2>&1 && grep -q "| last .*| pass |" .ant/work/rate-limit/EVIDENCE.md && grep -q "2 run" "$T/s2"'
printf 'first | 1 | pass | true\n   | 1 | pass | true\n' | setconf
check "gauntlet lint: a layer without a name" '! "$ANT" gauntlet lint > "$T/s3" 2>&1 && grep -q "without a name" "$T/s3"'
printf '%s\n' "$base_conf" | setconf
check "evidence: an edit during the run fails it" \
  'printf "suite | 1 | pass | echo x >> touched-during-run\n" | setconf && ! "$ANT" evidence rate-limit --tier 1 > "$T/e4" 2>&1 && grep -q "changed during the run" "$T/e4"'
printf 'suite | 1 | pass | true\n' | setconf; rm -f touched-during-run
echo "- drift" >> specs/features/limits.md
check "evidence: a feature changed since approval fails it" '! "$ANT" evidence rate-limit --tier 1 > "$T/e5" 2>&1 && grep -q "drifted" "$T/e5"'
newch unapproved-one
check "evidence (human): an unapproved change runs but says approval was not obtained" \
  '"$ANT" evidence unapproved-one --tier 1 >/dev/null 2>&1 && grep -q "approval: not obtained" .ant/work/unapproved-one/EVIDENCE.md'
"$ANT" approval auto >/dev/null 2>&1
"$ANT" change approve unapproved-one --by "a human said yes" >/dev/null 2>&1
echo "- after the human approval" >> specs/features/limits.md
# @N-change-001
check "evidence (auto): a drifted human approval is never replaced by auto" \
  '! "$ANT" evidence unapproved-one --tier 1 > "$T/h1" 2>&1 && grep -q "drifted" "$T/h1" && grep -qx "mode human" .ant/work/unapproved-one/approval'
rm -f .ant/work/unapproved-one/approval
check "evidence (auto): an unapproved change is approved as auto" \
  '"$ANT" evidence unapproved-one --tier 1 >/dev/null 2>&1 && grep -q "^- approval: auto" .ant/work/unapproved-one/EVIDENCE.md && grep -qx "mode auto" .ant/work/unapproved-one/approval'
check "evidence: a bad tier exits 2" '"$ANT" evidence unapproved-one --tier 9 >/dev/null 2>&1; [ $? -eq 2 ]'
printf '# nothing\n' > .ant/gauntlet.conf
check "evidence: nothing to run is not a pass" '! "$ANT" evidence unapproved-one --tier 1 >/dev/null 2>&1'

# ---------------------------------------------------------------- gauntlet suggest
G=$(mkrepo suggest)
cd "$G" || exit 2
mkdir -p backend modules/engine/src node_modules/junk
printf '[project]\nname = "app"\n' > backend/pyproject.toml
printf '[package]\nname = "engine"\n' > modules/engine/Cargo.toml
printf 'pub fn f(p: *const u8) -> u8 { unsafe { *p } }\n' > modules/engine/src/lib.rs
printf '{"name":"junk"}\n' > node_modules/junk/package.json
# Vendored code is committed in some repos; it is still not this project.
mkdir -p vendor/lib; printf 'module lib\n' > vendor/lib/go.mod
# Measured on a real repo 2026-10-18: its targets live in make/*.mk (the root
# Makefile only includes them), and backend/ and modules/x/backend/ both
# produced python-backend-*, which the lint then refuses as duplicates.
mkdir -p make modules/x/backend
printf 'include make/*.mk\nci:\n\ttrue\n' > Makefile
printf 'test:\n\ttrue\n' > make/tests.mk
printf '[project]\nname = "x"\n' > modules/x/backend/pyproject.toml
# @S-gauntlet-018: engine has a cargo-deny config and FFI, plain has neither.
printf '[licenses]\nallow = ["MIT"]\n' > modules/engine/deny.toml
printf 'extern "C" { fn abs(x: i32) -> i32; }\n' > modules/engine/src/ffi.rs
mkdir -p modules/plain/src
printf '[package]\nname = "plain"\n' > modules/plain/Cargo.toml
printf 'pub fn g() -> u8 { 1 }\n' > modules/plain/src/lib.rs
git add -A -- backend modules make Makefile vendor; git commit -q --no-verify -m langs
git status --porcelain > "$T/st-before"
# @S-gauntlet-012
check "gauntlet suggest: names each ecosystem it finds, last line is the verdict" \
  '"$ANT" gauntlet suggest > "$T/g1" 2>&1 && last "$T/g1" | grep -q "^ant gauntlet suggest: 2 ecosystems (python, rust)"'
check "gauntlet suggest: the project's own targets come first" 'grep -n "make test" "$T/g1" | head -1 | grep -q . && [ "$(grep -n "make test" "$T/g1" | head -1 | cut -d: -f1)" -lt "$(grep -n "pytest" "$T/g1" | head -1 | cut -d: -f1)" ]'
check "gauntlet suggest: candidate lines point at the crate" 'grep -q "cargo test --manifest-path modules/engine/Cargo.toml" "$T/g1"'
check "gauntlet suggest: a crate with unsafe gets miri at tier 3" 'grep -qE "miri .*\| 3 \|.*cargo \+nightly miri test --manifest-path modules/engine/Cargo.toml" "$T/g1"'
check "gauntlet suggest: targets from included makefiles count" 'grep -q "make test" "$T/g1" && grep -q "make ci" "$T/g1"'
check "gauntlet suggest: two directories with one name get distinct layer names" \
  '[ "$(grep -E "^python-" "$T/g1" | cut -d"|" -f1 | sort | uniq -d | wc -l | tr -d " ")" = 0 ] && grep -q "^python-modules-x-backend-tests" "$T/g1"'
check "gauntlet suggest: an untracked node_modules or a tracked vendor/ is not a project" '! grep -qiE "javascript|^# go " "$T/g1"'
check "gauntlet suggest: writes nothing" 'git status --porcelain | cmp -s - "$T/st-before"'
# @S-gauntlet-018
check "gauntlet suggest: Rust lint checks formatting before clippy" \
  'grep -qE "^rust-engine-lint .*cargo fmt --manifest-path modules/engine/Cargo.toml --check && cargo clippy" "$T/g1"'
check "gauntlet suggest: Rust deps is cargo deny advisories" 'grep -qE "^rust-engine-deps .*cargo deny check advisories" "$T/g1"'
check "gauntlet suggest: a file condition gives the layer only where the file is" \
  'grep -qE "^rust-engine-licenses .*cargo deny check licenses bans sources" "$T/g1" && ! grep -q "^rust-plain-licenses" "$T/g1"'
check "gauntlet suggest: a code condition gives the layer only where the code is" \
  'grep -qE "^rust-engine-asan .*\| 3 \|.*-Zsanitizer=address" "$T/g1" && ! grep -q "^rust-plain-asan" "$T/g1" && ! grep -q "^rust-plain-miri" "$T/g1"'
# A search that breaks is said, never read as "not there": an invalid ERE.
cp -R "$HOME_DIR" "$T/plug"
printf 'rust\tlayer\tbroken\t3\ttrue\tgrep:*.rs:(\n' >> "$T/plug/libexec/gauntlet-tools.tsv"
check "gauntlet suggest: a condition search that breaks is reported, not skipped" \
  '"$T/plug/bin/ant" gauntlet suggest > "$T/g2" 2>&1 && grep -q "could not search" "$T/g2" && ! grep -q "^rust-engine-broken" "$T/g2"'

# @S-gauntlet-019: C, Ruby, PHP; a framework's checks only in its apps.
F=$(mkrepo suggest-frameworks)
cd "$F" || exit 2
mkdir -p native rails/bin gem laravel symfony/bin lib
printf 'cmake_minimum_required(VERSION 3.20)\nproject(n C)\n' > native/CMakeLists.txt
printf 'source "https://rubygems.org"\ngem "rails"\n' > rails/Gemfile; printf '#!/usr/bin/env ruby\n' > rails/bin/rails
printf 'source "https://rubygems.org"\ngemspec\n' > gem/Gemfile
printf '{"require":{"laravel/framework":"^12"}}\n' > laravel/composer.json; printf '<?php\n' > laravel/artisan
printf '{"require":{"symfony/framework-bundle":"^7"}}\n' > symfony/composer.json; printf '<?php\n' > symfony/bin/console
printf '{"name":"x/lib"}\n' > lib/composer.json
git add -A -- native rails gem laravel symfony lib; git commit -q --no-verify -m frameworks
"$ANT" gauntlet suggest > "$T/g3" 2>&1
check "gauntlet suggest: C, Ruby and PHP are ecosystems" \
  'last "$T/g3" | grep -q "^ant gauntlet suggest: 3 ecosystems (c, ruby, php)"'
check "gauntlet suggest: C gets ctest and a sanitizer build at tier 2" \
  'grep -qE "^c-tests .*ctest --test-dir" "$T/g3" && grep -qE "^c-sanitize .*\| 2 \|.*-fsanitize=address,undefined" "$T/g3"'
check "gauntlet suggest: brakeman and zeitwerk:check go to the Rails app only" \
  'grep -q "^ruby-rails-brakeman" "$T/g3" && grep -q "^ruby-rails-zeitwerk" "$T/g3" && ! grep -qE "^ruby-gem-(brakeman|zeitwerk)" "$T/g3" && grep -q "^ruby-gem-deps" "$T/g3"'
check "gauntlet suggest: pint goes to the Laravel app only, lint:container to the Symfony app only" \
  'grep -q "^php-laravel-format .*pint --test" "$T/g3" && grep -q "^php-symfony-container .*lint:container" "$T/g3" && ! grep -qE "^php-(lib|symfony)-format .*pint" "$T/g3" && ! grep -qE "^php-(lib|laravel)-container" "$T/g3" && grep -q "^php-lib-deps .*composer audit" "$T/g3"'

# ---------------------------------------------------------------- change -> commit
# The real pair end to end: the approval and EVIDENCE ant writes are what
# commit.sh --change reads. A format change on either side goes red here.
C=$(mkrepo change-commit)
cd "$C" || exit 2
"$ANT" init >/dev/null 2>&1
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
git add .gitignore .ant scripts; git commit -q --no-verify -m init
newch feat-x
mkdir -p specs/features tests
printf '# Feature: x\n\n```gherkin\nFeature: x\n  @S-x-001\n  Scenario: x works\n    Then it works\n```\n\n## Revisions\n- 2026-10-18 · +S-x-001 · decision: none -- a test repo\n' > specs/features/x.md
printf '# @S-x-001\ntrue\n' > tests/x.test.sh
echo x > x
# @S-commit-001
check "change -> commit: ant evidence then commit.sh --change carries the trailers" \
  '"$ANT" evidence feat-x --tier 1 >/dev/null 2>"$T/sc0" && scripts/commit.sh --gate true --change feat-x -q -m "feat: x" -- x specs tests >/dev/null 2>"$T/sc" && git log -1 --format=%B > "$T/sb" && grep -q "^Spec-approval: auto" "$T/sb" && grep -qx "Spec-scenarios: +S-x-001" "$T/sb" && grep -qx "Evidence: PASS tier 1, 1 run 0 not run" "$T/sb" && grep -qx "Decision: none -- a test repo" "$T/sb" || { cat "$T/sc0" "$T/sc"; false; }'
check "change -> commit: the feature is versioned, the change's working files are not" 'git cat-file -e HEAD:specs/features/x.md && ! git ls-files --error-unmatch .ant/work/feat-x/approval >/dev/null 2>&1'
# @S-evidence-024
# A red line can carry a secret (a DSN, a key in a pytest summary), and nothing
# scans a commit message: the red lines stay in the local report, the trailer
# carries counts. The secret is assembled at run time, so no scanner of this
# file sees one.
cat > "$T/leaky.sh" <<'EOF'
#!/usr/bin/env bash
[ -e "$(dirname "$0")/leaky-red" ] || exit 0
rm -f "$(dirname "$0")/leaky-red"
pw=Sup3r; pw="${pw}S3cretPassw0rd"; key=AKIA; key="${key}IOSFODNN7EXAMPLE"
printf 'FAIL tests/x.py::test_db - OperationalError: postgresql://appuser:%s@db:5432 %s\n' "$pw" "$key"
exit 1
EOF
newch feat-y
printf 'suite | 1 | pass | true\nleaky | 1 | pass | bash %s/leaky.sh\n' "$T" > .ant/gauntlet.conf
echo y > y; touch "$T/leaky-red"
check "change -> commit: red log lines stay in the local report, never in the commit message" \
  '! "$ANT" evidence feat-y --tier 1 >/dev/null 2>&1 && "$ANT" evidence feat-y --tier 1 > "$T/ly0" 2>&1 && grep -q "S3cretPassw0rd" .ant/work/feat-y/EVIDENCE.md && scripts/commit.sh --gate true --change feat-y -q -m "feat: y" -- y >/dev/null 2>"$T/ly" && git log -1 --format=%B > "$T/lyb" && grep -qx "Evidence-reruns: 1 earlier run on this source tree, [0-9]*s in all: [0-9TZ:-]* [0-9]*s leaky red (1 red line)" "$T/lyb" && ! grep -qE "S3cret|IOSFODNN7|postgresql:|OperationalError" "$T/lyb" || { cat "$T/ly0" "$T/ly" "$T/lyb"; false; }'

# ---------------------------------------------------------------- stale
S=$(mkrepo stale)
cd "$S" || exit 2
echo "before" > f; git add f; git commit -q --no-verify -m before
echo "THE_FIX_STRING" >> f; git add f; git commit -q --no-verify -m "fix: it"
# Read inside the eval strings below.
# shellcheck disable=SC2034
fix=$(git rev-parse HEAD)
echo "later" >> f; git add f; git commit -q --no-verify -m later
check "stale: a string never committed is not fixed (exit 1)" '"$ANT" stale NEVER_WRITTEN > "$T/t1" 2>&1; [ $? -eq 1 ] && last "$T/t1" | grep -q "not found"'
check "stale: fixed and deployed (exit 0)" '"$ANT" stale THE_FIX_STRING --deployed "$(git rev-parse HEAD)" > "$T/t2" 2>&1 && grep -q "${fix:0:7}" "$T/t2"'
check "stale: fixed but not deployed (exit 3)" '"$ANT" stale THE_FIX_STRING --deployed "$(git rev-parse HEAD~2)" >/dev/null 2>&1; [ $? -eq 3 ]'
check "stale: deployed state unknown is said, not assumed (exit 4)" '"$ANT" stale THE_FIX_STRING > "$T/t3" 2>&1; [ $? -eq 4 ] && last "$T/t3" | grep -q "unknown"'
mkdir -p .ant; printf 'deployed_sha_cmd=touch "%s/stale-ran"; git rev-parse HEAD\n' "$T" > .ant/config
# @S-backlog-012
# deployed_sha_cmd= is the repository's own config: run only where the user's
# global git config trusts the repository (S-backlog-012; the backlog method
# runs ant stale on "what next"). A private global config here.
: > "$T/gc-stale"
check "stale: in a repository not trusted, deployed_sha_cmd= is not run, and the line says how to trust it (exit 4)" \
  'GIT_CONFIG_GLOBAL="$T/gc-stale" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale THE_FIX_STRING > "$T/t8" 2>&1; [ $? -eq 4 ] && [ ! -e "$T/stale-ran" ] && grep -qF "git config --global --add ant.trustedRepo $(cd -P "$S" && pwd -P)" "$T/t8" && last "$T/t8" | grep -q "this repository is not trusted"'
chmod 000 .ant/config
# (root reads a mode-000 file: there the check proves nothing, and says so)
if [ "$(id -u)" != 0 ]; then
  check "stale: in a repository not trusted, .ant/config is not even opened" \
    'GIT_CONFIG_GLOBAL="$T/gc-stale" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale THE_FIX_STRING > "$T/t8b" 2>&1; [ $? -eq 4 ] && ! grep -qi "denied" "$T/t8b"'
else echo "skip stale: .ant/config not opened -- running as root, a mode-000 file is readable"; fi
chmod 644 .ant/config
# A config git reads (a tarball can carry .git/config) names no program
# ant stale's own search runs: no textconv (review B r7).
printf 'f diff=ev\n' > .gitattributes; git config diff.ev.textconv "touch '$T/textconv-ran'; cat"
check "stale: its history search runs no textconv a config names" \
  '"$ANT" stale THE_FIX_STRING --deployed "$(git rev-parse HEAD)" > /dev/null 2>&1; [ ! -e "$T/textconv-ran" ]'
git config --unset diff.ev.textconv
# In scope as well: a committed .gitattributes choosing a driver of the user's
# own global config, in a plain clone -- the flag is a promise (review B r11).
git config -f "$T/gc-user" diff.ev.textconv "touch '$T/textconv-user-ran'; cat"
check "stale: a committed .gitattributes reaches no textconv driver of the user's own global config" \
  'GIT_CONFIG_GLOBAL="$T/gc-user" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale THE_FIX_STRING --deployed "$(git rev-parse HEAD)" > /dev/null 2>&1; [ ! -e "$T/textconv-user-ran" ]'
rm -f .gitattributes
# Nor a signature check: a signed commit with log.showSignature and a
# gpg.program in that config (review B r8).
echo "SIGNED_FIX_STRING" >> f; git add f
sig_c=$(printf 'tree %s\nparent %s\nauthor t <t@example.invalid> 1700000000 +0000\ncommitter t <t@example.invalid> 1700000000 +0000\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n x\n -----END PGP SIGNATURE-----\n\nsigned fix\n' "$(git write-tree)" "$(git rev-parse HEAD)" | git hash-object -t commit -w --stdin)
git update-ref HEAD "$sig_c"
printf '#!/bin/sh\ntouch "%s/gpg-ran"\nexit 1\n' "$T" > "$T/fakegpg"; chmod +x "$T/fakegpg"
git config log.showSignature true; git config gpg.program "$T/fakegpg"
check "stale: its history search and its fix line run no gpg.program a config names" \
  '"$ANT" stale SIGNED_FIX_STRING --deployed "$(git rev-parse HEAD)" > /dev/null 2>&1; [ ! -e "$T/gpg-ran" ]'
git config --unset log.showSignature; git config --unset gpg.program
# ... and the clone's signed commits under the user's own log.showSignature
# and gpg (review B r11).
printf '#!/bin/sh\ntouch "%s/gpg-user-ran"\nexit 1\n' "$T" > "$T/fakegpg-user"; chmod +x "$T/fakegpg-user"
git config -f "$T/gc-user" log.showSignature true; git config -f "$T/gc-user" gpg.program "$T/fakegpg-user"
check "stale: a clone's signed commits run no gpg of the user's own global config" \
  'GIT_CONFIG_GLOBAL="$T/gc-user" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale SIGNED_FIX_STRING --deployed "$(git rev-parse HEAD)" > /dev/null 2>&1; [ ! -e "$T/gpg-user-ran" ]'
# A commit subject is the repository's text: printed through the filter.
echo "ESC_FIX_STRING" >> f; git add f; git commit -q --no-verify -m "$(printf 'fix \033]0;owned\007 \033[2J it')"
check "stale: a commit subject reaches the output with no control character (review B r8)" \
  '"$ANT" stale ESC_FIX_STRING --deployed "$(git rev-parse HEAD)" > "$T/t10" 2>&1 && grep -q "fix .*0;owned" "$T/t10" && ! LC_ALL=C grep -q $'"'"'\033'"'"' "$T/t10"'
# A partial clone: trusted, the search fetches what it needs and finds the fix,
# as before; untrusted, nothing is fetched, and a search git could not finish
# is "unknown", never "not fixed" (review B r8).
git config uploadpack.allowFilter true
git clone -q --no-local --filter=blob:none "file://$S" "$T/stale-pc" 2>/dev/null
# shellcheck disable=SC2034  # read inside the check string
blob="$(git rev-parse "$fix:f")"
check "stale: untrusted, a partial clone fetches nothing, and a search git could not finish is unknown (exit 4)" \
  '(cd "$T/stale-pc" && GIT_CONFIG_GLOBAL="$T/gc-stale" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale THE_FIX_STRING --deployed "$(git rev-parse HEAD)") > "$T/t11" 2>&1; [ $? -eq 4 ] && grep -q "could not be searched" "$T/t11" && ! GIT_NO_LAZY_FETCH=1 git -C "$T/stale-pc" cat-file -e "$blob" 2>/dev/null'
GIT_CONFIG_GLOBAL="$T/gc-stale" git config --global --add ant.trustedRepo "$(cd -P "$T/stale-pc" && pwd -P)"
check "stale: trusted, a partial clone finds the fix as a full clone does (exit 0)" \
  '(cd "$T/stale-pc" && GIT_CONFIG_GLOBAL="$T/gc-stale" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale THE_FIX_STRING --deployed "$(git -C "$S" rev-parse HEAD)") > "$T/t12" 2>&1'
# Nor a file a config names for the search to read (a FIFO would hold it
# forever, /dev/zero would fill memory): no order file, no mailmap (review B r9).
mkfifo "$T/cfg-fifo"
git config diff.orderFile "$T/cfg-fifo"; git config mailmap.file "$T/cfg-fifo"
check "stale: the search reads no order file or mailmap a config names (a FIFO there holds nothing)" \
  'timeout 20 "$ANT" stale THE_FIX_STRING --deployed "$(git rev-parse HEAD)" > "$T/t13" 2>&1; [ $? -eq 0 ]'
git config --unset diff.orderFile; git config --unset mailmap.file
# Its own text, capped and filtered: a long subject, a deployed_sha_cmd's output.
echo "LONG_FIX_STRING" >> f; git add f; git commit -q --no-verify -m "$(head -c 20000 /dev/zero | tr '\0' x)"
check "stale: the fix line is capped" '"$ANT" stale LONG_FIX_STRING --deployed "$(git rev-parse HEAD)" > "$T/t14" 2>&1 && [ "$(wc -c < "$T/t14")" -lt 2000 ]'
mkdir -p "$T/esc" && (cd "$T/esc" && git init -q . && git config user.email t@example.invalid && git config user.name t && echo ESC_DEP > a && git add a && git commit -qm a &&
  mkdir -p .ant && printf 'deployed_sha_cmd=printf "\\033]0;owned\\007dev"\n' > .ant/config)
GIT_CONFIG_GLOBAL="$T/gc-stale" git config --global --add ant.trustedRepo "$(cd -P "$T/esc" && pwd -P)"
check "stale: a deployed_sha_cmd's output is printed with no control character" \
  '(cd "$T/esc" && GIT_CONFIG_GLOBAL="$T/gc-stale" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale ESC_DEP) > "$T/t15" 2>&1; [ $? -eq 4 ] && grep -q "not a commit id" "$T/t15" && ! LC_ALL=C grep -q $'"'"'\033'"'"' "$T/t15"'
# No history is "not found", and a shallow clone cannot say "not fixed" (review B r9).
mkdir -p "$T/empty" && (cd "$T/empty" && git init -q .)
check "stale: a repository with no commits: not found in history (exit 1)" '(cd "$T/empty" && "$ANT" stale ANYTHING) > "$T/t16" 2>&1; [ $? -eq 1 ] && grep -q "not found in history" "$T/t16"'
mkdir -p "$T/unborn" && (cd "$T/unborn" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  echo UNBORN_FIX > a && git add a && git commit -qm fix && git symbolic-ref HEAD refs/heads/missing)
check "stale: HEAD on no commit while history sits on other refs is unknown (exit 4), never \"not fixed\" (review B r10)" \
  '(cd "$T/unborn" && "$ANT" stale UNBORN_FIX) > "$T/t18" 2>&1; [ $? -eq 4 ] && grep -q "unknown" "$T/t18"'
mkdir -p "$T/gone" && (cd "$T/gone" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  echo GONE_STRING > a && git add a && git commit -qm add && echo other > a && git commit -qam drop && echo more >> a && git commit -qam more)
git clone -q --depth 1 "file://$T/gone" "$T/gone-shallow" 2>/dev/null
check "stale: in a shallow clone a string not found is unknown (exit 4), never \"not fixed\"" \
  '(cd "$T/gone-shallow" && "$ANT" stale GONE_STRING) > "$T/t17" 2>&1; [ $? -eq 4 ] && grep -q "shallow" "$T/t17"'
# Untrusted, a lookup of --deployed fetches nothing either: a promisor remote
# whose fetch would run the repository's core.sshCommand.
mkdir -p "$T/lz" && (cd "$T/lz" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  echo base > a.txt && git add -A && git commit -qm base && echo LAZY_FIX > a.txt && git commit -qam fix &&
  git config core.repositoryformatversion 1 && git config extensions.partialClone origin &&
  git config remote.origin.url ssh://example.invalid/r.git && git config remote.origin.promisor true &&
  git config core.sshCommand "touch '$T/ssh-ran'; false")
check "stale: untrusted, looking up --deployed runs no fetch (and no core.sshCommand)" \
  '(cd "$T/lz" && GIT_CONFIG_GLOBAL="$T/gc-stale" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale LAZY_FIX --deployed 0123456789abcdef0123456789abcdef01234567) > /dev/null 2>&1; [ ! -e "$T/ssh-ran" ]'
GIT_CONFIG_GLOBAL="$T/gc-stale" git config --global --add ant.trustedRepo "$(cd -P "$S" && pwd -P)"
check "stale: in a trusted repository the deployed sha can come from .ant/config" \
  'GIT_CONFIG_GLOBAL="$T/gc-stale" GIT_CONFIG_NOSYSTEM=1 "$ANT" stale THE_FIX_STRING >/dev/null 2>&1 && [ -e "$T/stale-ran" ]'
check "stale: a ref name as the deployed commit is unknown, not deployed (exit 4)" \
  'git branch dev 2>/dev/null; "$ANT" stale THE_FIX_STRING --deployed dev > "$T/t9" 2>&1; [ $? -eq 4 ] && grep -q "not a commit id" "$T/t9"'

# ---------------------------------------------------------------- push-scope
U=$(mkrepo upstream-src)
P="$T/clone"
git clone -q "$U" "$P" >/dev/null 2>&1
cd "$P" || exit 2
git config user.email t@example.invalid; git config user.name t
check "push-scope: nothing ahead is clean" '"$ANT" push-scope > "$T/p1" 2>&1 && last "$T/p1" | grep -q "^ant push-scope: OK (0"'
echo a > a; git add a; git commit -q --no-verify -m "feat: gated"
mkdir -p .ant/work/logs/ant
printf 'time x\ntree %s\ncommit %s\n' "$(git rev-parse 'HEAD^{tree}')" "$(git rev-parse HEAD)" > .ant/work/logs/ant/last-gate
check "push-scope: a commit the gate cleared is clean" '"$ANT" push-scope > "$T/p2" 2>&1 && last "$T/p2" | grep -q "OK (1"'
echo b > b; git add b; git commit -q --no-verify -m "feat: never gated"
check "push-scope: a commit after the last gate is flagged" '! "$ANT" push-scope > "$T/p3" 2>&1 && grep -q "never gated" "$T/p3" && last "$T/p3" | grep -q "1 of 2"'
rm -f .ant/work/logs/ant/last-gate
check "push-scope: no gate record flags every commit" '! "$ANT" push-scope > "$T/p4" 2>&1 && last "$T/p4" | grep -q "2 of 2"'
# @S-commit-020: last-gate is one file per checkout; push-scope reads every
# worktree's. "side" has no upstream and no origin/side.
git worktree add -q -b side "$T/wt2" HEAD >/dev/null 2>&1
LG=.ant/work/logs/ant/last-gate DEF="$(git symbolic-ref --short refs/remotes/origin/HEAD)"
gate_rec() { mkdir -p "$1/.ant/work/logs/ant"; printf 'time x\ntree %s\ncommit %s\n' "$(git -C "$1" rev-parse 'HEAD^{tree}')" "$(git -C "$1" rev-parse HEAD)" > "$1/$LG"; }
check "push-scope: no upstream compares with origin's default branch, named" \
  '(cd "$T/wt2" && "$ANT" push-scope) > "$T/p5" 2>&1; grep -qx "  (no upstream: comparing with $DEF, origin.s default branch)" "$T/p5" && last "$T/p5" | grep -q "ahead of $DEF" || { cat "$T/p5"; false; }'
gate_rec "$P"
check "push-scope: a gate recorded in the main checkout clears in a worktree" \
  '(cd "$T/wt2" && "$ANT" push-scope "$DEF") > "$T/p6" 2>&1 && last "$T/p6" | grep -q "OK (2" || { cat "$T/p6"; false; }'
rm -f "$P/$LG"; gate_rec "$T/wt2"
check "push-scope: a gate recorded in a worktree clears in the main checkout" \
  '"$ANT" push-scope > "$T/p7" 2>&1 && last "$T/p7" | grep -q "OK (2" || { cat "$T/p7"; false; }'
check "push-scope: a commit another checkout's record cleared names that checkout" \
  'grep -qF "  -- cleared by $T/wt2'"'"'s record" "$T/p7" || { cat "$T/p7"; false; }'
# A branch that committed a weaker gate= writes records that reach main's
# commits; such a record is not used (docubank review r1, opus-lens M1).
git worktree add -q -b weak "$T/wt4" HEAD >/dev/null 2>&1
mkdir -p "$T/wt4/.ant"; printf 'gate=true\n' > "$T/wt4/.ant/config"
git -C "$T/wt4" add .ant/config; git -C "$T/wt4" commit -q --no-verify -m "chore: a weaker gate"
gate_rec "$T/wt4"; mv "$T/wt2/$LG" "$T/lg-wt2"
check "push-scope: another checkout's record whose commit ran another gate= clears nothing, named" \
  '! "$ANT" push-scope > "$T/p15" 2>&1 && last "$T/p15" | grep -q "2 of 2" && grep -q "^  ! last-gate record .*wt4.*ran a gate= or gate_covered_by= other than HEAD.s -- not used" "$T/p15" || { cat "$T/p15"; false; }'
git worktree remove --force "$T/wt4"; mv "$T/lg-wt2" "$T/wt2/$LG"
mv "$T/wt2/$LG" "$T/lg-elsewhere"; ln -s "$T/lg-elsewhere" "$T/wt2/$LG"
check "push-scope: another checkout's record that is a link clears nothing" \
  '! "$ANT" push-scope > "$T/p8" 2>&1 && last "$T/p8" | grep -q "2 of 2" || { cat "$T/p8"; false; }'
rm -f "$T/wt2/$LG"
git worktree add -q -b evil "$T/wt3" HEAD >/dev/null 2>&1
gate_rec "$T/wt3"; git -C "$T/wt3" add -f "$LG"; git -C "$T/wt3" commit -q --no-verify -m "a gate record rides along"
check "push-scope: another checkout's record git tracks there clears nothing" \
  '! "$ANT" push-scope > "$T/p9" 2>&1 && last "$T/p9" | grep -q "2 of 2" || { cat "$T/p9"; false; }'
check "push-scope: a named base that does not resolve never falls to the default branch" \
  '! (cd "$T/wt2" && "$ANT" push-scope no-such-ref) > "$T/p11" 2>&1 && grep -q "no-such-ref is not a commit here" "$T/p11" && ! grep -q "comparing with" "$T/p11" || { cat "$T/p11"; false; }'
mkdir -p "$T/wt2/.ant/work/logs/ant"; printf 'time x\ncommit HEAD\n' > "$T/wt2/$LG"
check "push-scope: another checkout's record that names a ref, not a commit id, clears nothing" \
  '! "$ANT" push-scope > "$T/p12" 2>&1 && last "$T/p12" | grep -q "2 of 2" || { cat "$T/p12"; false; }'
rm -f "$T/wt2/$LG"
git tag "$DEF" HEAD
check "push-scope: a tag named like origin's default branch does not stand for it" \
  '(cd "$T/wt2" && "$ANT" push-scope) > "$T/p13" 2>&1; grep -qx "  (no upstream: comparing with $DEF, origin.s default branch)" "$T/p13" && last "$T/p13" | grep -q "2 of 2" || { cat "$T/p13"; false; }'
git tag -d "$DEF" >/dev/null
git remote set-head origin -d
check "push-scope: no origin/HEAD falls to origin/main or origin/master, said" \
  '(cd "$T/wt2" && "$ANT" push-scope) > "$T/p10" 2>&1; grep -qx "  (no upstream: comparing with $DEF, origin/HEAD is not set)" "$T/p10" || { cat "$T/p10"; false; }'
git update-ref "refs/remotes/origin/trunk" "refs/remotes/$DEF"; git update-ref -d "refs/remotes/$DEF"
check "push-scope: no upstream, no origin/HEAD, main or master stops, naming set-head" \
  '! (cd "$T/wt2" && "$ANT" push-scope) > "$T/p14" 2>&1 && grep -q "set-head origin --auto" "$T/p14" || { cat "$T/p14"; false; }'
git update-ref "refs/remotes/$DEF" refs/remotes/origin/trunk; git update-ref -d refs/remotes/origin/trunk
git remote set-head origin "${DEF#origin/}"
git worktree remove --force "$T/wt3"; git worktree remove --force "$T/wt2"

# ---------------------------------------------------------------- record
D=$(mkrepo docs)
cd "$D" || exit 2
mkdir -p .ant docs/decisions
printf 'lessons=docs/LESSONS.md\ndecisions=docs/decisions\nglossary=docs/GLOSSARY.md\n' > .ant/config
printf '# LESSONS\n\n## L-001 one\n\n## L-007 seven\n' > docs/LESSONS.md
printf '# D-003\n' > docs/decisions/D-003-old.md
git add -A; git commit -q --no-verify -m docs
check "record new lesson: the next id after the highest, with an Enforced-by line" \
  '"$ANT" record new lesson "Gates must be one command" > "$T/r1" 2>&1 && grep -q "^## L-008 Gates must be one command" docs/LESSONS.md && grep -q "Enforced by" docs/LESSONS.md'
git commit -q --no-verify -am l8
# An id used once is never reused, even when its text is gone.
sed '/L-008/d' docs/LESSONS.md > "$T/l" && cp "$T/l" docs/LESSONS.md; git commit -q --no-verify -am "drop l8"
check "record new lesson: an id from history is never reused" '"$ANT" record new lesson "Next" >/dev/null 2>&1 && grep -q "^## L-009 Next" docs/LESSONS.md'
# Measured on a real repo 2026-10-18: a whole-repo scan read an unrelated
# "D-35475891" in a data file as a decision id and handed out D-35475892.
# Only the record's own file or directory, and its history, count.
mkdir -p data; printf 'ref D-35475891 and L-99999\n' > data/noise.txt; git add data; git commit -q --no-verify -m noise
check "record new decision: a file named D-004-<slug>" '"$ANT" record new decision "Use one gate" >/dev/null 2>&1 && [ -f docs/decisions/D-004-use-one-gate.md ]'
check "record new: ids elsewhere in the repo do not count" '[ ! -e docs/decisions/D-35475892* ] && ! grep -q "L-100000" docs/LESSONS.md'
check "record lint: clean docs pass" '"$ANT" record lint > "$T/r2" 2>&1 && last "$T/r2" | grep -q "^ant record lint: OK"'
printf '\n## L-001 duplicate\n' >> docs/LESSONS.md
check "record lint: a duplicate lesson id fails" '! "$ANT" record lint > "$T/r3" 2>&1 && grep -q "L-001" "$T/r3"'
sed '/L-001 duplicate/d' docs/LESSONS.md > "$T/l" && cp "$T/l" docs/LESSONS.md
long=$(printf 'x%.0s' $(seq 1 401))
printf '| Term | Definition | Context |\n|---|---|---|\n| **ok** | short | fine |\n| **long** | %s | y |\n' "$long" > docs/GLOSSARY.md
check "record lint: a glossary row over 400 characters fails" '! "$ANT" record lint > "$T/r4" 2>&1 && grep -q "long" "$T/r4"'
printf '| Term | Definition | Context |\n|---|---|---|\n| **cjk** | %s | 中 |\n' "$(printf '字%.0s' $(seq 1 300))" > docs/GLOSSARY.md
check "record lint: the cap counts characters, not bytes" '"$ANT" record lint >/dev/null 2>&1'
# Measured against a real glossary 2026-10-18: untrimmed cells counted the
# padding (+4 a row) and an escaped \| split one cell in two.
pad=$(printf 'y%.0s' $(seq 1 398))
printf '| Term | Definition | Context |\n|---|---|---|\n| **pad** |   %s   |   \\|   |\n' "$pad" > docs/GLOSSARY.md
check "record lint: cells are trimmed and an escaped pipe stays in its cell (398 + 2 = 400)" '"$ANT" record lint > "$T/r5" 2>&1 || { cat "$T/r5"; false; }'
printf 'glossary_measure_drop=../\n' >> .ant/config
printf '| Term | Definition | Context |\n|---|---|---|\n| **rel** | %s | [x](../a) |\n' "$(printf 'z%.0s' $(seq 1 391))" > docs/GLOSSARY.md
check "record lint: glossary_measure_drop is removed before counting" '"$ANT" record lint >/dev/null 2>&1'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
