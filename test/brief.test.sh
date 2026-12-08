#!/usr/bin/env bash
# ant brief: the brief a fresh sub-agent starts from, in throwaway repos, with
# and without the repo's own .ant/brief.md; and ant init's template for it.
set -uo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC2034 # read inside the check strings
ANT="$P/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016 # the check strings are eval'd later
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

mkrepo() {
  local r="$T/$1"
  mkdir -p "$r/.ant"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t ) || exit 1
  echo "$r"
}

# @S-usage-guard-039
R="$(mkrepo plain)"
printf 'gate=true\nreview_tier3=sonnet\nreview_tier4=fable,sonnet\n' > "$R/.ant/config"
cd "$R" || exit 1
check "brief: exits 0 and its last line is the verdict, saying there is no .ant/brief.md" \
  '"$ANT" brief > "$T/b1" 2> "$T/b1.err" && [ "$(last "$T/b1")" = "ant brief: OK ($(($(wc -l < "$T/b1") - 1)) lines, no .ant/brief.md)" ] || { cat "$T/b1" "$T/b1.err"; false; }'
check "brief: names the ant command by absolute path" 'grep -qF "$P/bin/ant" "$T/b1"'
check "brief: says to invoke the ant-mode skill before acting, and why" \
  'grep -qi "invoke the ant-mode skill before acting" "$T/b1" && grep -qi "SessionStart" "$T/b1"'
check "brief: long jobs through scripts/detach.sh, gates through scripts/logged.sh" \
  'grep -q "scripts/detach.sh run" "$T/b1" && grep -q "scripts/logged.sh" "$T/b1" && grep -q "never .*nohup" "$T/b1"'
check "brief: never pipe into tail or head when acting on the exit code" \
  'grep -qi "never pipe a command into tail or head when you act on its exit code" "$T/b1"'
check "brief: commit only through scripts/commit.sh, only when the task brief says so; never push" \
  'grep -q "scripts/commit.sh" "$T/b1" && grep -qi "only when the task brief says so" "$T/b1" && grep -qi "never push" "$T/b1"'
check "brief: the reviewers .ant/config names, which the parent runs" \
  'grep -q "tier 3 = sonnet; tier 4 = fable, sonnet" "$T/b1" && grep -qi "cannot be spawned by a sub-agent" "$T/b1" && grep -qi "the parent runs" "$T/b1"'
check "brief: the red rule -- mechanical lint/format only; logic, money, authorization stop with message and file:line" \
  'grep -qi "lint or format" "$T/b1" && grep -qi "logic, money or authorization" "$T/b1" && grep -q "file:line" "$T/b1"'
check "brief: the report format -- one line per change, verdict, layer numbers, exact red messages, no log dumps" \
  'grep -qi "one line per change" "$T/b1" && grep -qi "layer" "$T/b1" && grep -qi "exact message" "$T/b1" && grep -qi "no log dumps" "$T/b1"'
check "brief: with no reviewers set it says defaults, as session start does" \
  'printf "gate=true\n" > .ant/config; "$ANT" brief > "$T/b2" 2>&1 && grep -q "tier 3 = defaults; tier 4 = defaults" "$T/b2"'

R2="$(mkrepo own)"
printf 'gate=true\n' > "$R2/.ant/config"
# A repo's own lines, with shell-looking text that must arrive as written.
printf '%s\n' '# Repo brief' 'Never touch tenant 42; `make ci` is off-limits while $JOB runs.' 'a \backslash and a %s stay' > "$R2/.ant/brief.md"
cd "$R2" || exit 1
check "brief: the repo's .ant/brief.md is appended verbatim, after the generic part" \
  '"$ANT" brief > "$T/b3" 2>&1 && sed "\$d" "$T/b3" | tail -n 3 | cmp -s - .ant/brief.md && [ "$(grep -n "Never touch tenant 42" "$T/b3" | cut -d: -f1)" -gt "$(grep -n "file:line" "$T/b3" | cut -d: -f1)" ] || { cat "$T/b3"; false; }'
check "brief: the verdict says .ant/brief.md was appended" \
  '[ "$(last "$T/b3")" = "ant brief: OK ($(($(wc -l < "$T/b3") - 1)) lines, .ant/brief.md appended)" ]'
check "brief: a .ant/brief.md without a final newline does not glue its last line to the verdict" \
  'printf "no final newline" > .ant/brief.md; "$ANT" brief > "$T/b4" 2>&1 && [ "$(tail -n 2 "$T/b4" | head -n 1)" = "no final newline" ] && grep -q "^ant brief: OK" <<<"$(last "$T/b4")"'
check "brief: a symlinked .ant/brief.md is not followed (a repo cannot pull a file from outside it into the brief)" \
  'printf "SECRET-OUTSIDE\n" > "$T/outside"; rm -f .ant/brief.md; ln -s "$T/outside" .ant/brief.md; "$ANT" brief > "$T/b5" 2>&1 && ! grep -q SECRET-OUTSIDE "$T/b5" && grep -q "no .ant/brief.md" <<<"$(last "$T/b5")" || { cat "$T/b5"; false; }'
rm -f .ant/brief.md

R3="$(mkrepo init)"
cd "$R3" || exit 1
check "init: writes a short .ant/brief.md template when there is none" \
  '"$ANT" init > "$T/i1" 2>&1 && [ -f .ant/brief.md ] && [ "$(wc -l < .ant/brief.md)" -le 20 ] && grep -q "ant brief" .ant/brief.md && grep -q "+ .ant/brief.md" "$T/i1" || { cat "$T/i1"; false; }'
check "init: leaves an existing .ant/brief.md as it is" \
  'echo "mine" > .ant/brief.md; "$ANT" init > "$T/i2" 2>&1; [ "$(cat .ant/brief.md)" = mine ] && ! grep -q "+ .ant/brief.md" "$T/i2"'

# The outcome (S-change-005) travels in the brief and in the hand-over file.
check "brief: tells the agent to work to the Outcome and Not lines" '"$ANT" brief > "$T/bo" 2>&1; grep -q "^## Outcome" "$T/bo" || { tail -3 "$T/bo"; false; }'
check "brief --status: the hand-over file has the Outcome and Not lines" '"$ANT" brief --status 2>/dev/null > "$T/st" && grep -qx "Outcome: <who can do or see what when this is done>" "$T/st" && grep -qx "Not: <what it will not do, or none>" "$T/st"'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
