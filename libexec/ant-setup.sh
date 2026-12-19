#!/usr/bin/env bash
# ant setup --author <model> [--available claude,openai]
# ant setup --show [--author <model>] [--available ...]
# ant setup --set <key>=<value> [--set <key>=<value> ...]
#
# The settings a person decides, one question each (S-review-setup-017):
# spec approval, where EVIDENCE goes, the reviewers per tier (ant review
# setup's checklist), the minimum review rounds and the review token budget
# at tier 3 and 4. Each question shows the current value -- .ant/config, else
# the default -- and an empty answer keeps it. Nothing is written until the
# changes are listed and confirmed. --show and --set do the same without a
# terminal (S-review-setup-018). security_lens_names= (S-evidence-014, a
# repo's own security lens) is not asked here: it is set by hand in
# .ant/config and counts once committed, as skills/ant-mode/references/review.md says.
#
# Repo wiring -- the gate, tier floors, paths, the secret scan, records -- is
# not asked: a wrong value there blinds a guard, so it stays in .ant/config
# under review.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

KEYS="approval evidence review_tier1 review_tier2 review_tier3 review_tier4 review_rounds_min_tier3 review_rounds_min_tier4 review_budget_tier3 review_budget_tier4"
fail() { echo "ant setup: FAILED ($*)"; exit 1; }
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

author="" available="" show="" sets=""
while [ $# -gt 0 ]; do
  case "$1" in
    --author|--available|--set) [ $# -ge 2 ] || { echo "ant setup: $1 needs a value" >&2; exit 2; } ;;
  esac
  case "$1" in
    --author) author="$(tr '[:upper:]' '[:lower:]' <<<"$2")"; shift 2 ;;
    --available) available="$2"; shift 2 ;;
    --show) show=1; shift ;;
    --set) sets="$sets$2"$'\n'; shift 2 ;;
    -h|--help) sed -n '2,4p' "${BASH_SOURCE[0]}" | sed 's/^# //'; exit 0 ;;
    *) echo "ant setup: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

TMP="$(mktemp -d 2>/dev/null)" && [ -d "$TMP" ] || fail "cannot make a temp directory (TMPDIR=${TMPDIR:-unset}) -- nothing written"
trap 'rm -rf "$TMP"' EXIT
review() { bash "$ANT_HOME/libexec/ant-review.sh" "$@"; }

# The reviewer defaults depend on the author and on what is reachable here.
reviewer_defaults() {
  [ -n "$author" ] || return 1
  [ -s "$TMP/defaults" ] || review defaults --author "$author" ${available:+--available "$available"} > "$TMP/defaults" 2>/dev/null || return 1
  sed -n "s/^$1=//p" "$TMP/defaults"
}
default_of() {  # <key> -> value; rc 1 when it cannot be known here
  case "$1" in
    approval) echo "$APPROVAL_DEFAULT" ;;
    evidence) echo "$EVIDENCE_DEFAULT" ;;
    review_tier[12]) echo "" ;;  # tier 1-2 take no reviewer by default
    review_tier[34]) reviewer_defaults "$1" ;;
    review_rounds_min_tier[34]) round_min_default "${1##*tier}" ;;
    review_budget_tier[34]) review_budget_default "${1##*tier}" ;;
  esac
}
# The value in force: a valid config value, else the default. Reviewers are
# read as ant review reads them (review_tier_models: known models kept), so
# the checklist, the diff and the plan agree; tier 3-4 left with none are
# topped up by the plan, so their default is in force.
in_force_conf() {  # <key> -> rc 0 and the config value in force, rc 1 if none
  local v
  conf_has "$1" || return 1
  case "$1" in
    review_tier[12]) review_tier_models "${1##*tier}" 2>/dev/null; return 0 ;;
    review_tier[34]) v="$(review_tier_models "${1##*tier}" 2>/dev/null)"; [ -n "$v" ] || return 1; echo "$v"; return 0 ;;
  esac
  v="$(conf "$1")"; valid "$1" "$v" || return 1; echo "$v"
}
current_of() {
  in_force_conf "$1" || default_of "$1"
}
form_of() {
  case "$1" in
    approval) echo "auto or human" ;;
    evidence) echo "trailer or commit" ;;
    review_tier*) echo "comma-separated models from: ${REVIEW_MODELS// /, } (empty for none)" ;;
    review_rounds_min_tier*) echo "a whole number 1-999" ;;
    review_budget_tier*) echo "none, or a whole number of tokens, 1-9999999999" ;;
  esac
}
valid() {  # <key> <value>
  local m
  case "$1" in
    approval) case "$2" in auto|human) return 0 ;; esac; return 1 ;;
    evidence) case "$2" in trailer|commit) return 0 ;; esac; return 1 ;;
    review_rounds_min_tier*) [[ "$2" =~ ^[1-9][0-9]{0,2}$ ]] ;;
    review_budget_tier*) [[ "$2" = none || "$2" =~ ^[1-9][0-9]{0,9}$ ]] ;;
    review_tier*)
      [[ "$2" =~ ^[a-z0-9,]*$ ]] || return 1
      for m in $(tr ',' ' ' <<<"$2"); do case " $REVIEW_MODELS " in *" $m "*) ;; *) return 1 ;; esac; done ;;
    *) return 1 ;;
  esac
}
is_key() {  # exact: "review_tier3 review_tier4" is not a key
  local k
  [[ "$1" =~ ^[a-z0-9_]+$ ]] || return 1
  for k in $KEYS; do [ "$k" = "$1" ] && return 0; done
  return 1
}

# --show: every setting, its value and where it comes from.
if [ -n "$show" ]; then
  for k in $KEYS; do
    c="" has=""
    if conf_has "$k"; then has=1; c="$(conf "$k")"; fi
    if v="$(in_force_conf "$k")"; then
      if [ "$v" = "$c" ]; then printf '  %s=%s  (.ant/config)\n' "$k" "$v"
      else printf "  %s=%s  (.ant/config has '%s'; models it does not know dropped)\n" "$k" "$v" "$c"; fi
    elif v="$(default_of "$k")"; then
      if [ -n "$has" ]; then printf "  %s=%s  (default; .ant/config has '%s', not valid)\n" "$k" "$v" "$c"
      else printf '  %s=%s  (default)\n' "$k" "$v"; fi
    elif [ -n "$has" ]; then printf "  %s=?  (default needs --author; .ant/config has '%s', not valid)\n" "$k" "$c"
    else printf '  %s=?  (default needs --author)\n' "$k"; fi
  done
  echo "ant setup: $(wc -w <<<"$KEYS" | tr -d ' ') settings shown"
  exit 0
fi

# --set: every value checked as the question would, written only if all pass.
if [ -n "$sets" ]; then
  bad="" n=0
  : > "$TMP/new"
  while IFS= read -r kv; do
    [ -n "$kv" ] || continue
    k="${kv%%=*}" v="${kv#*=}"
    [ "$k" != "$kv" ] || { bad="${bad}  $kv: not <key>=<value>"$'\n'; continue; }
    is_key "$k" || { bad="${bad}  $k is not a setting ant setup changes -- it changes: ${KEYS// /, }"$'\n'; continue; }
    case "$k" in review_tier*) v="$(tr '[:upper:]' '[:lower:]' <<<"$v")" ;; esac
    valid "$k" "$v" || { bad="${bad}  $k=$v: $(form_of "$k")"$'\n'; continue; }
    # Stored as ant review reads it: no empty items, no duplicates.
    case "$k" in review_tier*) v="$(tr ',' '\n' <<<"$v" | grep . | awk '!seen[$0]++' | paste -sd, -)" ;; esac
    echo "$k=$v" >> "$TMP/new"; n=$((n + 1))
  done <<<"$sets"
  if [ -n "$bad" ]; then printf '%s' "$bad"; fail "nothing written"; fi
  while IFS= read -r kv; do conf_set "${kv%%=*}" "${kv#*=}"; echo "  ${kv%%=*}=${kv#*=}"; done < "$TMP/new"
  echo "ant setup: OK ($n set)"
  exit 0
fi

# Interactive.
if ! { [ -t 0 ] || [ "${ANT_TTY:-}" = 1 ]; }; then
  fail "no terminal on stdin -- run it in a terminal; without one: ant setup --show, or ant setup --set <key>=<value>"
fi
[ -n "$author" ] || fail "--author <model> is required: the model writing the code, which never reviews it"

: > "$TMP/new"
ask() {  # <key> <question>
  local k="$1" q="$2" cur line
  cur="$(current_of "$k")"
  while :; do
    printf '%s [%s]: ' "$q" "$cur"
    IFS= read -r line || { echo; fail "input ended -- nothing written"; }
    [ -t 0 ] || echo
    line="$(trim "$line")"
    [ -n "$line" ] || line="$cur"
    if valid "$k" "$line"; then echo "$k=$line" >> "$TMP/new"; return 0; fi
    echo "  $(form_of "$k")"
  done
}

echo "ant setup -- an empty answer keeps the value in [brackets]; nothing is written until you confirm"
echo
echo "1/5 spec approval: auto (the agent approves, push-scope lists it) or human (ant change approve needs --by)"
ask approval "    approval"
echo "2/5 EVIDENCE: trailer (the commit carries the verdict) or commit (the report is committed too)"
ask evidence "    evidence"
echo "3/5 reviewers per tier"
review setup --author "$author" ${available:+--available "$available"} --out "$TMP/reviewers" ||
  fail "the reviewer step ended without a choice -- nothing written"
while IFS= read -r kv; do
  valid "${kv%%=*}" "${kv#*=}" || fail "the reviewer step returned '$kv' -- nothing written"
  echo "$kv" >> "$TMP/new"
done < "$TMP/reviewers"
echo
echo "4/5 minimum review rounds -- binding only while a round leads to a fix"
ask review_rounds_min_tier3 "    tier 3"
ask review_rounds_min_tier4 "    tier 4"
echo "5/5 review token budget -- none (no ceiling) by default, a number sets one; there is no round cap"
ask review_budget_tier3 "    tier 3"
ask review_budget_tier4 "    tier 4"

echo
: > "$TMP/changed"
while IFS= read -r kv; do
  k="${kv%%=*}" v="${kv#*=}" cur="$(current_of "${kv%%=*}")"
  [ "$v" = "$cur" ] && continue
  echo "$kv" >> "$TMP/changed"
  echo "  $k: ${cur:-none} -> ${v:-none}"
done < "$TMP/new"
n="$(grep -c . "$TMP/changed")"
[ "$n" -gt 0 ] || { echo "ant setup: no change (nothing written)"; exit 0; }
printf 'write these to .ant/config? [y/N]: '
IFS= read -r line || line=""
[ -t 0 ] || echo
case "$(trim "$line")" in
  y|Y|yes|YES) ;;
  *) echo "ant setup: nothing written"; exit 0 ;;
esac
while IFS= read -r kv; do conf_set "${kv%%=*}" "${kv#*=}"; done < "$TMP/changed"
echo "ant setup: OK ($n change(s) written)"
