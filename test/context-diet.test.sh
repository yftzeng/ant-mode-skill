#!/usr/bin/env bash
# What an agent loads and how long it lives: ant doctor names a rules file
# that is only @imports (S-usage-guard-045), and the plugin's agents compact
# at the hand-over point, with the orchestration reference that says how
# phases hand over (S-usage-guard-044).
# shellcheck disable=SC2016,SC2034 # the check strings, and the variables they read, are eval'd later
set -uo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$P/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# ---------------------------------------------------------------- S-usage-guard-045
# @S-usage-guard-045
R="$T/repo"; mkdir -p "$R"; cd "$R" || exit 2
{ git init -q . && git config user.email t@example.invalid && git config user.name t &&
  echo seed > seed && git add seed && git commit -q --no-verify -m seed; } >/dev/null 2>&1
"$ANT" init >/dev/null 2>&1
"$ANT" doctor > "$T/d0" 2>&1; rc0=$?
mkdir -p .claude/rules/deep
printf -- '---\npaths: src/api/**\n---\n@docs/api-rules.md\n' > .claude/rules/api.md
printf -- '---\npaths:\n  - web/**\n---\n\n@docs/a.md\n\n  @docs/b.md\n' > .claude/rules/deep/ui.md
printf -- '---\npaths: src/**\n---\n@docs/a.md\nAlways go through the client.\n' > .claude/rules/text.md
printf -- '@docs/a.md\n' > .claude/rules/plain.md
printf -- '---\npaths: src/**\n---\n' > .claude/rules/empty.md
"$ANT" doctor > "$T/d1" 2>&1; rc1=$?
check "doctor: a rules file whose body after its frontmatter is only @imports is named, with what to do" \
  'grep -q "^  - .claude/rules/api.md: its body is only @imports, which a path-scoped rule does not expand -- put the rules in the file itself" "$T/d1" || { cat "$T/d1"; false; }'
check "doctor: at any depth, blank lines and indentation aside" 'grep -q "^  - .claude/rules/deep/ui.md: its body is only @imports" "$T/d1"'
check "doctor: a rules file with text of its own, one without frontmatter, and one with no body are not named" \
  '! grep -qE "rules/(text|plain|empty)\.md" "$T/d1"'
printf -- '---\npaths: src/**\n---\n@docs/a.md\n' > ".claude/rules/esc$(printf '\033]0;x\007')name.md"
"$ANT" doctor > "$T/d2" 2>&1
check "doctor: a rules file's name reaches the terminal without control characters (review CD r1)" \
  'grep -q "rules/esc.*name.md: its body is only @imports" "$T/d2" && ! grep -q "$(printf "\033")" "$T/d2" && ! grep -q "$(printf "\007")" "$T/d2" || { cat -v "$T/d2"; false; }'
rm -f .claude/rules/esc*name.md
check "doctor: it is a notice, not a problem -- the exit status does not change" '[ "$rc0" = "$rc1" ] && [ "$(grep -c "✗" "$T/d0")" = "$(grep -c "✗" "$T/d1")" ]'

# ---------------------------------------------------------------- S-usage-guard-044
# @S-usage-guard-044
want="$(sed -nE 's/^ *"usage_ctx_handoff": ([0-9]+),.*/\1/p' "$P/plugins/ant-usage/libexec/ant-usage.py")"
fm() { awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f' "$1"; }
for a in ant-worker ant-reviewer; do
  f="$P/agents/$a.md"
  check "agents: $a ships with a name, a description and autoCompactWindow equal to usage_ctx_handoff's default ($want)" \
    '[ -n "$want" ] && [ -f "$f" ] && fm "$f" | grep -qx "name: $a" && fm "$f" | grep -q "^description: ." && [ "$(fm "$f" | sed -n "s/^autoCompactWindow: //p")" = "$want" ]'
  check "agents: $a hands over with ant brief --status" 'grep -q "ant brief --status > <scratchpad>/status-<task>.md" "$f"'
done
# @S-usage-guard-050
F="$P/agents/ant-finder.md"
check "agents: ant-finder is a haiku agent for where-is-X searches, Read/Grep/Glob only, compacting at the hand-over point" \
  '[ -f "$F" ] && FM="$(fm "$F")" && grep -qx "name: ant-finder" <<<"$FM" && grep -q "^description: .*WHERE.*path:line" <<<"$FM" && grep -q "^description: .*\"no\" or \"none\"" <<<"$FM" && grep -qx "model: haiku" <<<"$FM" && grep -qx "tools: Read, Grep, Glob" <<<"$FM" && [ "$(sed -n "s/^autoCompactWindow: //p" <<<"$FM")" = "$want" ]'
check "agents: ant-finder never states a negative, runs a positive control, names what it did not search, has no shell" \
  '[ -f "$F" ] && grep -qF "Never state a negative as a fact" "$F" && grep -qF "not found by the queries above" "$F" && grep -qF "positive control" "$F" && grep -qF "including the ones that returned 0" "$F" && grep -qF "gitignored and hidden files" "$F" && grep -qF "You have no shell" "$F" && grep -qF "process table" "$F"'
# Read-only by its tools, not by its instructions (review M1 of 0.20.9): the
# frontmatter keys are exactly these five, so no key that adds tools back
# (memory: adds Read, Write and Edit; background:, any later key) and no second
# tools line slips in (finderfix r1, opus-lens M1 and sonnet L2); every line is
# one of those keys (no YAML "? key" or indented form), and no "---" inside a
# value, where Claude Code's frontmatter regex would end early and drop the
# tools line, inheriting every tool (finderfix r2, opus-lens M1 and L1); and the body
# names no shell command, so it cannot hand the model a writing form
# (find -exec, git log --output=, sed -i) that a later Bash entry would run.
check "agents: ant-finder's frontmatter has only name, description, model, tools and autoCompactWindow, and its body names no shell command or writing form" \
  '[ -f "$F" ] && [ "$(sed -n "s/^\([^[:space:]#][^:]*\):.*/\1/p" <<<"$(fm "$F")" | sort | tr "\n" " ")" = "autoCompactWindow description model name tools " ] && [ -z "$(grep -vE "^(name|description|model|tools|autoCompactWindow): " <<<"$(fm "$F")")" ] && ! grep -qF -- "---" <<<"$(fm "$F")" && ! grep -qE "(^|[^[:alnum:]])Bash([^[:alnum:]]|\$)|\`(rg|grep|find|ls|stat|wc|head|tail|sed|awk|git|ps|pgrep|xargs|tee)[ \`]|-exec|--output|sed -i" <<<"$(awk "NR==1&&/^---\$/{f=1;next} f&&/^---\$/{f=0;b=1;next} b" "$F")"'
O="$P/skills/ant-mode/references/orchestration.md"
check "orchestration: one fresh agent per phase, never resume a multi-day agent, a lock or queue wait ends the run" \
  'grep -q "one fresh agent (\`ant-worker\`)" "$O" && grep -q "Never resume a multi-day agent" "$O" && grep -q "A lock or a queue wait ends the run" "$O"'
check "orchestration: the session-start routing points at it" 'grep -q "references/orchestration.md" "$P/hooks/routing.md"'
check "orchestration: the hand-over, and a lower usage_ctx_handoff matched by CLAUDE_CODE_AUTO_COMPACT_WINDOW" \
  'grep -q "ant brief --status > <scratchpad>/status-<task>.md" "$O" && grep -q "CLAUDE_CODE_AUTO_COMPACT_WINDOW" "$O" && grep -q "autoCompactWindow: $want" "$O"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
