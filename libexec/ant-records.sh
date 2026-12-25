# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034  # the caller sets dir, name, tier, base, unskippable; it reads the rows and texts this sets
# The record checks of a change (.ant/work/<name>/: review.md, failure-model.md,
# walk, outcome, skip), sourced by ant evidence and ant review lint
# (S-review-setup-023): one copy, so lint finds exactly what evidence refuses.
# record_checks first   stops at the first error, as ant evidence always has:
#                       sets review_bad and prints what ant evidence printed
# record_checks all     goes on past each error; REC_ERRS holds every one as
#                       "<file>[:<line>]<TAB><message>", review_bad the first
# Before the call: ROOT, dir, name, tier, base, unskippable, skipped, na,
# unavail, subst (lib.sh: conf, none_word, repo_file, model_vendor, ...).
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
skip_reason() {  # <layer> -> "<kind> <reason>", or nothing; exit 1 when not skipped
  [ -f "$dir/skip" ] || return 1
  local l r
  while read -r l r; do [ "$l" = "$1" ] && { printf '%s' "$r"; return 0; }; done < "$dir/skip"
  return 1
}
# <name> "<kind> <reason>" -> lists it under its kind and sets s_kind/s_reason;
# exit 1 when the kind is not one of the three or the reason is empty.
# Text from review.md, the skip file or a layer's log goes into the report's
# table, which is printed with %b and read by scripts/commit.sh: no backslash,
# no "|"; and onto the reader's screen: no control character (a tab becomes a
# space; ESC goes, so no OSC 52 clipboard write or cursor sequence works), no
# C1 control (U+0080-009F, such as the 8-bit CSI U+009B), and no character
# that reorders, hides or breaks what is read: bidi controls (U+061C, U+200E-
# 200F, U+202A-202E, U+2066-2069), zero-width ones (U+200B-200D, U+FEFF) and
# the line and paragraph separators (U+2028-2029). Matched as UTF-8 bytes.
cell() {
  printf '%s' "$1" | LC_ALL=C tr '\t' ' ' | LC_ALL=C tr -d '\\[:cntrl:]' | LC_ALL=C tr '|' '/' |
    LC_ALL=C sed -e $'s/\xc2[\x80-\x9f]//g' -e $'s/\xd8\x9c//g' -e $'s/\xe2\x80[\x8b-\x8f]//g' \
      -e $'s/\xe2\x80[\xa8-\xae]//g' -e $'s/\xe2\x81[\xa6-\xa9]//g' -e $'s/\xef\xbb\xbf//g'
}
record_skip() {
  s_kind="${2%% *}" s_reason=""; [ "$s_kind" != "$2" ] && s_reason="$(cell "${2#* }")"
  case "$s_kind" in n-a|unavailable|substituted) ;; *) return 1 ;; esac
  [ -n "$(trim "$s_reason")" ] || return 1
  case "$s_kind" in
    n-a) na="$na- $1: $s_reason\n" ;;
    unavailable) unavail="$unavail- $1: $s_reason\n" ;;
    substituted) subst="$subst- $1: $s_reason\n" ;;
  esac
}
unskippable_names() {
  printf " %s " "$( { conf unskippable; git show HEAD:.ant/config 2>/dev/null | sed -n 's/^unskippable=//p' | head -1; } | tr ',[:space:]' '  ' | tr -s ' ')"
}
# Tier 3-4: a review in review.md by models other than the author, or a skip
# line for `review` with its kind and reason. One model reviewing its own code
# shares the blind spots it wrote them with, so the author never counts. Tier 4
# crosses a trust boundary: one reviewer, from another vendor if one is reachable
# (operator, 2026-10-27).
# The file is the author's record: this checks that it was written in full,
# not that the reviewers ran.
# S-evidence-014: the security lens a tier 3-4 review used. "- security: <tool>
# [, <tool>] -- classes: <what>" and "- security: unavailable <tool> <reason>";
# the tools are security-audit (Cloudflare's skill) and security-review (Claude
# Code's /security-review). Tier 3 needs one accounted for, tier 4 both. A
# lens the repo names in security_lens_names= is known too, and alone meets
# either tier: the repo runs it in place of both. Sets
# sec_used, sec_classes, sec_unav ("<tool>\t<reason>" lines) or sec_bad.
# The hint for a name the working .ant/config lists that does not count yet.
lens_pending() {  # <tool>; reads wlens
  [ -n "$1" ] && grep -qxF -- "$1" <<<"$wlens" || return 0
  printf '%s' " -- $1 takes effect once committed (security_lens_names= counts when the working .ant/config and HEAD's list it, on a branch the base's too)"
}
security_lens() {
  local l rest tool why tools cls t raw lc lens wlens known own=""
  local -a parts=()
  sec_used="" sec_classes="" sec_unav="" sec_bad=""
  wlens="$(security_lens_names_working)" && lens="$(security_lens_names)" || {
    sec_bad=".ant/config: security_lens_names= is not a comma list of lens names -- ASCII letters, digits, \".\", \"_\", \"-\"; none starting like security-audit or security-review once \".\", \"_\", \"-\" are dropped (security-auditor too), no word for none, none starting \"unavailable\""; return 1; }
  known="security-audit, security-review"
  for t in $lens; do known="$known, $t"; done
  while IFS= read -r raw; do
    l="$(trim "$raw")"; lc="$(tr '[:upper:]' '[:lower:]' <<<"$l")"
    [ -n "$l" ] || continue
    case "$lc" in
      unavailable*)
        rest="$(trim "${l:11}")"; tool="$(tr '[:upper:]' '[:lower:]' <<<"${rest%%[[:space:]]*}")"; why=""
        [ "${rest%%[[:space:]]*}" = "$rest" ] || why="$(cell "$(trim "${rest#*[[:space:]]}")")"
        case "$tool" in
          security-audit) ;;
          security-review) sec_bad="review.md: security-review cannot be unavailable -- it is a checklist any reviewer applies to the diff"; return 1 ;;
          *) if [ -n "$tool" ] && grep -qxF -- "$tool" <<<"$lens"; then
               sec_bad="review.md: $tool cannot be unavailable -- it is this repo's own lens (security_lens_names=)"; return 1; fi
             sec_bad="review.md names an unknown security tool '$(cell "$tool")' ($known)$(lens_pending "$tool")"; return 1 ;;
        esac
        [ -n "$why" ] || { sec_bad="review.md: an unavailable security tool ($tool) names a reason"; return 1; }
        grep -q "^$tool$(printf '\t')" <<<"$sec_unav" || sec_unav="$sec_unav$tool$(printf '\t')$why
" ;;
      *)
        tools="${l%% -- *}" cls=""
        [ "$tools" = "$l" ] || cls="$(trim "${l#* -- }")"
        case "$(tr '[:upper:]' '[:lower:]' <<<"$cls")" in classes:*) cls="$(cell "$(trim "${cls:8}")")" ;; *) cls="" ;; esac
        # Every class listed names something checked: not empty, and not a way of
        # saying none ("none, n/a", "none -- see above", "nil").
        local item w
        local -a items=()
        IFS=',;' read -r -a items <<<"$cls"
        [ "${#items[@]}" -gt 0 ] || items=("")
        for item in "${items[@]}"; do
          w="$(tr '[:upper:]' '[:lower:]' <<<"$(trim "$item")")"; w="${w%%[[:space:]]*}"; w="$(tr -d '[:punct:]' <<<"$w")"
          case "$w" in
            ""|none|na|nothing|tbd|todo|nil|no|skipped|unchecked)
              sec_bad="review.md: each class on a security line names something checked -- \"- security: <tool> -- classes: <what>\""; return 1 ;;
          esac
        done
        IFS=',' read -r -a parts <<<"$tools"
        for t in ${parts[@]+"${parts[@]}"}; do
          t="$(tr '[:upper:]' '[:lower:]' <<<"$(trim "$t")")"
          case "$t" in security-audit|security-review) ;; *)
            if [ -n "$t" ] && grep -qxF -- "$t" <<<"$lens"; then own=1
            else sec_bad="review.md names an unknown security tool '$(cell "$t")' ($known)$(lens_pending "$t")"; return 1; fi ;; esac
          case ", $sec_used, " in *", $t, "*) ;; *) sec_used="${sec_used:+$sec_used, }$t" ;; esac
        done
        sec_classes="${sec_classes:+$sec_classes; }$cls" ;;
    esac
  done < <(grep -iE '^- security:' <<<"$1" | sed -E 's/^- [^:]*: *//')
  case ", $sec_used, " in *", security-audit, "*)
    if grep -q "^security-audit$(printf '\t')" <<<"$sec_unav"; then
      sec_bad="review.md names security-audit both used and unavailable"; return 1; fi ;; esac
  if [ -z "$sec_used" ]; then
    sec_bad="review.md names no security lens it used -- tier $tier: \"- security: <tool> -- classes: <what>\" (security-review is always at hand; security-audit when installed)"
    return 1
  fi
  # The repo's own lens stands in for both tools.
  if [ "$tier" -eq 4 ] && [ -z "$own" ]; then
    case ", $sec_used, " in *", security-review, "*) ;; *)
      sec_bad="review.md: tier 4 uses security-review -- a checklist any reviewer applies -- besides security-audit"; return 1 ;; esac
  fi
  # Tier 3 and 4: security-audit first; security-review stands in only when it
  # is unavailable (operator, 2026-10-27).
  [ -n "$own" ] || case ", $sec_used, " in *", security-audit, "*) ;; *)
    grep -q "^security-audit$(printf '\t')" <<<"$sec_unav" ||
      { sec_bad="review.md: tier $tier uses security-audit, or says \"- security: unavailable security-audit <reason>\" and names security-review"; return 1; } ;; esac
  # The lens is one pass by the author's model in a fresh context, not a
  # reviewer's: "- security by: <author> (fresh context)".
  local by
  by="$(grep -iE '^- security by:' <<<"$1" | head -1 | sed -E 's/^- [^:]*: *//')"
  if [ -z "$by" ]; then
    sec_bad="review.md: say who ran the security lens -- \"- security by: $author (fresh context)\", the author's model in a fresh context"; return 1
  fi
  if [ "$(tr '[:upper:]' '[:lower:]' <<<"${by%%[^A-Za-z0-9._-]*}")" != "$author" ]; then
    sec_bad="review.md: the security lens is run by the author's model ($author) in a fresh context -- \"- security by: $(cell "$by")\" names another"; return 1
  fi
  case "$(tr '[:upper:]' '[:lower:]' <<<"$by")" in "$author (fresh context"*) ;; *)
    sec_bad="review.md: \"- security by: $author (fresh context)\" -- the lens runs in a fresh context, not the author's own"; return 1 ;; esac
}
# S-evidence-017 (old-coder): "- unverified fixes: none" or what was fixed after
# the last round, which no reviewer saw. Sets uv (empty for none) or uv_bad.
unverified_ok() {
  local l
  uv="" uv_bad=""
  l="$(grep -iE '^- unverified fixes:' <<<"$1" | head -1 | sed -E 's/^- [^:]*: *//')"
  l="$(trim "$l")"
  if [ -z "$l" ]; then
    uv_bad="review.md: say what was fixed after the last round -- \"- unverified fixes: none\", or what it was (a behavioural fix no reviewer saw)"; return 1
  fi
  case "$(tr '[:upper:]' '[:lower:]' <<<"$l")" in none|none.) ;; *) uv="$(cell "$l")" ;; esac
}
# S-evidence-016: "- rounds: <n>", 1-999 (so [ -lt ] never overflows); no cap and,
# unless review_budget_tier<N>= sets one, no token ceiling. The minimum, review_rounds_min_tier<N>=
# (3: 2, 4: 3; operator, 2026-10-27), binds only while the last round led to
# a fix, so it is judged with the unverified fixes. Sets rd_n, rd_min or rd_bad.
rounds_ok() {
  local l n
  rd_bad="" rd_n="" rd_min="$(round_min "$tier")"
  l="$(grep -iE '^- rounds:' <<<"$1" | head -1 | sed -E 's/^- [^:]*: *//')"
  n="$(trim "$l")"
  # The count alone: a suffix such as the retired "-- over the cap: <reason>"
  # would otherwise be read and dropped without a word.
  if [[ "$n" == *" -- over the cap"* ]]; then
    rd_bad="review.md: \"-- over the cap\" is retired -- there is no cap; say \"- rounds: <n>\" alone"; return 1
  fi
  if ! [[ "$n" =~ ^[1-9][0-9]{0,2}$ ]]; then
    rd_bad="review.md: say how many review rounds ran -- \"- rounds: <n>\" (tier $tier: at least $rd_min while a round leads to a fix)"; return 1
  fi
  rd_n="$n"
}
# S-evidence-025: the items of one bucket of review.md, one per "- " line
# (an indented line continues the item above it).
# Any other list marker (* + 1.) is an item too, and any other text at the
# margin is printed as "!<line>" so the caller can refuse it: a finding that is
# not an item must not skip the checks (review r1, sonnet M4).
bucket_items() {  # <text> <bucket>
  awk -v b="## $2" '/^## / { if (cur != "") print cur; cur = ""; inb = ($0 == b || index($0, b " ") == 1); next }
    !inb { next }
    /^([-*+]|[0-9]+[.)])[[:space:]]/ { if (cur != "") print cur; cur = $0; sub(/^([-*+]|[0-9]+[.)])[[:space:]]+/, "", cur); next }
    /^[[:space:]]+[^[:space:]]/ { if (cur != "") { sub(/^[[:space:]]+/, " "); cur = cur $0 }; next }
    /^[[:space:]]*$/ { next }
    { if (cur != "") print cur; cur = ""; t = $0; sub(/[[:space:]]+$/, "", t); if (tolower(t) != "none" && tolower(t) != "none.") print "!" $0 }
    END { if (cur != "") print cur }' <<<"$1"
}
# A finding blocks (Act on) only when it is a bug a user can hit, a gate that
# fails or a shipped document that is wrong, and a run shows it -- or, for a
# race or a design flaw, a file:line trace does; anything else is Consider.
# A Dismissed finding carries its disproof, and one about security, data,
# authorisation or money is never dismissed by the author alone: the user's
# words go with it. The class is read from the finding's own text, before its
# first " -- " (a keyword floor; review_never_dismiss= adds words). Sets items_bad.
# S-evidence-036: the four parts of a finding, by their labels, at the item's
# start or after " -- " or "; ". Sets parts_missing.
finding_parts() {  # <item, lower-case>
  local p; parts_missing=""
  for p in "does" "goes wrong" "fix" "if skipped"; do
    grep -qE -- "(^| -- |; )$p: *[^[:space:]]" <<<"$1" || parts_missing="${parts_missing:+$parts_missing, }$p:"
  done
  [ -z "$parts_missing" ]
}
parts_msg() { items_bad="review.md: a finding has four parts -- \"does: <what the code does>\", \"goes wrong: <a concrete case>\", \"fix: <the smallest fix>\", \"if skipped: <what happens>\"; missing $parts_missing: '$(cell "${1:0:80}")'"; }
TRUST_ERE='secur|auth|permission|privilege|tenant|isolation|billing|payment|money|invoice|refund|data loss|lose data|losing data|corrupt|delet|privacy|personal data|pii|secret|credential|password|injection|xss|csrf|ssrf|traversal'
review_items_ok() {  # <review.md text>
  local it l f ere extra rc=0
  items_bad=""
  extra="$(conf review_never_dismiss)"
  grep -qE -- "${extra:-x}" </dev/null 2>/dev/null || rc=$?
  [ "$rc" -lt 2 ] || { items_bad="review_never_dismiss= in .ant/config does not compile"; return 1; }
  ere="$TRUST_ERE${extra:+|$extra}"
  while IFS= read -r it; do
    l="$(tr '[:upper:]' '[:lower:]' <<<"$(trim "$it")")"
    case "$l" in ""|none|none.) continue ;; esac
    case "$it" in '!'*) items_bad="review.md: write each Act on finding as a list item (\"- <finding> -- ...\"): '$(cell "${it:1:80}")'"; return 1 ;; esac
    case "$l" in *"blocks: user-hit bug"*|*"blocks: failed gate"*|*"blocks: wrong shipped doc"*) ;; *)
      items_bad="review.md: an Act on finding says what it blocks -- \"blocks: user-hit bug\", \"failed gate\" or \"wrong shipped doc\"; anything else goes to Consider: '$(cell "${it:0:80}")'"; return 1 ;; esac
    case "$l" in *"shown by: "[![:space:]]*|*"trace: "[![:space:]]*) ;; *)
      items_bad="review.md: an Act on finding carries the run that shows it (\"shown by: <command, and what it printed>\") or, for a race or a design flaw, \"trace: <file:line> ...\"; without one it goes to Consider: '$(cell "${it:0:80}")'"; return 1 ;; esac
    finding_parts "$l" || { parts_msg "$it"; return 1; }
  done < <(bucket_items "$1" "Act on")
  while IFS= read -r it; do
    l="$(tr '[:upper:]' '[:lower:]' <<<"$(trim "$it")")"
    case "$l" in ""|none|none.|"known limit (budget stop):"*) continue ;; esac
    case "$it" in '!'*) items_bad="review.md: write each Consider finding as a list item (\"- <finding> -- ...\"): '$(cell "${it:1:80}")'"; return 1 ;; esac
    finding_parts "$l" || { parts_msg "$it"; return 1; }
  done < <(bucket_items "$1" Consider)
  while IFS= read -r it; do
    l="$(tr '[:upper:]' '[:lower:]' <<<"$(trim "$it")")"
    case "$l" in ""|none|none.) continue ;; esac
    case "$it" in '!'*) items_bad="review.md: write each Dismissed finding as a list item (\"- <finding> -- ...\"): '$(cell "${it:1:80}")'"; return 1 ;; esac
    case "$l" in *"disproof: "[![:space:]]*) ;; *)
      items_bad="review.md: a Dismissed finding carries its disproof -- \"disproof: <the run, or the file:line, that shows it is not a problem>\": '$(cell "${it:0:80}")'"; return 1 ;; esac
    f="${it%% -- *}"
    if grep -qiE -- "$ere" <<<"$f" && ! grep -qiE 'dismissed by user: *"[^"]+"' <<<"$it"; then
      items_bad="review.md: a security, data, authorisation or billing finding is never dismissed by the author alone -- add the user's words (dismissed by user: \"<their words>\") or move it to Consider: '$(cell "${it:0:80}")'"; return 1
    fi
  done < <(bucket_items "$1" Dismissed)
  return 0
}
# S-evidence-036: the load the reviewers assumed, read from the header only.
load_ok() {  # <header>
  local l
  l="$(trim "$(grep -iE '^- load:' <<<"$1" | head -1 | sed -E 's/^- [^:]*: *//')")"
  case "$(tr '[:upper:]' '[:lower:]' <<<"$l")" in ""|none|none.|n/a|na|tbd|unknown|"?"|-) return 1 ;; esac
}
# S-review-budget-002: where a budget is set, every round has a usage line and
# the sum stays within the budget (plus raises) unless the operator's words
# say otherwise. With none set (N-review-budget-001) python3 is not run.
budget_ok() {  # <header>
  local out l
  bud_bad="" bud_raise=""
  bud_override="$(grep -iE '^- budget override:' <<<"$1" | head -1 | sed -E 's/^- [^:]*: *//')"
  bud_override="$(cell "$(trim "$bud_override")")"
  bud_stop="$(grep -iE '^- budget stop:' <<<"$1" | head -1 | sed -E 's/^- [^:]*: *//')"
  bud_stop="$(cell "$(trim "$bud_stop")")"
  review_budget_set "$tier" || return 0
  # With a budget, the override and the stop named are the ones python counted (review CD r3).
  bud_override="" bud_stop=""
  out="$(review_budget_py evidence "$name" "$tier" 2>&1)"
  while IFS= read -r l; do
    case "$l" in
      "row "*) bud_row="$(cell "${l#row }")" ;;
      "raise "*) bud_raise="$(cell "${l#raise }")" ;;
      "override "*) bud_override="$(cell "${l#override }")" ;;
      "stop "*) bud_stop="$(cell "${l#stop }")" ;;
      "bad "*) bud_bad="${bud_bad:+$bud_bad; }$(cell "${l#bad }")" ;;
    esac
  done <<<"$out"
  [ -n "$bud_row$bud_bad" ] || bud_bad="the review budget could not be read (python3: $(cell "$(tail -1 <<<"$out")"))"
  [ -z "$bud_bad" ]
}
ui_glob_ere() {  # <glob>... -> one anchored ERE: ** any depth, * and ? within a directory
  local g e c i n out=""
  for g in "$@"; do
    e="" i=0 n=${#g}
    while [ "$i" -lt "$n" ]; do
      c="${g:$i:1}"
      case "$c" in
        '*') if [ "${g:$i:3}" = '**/' ]; then e="$e(.*/)?"; i=$((i + 3)); continue
             elif [ "${g:$i:2}" = '**' ]; then e="$e.*"; i=$((i + 2)); continue
             fi
             e="${e}[^/]*" ;;
        '?') e="${e}[^/]" ;;
        .|'['|']'|'\'|'^'|'$'|'('|')'|'+'|'{'|'}'|'|') e="$e\\$c" ;;
        *) e="$e$c" ;;
      esac
      i=$((i + 1))
    done
    out="${out:+$out|}^$e\$"
  done
  printf '%s\n' "$out"
}
# S-review-setup-023: each check below sets review_bad; rec_note, at the end of
# a check, records it as "<where>\t<message>". In first mode the first error
# stays in review_bad and every later check is skipped ([ -z "$review_bad" ]),
# so ant evidence stops where it always did (rc 1 tells a loop to break); in
# all mode it is cleared and the next check runs.
rec_note() {  # <where>
  [ -n "$review_bad" ] || return 0
  if [ "$rec_mode" = all ]; then
    REC_ERRS+=("$1"$'\t'"$review_bad"); [ -n "$rec_first" ] || rec_first="$review_bad"; review_bad=""; return 0
  fi
  [ -n "$rec_first" ] || { REC_ERRS+=("$1"$'\t'"$review_bad"); rec_first="$review_bad"; }
  return 1
}
rec_at() {  # <file under .ant/work/<name>> <ERE> -> "<shown path>:<first line it matches>", or the path
  local n
  n="$(grep -niE -m1 -- "$2" "$dir/$1" 2>/dev/null | cut -d: -f1)"
  printf '%s%s' ".ant/work/$name/$1" "${n:+:$n}"
}
rec_at_text() {  # <file> <text> -> as rec_at, for the first line holding the text (40, then 15 characters)
  local n
  n="$(grep -nF -m1 -- "${2:0:40}" "$dir/$1" 2>/dev/null | cut -d: -f1)"
  [ -n "$n" ] || n="$(grep -nF -m1 -- "${2:0:15}" "$dir/$1" 2>/dev/null | cut -d: -f1)"
  printf '%s%s' ".ant/work/$name/$1" "${n:+:$n}"
}
# All mode: review_items_ok stops at its first bad item, so each item is run
# through it alone, in its own bucket, to report every one.
rec_items() {  # <review.md text>
  local b it one
  for b in "Act on" Consider Dismissed; do
    while IFS= read -r it; do
      case "$it" in '!'*) one="${it:1}" ;; *) one="- $it" ;; esac
      review_items_ok "## $b"$'\n'"$one" && continue
      review_bad="$items_bad"; rec_note "$(rec_at_text review.md "${one#- }")"
    done < <(bucket_items "$1" "$b")
  done
}

record_checks() {  # first|all
rec_mode="${1:-first}" rec_first=""
REC_ERRS=()
# S-evidence-022: the review is checked before any layer runs -- it needs no
# layer's result, and a record found wrong after a green make ci cost the whole
# run again. Its rows wait in rrows and follow the layers', as before.
rrows=""
review_bad="" review_text="" review_usage="" bud_row="" bud_override="" bud_stop="" bud_raise=""
if [ "$tier" -ge 3 ]; then
  rrow="| review | $tier | review.md |"
  need=1  # tier 3 and 4 alike (operator, 2026-10-27); another vendor recommended at 4
  if kr="$(skip_reason review)"; then
    if [ "${unskippable#* review }" != "$unskippable" ]; then
      review_bad="review is unskippable (.ant/config unskippable=) -- its skip line says: $kr"
    elif record_skip review "$kr"; then
      echo "  - review: $s_kind: $s_reason"; skipped=$((skipped + 1))
      rrows="$rrows$rrow $s_kind: $s_reason | | | |\n"
      # No review, no lens: say so rather than leave it unaccounted.
      record_skip security "$s_kind review not run" >/dev/null
      echo "  - security: $s_kind: review not run"; skipped=$((skipped + 1))
      rrows="$rrows| security | $tier | review.md | $s_kind: review not run | | | |\n"
    else review_bad="a review not done names its kind -- n-a, unavailable or substituted -- and a reason"; fi
    rec_note "$(rec_at skip '^review[[:space:]]')"
  elif [ ! -f "$dir/review.md" ]; then
    review_bad="no .ant/work/$name/review.md -- tier $tier needs a review by $need model(s) other than the author (ant-mode skill: references/review.md)"
    rec_note ".ant/work/$name/review.md"
  else
    # CR stripped: a file written on Windows or pasted from a terminal.
    text="$(tr -d '\r' < "$dir/review.md")"
    # The declarations are the header: the lines before the first "## ". A
    # finding that quotes a reviewer or security line declares nothing.
    hdr="$(awk '/^## /{ exit } { print }' <<<"$text")"
    # A model is the leading [A-Za-z0-9._-] run after the key, any case; a
    # "(self" line is not an ordinary reviewer (S-evidence-013).
    is_self_re='^- [^:]*: *[A-Za-z0-9._-]+ *\([Ss][Ee][Ll][Ff]'
    lead() { grep -iE "^- $1:" <<<"$hdr" | grep -vE "$is_self_re" | sed -E "s/^- [^:]*: *//; s/[^A-Za-z0-9._-].*\$//" | tr '[:upper:]' '[:lower:]'; }
    selfs="$(grep -iE '^- reviewer:' <<<"$hdr" | grep -E "$is_self_re" | sed -E "s/^- [^:]*: *//; s/[^A-Za-z0-9._-].*\$//" | tr '[:upper:]' '[:lower:]' | sort -u)"
    authors="$(lead author | grep . | sort -u)"
    author="$(head -1 <<<"$authors")"
    found="$(lead reviewer | grep -vxF -e "${author:-.}" | grep . | sort -u)"
    n_models="$(grep -c . <<<"$found")"
    models="$(grep . <<<"$found" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')"
    # S-evidence-013: the author's model as a new agent that saw only the diff
    # and the prompt counts once -- never twice, never as another vendor.
    self_ok="" self_bad=""
    for m in $selfs; do [ "$m" = "$author" ] || self_bad="$m"; done
    if [ -n "$author" ] && awk -v a="- reviewer: $author (self, fresh context)" \
         'tolower(substr($0, 1, length(a))) == tolower(a) { f = 1 } END { exit !f }' <<<"$hdr"; then
      self_ok=1; n_models=$((n_models + 1)); models="${models:+$models, }$author (self)"
    fi
    cross="" m=""
    for m in $found; do [ "$(model_vendor "$m")" != "$(model_vendor "$author")" ] && cross=1; done
    xv="$(grep -iE '^- cross-vendor:' <<<"$hdr" | head -1 | sed -E 's/^- [^:]*: *//')"
    missing=""
    for b in "Act on" Consider Noted Dismissed Dropped; do grep -qx "## $b *" <<<"$text" || missing="${missing:+$missing, }$b"; done
    if [ -n "$self_bad" ]; then review_bad="review.md: a self review is the author's model in a fresh context -- '$self_bad' is not the author ($author)"
    elif [ "$(grep -c . <<<"$authors")" -gt 1 ]; then review_bad="review.md names more than one author ($(paste -sd, - <<<"$authors")) -- one model wrote the change"
    elif [ -z "$author" ]; then review_bad="review.md names no author -- add \"- author: <model>\": the model that wrote the change never counts as its reviewer"
    fi; rec_note "$(rec_at review.md '^- (author|reviewer):')"
    if [ -n "$review_bad" ]; then :
    elif [ "$n_models" -lt "$need" ]; then review_bad="review.md names no reviewer other than the author ($author)"
    fi; rec_note "$(rec_at review.md '^- reviewer:')"
    if [ -n "$review_bad" ]; then :
    elif [ -n "$missing" ]; then review_bad="review.md has no bucket for: $missing"
    fi; rec_note ".ant/work/$name/review.md"
    if [ -n "$review_bad" ]; then :
    elif ! load_ok "$hdr"; then review_bad="review.md: state the load the reviewers assumed, in the header -- \"- load: <users, requests, rows, how often it runs> (<source: README, deploy config>)\""
    fi; rec_note "$(rec_at review.md '^- load:')"
    if [ -n "$review_bad" ]; then :
    elif ! review_items_ok "$text"; then review_bad="$items_bad"
    fi
    # All mode: every bad item, each at its line (review_never_dismiss= that
    # does not compile is one error, not one per item).
    if [ "$rec_mode" = all ] && [ -n "$review_bad" ] && [ "$review_bad" = "$items_bad" ] && [ "${items_bad#review_never_dismiss=}" = "$items_bad" ]; then
      review_bad=""; rec_items "$text"
    fi; rec_note ".ant/work/$name/review.md"
    if [ -n "$review_bad" ]; then :
    elif [ "$tier" -eq 4 ] && [ -z "$cross" ] && [ -n "$xv" ] && ! { [ "${xv%% *}" = unavailable ] && record_skip cross-vendor "$xv"; }; then
      review_bad="a cross-vendor review not done says \"unavailable\" and a reason"
    fi; rec_note "$(rec_at review.md '^- cross-vendor:')"
    if [ -n "$review_bad" ]; then :
    elif ! rounds_ok "$hdr"; then
      review_bad="$rd_bad"
    fi; rec_note "$(rec_at review.md '^- rounds:')"
    if [ -n "$review_bad" ]; then :
    elif ! unverified_ok "$hdr"; then
      review_bad="$uv_bad"
    fi; rec_note "$(rec_at review.md '^- unverified fixes:')"
    if [ -n "$review_bad" ]; then :
    elif ! budget_ok "$hdr"; then
      review_bad="$bud_bad"
    fi; rec_note "$(rec_at review.md '^- (budget|reviewer):')"
    if [ -n "$review_bad" ]; then :
    elif ! security_lens "$hdr"; then
      review_bad="$sec_bad"
      [ -n "$(grep -iE '^- security:' <<<"$hdr")" ] || [ -z "$(grep -iE '^- security:' <<<"$text")" ] ||
        review_bad="$review_bad -- a security line was found below the first \"## \": declarations are read from the header only"
    else
      # Recorded once, in the checks above; here it is reported.
      if [ "$tier" -eq 4 ] && [ -z "$cross" ]; then
        echo "  ! warning: tier 4 has no reviewer from another vendor than the author's ($author) -- .ant/config names none; the operator's choice, not a gap for this run to fill"
        if [ -n "$xv" ]; then
          xk="${xv%% *}" xw="$(cell "$(trim "${xv#* }")")"
          echo "  - cross-vendor: $xk: $xw"; skipped=$((skipped + 1)); rrows="$rrows| cross-vendor | 4 | review.md | $xk: $xw | | | |\n"
        fi
      fi
      if [ -n "$uv" ]; then
        echo "  ! warning: fixed after the last review round, seen by no reviewer: $uv"
        rrows="$rrows| unverified fixes | $tier | review.md | unverified: $uv | | | |\n"
      fi
      # A round that led to no behavioural fix ends the review (converged); with
      # one, judged by the unverified-fixes line, the minimum binds.
      if [ -n "$uv" ] && [ "$rd_n" -lt "$rd_min" ]; then
        echo "  ! warning: rounds: $rd_n, under the minimum of $rd_min at tier $tier -- fixes after the last round were not re-reviewed"
        rrows="$rrows| rounds | $tier | review.md | under the minimum ($rd_n < $rd_min): fixes after the last round were not re-reviewed | | | |\n"
      fi
      # Usage: each reviewer's "usage: <text>" up to its first " (", or unknown.
      # Reported, never required: it is visibility, not a gate.
      for m in $found; do
        u="$(grep -iE "^- reviewer: *$m([^A-Za-z0-9._-]|\$)" <<<"$hdr" | grep -vE "$is_self_re" | head -1 | sed -nE 's/.*usage: *//p' | sed 's/ (.*//')"
        review_usage="${review_usage:+$review_usage; }$m ${u:-unknown}"
      done
      if [ -n "$self_ok" ]; then
        u="$(awk -v a="- reviewer: $author (self, fresh context)" 'tolower(substr($0, 1, length(a))) == tolower(a) { print; exit }' <<<"$hdr" | sed -nE 's/.*usage: *//p' | sed 's/ (.*//')"
        review_usage="${review_usage:+$review_usage; }$author ${u:-unknown}"
      fi
      if [ -n "$bud_row" ]; then
        echo "  ✓ review budget ($bud_row)"
        rrows="$rrows| review budget | $tier | review.md | $bud_row | | | |\n"
      fi
      echo "  ✓ review ($models; author $author)"
      echo "  - review usage: $review_usage"
      rrows="$rrows$rrow reviewed: $models (author $author) | | | |\n"
      if [ -n "$sec_used" ]; then
        echo "  ✓ security ($sec_used; classes: $sec_classes)"
        rrows="$rrows| security | $tier | review.md | checked: $sec_used (classes: $sec_classes) | | | |\n"
      fi
      while IFS="$(printf '\t')" read -r st sw; do
        [ -n "$st" ] || continue
        record_skip "$st" "unavailable $sw" >/dev/null
        echo "  - $st: unavailable: $sw"; skipped=$((skipped + 1))
        rrows="$rrows| $st | $tier | review.md | unavailable: $sw | | | |\n"
      done <<<"$sec_unav"
      review_text="$text"
    fi
    rec_note "$(rec_at review.md '^- security( by)?:')"
  fi
  [ -z "$review_bad" ] || echo "  ✗ $review_bad"
fi
# S-evidence-026: tier 3-4 states the one fact the change is safe because of,
# how far it got on the certainty ladder, and the command that proves it, and
# lists the failure modes, each with its layer or as a known limit
# (.ant/work/<name>/failure-model.md). Checked filled in, before anything runs.
fm_text="" fm_row=""
if [ "$tier" -ge 3 ] && [ -z "$review_bad" ]; then
  fm="$dir/failure-model.md"
  if [ ! -f "$fm" ]; then
    review_bad="no .ant/work/$name/failure-model.md -- tier $tier names the one fact the change is safe because of, its certainty, the command that proves it, and the failure modes (references/review.md)"
  else
    fm_text="$(tr -d '\r' < "$fm")"
    fmh="$(awk '/^## /{ exit } { print }' <<<"$fm_text")"
    fmv() { grep -iE "^- $1:" <<<"$fmh" | head -1 | sed -E 's/^- [^:]*: *//'; }
    fm_safe="$(trim "$(fmv "safe because")")" fm_cert="$(tr '[:upper:]' '[:lower:]' <<<"$(trim "$(fmv certainty)")")" fm_proof="$(trim "$(fmv "proved by")")"
    fm_modes="$(bucket_items "$fm_text" Modes | grep -c ' -- [^[:space:]]')"
    fm_badmode="$(bucket_items "$fm_text" Modes | grep -v ' -- [^[:space:]]' | sed 's/^!//' | head -1)"
    if none_word "$fm_safe"; then review_bad="failure-model.md: \"- safe because: <the one fact the change is safe because of>\" -- not empty, not none"
    fi; rec_note "$(rec_at failure-model.md '^- safe because:')"
    if [ -n "$review_bad" ]; then :
    elif ! [[ "$fm_cert" =~ ^(said|read|traced|tested|reproduced)$ ]]; then
      review_bad="failure-model.md: \"- certainty: <said | read | traced | tested | reproduced>\" -- how far that fact got (said so, read the line, traced the bad case, a test of the real code, reproduced in the running system)"
    fi; rec_note "$(rec_at failure-model.md '^- certainty:')"
    if [ -n "$review_bad" ]; then :
    elif [ -z "$fm_proof" ]; then review_bad="failure-model.md: \"- proved by: <the command that proves it>\", or \"none -- <why>\" below tested"
    elif none_word "${fm_proof%% -- *}" && case "$fm_cert" in tested|reproduced) true ;; *) false ;; esac; then
      review_bad="failure-model.md: certainty $fm_cert names the command that proves it -- \"- proved by: <command>\""
    elif none_word "${fm_proof%% -- *}" && none_word "${fm_proof#* -- }"; then
      review_bad="failure-model.md: \"- proved by: none -- <why no command proves it>\" -- the reason is not optional"
    fi; rec_note "$(rec_at failure-model.md '^- proved by:')"
    if [ -n "$review_bad" ]; then :
    elif [ -n "$fm_badmode" ]; then review_bad="failure-model.md: each mode under ## Modes is \"<how it can hurt> -- <the layer that covers it, or known limit: why>\": '$(cell "${fm_badmode:0:80}")'"
    elif [ "$fm_modes" -eq 0 ]; then review_bad="failure-model.md has no ## Modes item -- how can it hurt (race, partial write, hostile input, overflow, unbounded growth, failed rollback, an illegal state, duplicate delivery, a burst on recovery)?"
    else
      fm_row="safe because: $(cell "${fm_safe:0:200}") (certainty: $fm_cert; proved by: $(cell "${fm_proof:0:120}"); $fm_modes mode(s))"
      echo "  ✓ failure model: $fm_row"
      if none_word "${fm_proof%% -- *}"; then echo "  ! warning: the safety fact is unproven (certainty: $fm_cert) -- no command proves it"; fi
    fi
  fi
  [ -z "$review_bad" ] || echo "  ✗ $review_bad"
  rec_note "$(if [ -n "$fm_badmode" ]; then rec_at_text failure-model.md "$fm_badmode"; else rec_at failure-model.md '^## Modes'; fi)"
fi
# S-evidence-027: a UI walk's outcome per journey (.ant/work/<name>/walk), any
# tier: "VERIFIED <journey> -- <what was seen>", "NOT VERIFIED <journey> --
# needs: <the concrete prerequisite>", "INCONCLUSIVE <journey> -- needs: <what
# would decide it>". The last two are debt the commit carries and push-scope
# lists; they do not fail the run. "FAILED <journey> -- ..." (a walk that ran
# and failed, S-evidence-035) does: the journey is broken.
walk_rows=""
wn=0 won=0 wln=0
if [ -z "$review_bad" ] && [ -f "$dir/walk" ]; then
  while IFS= read -r wl || [ -n "$wl" ]; do
    wln=$((wln + 1))
    wl="$(trim "${wl%$'\r'}")"; [ -n "$wl" ] || continue
    case "$wl" in '#'*) continue ;; Outcome:*) won=$((won + 1)); continue ;; esac
    wn=$((wn + 1))
    if [[ "$wl" =~ ^(VERIFIED|NOT\ VERIFIED|INCONCLUSIVE|FAILED)\ (.+[^[:space:]])\ --\ (.*[^[:space:]])$ ]]; then
      wv="${BASH_REMATCH[1]}" wj="$(trim "${BASH_REMATCH[2]}")" wt="$(trim "${BASH_REMATCH[3]}")"
      if [ "$wv" = FAILED ]; then
        review_bad="UI walk failed: $(cell "${wj:0:80}") -- $(cell "${wt:0:160}") -- the journey is broken: fix it and walk it again (scripts/ui-walk.sh)"; rec_note ".ant/work/$name/walk:$wln" || break; continue
      elif [ "$wv" != VERIFIED ]; then
        case "$(tr '[:upper:]' '[:lower:]' <<<"$wt")" in "needs: "*) ;; *)
          review_bad="walk: a $wv journey names its concrete prerequisite -- \"$wv <journey> -- needs: <what would make it verifiable>\": '$(cell "${wl:0:80}")'"; rec_note ".ant/work/$name/walk:$wln" || break; continue ;; esac
        if none_word "${wt#*: }"; then review_bad="walk: \"needs:\" names a concrete prerequisite, not '$(cell "${wt#*: }")'"; rec_note ".ant/work/$name/walk:$wln" || break; continue; fi
      elif none_word "$wt"; then review_bad="walk: a VERIFIED journey says what was seen: '$(cell "${wl:0:80}")'"; rec_note ".ant/work/$name/walk:$wln" || break; continue
      fi
      walk_rows="$walk_rows| walk | $tier | walk | $wv: $(cell "${wj:0:80}") -- $(cell "${wt:0:160}") | | | |\n"
    else
      review_bad="walk: each line is \"VERIFIED|NOT VERIFIED|INCONCLUSIVE <journey> -- <what was seen | needs: ...>\": '$(cell "${wl:0:80}")'"; rec_note ".ant/work/$name/walk:$wln" || break; continue
    fi
  done < "$dir/walk"
  [ -n "$review_bad" ] || [ "$wn" -gt 0 ] || [ "$won" -gt 0 ] || review_bad="walk: .ant/work/$name/walk names no journey -- remove it, or say how each journey came out"
  [ -z "$review_bad" ] || echo "  ✗ $review_bad"
  [ -n "$review_bad" ] || printf '%b' "$walk_rows" | sed -E 's/^\| walk \| [1-4] \| walk \| /  - walk: /; s/ \| \| \| \|$//'
  rec_note ".ant/work/$name/walk"
fi
# S-evidence-038: a change that states its outcome (ant change outcome) walks
# it -- through a page, a CLI, an API or a job -- and says how it came out in
# one walk line, "Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <how> [outcome
# <hash>]". The last two are debt, as for a journey.
outcome_row=""
o_txt="$(repo_file "$dir/outcome" 4096 2>/dev/null | sed -n 's/^Outcome:[[:space:]]*//p' | head -1)"
if [ -z "$review_bad" ] && [ -n "$o_txt" ] && ! none_word "$o_txt"; then
  o_lines="$(repo_file "$dir/walk" 2>/dev/null | sed 's/\r$//; s/^[[:space:]]*//' | grep '^Outcome:')"
  o_n="$(grep -c . <<<"$o_lines")"
  o_need="this change states an outcome (.ant/work/$name/outcome): walk it through its real entry point and write one line in .ant/work/$name/walk, \"Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <how> [outcome <hash>]\", <hash> the lowercase hex ant change outcome printed (git hash-object .ant/work/$name/outcome)"
  o_hash="$(repo_file "$dir/outcome" 4096 | git hash-object --stdin)"
  o_one="$(trim "$o_lines")"
  w_rc=0; repo_file_ok "$dir/walk" || w_rc=$?
  if [ "$w_rc" -eq 2 ]; then review_bad="walk: .ant/work/$name/walk is not read (a link, not a regular file, or outside this checkout) -- $o_need"
  elif [ "$o_n" -eq 0 ]; then review_bad="outcome not walked -- $o_need"
  elif [ "$o_n" -gt 1 ]; then review_bad="walk: one Outcome line, not $o_n -- $o_need"
  # The line names the outcome it walked, so a walk of an earlier outcome is
  # stale whatever EVIDENCE.md says or whether it is there (S-evidence-038).
  elif ! [[ "$o_one" =~ ^Outcome:[[:space:]]+(VERIFIED|NOT\ VERIFIED|INCONCLUSIVE)[[:space:]]+(.*[^[:space:]])[[:space:]]+\[outcome[[:space:]]+([0-9a-f]{7,64})\]$ ]]; then
    review_bad="walk: the Outcome line says how it was walked and names the outcome it walked: '$(cell "${o_lines:0:80}")' -- $o_need"
  elif [ "${o_hash#"${BASH_REMATCH[3]}"}" = "$o_hash" ]; then
    review_bad="walk: the Outcome line was written for another outcome ([outcome $(cell "${BASH_REMATCH[3]:0:12}")]) -- the outcome changed since: walk it again and write the line anew"
  elif none_word "${BASH_REMATCH[2]}"; then
    review_bad="walk: the Outcome line says how it was walked or why not, not '$(cell "${BASH_REMATCH[2]:0:80}")' -- $o_need"
  else
    ov="${BASH_REMATCH[1]}" oh="$(trim "${BASH_REMATCH[2]}")"
    # S-commit-014: the row names the outcome it walked, for commit.sh to match.
    outcome_row="| outcome | $tier | walk | $ov: $(cell "${oh:0:200}") | | | outcome $o_hash |\n"
    echo "  - outcome: $ov: $(cell "${oh:0:200}")"
  fi
  [ -z "$review_bad" ] || echo "  ✗ $review_bad"
  rec_note "$(rec_at walk '^[[:space:]]*Outcome:')"
fi
# S-evidence-032 / S-evidence-033: under ui_paths= a changed UI file is walked
# (a VERIFIED line citing the ui-walk directory that shows it) or recorded as
# not walked (NOT VERIFIED / INCONCLUSIVE: debt). A cited walk is checked
# against its directory whatever ui_paths= says.
ui_files=""
if [ -z "$review_bad" ] && [ -n "$(conf ui_paths)" ] && [ -n "$base" ]; then
  # shellcheck disable=SC2046  # the globs are space separated, and must not expand here
  ui_re="$(set -f; ui_glob_ere $(conf ui_paths))"
  ui_files="$({ git -c core.quotePath=false diff --name-only "$base" -- 2>/dev/null
    git -c core.quotePath=false ls-files --others --exclude-standard; } | sort -u | grep -E -- "$ui_re")"
fi
if [ -z "$review_bad" ] && [ -f "$dir/walk" ]; then
  wln=0
  while IFS= read -r wl || [ -n "$wl" ]; do
    wln=$((wln + 1))
    wl="$(trim "${wl%$'\r'}")"
    [[ "$wl" =~ ^VERIFIED\ (.+[^[:space:]])\ --\ (.*)$ ]] || continue
    wj="$(trim "${BASH_REMATCH[1]}")"
    cited="$(grep -oE "\.ant/work/$name/ui/[A-Za-z0-9][A-Za-z0-9._-]*/" <<<"${BASH_REMATCH[2]}" | head -1)"
    if [ -z "$cited" ]; then
      [ -z "$ui_files" ] || { review_bad="UI unverified: VERIFIED $(cell "${wj:0:80}") cites no walk -- under ui_paths= a VERIFIED journey names the directory scripts/ui-walk.sh wrote (.ant/work/$name/ui/<dir>/), or it is NOT VERIFIED with what it needs"; rec_note ".ant/work/$name/walk:$wln" || break; continue; }
      continue
    fi
    wm="$ROOT/${cited}walk.md"
    if [ ! -f "$wm" ]; then why="no walk.md in $cited"
    elif wjm="$(sed -n 's/^- journey: //p' "$wm" | head -1)"; [ "$wjm" != "$wj" ]; then
      why="the walk in $cited is of journey $(cell "${wjm:-none}"), not this one -- cite this journey's own walk"
    elif [ "$(sed -n 's/^- result: //p' "$wm" | tail -1)" != pass ]; then why="the walk in $cited did not pass ($(cell "$(sed -n 's/^- result: //p' "$wm" | tail -1 | cut -c1-80)"))"
    elif [ -z "$(find "$ROOT/$cited" -maxdepth 1 -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' -o -iname '*.webm' -o -iname '*.mp4' \) | head -1)" ]; then
      why="no screenshot or video in $cited"
    else
      why=""
      while IFS= read -r uf; do
        [ -n "$uf" ] && [ -e "$ROOT/$uf" ] || continue
        if [ "$ROOT/$uf" -nt "$wm" ]; then why="the walk in $cited is older than $(cell "$uf") -- walk it again"; break; fi
      done <<<"$ui_files"
    fi
    [ -z "$why" ] || { review_bad="UI unverified: $(cell "${wj:0:80}"): $why"; rec_note ".ant/work/$name/walk:$wln" || break; continue; }
  done < "$dir/walk"
fi
if [ -z "$review_bad" ] && [ -n "$ui_files" ] && [ "$wn" -eq 0 ]; then
  review_bad="UI unverified: $(grep -c . <<<"$ui_files") changed UI file(s) ($(cell "$(head -1 <<<"$ui_files" | cut -c1-120)")) under ui_paths= and no walk -- walk each journey (scripts/ui-walk.sh --change $name --journey <journey> --base-url <url> --role <role> -- <command>), or write \"NOT VERIFIED <journey> -- needs: <what it would take>\" in .ant/work/$name/walk"
  rec_note ".ant/work/$name/walk"
fi
# S-evidence-035: the newest walk of each journey under ui/ decides whether it
# ran and failed, whatever the walk file says of it (a FAILED line edited into
# NOT VERIFIED is still a broken journey). A walk's directory is
# <UTC stamp>-<journey>, or <UTC stamp>-<journey>-<n> for the n-th walk of it
# in one second: the stamp, then n, is the order the walks ran in.
if [ -z "$review_bad" ] && [ -d "$dir/ui" ]; then
  wfail="$(find "$dir/ui" -mindepth 2 -maxdepth 2 -name walk.md -type f 2>/dev/null | while IFS= read -r wm; do
      j="$(sed -n 's/^- journey: //p' "$wm" | head -1)"; r="$(sed -n 's/^- result: //p' "$wm" | tail -1)"
      wd="${wm%/walk.md}"; wb="${wd##*/}"; ws="${wb%%-*}"; wx="${wb#"$ws-$j"}"; wx="${wx#-}"
      [[ "$wx" =~ ^[0-9]+$ ]] || wx=1
      [ -n "$j" ] && printf '%s\t%s\t%s\t%s\t%s\n' "$ws" "$wx" "$j" "$r" "$wd"
    done | LC_ALL=C sort -t "$(printf '\t')" -k1,1 -k2,2n | awk -F'\t' '{ r[$3] = $4; d[$3] = $5; if (!($3 in o)) { o[$3] = ++n; k[n] = $3 } }
      END { for (i = 1; i <= n; i++) if (r[k[i]] ~ /^fail/) { print k[i] "\t" r[k[i]] "\t" d[k[i]]; exit } }')"
  if [ -n "$wfail" ]; then
    IFS=$'\t' read -r wj wr wd <<<"$wfail"
    review_bad="UI walk failed: $(cell "${wj:0:80}") -- the newest walk (.ant/work/$name/ui/${wd##*/}/) ran and $(cell "${wr:0:160}") -- the journey is broken: fix it and walk it again (scripts/ui-walk.sh)"
    echo "  ✗ $review_bad"
    rec_note ".ant/work/$name/ui/${wd##*/}/walk.md"
  fi
fi
case "$review_bad" in "UI unverified: "*) echo "  ✗ $review_bad" ;; esac
[ "$rec_mode" != all ] || review_bad="$rec_first"
}
