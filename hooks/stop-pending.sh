#!/usr/bin/env bash
# The Stop hook (feature review-budget, S-review-budget-009): before the
# session ends, asks the operator once per decision state about reviews parked
# over their budget and findings a stop added to the backlog. Off unless the
# repository's .ant/config says review_stop_hook=on; without python3, outside
# a repository, or with stop_hook_active it lets the stop through.
top="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
grep -qx 'review_stop_hook=on' "$top/.ant/config" 2>/dev/null || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
exec python3 "$(dirname "${BASH_SOURCE[0]}")/../libexec/ant-review-budget.py" pending --hook
