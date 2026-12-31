#!/usr/bin/env bash
# The SubagentStop hook (feature stuck-hook): sends a worker back, at most
# stuck_hook_max= times, when it ends with its own detach job still running or
# its status file not final -- unless a background task of its own will wake
# it. Off unless the repository's .ant/config says stuck_hook=on; files only,
# no command, no test; any doubt lets the stop through (exit 0, no output).
exec bash "$(dirname "${BASH_SOURCE[0]}")/../libexec/ant-workers.sh" hook
