#!/usr/bin/env bash
# ant pending -- what waits for the operator (feature review-budget): the
# findings a review stopped at its budget added to the backlog, and the reviews
# parked over their budget, numbered; then each approved review not resumed
# yet. Last line: "ant pending: <a> awaiting a decision, <b> approved to resume".
# S-review-budget-007 S-review-budget-008
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
[ $# -eq 0 ] || { echo "ant pending: takes no argument" >&2; exit 2; }
have python3 || { echo "ant pending: needs python3" >&2; exit 2; }
review_budget_py pending
