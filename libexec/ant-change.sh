#!/usr/bin/env bash
# ant change new <name> [--base <rev>] [--outcome "<text>" [--not "<text>"]]
#                                                                start a change: record the commit it starts from
#                                                                (HEAD, or <rev>: an ancestor of HEAD); on an
#                                                                existing unapproved change, --base moves only its base
# ant change outcome <name> "<text>" [--not "<text>"]            state or replace the outcome its target user gets
# ant change approve <name> [--tier N] [--by "<words>"]          record the approval of the feature specs as they are now
# ant change status <name>                                       approved | drifted | unapproved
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
#
# The outcome (S-change-005..007): .ant/work/<name>/outcome, "Outcome: <who can
# do or see what>" and "Not: <what it will not do>", written before approval.
# From tier 2 up approval needs it (--tier 1 waives it and says so); an
# approval recorded before the rule (no outcome line) is not re-checked. Its
# hash is part of what was approved, so an edit after it is drift.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

verb="${1:-}" name="${2:-}"
[[ "$name" =~ $NAME_ERE ]] || { echo "ant change: '$name' is not a plain name (a-z, 0-9, -)" >&2; exit 2; }
dir="$ROOT/.ant/work/$name"
shift 2

# The approval-relevant state now: one line per changed feature, the gauntlet,
# and the outcome when there is one.
state() {  # <base>
  local f
  changed_features "$1" | while IFS= read -r f; do
    if [ -f "$f" ]; then echo "feature $f $(git hash-object "$f")"; else echo "feature $f deleted"; fi
  done
  echo "gauntlet $(gauntlet_hash)"
  outcome_hash
}
# The outcome file through repo_file (no link, a regular file, capped): absent
# prints nothing, unreadable prints "outcome unreadable" -- never as absent.
outcome_hash() {
  local rc=0; repo_file_ok "$dir/outcome" || rc=$?
  case "$rc" in
    0) if repo_file "$dir/outcome" 4096 >/dev/null 2>&1; then echo "outcome $(repo_file "$dir/outcome" 4096 | git hash-object --stdin)"
       else echo "outcome unreadable"; fi ;;
    1) ;;
    *) echo "outcome unreadable" ;;
  esac
}
one_line() { LC_ALL=C tr -d '\000-\037\177' <<<"$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }
OUTCOME_HOW="ant change outcome $name \"<who can do or see what>\" [--not \"<what it will not do>\"]"
# Parses --outcome/--not (or a bare first word as the outcome) into o_text, o_not; o_set=1 when given.
o_text="" o_not="none" o_set=0
parse_outcome() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --outcome) flag_text "${2-}"; o_text="${2-}" o_set=1; shift 2 || shift ;;
      --not) flag_text "${2-}"; o_not="${2-}"; shift 2 || shift ;;
      --*) echo "ant change: unknown argument '$1'" >&2; exit 2 ;;
      *) [ "$o_set" = 1 ] && { echo "ant change: one outcome, quoted" >&2; exit 2; }; o_text="$1" o_set=1; shift ;;
    esac
  done
  o_text="$(one_line "$o_text")"; o_not="$(one_line "$o_not")"; ! none_word "$o_not" || o_not=none
  [ "${#o_text}" -le 1000 ] && [ "${#o_not}" -le 1000 ] ||
    { echo "ant change: an outcome or Not is one line of at most 1000 characters -- $OUTCOME_HOW" >&2; exit 1; }
}
flag_text() { case "$1" in --*) echo "ant change: '$1' starts with -- (a flag taken as the text) -- quote the text: $OUTCOME_HOW" >&2; exit 2 ;; esac; }
# S-change-005: never written through a link or into a special file.
write_ok() { repo_write_ok "$1" || { echo "ant change: ${1#./} is a link or not a regular file -- not written through it; remove it" >&2; exit 1; }; }
outcome_ok() { [ "$o_set" = 1 ] && ! none_word "$o_text"; }
outcome_refuse() { echo "ant change: an outcome says who can do or see what, not '$o_text' -- $OUTCOME_HOW" >&2; exit 1; }
write_outcome() { write_ok "$dir/outcome"; printf 'Outcome: %s\nNot: %s\n' "$o_text" "$o_not" > "$dir/outcome"; }
# S-evidence-038: the walk line names the outcome it walked by this hash.
walk_hint() { echo "  when walked, in .ant/work/$name/walk: Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <how> [outcome $(outcome_hash | sed -n "s/^outcome \([0-9a-f]\{12\}\).*/\1/p")]"; }
has_outcome() { local o; o="$(repo_file "$dir/outcome" 4096 2>/dev/null | sed -n 's/^Outcome:[[:space:]]*//p' | head -1)"; [ -n "$o" ] && ! none_word "$o"; }

case "$verb" in
  new)
    # S-change-008: --base <rev> names the base; taken out before the outcome flags.
    b_set=0 b_rev="" rest=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --base) [ $# -ge 2 ] || { echo "ant change: --base needs a revision -- ant change new $name --base <rev>" >&2; exit 2; }
                b_set=1 b_rev="$2"; shift 2 ;;
        *) rest+=("$1"); shift ;;
      esac
    done
    set -- ${rest[@]+"${rest[@]}"}
    # S-change-010: on an existing change only --base, and only before approval.
    moving=0
    if [ -f "$dir/base" ]; then
      [ "$b_set" = 1 ] || { echo "ant change: $name exists (base $(cut -c1-12 "$dir/base")) -- continue it, or pick another name"; exit 1; }
      [ "$#" -eq 0 ] || { echo "ant change: $name exists -- new --base moves only its base; its outcome: $OUTCOME_HOW" >&2; exit 2; }
      [ ! -e "$dir/approval" ] && [ ! -L "$dir/approval" ] ||
        { echo "ant change: $name is approved -- the approval is bound to the specs changed since its base, so the base does not move under it: rm .ant/work/$name/approval, ant change new $name --base <rev>, then approve again: ant change approve $name"; exit 1; }
      moving=1
    fi
    parse_outcome "$@"
    [ "$o_set" = 0 ] || outcome_ok || outcome_refuse
    head_sha="$(git rev-parse -q --verify HEAD)" || { echo "ant change: no commit to start from" >&2; exit 2; }
    if [ "$b_set" = 1 ]; then
      # Never an option to git: a value starting with "-" is refused, and the
      # rest goes through --verify with ^{commit} appended.
      case "$b_rev" in ""|-*) echo "ant change: --base '$b_rev' is not a revision -- ant change new $name --base <rev>" >&2; exit 2 ;; esac
      base_sha="$(git rev-parse -q --verify "$b_rev^{commit}" 2>/dev/null)" ||
        { echo "ant change: --base '$b_rev' names no commit" >&2; exit 2; }
      git merge-base --is-ancestor "$base_sha" "$head_sha" 2>/dev/null ||
        { echo "ant change: --base '$b_rev' (${base_sha:0:12}) is not an ancestor of HEAD -- a base is a commit HEAD descends from" >&2; exit 2; }
    else
      base_sha="$head_sha"
      # S-change-009: HEAD's commits not in the mainline count as already in the base; say so.
      ml="$(mainline_ref)"
      case "$ml" in ""|'!'*) ;; *)
        n="$(git rev-list --count "$ml..$head_sha" -- 2>/dev/null)" || n=0
        if [ "${n:-0}" -gt 0 ] 2>/dev/null && mb="$(git merge-base "$head_sha" "$ml" 2>/dev/null)" && [ -n "$mb" ]; then
          mn="${ml#refs/heads/}"; mn="${mn#refs/remotes/}"
          echo "ant change: HEAD is $n commit(s) ahead of $mn -- they count as already in the base; if they are this change's, start it from there: ant change new $name --base $mb"
        fi ;;
      esac
    fi
    if [ "$moving" = 1 ]; then
      was="$(cut -c1-12 "$dir/base")"
      write_ok "$dir/base"
      printf '%s\n' "$base_sha" > "$dir/base" || { echo "ant change: the base could not be written" >&2; exit 2; }
      echo "ant change: moved the base of $name from $was to ${base_sha:0:12} (outcome and notes kept) -- next: ant change approve $name"
      exit 0
    fi
    mkdir -p "$dir"
    printf '%s\n' "$base_sha" > "$dir/base" || { rm -rf "$dir"; echo "ant change: the base could not be written" >&2; exit 2; }
    [ "$o_set" = 0 ] || { write_outcome; walk_hint; }
    if [ "$o_set" = 1 ]; then
      echo "ant change: started $name at $(cut -c1-12 "$dir/base") with its outcome -- revise the feature specs (ant spec find first), then: ant change approve $name"
    else
      echo "ant change: started $name at $(cut -c1-12 "$dir/base") -- state its outcome ($OUTCOME_HOW), revise the feature specs (ant spec find first), then: ant change approve $name"
    fi
    ;;
  outcome)
    [ -f "$dir/base" ] || { echo "ant change: no change $name -- ant change new $name" >&2; exit 2; }
    parse_outcome "$@"
    outcome_ok || outcome_refuse
    write_outcome; walk_hint
    if [ -f "$dir/approval" ]; then echo "ant change: outcome of $name written -- it was approved before: approve again"
    else echo "ant change: outcome of $name written -- next: ant change approve $name"; fi
    ;;
  approve)
    [ -f "$dir/base" ] || { echo "ant change: no change $name -- ant change new $name" >&2; exit 2; }
    by="" atier=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --by) by="${2:-}"; shift 2 || shift ;;
        --tier) atier="${2:-}"; shift 2 || shift ;;
        *) echo "ant change: unknown argument '$1' -- ant change approve <name> [--tier N] [--by \"<words>\"]" >&2; exit 2 ;;
      esac
    done
    case "$atier" in ""|1|2|3|4) ;; *) echo "ant change: --tier 1|2|3|4" >&2; exit 2 ;; esac
    # S-change-006: from tier 2 up, the outcome first. An approval recorded
    # before the rule (a file with no outcome line) is grandfathered.
    oline=""
    [ "$(outcome_hash)" != "outcome unreadable" ] ||
      { echo "ant change: .ant/work/$name/outcome is not read (a link, unreadable, or over 4096 bytes) -- write it again: $OUTCOME_HOW"; exit 1; }
    if has_outcome; then oline="$(outcome_hash)"
    elif [ "$atier" = 1 ]; then oline="outcome none (tier 1)"
    elif [ -f "$dir/approval" ] && ! grep -q '^outcome' "$dir/approval"; then oline=""
    else
      echo "ant change: $name states no outcome -- from tier 2 up, say before approval what its target user gets: $OUTCOME_HOW (tier 1: --tier 1)"; exit 1
    fi
    mode="$(approval_mode)"
    if [ -n "$by" ]; then mode=human
    elif [ "$mode" = human ]; then
      echo "ant change: approval=human -- approve needs --by \"<the words that approved this spec>\""; exit 1
    fi
    st="$(state "$(change_base "$dir" | cut -f1)")"
    st="$(grep -v '^outcome ' <<<"$st")"
    write_ok "$dir/approval"
    { echo "mode $mode"; [ -n "$by" ] && echo "by $by"; echo "time $(date -u +%Y-%m-%dT%H:%M:%SZ)"; printf '%s\n' "$st"; [ -z "$oline" ] || echo "$oline"; } > "$dir/approval"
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
    was="$(grep -E '^(feature|gauntlet) |^outcome [0-9a-f]+$' "$dir/approval" | sort)"
    if [ "$now" != "$was" ]; then
      if [ "$(grep '^outcome ' <<<"$now")" != "$(grep '^outcome [0-9a-f]*$' <<<"$was")" ]; then
        echo "ant change: drifted -- the outcome (.ant/work/$name/outcome) changed since approval; show it and approve again"
      elif [ "$(grep '^gauntlet ' <<<"$now")" != "$(grep '^gauntlet ' <<<"$was")" ]; then
        echo "ant change: drifted -- .ant/gauntlet.conf changed since approval; show the change and approve again"
      else
        echo "ant change: drifted -- $(diff <(grep '^feature ' <<<"$was") <(grep '^feature ' <<<"$now") | sed -n 's/^[<>] feature \([^ ]*\).*/\1/p' | sort -u | tr '\n' ' ')changed since approval; show the change and approve again"
      fi
      exit 1
    fi
    echo "ant change: approved ($(sed -n 's/^mode //p' "$dir/approval")$(sed -n 's/^by /: /p' "$dir/approval"))"
    ;;
  *) echo "ant change: new | outcome | approve | status <name>" >&2; exit 2 ;;
esac
