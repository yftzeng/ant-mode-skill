#!/usr/bin/env bash
# ant review lint <name> [--tier N] (S-review-setup-023): the record checks
# ant evidence runs before any layer (libexec/ant-records.sh, the same
# functions), on the change's records as they are, every error at once:
# "<file>[:<line>]: <message>", one line each. No layer, no approval, no spec
# index, no file written. Exit 0 clean, 1 errors, 2 usage.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=./ant-records.sh
. "$(dirname "${BASH_SOURCE[0]}")/ant-records.sh"

usage="ant review lint <name> [--tier 1|2|3|4]"
name="${1:-}"
[[ "$name" =~ $NAME_ERE ]] || { echo "ant review lint: '$name' is not a plain name -- $usage" >&2; exit 2; }
shift
tier=""
while [ $# -gt 0 ]; do
  case "$1" in
    --tier) tier="${2:-}"; shift 2 || shift
      case "$tier" in 1|2|3|4) ;; *) echo "ant review lint: --tier 1|2|3|4" >&2; exit 2 ;; esac ;;
    *) echo "ant review lint: unknown argument '$1' -- $usage" >&2; exit 2 ;;
  esac
done
dir="$ROOT/.ant/work/$name"
[ -f "$dir/base" ] || { echo "ant review lint: no change $name -- ant change new $name" >&2; exit 2; }
cd "$ROOT" || exit 2
if [ -z "$tier" ]; then
  # The records the tier decides are review.md and failure-model.md (tier 3-4).
  if [ -f "$dir/review.md" ] || [ -f "$dir/failure-model.md" ]; then tier=3; else tier=2; fi
  echo "  - tier $tier assumed (review.md or failure-model.md: 3, else 2) -- --tier N checks as ant evidence --tier N"
fi
# What record_checks reads, set as ant evidence sets it.
base="" base_scope="" base_how=""
# shellcheck disable=SC2034  # read by record_checks (ant-records.sh)
IFS=$'\t' read -r base base_scope base_how <<<"$(change_base "$dir")" || :
# shellcheck disable=SC2034  # read by record_checks
unskippable="$(unskippable_names)"
# shellcheck disable=SC2034  # read by record_checks (ant-records.sh)
skipped=0 na="" unavail="" subst=""
# Its own progress lines are evidence's report; here only the errors count.
record_checks all >/dev/null 2>&1
for e in ${REC_ERRS[@]+"${REC_ERRS[@]}"}; do
  printf '%s: %s\n' "${e%%$'\t'*}" "${e#*$'\t'}"
done
n="${#REC_ERRS[@]}"
if [ "$n" -gt 0 ]; then echo "ant review lint: FAILED ($n record error(s))"; exit 1; fi
echo "ant review lint: OK (tier $tier)"
