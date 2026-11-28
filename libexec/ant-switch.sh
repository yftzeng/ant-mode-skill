#!/usr/bin/env bash
# ant approval [auto|human]       is spec approval a human step? (default auto)
# ant evidence-mode [trailer|commit]  where EVIDENCE goes (default trailer)
#
# Both are lines in .ant/config; editing the file by hand does the same.
#   approval=auto     the agent approves; commits and EVIDENCE say "auto",
#                     and ant push-scope lists those commits for review
#   approval=human    ant change approve needs --by "<their words>"
#   evidence=trailer  the commit carries the verdict; the report stays local
#   evidence=commit   the report is also written to specs/evidence/ and must
#                     be committed with the change
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

case "${1:-}" in
  approval) key=approval allowed="auto human" now="$(approval_mode)" ;;
  evidence-mode) key=evidence allowed="trailer commit" now="$(evidence_mode)" ;;
  *) echo "ant-switch: approval | evidence-mode" >&2; exit 2 ;;
esac
want="${2:-}"
if [ -z "$want" ]; then echo "$key: $now"; exit 0; fi
case " $allowed " in *" $want "*) ;; *) echo "ant ${1}: $want is not one of: $allowed" >&2; exit 2 ;; esac
conf_set "$key" "$want"
echo "$key: $want (was $now)"
