#!/usr/bin/env bash
# ant workers [--dir <claude projects dir>] [--hours H]
#   Read-only, for the root session: each sub-agent worker (its first prompt
#   names a status-<task>.md) whose status file is not final, one line --
#   minutes since its transcript grew, its own detach jobs and how long since
#   their logs grew, and "ended, job <name> still running" / "ended, status not
#   final" when it ended its turn with no background task of its own to wake
#   it. Last line: OK (exit 0) or STUCK (exit 1). Feature: stuck-hook.
# ant workers hook
#   The SubagentStop hook's work (hooks/subagent-stop.sh): hook JSON on stdin,
#   a decision or nothing on stdout, always exit 0.
# python3 (standard library) does the work: specs/features/stuck-hook.md.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./have.sh
. "$HERE/have.sh"
if [ "${1:-}" = hook ]; then
  have python3 || exit 0
  # -I: the hook runs in whatever directory the session is in; nothing there is imported.
  exec python3 -I "$HERE/ant-workers.py" hook
fi
if ! have python3; then echo "ant workers: needs python3, which is not installed here"; exit 2; fi
exec python3 -I "$HERE/ant-workers.py" report "$@"
