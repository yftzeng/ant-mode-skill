#!/usr/bin/env bash
# ant brief -- the brief a fresh sub-agent starts from, on stdout.
#
#   ant brief > <scratchpad>/brief-<task>.md     then point the agent's prompt at it, plus the task
#   ant brief --status > <scratchpad>/status-<task>.md   the status file an agent hands over with
#
# A fork inherits the parent's whole context on every one of its calls; a
# fresh agent knows only its prompt. Call-heavy work (implementation,
# evidence, mutants, reports) goes to a fresh agent, and this is what it needs
# before it acts: the ant path, the mechanics, who runs reviews, the red rule
# and the report format -- then the repo's own .ant/brief.md, verbatim. The
# usage guard's fork rule (ant usage check) points here.
#
# Past usage_ctx_handoff tokens of context per call the guard tells an agent
# to hand over (S-usage-guard-043): --status prints the status file it fills
# in -- goal, decisions, files touched, open items, the exact next step -- and
# a fresh agent resumes from it; the verdict goes to stderr, so the file holds
# only the template.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

case "${1:-}" in
  "") ;;
  --status)
    cat <<EOF
# Status: <task> ($(date -u +%Y-%m-%dT%H:%MZ))

Written to hand over: a fresh agent resumes from this file, never the agent that wrote it.

## Goal
<what this task is for, in one or two lines; the brief it started from>

## Outcome
Outcome: <who can do or see what when this is done>
Not: <what it will not do, or none>

## Decisions
- <a choice made, and why; a question for the operator, with your recommendation first>

## Files touched
- <path> -- <what changed; committed (sha) or not>

## Open items
- <what is left, what is red and its exact message, what is running (job name, log path)>

## Exact next step
<the one command or edit the next agent runs first>
EOF
    echo "ant brief --status: OK -- fill in each section, then end your run and report this file's path" >&2
    exit 0 ;;
  *) echo "usage: ant brief [--status]" >&2; exit 2 ;;
esac

# The reviewers as session start names them: plan's own reader.
rv() { local v; v="$(review_tier_models "$1" 2>/dev/null)"; printf '%s' "${v:-defaults}" | sed 's/,/, /g'; }
own="$ROOT/.ant/brief.md"

out="$(mktemp)"
trap 'rm -f "$out" 2>/dev/null || :' EXIT
{
cat <<EOF
# Brief for a fresh sub-agent (ant-mode $(cat "$ANT_HOME/VERSION" 2>/dev/null))

ant: $ANT_HOME/bin/ant
Invoke the ant-mode skill before acting: a sub-agent gets no SessionStart hook, so nothing has loaded it for you.

## How to run things
- Long jobs: scripts/detach.sh run <name> -- <cmd>, then scripts/detach.sh wait <name> <secs>; never nohup, never pgrep -f.
- Gates and noisy commands: scripts/logged.sh <name> -- <cmd>; the last line is the verdict.
- Never pipe a command into tail or head when you act on its exit code: redirect to a log, capture rc=\$?, then read the log.
- Commit only through scripts/commit.sh, and only when the task brief says so. Never push.

## Outcome
The task states an Outcome line (who can do or see what) and a Not line: everything that outcome needs is yours to do (depth); a different outcome is proposed with its cost, not done (breadth). Walk the outcome at the end and say how it came out.

## Reviews
The reviewers .ant/config names (tier 3 = $(rv 3); tier 4 = $(rv 4)) cannot be spawned by a sub-agent: the parent runs reviews. Say in your report what needs one.

## When something is red
- A mechanical lint or format failure: fix it, rerun, report what you changed.
- Anything in logic, money or authorization: do not fix it. Stop and report the exact message and file:line.

## Report
One line per change: its verdict, each layer's numbers, and any red with its exact message. No log dumps.

## Hand over
When the usage guard says the context is past the hand-over point: \`$ANT_HOME/bin/ant brief --status > <scratchpad>/status-<task>.md\`, fill it in (goal, decisions, files touched, open items, the exact next step), then end your run and report its path. A wait or a lock that would keep you polling ends the run the same way.
EOF
# S-antchup-012: through lib.sh repo_file_ok -- no link, a regular file in
# this checkout (a linked .ant put a file of the user's into every sub-agent).
own_ok=0; repo_file_ok "$own" && own_ok=1
if [ "$own_ok" = 1 ]; then
  echo
  echo "## This repo (.ant/brief.md)"
  head -c 65536 "$own"   # a repo file, printed into every sub-agent: capped, never via a symlink
  # A file without a final newline must not glue its last line to the verdict.
  [ -z "$(tail -c 1 "$own")" ] || echo
fi
} > "$out"
cat "$out"
lines="$(wc -l < "$out" | tr -d ' ')"
if [ "$own_ok" = 1 ]; then echo "ant brief: OK ($lines lines, .ant/brief.md appended)"
else echo "ant brief: OK ($lines lines, no .ant/brief.md)"; fi
