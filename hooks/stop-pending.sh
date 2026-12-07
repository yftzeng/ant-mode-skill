#!/usr/bin/env bash
# The Stop hook (feature review-budget, S-review-budget-009): before the
# session ends, asks the operator once per decision state about reviews parked
# over their budget and findings a stop added to the backlog. Off unless the
# repository's .ant/config says review_stop_hook=on; without python3, outside
# a repository, or with stop_hook_active it lets the stop through.
# shellcheck source=../libexec/have.sh
. "$(dirname "${BASH_SOURCE[0]}")/../libexec/have.sh"
have git || exit 0
top="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
# Through lib.sh repo_file (S-antchup-012): a committed .ant/config linked to
# /dev/zero made this hook read forever at every stop, in any repository.
( cd "$top" && . "$(dirname "${BASH_SOURCE[0]}")/../libexec/lib.sh" 2>/dev/null && t="$(repo_file .ant/config)" && grep -qx 'review_stop_hook=on' <<<"$t" ) 2>/dev/null || exit 0
have python3 || exit 0
exec python3 "$(dirname "${BASH_SOURCE[0]}")/../libexec/ant-review-budget.py" pending --hook
