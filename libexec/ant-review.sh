#!/usr/bin/env bash
# ant review setup --author <model> [--available claude,openai] [--yes] [--out <file>]
# ant review plan --tier 1|2|3|4 --author <model> [--available claude,openai] [--change <name>]
# ant review defaults --author <model> [--available ...]   (for ant setup --show)
# ant review decide <name> continue [--rounds N] [--budget +N] --by "<words>" | stop --by "<words>" | skip
# ant review resume <name>
# ant review lint <name> [--tier N]   every record error ant evidence would stop at, at once
#
# Where .ant/config sets a review budget (feature review-budget), plan
# --change <name> computes it and, before a round that would cross it, stops
# (low findings, falling) or parks the review for the operator (exit 3);
# decide records the operator's answer and resume takes an approved round.
#
# setup asks, tier by tier, which models review that tier's changes, starting
# from the tier's current review_tier<N> (the defaults when unset), and writes
# review_tier<N>=<models> to .ant/config -- or, with --out, to that file, for
# ant setup to confirm before it writes. plan prints who to spawn for one
# change. The author -- the model writing the code -- is passed in because a
# shell cannot see it; it is labelled in the checklist and never planned as a
# reviewer of its own change.
#
# Defaults: tier 1 and 2 none; tier 3 and tier 4 one reviewer each (operator,
# 2026-10-27): the first of the ranking -- the strongest model from another
# vendor when one is available here, else the strongest same-vendor model
# that is not the author. Other vendors are tried in the order Claude,
# OpenAI, Google, so Gemini is the cross-vendor reviewer only where OpenAI is
# not at hand, or when chosen. Available here: the author's vendor, Claude
# when `claude` or ANTHROPIC_API_KEY exists, OpenAI when OPENAI_API_KEY is set
# or `codex login status` succeeds, Google when GEMINI_API_KEY or
# GOOGLE_API_KEY is set; --available overrides the probe.
# ANT_TTY=1 stands in for a terminal on stdin (tests).
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

MODELS="$REVIEW_MODELS"
VENDORS="claude openai google"
CLAUDE_ORDER="fable opus sonnet haiku"
OPENAI_ORDER="astra sol"
GOOGLE_ORDER="gemini"

model_id() { case "$1" in sol) echo gpt-6.1-sol ;; astra) echo gpt-6-astra ;; gemini) echo gemini-3.1-pro-preview ;; *) echo "" ;; esac; }
vendor_order() { case "$1" in claude) echo "$CLAUDE_ORDER" ;; openai) echo "$OPENAI_ORDER" ;; google) echo "$GOOGLE_ORDER" ;; esac; }
label() { local id; id="$(model_id "$1")"; if [ -n "$id" ]; then echo "$1 ($id)"; else echo "$1"; fi; }

scope() {
  case "$1" in
    1) echo "a typo, a config value, one obvious file" ;;
    2) echo "a bug fix or a small feature" ;;
    3) echo "can break or lose data: concurrency, deletion, data loss, public API, migrations" ;;
    4) echo "crosses a trust boundary: authentication, authorisation, money, tenant isolation, secrets, audit integrity, personal data" ;;
  esac
}
guidance() {
  case "$1" in
    1) echo "no review needed; nothing is ticked, choose any you like" ;;
    2) echo "optional: one reviewer is suggested; nothing is ticked" ;;
    3) echo "required: one reviewer besides the author, another vendor first" ;;
    4) echo "required: one reviewer besides the author; another vendor recommended" ;;
  esac
}

available="" author=""
probe() {
  local v=""
  { command -v claude >/dev/null 2>&1 || [ -n "${ANTHROPIC_API_KEY:-}" ]; } && v="$v claude"
  # Installed is not enough: a codex that never logged in cannot review.
  { [ -n "${OPENAI_API_KEY:-}" ] || codex login status >/dev/null 2>&1; } && v="$v openai"
  # A key only: Gemini CLI's Login with Google for individual accounts was
  # ended, so the credential file it leaves names a reviewer that cannot run.
  { [ -n "${GEMINI_API_KEY:-}" ] || [ -n "${GOOGLE_API_KEY:-}" ]; } && v="$v google"
  echo "$v"
}
is_avail() {  # <model>
  local v; v="$(model_vendor "$1")"
  [ "$v" = "$(model_vendor "$author")" ] && return 0
  case " $available " in *" $v "*) return 0 ;; esac
  return 1
}

# A model is the author's own when it is the author or a version of it
# (author gemini-3.1-pro, model gemini).
is_self() { [ "$1" = "$author" ] || case "$author" in "$1"-*) true ;; *) false ;; esac; }

# Every reviewer available here, ranked for vendor spread: the strongest of
# each other vendor (Claude, OpenAI, Google), then the strongest of the
# author's own, then the rest of the other vendors' models, then the rest of
# the author's.
ranking() {
  local mine v m first="" own1="" rest="" own_rest=""
  mine="$(model_vendor "$author")"
  for v in $VENDORS; do
    [ "$v" = "$mine" ] && continue
    local top=""
    for m in $(vendor_order "$v"); do
      is_avail "$m" || continue
      if [ -z "$top" ]; then top="$m"; first="$first $m"; else rest="$rest $m"; fi
    done
  done
  for m in $(vendor_order "$mine"); do
    is_self "$m" && continue
    if [ -z "$own1" ]; then own1="$m"; else own_rest="$own_rest $m"; fi
  done
  echo $first $own1 $rest $own_rest
}

# The tier's default reviewers, space-separated: the first of the ranking up
# to the tier's count, the author's own vendor listed first.
defaults() {  # <tier>
  local n=0 m picked="" own="" other=""
  # One reviewer at tier 3 and tier 4 (operator, 2026-10-27): the first of the
  # ranking, so another vendor when one is here -- recommended, not required.
  case "$1" in 3|4) n=1 ;; *) echo ""; return ;; esac
  for m in $(ranking); do [ "$n" -gt 0 ] || break; picked="$picked $m"; n=$((n - 1)); done
  for m in $picked; do
    if [ "$(model_vendor "$m")" = "$(model_vendor "$author")" ]; then own="$own $m"; else other="$other $m"; fi
  done
  echo $own $other
}

# One more reviewer than the tier asks for, as a nice-to-have: the next of the
# ranking not chosen, and whether it adds a vendor. Tier 1 offers none.
nice() {  # <tier> <chosen, space-separated> -> "<label> -- another vendor|model"
  local m c vs
  [ "$1" -ge 2 ] || return 0
  vs=" $(model_vendor "$author") "; for c in $2; do vs="$vs$(model_vendor "$c") "; done
  for m in $(ranking); do
    case " $2 " in *" $m "*) continue ;; esac
    case "$vs" in *" $(model_vendor "$m") "*) echo "$(label "$m") -- another model" ;; *) echo "$(label "$m") -- another vendor" ;; esac
    return 0
  done
}

OUT="" CHANGE=""
parse() {
  local tier_v="" yes=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --author|--available|--tier) [ $# -ge 2 ] || { echo "ant review: $1 needs a value" >&2; return 2; } ;;
    esac
    case "$1" in
      --author) author="$(tr '[:upper:]' '[:lower:]' <<<"${2:-}")"; shift 2 ;;
      --available) available="$(tr ',' ' ' <<<"${2:-}" | tr '[:upper:]' '[:lower:]')"; shift 2 ;;
      --tier) tier_v="${2:-}"; shift 2 ;;
      --yes) yes=1; shift ;;
      --out) [ $# -ge 2 ] || { echo "ant review: --out needs a file" >&2; return 2; }; OUT="$2"; shift 2 ;;
      --change) [[ "${2:-}" =~ $NAME_ERE ]] || { echo "ant review: --change needs a change name" >&2; return 2; }; CHANGE="$2"; shift 2 ;;
      *) echo "ant review: unknown argument '$1'" >&2; return 2 ;;
    esac
  done
  TIER="$tier_v" YES="$yes"
}

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
fail() { echo "ant review $sub: FAILED ($*)"; exit 1; }
csv() { tr ' ' '\n' <<<"$1" | grep . | paste -sd, -; }
list() { tr ' ' '\n' <<<"$1" | grep . | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }'; }

sub="${1:-}"; shift || :
# S-review-budget-005 S-review-budget-006: the operator's decision on a parked
# review, and the round it approved (libexec/ant-review-budget.py).
case "$sub" in setup|plan|usage|defaults) ;;
  decide|resume) review_budget_py "$sub" "$@"; exit $? ;;
  # S-review-setup-023: every record error at once, by ant evidence's checks.
  lint) exec bash "$(dirname "${BASH_SOURCE[0]}")/ant-review-lint.sh" "$@" ;;
  *) echo "ant review: setup|plan|usage|defaults|decide|resume|lint" >&2; exit 2 ;; esac

# ant review usage <model> --codex-json <file> | --gemini-json <file> | --tokens <n>
# Prints one "usage: ..." line for review.md: a cost when .ant/config has
# review_price_<model>= (in,cached,cache_write,out US$ per 1M tokens,date, or
# blended:<US$ per 1M>,<date>), else tokens, else unknown. An estimate from list
# prices: the bill is the authority. A gemini run with no price lists its
# tokens by kind.
if [ "$sub" = usage ]; then
  model="$(tr '[:upper:]' '[:lower:]' <<<"${1:-}")"; shift || :
  [ -n "$model" ] || { echo "ant review usage: give the reviewer's model" >&2; exit 2; }
  src="" json="" toks=""
  case "${1:-}" in
    --codex-json|--gemini-json) [ -n "${2:-}" ] || { echo "ant review usage: $1 needs a file" >&2; exit 2; }; json="$2"; src="${1#--}" ;;
    --tokens) [[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "ant review usage: --tokens needs a number" >&2; exit 2; }; toks="$2"; src=tokens ;;
    *) echo "ant review usage: --codex-json <file>, --gemini-json <file> or --tokens <n>" >&2; exit 2 ;;
  esac
  price="$(conf "review_price_$model")"
  if [ -n "$json" ]; then
    [ -f "$json" ] || { echo "ant review usage: no file $json" >&2; exit 2; }
    # Both read to "<in> <cached> <cache_write> <out>", or "unknown (<why>)".
    if [ "$src" = codex-json ]; then
      # Every turn.completed in the file is summed (a resumed run has several).
      sums="$(awk -v src="$json" '
        function field(k,  v) { if (match($0, "\"" k "\":[0-9]+")) { v = substr($0, RSTART, RLENGTH); sub(/.*:/, "", v); return v + 0 } return -1 }
        /"type":"turn.completed"/ {
          a = field("input_tokens"); b = field("output_tokens")
          if (a < 0 || b < 0) next
          seen = 1; i += a; o += b
          x = field("cached_input_tokens"); if (x > 0) c += x
          x = field("cache_write_input_tokens"); if (x > 0) w += x
        }
        END { if (!seen) printf "unknown (no turn.completed usage in %s)\n", src; else printf "%d %d %d %d\n", i, c, w, o }' "$json")"
    else
      # gemini -o json: stats.models.<id>.tokens, one block per model, summed.
      # prompt includes cached; thoughts are billed as output. A "tokens" inside
      # the response text is escaped (\"tokens\") and does not match.
      sums="$(awk -v src="$json" '
        function field(b, k,  v) { if (match(b, "\"" k "\" *: *[0-9]+")) { v = substr(b, RSTART, RLENGTH); sub(/.*:/, "", v); return v + 0 } return -1 }
        { s = s $0 "\n" }
        END {
          while (match(s, /"tokens" *: *\{[^}]*\}/)) {
            b = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
            p = field(b, "prompt"); q = field(b, "candidates")
            if (p < 0 || q < 0) continue
            seen = 1; i += p; o += q
            x = field(b, "cached"); if (x > 0) c += x
            x = field(b, "thoughts"); if (x > 0) o += x
          }
          if (!seen) printf "unknown (no stats tokens in %s)\n", src; else printf "%d %d 0 %d\n", i, c, o
        }' "$json")"
    fi
    kinds=""; [ "$src" = gemini-json ] && kinds=1
    awk -v p="$price" -v m="$model" -v kinds="$kinds" -v sums="$sums" '
      function n(x,  s, r) { s = sprintf("%d", x); r = ""; while (length(s) > 3) { r = "," substr(s, length(s) - 2) r; s = substr(s, 1, length(s) - 3) } return s r }
      BEGIN {
        if (sums ~ /^unknown/) { printf "usage: %s\n", sums; exit }
        split(sums, t, " "); i = t[1]; c = t[2]; w = t[3]; o = t[4]
        if (i < c + w) { print "usage: unknown (input < cached + cache-write)"; exit }
        k = split(p, f, ",")
        if (p == "") {
          if (kinds) printf "usage: %s tok (no price for %s in .ant/config; %s in, %s cached, %s out)\n", n(i + o), m, n(i), n(c), n(o)
          else printf "usage: %s tok (no price for %s in .ant/config)\n", n(i + o), m
          exit
        }
        if (k != 5 || f[1] !~ /^[0-9.]+$/ || f[2] !~ /^[0-9.]+$/ || f[3] !~ /^[0-9.]+$/ || f[4] !~ /^[0-9.]+$/ || f[5] == "") {
          printf "usage: %s tok (review_price_%s has the wrong shape: in,cached,cache_write,out,date)\n", n(i + o), m; exit
        }
        cost = ((i - c - w) * f[1] + c * f[2] + w * f[3] + o * f[4]) / 1e6
        amount = (cost < 0.005) ? "<US$0.01" : sprintf("US$%.2f", cost)
        printf "usage: %s (est. at %s prices; %s in, %s cached, %s cache-write, %s out)\n", amount, f[5], n(i), n(c), n(w), n(o)
      }'
  else
    awk -v t="$toks" -v p="$price" '
      function n(x,  s, r) { s = sprintf("%d", x); r = ""; while (length(s) > 3) { r = "," substr(s, length(s) - 2) r; s = substr(s, 1, length(s) - 3) } return s r }
      BEGIN {
        if (p ~ /^blended:[0-9.]+,/) { split(substr(p, 9), f, ","); printf "usage: ~US$%.2f (rough: one blended rate, %s; %s tok)\n", t * f[1] / 1e6, f[2], n(t) }
        else printf "usage: %s tok\n", n(t)
      }'
  fi
  exit 0
fi
parse "$@" || exit 2
[ -n "$author" ] || fail "--author <model> is required: the model writing the code, which never reviews it"
[ -n "$available" ] || available="$(probe)"

if [ "$sub" = defaults ]; then
  for t in 1 2 3 4; do echo "review_tier$t=$(csv " $(defaults "$t") ")"; done
  exit 0
fi
if [ "$sub" = setup ]; then
  if [ -z "$YES" ] && ! { [ -t 0 ] || [ "${ANT_TTY:-}" = 1 ]; }; then
    fail "no terminal on stdin -- run it in a terminal, or pass --yes to accept what it would show"
  fi
  # --out is ant setup's own new temp file: never an existing file or a link
  # (--out .ant/config would have truncated the config to four lines).
  if [ -n "$OUT" ]; then
    { [ -e "$OUT" ] || [ -L "$OUT" ]; } && fail "--out $OUT exists -- give a new file"
    : > "$OUT" || fail "cannot write $OUT"
  fi
  summary=""
  for t in 1 2 3 4; do
    # S-review-setup-001: from the current choice, so accepting it again
    # changes nothing (it used to reset the tier to the defaults).
    if conf_has "review_tier$t"; then
      # Read back only models it knows: one it does not would be invisible on
      # the checklist, impossible to untick, and written back as is.
      sel=" $(review_tier_models "$t" | tr ',' ' ') "
    else sel=" $(defaults "$t") "; fi
    if [ -z "$YES" ]; then
      echo
      echo "current model: $author"
      echo "Tier $t -- $(scope "$t")"
      echo "  $(guidance "$t")"
      while :; do
        i=0
        for m in $MODELS; do
          i=$((i + 1)); box="[ ]"; case "$sel" in *" $m "*) box="[x]" ;; esac
          note=""
          [ "$m" = "$author" ] && note=" (current model; you are choosing reviewers, skip it)"
          is_avail "$m" || note="$note (not available here)"
          printf '  %d %s %s%s\n' "$i" "$box" "$(label "$m")" "$note"
        done
        printf 'numbers to toggle, empty line to accept: '
        line=""
        IFS= read -r line || fail "input ended at tier $t -- nothing past tier $((t - 1)) was written; rerun, or pass --yes for the defaults"
        [ -t 0 ] || echo   # a terminal echoes the newline; a pipe does not
        [ -z "$(trim "$line")" ] && break
        set -f
        for n in $line; do
          m=""; [[ "$n" =~ ^[1-9][0-9]*$ ]] && m="$(echo "$MODELS" | tr ' ' '\n' | sed -n "${n}p")"
          [ -n "$m" ] || { echo "  no model $n"; continue; }
          case "$sel" in
            *" $m "*) sel="$(sed "s/ $m / /" <<<"$sel")" ;;
            *) sel="$sel$m " ;;
          esac
        done
        set +f
      done
    fi
    if [ -n "$OUT" ]; then echo "review_tier$t=$(csv "$sel")" >> "$OUT"
    else conf_set "review_tier$t" "$(csv "$sel")"; fi
    v="$(list "$sel")"
    others=0; for m in $sel; do is_self "$m" || others=$((others + 1)); done
    min=0; [ "$t" -ge 3 ] && min=1
    [ "$others" -lt "$min" ] && echo "  warning: tier $t needs $min reviewer besides the author; with ${v:-none}, ant evidence --tier $t fails until one is available"
    if [ "$t" -eq 4 ] && [ "$others" -ge 1 ]; then
      xo=""; for m in $sel; do [ "$(model_vendor "$m")" != "$(model_vendor "$author")" ] && xo=1; done
      [ -n "$xo" ] || echo "  note: tier 4 has no reviewer from another vendor -- recommended, not required"
    fi
    for m in $sel; do
      [ "$(model_vendor "$m")" != "$(model_vendor "$author")" ] && echo "  note: tier $t: $m is another vendor -- sending code to it is the repo owner's decision"
    done
    x="$(nice "$t" "$sel")"; [ -n "$x" ] && echo "  tier $t nice to have: $x"
    summary="${summary:+$summary; }tier $t: ${v:-none}"
  done
  if [ -n "$OUT" ]; then echo "  reviewers chosen ($summary) -- not written yet"
  else echo "ant review setup: OK ($summary)"; fi
  exit 0
fi

case "$TIER" in 1|2|3|4) ;; *) fail "--tier 1|2|3|4 is required" ;; esac
if conf_has "review_tier$TIER"; then chosen="$(review_tier_models "$TIER" | tr ',' ' ')"
else chosen="$(defaults "$TIER")"; echo "  tier $TIER was never set up: the defaults"; fi
kept="" dropped=0
for m in $chosen; do
  m="$(tr '[:upper:]' '[:lower:]' <<<"$m")"
  if is_self "$m"; then echo "  $m is the author: not its own reviewer"; continue; fi
  if ! is_avail "$m"; then echo "  $(label "$m") is not available here: replaced by the tier default"; dropped=$((dropped + 1)); continue; fi
  case " $kept " in *" $m "*) ;; *) kept="$kept $m" ;; esac
done
# Tier 3-4 need a count, and tier 4 a reviewer from another vendor: a list
# saved under another author, or a model not available here, is topped up
# from the tier's defaults. Tier 1-2 only replace what was dropped.
need=0; [ "$TIER" -ge 3 ] && need=1
want=$dropped
n_kept="$(wc -w <<<"$kept" | tr -d ' ')"
[ $((need - n_kept)) -gt "$want" ] && want=$((need - n_kept))
for m in $(defaults "$TIER"); do
  [ "$want" -gt 0 ] || break
  case " $kept " in *" $m "*) continue ;; esac
  kept="$kept $m"; want=$((want - 1)); echo "  $(label "$m") added from the tier $TIER defaults"
done
# S-review-setup-005 / -012 (operator, 2026-11-01): plan is the list the agent
# runs, so it names no model .ant/config does not. Another vendor at tier 4 is
# the operator's choice in setup (which still offers one); here it is only said
# that the config has none, so the agent does not go looking for one.
if [ "$TIER" -eq 4 ]; then
  cross=""; for m in $kept; do [ "$(model_vendor "$m")" != "$(model_vendor "$author")" ] && cross=1; done
  [ -n "$cross" ] || echo "  .ant/config names no reviewer from another vendor for tier 4 -- the operator's choice; run the list below, do not add one"
fi
# S-review-setup-013: the security lens is one pass by the author's model in a
# fresh context (operator, 2026-10-27): tier 3 security-audit, tier 4 with
# security-review's checklist in the same prompt; the Cloudflare skill when it
# is installed, security-review standing in when not.
if [ "$TIER" -ge 3 ]; then
  # S-review-setup-013: a lens the repo names (security_lens_names=) is the one
  # to run, in place of both tools, and review.md records it by that name; a
  # name only the working .ant/config lists counts once committed.
  # With --change, the change's base the way ant evidence derives it
  # (FLOOR_BASE_REV on a branch), so the plan and the gate agree (review r2,
  # opus L1, sonnet L1).
  wlens="" lens="" hlens=""
  if [ -n "$CHANGE" ] && [ -d "$ROOT/.ant/work/$CHANGE" ]; then
    pb="" ps=trunk
    IFS=$'\t' read -r pb ps _ <<<"$(change_base "$ROOT/.ant/work/$CHANGE")" || :
    # shellcheck disable=SC2034  # read by security_lens_names (lib.sh)
    if [ "$ps" = branch ] && [ -n "$pb" ]; then FLOOR_BASE_REV="$pb"; fi
  fi
  if ! wlens="$(security_lens_names_working)"; then
    echo "  security: .ant/config security_lens_names= is not a comma list of lens names -- ant evidence will refuse it"; wlens=""
  else
    lens="$(security_lens_names)" || lens=""
    hlens="$(FLOOR_BASE_REV="" security_lens_names)" || hlens=""
  fi
  if sk="$(security_skill_path)"; then echo "  security: security-audit ($sk)"
  elif [ -z "$lens" ]; then echo "  security: security-audit not installed -- optional: $SECURITY_SKILL_INSTALL"; fi
  echo "  security: security-review (Claude Code /security-review)"
  for n in $wlens; do
    grep -qxF -- "$n" <<<"$lens" && continue
    if grep -qxF -- "$n" <<<"$hlens"; then echo "  security: $n (security_lens_names=) takes effect once the change's base lists it"
    else echo "  security: $n (security_lens_names=) takes effect once committed"; fi
  done
  for n in $lens; do echo "  security: $n (this repo's lens, security_lens_names=)"; done
  [ -z "$lens" ] || [ -n "$CHANGE" ] || echo "  security: on a branch ant evidence also needs the change's base to list it (pass --change <name>)"
  if [ -n "$lens" ]; then echo "  security lens: one pass by $author in a fresh context -- $(tr '\n' ' ' <<<"$lens" | sed -E 's/ +$//; s/ /, /g') (this repo's lens, in place of security-audit and security-review)"
  elif [ "$TIER" -eq 4 ]; then echo "  security lens: one pass by $author in a fresh context -- security-audit with security-review's checklist in the same prompt"
  else echo "  security lens: one pass by $author in a fresh context -- security-audit (security-review when it is not installed)"; fi
  echo "    review.md: \"- security: <tool>[, <tool>] -- classes: <what>\" and \"- security by: $author (fresh context)\""
  # S-review-setup-016: what a review may cost.
  # A minimum, not a cap (operator, 2026-10-27): it binds while a round leads
  # to a fix. No token ceiling unless review_budget_tier<N>= sets one.
  min="$(round_min "$TIER")"
  budget="$(review_budget "$TIER")"
  echo "  rounds: at least $min while a round leads to a fix (review_rounds_min_tier$TIER=; review.md: \"- rounds: <n>\"); a round that led to no behavioural fix ends the review, judged by the unverified-fixes line, not by severity"
  echo "  each round after the first sends only the change since the last round, with the findings it fixed"
  echo "  a behavioural fix made after the last round is unverified: review.md \"- unverified fixes: none\" or what it was"
  echo "  a finding of medium or higher carries a reproduction; a low or nit is one line, not explored"
  if ! review_budget_set "$TIER"; then
    echo "  budget: none -- no token ceiling; the review ends when a round leads to no behavioural fix (review_budget_tier$TIER= or review_budget_tier${TIER}_base= sets one)"
  elif [ -n "$CHANGE" ]; then
    # S-review-budget-001 S-review-budget-003 S-review-budget-012: the budget
    # with its arithmetic, checked before the round. A stop writes its
    # findings to the backlog: backlog= only in a repo you trusted (ant
    # backlog's rule), at the scale's last priority.
    [ -d "$ROOT/.ant/work/$CHANGE" ] || fail "no change $CHANGE -- ant change new $CHANGE"
    bfile="" bprio=""
    if repo_trusted; then
      bfile="$(conf backlog)"
      bprio="$(conf backlog_priorities | awk '{ print $NF }')"
    fi
    ANT_BACKLOG_FILE="${bfile:-docs/backlog.md}" ANT_BACKLOG_PRIO="${bprio:-P4}" review_budget_py plan "$CHANGE" "$TIER"; brc=$?
    [ "$brc" -eq 0 ] || exit "$brc"
  else
    if [ "$budget" != none ]; then
      echo "  budget: ~$budget tok for the change, reviewers and lens together -- the ceiling (estimate; review_budget_tier$TIER=)"
    else
      echo "  budget: review_budget_tier${TIER}_base= plus review_budget_per_kloc= per 1000 changed lines -- the ceiling"
    fi
    echo "  budget: before each round, ant review plan --tier $TIER --author $author --change <name> computes it and checks it (the review parks over it)"
  fi
fi
if [ -z "$(trim "$kept")" ]; then
  if [ "$TIER" -ge 3 ]; then
    # S-evidence-013: the author's model as a new agent, diff and prompt only.
    echo "  self: $author in a fresh context (counts once, never cross-vendor) -- review.md: \"- reviewer: $author (self, fresh context)\""
    # S-review-setup-013 (operator, 2026-10-27): the self review and the lens
    # are the same model in the same round, so one agent reads the diff once.
    echo "  one pass: the self review and the security lens run as one agent -- one prompt, the review section first, then the lens with its classes"
    echo "    review.md: \"- security by: $author (fresh context, same pass)\""
    # Operator (2026-10-27): tier 4 passes like tier 3 here, warned.
    [ "$TIER" -eq 4 ] && echo "  warning: tier 4 with no model besides the author -- another vendor is recommended"
    echo "ant review plan: self ($author)"; exit 0
  fi
  echo "ant review plan: none (optional at tier $TIER)"; exit 0
fi
for m in $kept; do echo "  - $(label "$m")"; done
echo "ant review plan: $(list "$kept")"
