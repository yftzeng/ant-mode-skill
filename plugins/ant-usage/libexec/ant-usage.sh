#!/usr/bin/env bash
# ant usage report [--days N] [--session ID]       weighted units per day, session and batch job; session ids; the account % series
# ant usage check [--explain]                      the PreToolUse guard: hook JSON on stdin, a decision on stdout
# ant usage ack [--minutes M] [--rule burn,account,batch,context,lean,fork|all]   the user silences the alerts (or a block-mode pause)
# ant usage pause [--all | --session ID] [--reason R]   the user stops every tool call (and, --all, every claude-batch call)
# ant usage resume [--all | --session ID]          the user lifts a pause
# ant usage statusline-tap [--then '<command>']    record the rate limits; a red marker while a rule fires; then the real statusline
#
# The guard (the ant-usage plugin's hooks/hooks.json, every tool) reads only what was appended to the
# transcript since its last call, at most 2 MB, and fires nine rules:
#   context  the latest call's context > usage_ctx_warn (250000)
#   burn     units in this session's last 60 min > usage_burn_pause (10000000)
#   account  the seven-day % gained > usage_week_pct_per_hour (5) points in the
#            last hour, or reaches 100% at that pace within usage_project_hours
#            (5) and before its reset. For who set the statusline tap up: without
#            one, or with usage_account=off in the user's config, it is "off"; with
#            no snapshot under 30 min old it is "unavailable", skipped and said
#   batch    units of every `ant claude-batch` call in the last 60 min (all jobs) > usage_batch_pause (5000000)
#   lean     a Bash `claude -p` without --setting-sources user, --strict-mcp-config and --tools
#   fork     an Agent (or Task) call with subagent_type "fork" while the latest call's context
#            > usage_fork_ctx (100000): a fork re-sends it on every call. usage_fork=deny
#            (default, in both modes) | warn | off; a prompt line `ant-fork-ok: <reason, 20+
#            characters>` lets it through, recorded in fork.jsonl; `ant brief` is the way out
#   handoff  the latest call's context > usage_ctx_handoff (300000): write the status file
#            (`ant brief --status`) and end; block mode denies all else but that, a report
#            and the first wait for a running job. 250000-300000 is the context rule's band
#   poll     the same wait or check usage_poll_repeat (3) times in the last 10 calls above
#            usage_ctx_warn; an alert in both modes
#   dupmem   a memory file loaded again from a second checkout; an alert in both modes
# usage_mode=warn (default): a firing rule is a "⚠ USAGE ALERT" systemMessage, first
# trigger then every usage_warn_every (20) calls, every 5 when twice over; nothing
# is denied. usage_mode=block: burn, account and batch pause by deny until ack,
# lean is denied. The fork rule follows usage_fork, not usage_mode. usage_notify_cmd runs once per episode. The user's pause
# denies everything in any mode. Keys come from <claude dir>/ant-usage/config
# (the user's; the only place to loosen, set usage_guard=off, usage_mode=warn or
# usage_notify_cmd) and the nearest repo .ant/config, which may only tighten.
# Advisory against a same-user agent: it denies the agent ack, pause, resume
# and writing the guard's files; a script that calls claude itself is out of
# its sight (ant claude-batch and a repo scan cover those).
#
# python3 (standard library) does the work. Without it the guard and the tap
# step aside -- they never fail a tool call or a statusline -- and report says why.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./have.sh
. "$HERE/have.sh"
if ! have python3; then
  case "${1:-}" in
    check) exit 0 ;;
    statusline-tap)
      [ "${2:-}" = --then ] && [ -n "${3:-}" ] || exit 0
      if command -v timeout >/dev/null 2>&1; then timeout 10 bash -c "$3"; else bash -c "$3"; fi
      exit 0 ;;
    *) echo "ant usage: needs python3, which is not installed here"; exit 2 ;;
  esac
fi
# -I: the hook runs in whatever directory the session is in; nothing there is imported.
exec python3 -I "$HERE/ant-usage.py" "$@"
