#!/usr/bin/env bash
# ant change new <name>                       start a change: record the commit it starts from
# ant change approve <name> [--by "<words>"]  record the approval of the feature specs as they are now
# ant change status <name>                    approved | drifted | unapproved
#
# A change is one requirement or one bug: it revises one or more feature specs
# (and their tests, code, decisions). Its working files live in
# .ant/work/<name>/ (ignored): base, approval, skip, notes, EVIDENCE.md.
#
# Approval is a switch (approval= in .ant/config, `ant approval`), auto by
# default: then `approve` records "auto" -- no one reviewed the spec, and the
# commit and EVIDENCE say so. With approval=human, `approve` needs --by and the
# words that approved it; an answer to a question is not approval. Either way
# the approval is bound to the content of every feature file changed since
# the change's base (change_base: the recorded one, or after a rebase the
# merge-base with the mainline) and to .ant/gauntlet.conf: an edit after it is
# drift.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

verb="${1:-}" name="${2:-}"
[[ "$name" =~ $NAME_ERE ]] || { echo "ant change: '$name' is not a plain name (a-z, 0-9, -)" >&2; exit 2; }
dir="$ROOT/.ant/work/$name"
shift 2

# The approval-relevant state now: one line per changed feature, then the gauntlet.
state() {  # <base>
  local f
  changed_features "$1" | while IFS= read -r f; do
    if [ -f "$f" ]; then echo "feature $f $(git hash-object "$f")"; else echo "feature $f deleted"; fi
  done
  echo "gauntlet $(gauntlet_hash)"
}

case "$verb" in
  new)
    [ -f "$dir/base" ] && { echo "ant change: $name exists (base $(cut -c1-12 "$dir/base")) -- continue it, or pick another name"; exit 1; }
    mkdir -p "$dir"
    git rev-parse -q --verify HEAD > "$dir/base" || { rm -rf "$dir"; echo "ant change: no commit to start from" >&2; exit 2; }
    echo "ant change: started $name at $(cut -c1-12 "$dir/base") -- revise the feature specs (ant spec find first), then: ant change approve $name"
    ;;
  approve)
    [ -f "$dir/base" ] || { echo "ant change: no change $name -- ant change new $name" >&2; exit 2; }
    by=""
    [ "${1:-}" = "--by" ] && by="${2:-}"
    mode="$(approval_mode)"
    if [ -n "$by" ]; then mode=human
    elif [ "$mode" = human ]; then
      echo "ant change: approval=human -- approve needs --by \"<the words that approved this spec>\""; exit 1
    fi
    st="$(state "$(change_base "$dir" | cut -f1)")"
    { echo "mode $mode"; [ -n "$by" ] && echo "by $by"; echo "time $(date -u +%Y-%m-%dT%H:%M:%SZ)"; printf '%s\n' "$st"; } > "$dir/approval"
    echo "ant change: approved ($mode$([ -n "$by" ] && echo ": $by"); specs $(grep '^feature ' <<<"$st" | git hash-object --stdin | cut -c1-12), $(grep -c '^feature ' <<<"$st") feature file(s))"
    ;;
  status)
    [ -f "$dir/base" ] || { echo "ant change: no change $name -- ant change new $name" >&2; exit 2; }
    [ -f "$dir/approval" ] || { echo "ant change: unapproved"; exit 1; }
    if ! grep -q '^gauntlet ' "$dir/approval"; then
      echo "ant change: drifted -- this approval predates the gauntlet binding; show the spec and .ant/gauntlet.conf and approve again"; exit 1
    fi
    # A set, not a sequence: compared sorted.
    now="$(state "$(change_base "$dir" | cut -f1)" | sort)"
    was="$(grep -E '^(feature|gauntlet) ' "$dir/approval" | sort)"
    if [ "$now" != "$was" ]; then
      if [ "$(grep '^gauntlet ' <<<"$now")" != "$(grep '^gauntlet ' <<<"$was")" ]; then
        echo "ant change: drifted -- .ant/gauntlet.conf changed since approval; show the change and approve again"
      else
        echo "ant change: drifted -- $(diff <(grep '^feature ' <<<"$was") <(grep '^feature ' <<<"$now") | sed -n 's/^[<>] feature \([^ ]*\).*/\1/p' | sort -u | tr '\n' ' ')changed since approval; show the change and approve again"
      fi
      exit 1
    fi
    echo "ant change: approved ($(sed -n 's/^mode //p' "$dir/approval")$(sed -n 's/^by /: /p' "$dir/approval"))"
    ;;
  *) echo "ant change: new | approve | status <name>" >&2; exit 2 ;;
esac
