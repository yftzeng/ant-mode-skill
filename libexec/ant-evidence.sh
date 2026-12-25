#!/usr/bin/env bash
# ant evidence <name> --tier 1|2|3|4 -- run every layer of .ant/gauntlet.conf up
# to the tier, in one fresh run, and write .ant/work/<name>/EVIDENCE.md.
# The tier has a floor: a file changed since the base that matches tier4_paths=
# or tier3_paths= (.ant/config) raises it; a lower --tier stops the run before
# anything runs unless --because "<why>" names the override, which the report
# and the commit keep. A layer in unskippable= fails the run when skipped.
# Every layer run is appended to .ant/work/<name>/runs.tsv; the report counts
# the earlier runs on the same source tree ("- reruns:", S-evidence-024).
#
# .ant/gauntlet.conf, one layer per line:   name | tier | expect | command
#   expect = pass        the command must exit 0
#   expect = fail:<ERE>  a negative control: the command must exit non-zero,
#                        not 126/127 or a signal (it could not run), and its
#                        log must match <ERE> (it failed for the reason it
#                        claims to catch). <ERE> cannot contain `|`.
# .ant/work/<name>/skip, one per line:      <layer> <kind> <reason>
#   kind = n-a          this project has no such surface
#          unavailable  the tool is missing; nothing ran in its place
#          substituted  something else ran; the reason says what it cannot see
# .ant/work/<name>/notes.md                 the report's "Honest notes"
# .ant/work/<name>/review.md                tier 3-4: "- author: <model>" (never a
#                                           reviewer), "- reviewer: <model>" lines --
#                                           one besides the author at tier 3 and 4,
#                                           another vendor recommended at tier 4
#                                           ("- cross-vendor: unavailable <reason>"
#                                           optional) --
#                                           and the buckets Act on, Consider, Noted,
#                                           Dismissed (or a skip line for `review`);
#                                           "- load:" and four parts per finding (S-evidence-036);
#                                           a row of the layer table, quoted in the report.
#                                           "- reviewer: <author> (self, fresh context)"
#                                           counts once, never cross-vendor; "- security:
#                                           <tool> -- classes: <what>" names the lens
#                                           (S-evidence-013/014). Every declaration is read
#                                           from the header, before the first "## "
#
# The change (ant change new <name>) gives the base: every scenario a feature
# spec added or changed since then must be named by a test (UNMAPPED fails),
# and the report lists the ids added (+), changed (~) and removed (-). With
# approval=auto an unapproved change is approved as "auto" first; with
# approval=human it runs and says approval was not obtained. With
# evidence=commit the report is also written to the evidence directory, to be
# committed with the change.
#
# Fails closed: a gauntlet that fails `ant gauntlet lint` (nothing runs), a red
# layer, a negative control that passes or fails for another reason, a layer
# not run without its kind and reason, a spec or gauntlet changed since
# approval, an added or changed scenario no test names, nothing to run,
# changed dependency manifests with no deps layer, a tier 3-4 run without the
# review its tier needs, or a source tree that changed during the run. Numbers come from this run only: the report is
# overwritten, never merged with an earlier one. A review parked over its
# budget (feature review-budget) runs nothing: PAUSED, exit 3.
#
# The base is the change's (change_base in lib.sh, S-evidence-029): the
# recorded one, or on a branch the merge-base with the mainline (mainline= in
# .ant/config, default main, else master) when a rebase moved past it; the
# report says which ("- base: <sha> (<how>; <scope>)") and scripts/commit.sh
# --change reads it back. ANT_GATE_ENV_PASS=VAR1,VAR2 passes variables to the
# layers for one run, reported (S-evidence-015).
#
# The host's heavy slot (S-evidence-039..043): before its first layer runs, a
# run takes one lock per user and host, ${ANT_HEAVY_DIR:-${XDG_RUNTIME_DIR:-/tmp}/ant-heavy-<uid>}/lock,
# waiting in silence for a live holder (--no-wait: BUSY, exit 75) and taking
# over a dead one; it gives it back on every way out. heavy_slot=off in HEAD's
# .ant/config turns it off. The wait is reported, and is no layer's time.
#
# Dependency manifests are diffed against the same base. When one changed, the
# layer named by `deps_layer=` in .ant/config (default deps) runs whatever its
# tier, or is skipped with a reason.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

name="${1:-}"
[[ "$name" =~ $NAME_ERE ]] || { echo "ant evidence: '$name' is not a plain name" >&2; exit 2; }
tier="" because="" because_set=0 no_wait=0
shift
while [ $# -gt 0 ]; do
  case "$1" in
    --tier) tier="${2:-}"; shift 2 || shift ;;
    --because) because="${2-}"; because_set=1; shift 2 || shift ;;
    --no-wait) no_wait=1; shift ;;
    *) echo "ant evidence: unknown argument '$1' -- ant evidence <name> --tier N [--because \"<why>\"] [--no-wait]" >&2; exit 2 ;;
  esac
done
case "$tier" in 1|2|3|4) ;; *) echo "ant evidence: --tier 1|2|3|4 is required" >&2; exit 2 ;; esac
if [ "$because_set" = 1 ]; then
  case "$because" in *$'\n'*|*$'\r'*) echo "ant evidence: --because takes one line" >&2; exit 2 ;; esac
  [ -n "${because//[[:space:]]/}" ] || { echo "ant evidence: --because needs a reason" >&2; exit 2; }
fi
dir="$ROOT/.ant/work/$name"
[ -f "$dir/base" ] || { echo "ant evidence: no change $name -- ant change new $name" >&2; exit 2; }
# S-review-budget-004: a review parked over its budget waits for the
# operator (ant pending); nothing runs, and the report says so.
if [ -f "$dir/review-pending.md" ]; then
  { echo "# EVIDENCE: $name"; echo
    echo "- run: $(date -u +%Y-%m-%dT%H:%M:%SZ), tier $tier, \`ant evidence $name --tier $tier\`"
    echo "- review budget: parked for the operator's decision (.ant/work/$name/review-pending.md)"; echo
    echo "verdict: PAUSED (review budget: operator decision pending -- ant pending)"; } > "$dir/EVIDENCE.md"
  echo "  - the review of $name is parked over its budget: nothing ran"
  echo "ant evidence: PAUSED (review budget: operator decision pending -- ant pending)"
  exit 3
fi
conf_file="$ROOT/.ant/gauntlet.conf"
[ -f "$conf_file" ] || { echo "ant evidence: no $conf_file" >&2; exit 2; }
cd "$ROOT" || exit 2
# S-evidence-015: ANT_GATE_ENV_PASS=VAR1,VAR2 passes those variables to this
# run's layers on the caller's word -- a test shim that reads a target from
# the environment otherwise runs against its default, silently. Each must be
# a plain name that is set, never one the allow-list always refuses; the run
# prints them, the report names them (never their values) and
# scripts/commit.sh carries them (Evidence-env-pass). This run only: other
# commands reset the list (lib.sh).
env_pass=""
if [ -n "${ANT_GATE_ENV_PASS:-}" ]; then
  # One line: read stops at a newline, and names after it would go unpassed
  # without a word (review A r1, sonnet L9).
  case "$ANT_GATE_ENV_PASS" in *$'\n'*|*$'\r'*)
    echo "ant evidence: ANT_GATE_ENV_PASS holds a newline -- one line of names, commas or spaces between them" >&2; exit 2 ;; esac
  IFS=$', \t' read -r -a pass_names <<<"$ANT_GATE_ENV_PASS"
  for v in ${pass_names[@]+"${pass_names[@]}"}; do
    [ -n "$v" ] || continue
    [[ "$v" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "ant evidence: ANT_GATE_ENV_PASS names '$(printf '%s' "$v" | LC_ALL=C tr -cd '[:alnum:]_.-' | cut -c1-40)', which is not a variable name" >&2; exit 2; }
    # Never passed: what changes what make, bash or the loader runs, or where
    # git looks (scripts/commit.sh refuses the git and loader ones outright;
    # review A r1, opus L1). A runner's own flags (PYTEST_ADDOPTS,
    # NODE_OPTIONS) pass on the caller's word and are named like any other.
    case "$v" in MAKEFLAGS|GNUMAKEFLAGS|MFLAGS|MAKEFILES|MAKELEVEL|BASH_ENV|ENV|BASHOPTS|SHELLOPTS|PS4|IFS|PROMPT_COMMAND|LD_*|DYLD_*|\
      GIT_DIR|GIT_WORK_TREE|GIT_INDEX_FILE|GIT_OBJECT_DIRECTORY|GIT_ALTERNATE_OBJECT_DIRECTORIES|GIT_COMMON_DIR|GIT_CONFIG*|GIT_EXEC_PATH|GIT_NAMESPACE)
      echo "ant evidence: ANT_GATE_ENV_PASS names $v, which no layer is ever given (it changes what make, bash or the loader runs, or where git looks)" >&2; exit 2 ;; esac
    [ -n "${!v+x}" ] || { echo "ant evidence: ANT_GATE_ENV_PASS names $v, which is not set -- set it, or take it off the list" >&2; exit 2; }
    case " $env_pass " in *" $v "*) ;; *) env_pass="${env_pass:+$env_pass }$v" ;; esac
  done
  # shellcheck disable=SC2034  # read by gate_env_run (lib.sh)
  GATE_ENV_PASS_NAMES="$env_pass"
  [ -z "$env_pass" ] || echo "  ! gate env passed on your word (ANT_GATE_ENV_PASS): $env_pass"
fi
# S-evidence-028: which ant ran -- its version and a hash of its code (bin,
# libexec, kit), so a report says what judged it whatever the install path.
ant_id="$(cat "$ANT_HOME/VERSION" 2>/dev/null || echo unknown) (code $( (cd "$ANT_HOME" && find bin libexec kit plugins -type f ! -name '*.pyc' 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(git hash-object "$f")"; done) | git hash-object --stdin | cut -c1-12))"

# S-change-006: the auto approval is an approval -- from tier 2 up it needs the outcome.
auto_approve() {
  local m
  m="$(bash "$ANT_HOME/libexec/ant-change.sh" approve "$name" --tier "$tier" 2>&1)" ||
    { echo "  ✗ ${m##*$'\n'}"; echo "ant evidence: FAILED (could not record the auto approval)"; exit 1; }
}
st="$(bash "$ANT_HOME/libexec/ant-change.sh" status "$name" 2>&1)"
case "$st" in
  *drifted*)
    # An auto approval says no one reviewed the spec, so recording it again
    # hides nothing. A human approval that drifted is never replaced by auto.
    if [ "$(approval_mode)" = auto ] && [ "$(sed -n 's/^mode //p' "$dir/approval" 2>/dev/null)" = auto ]; then
      auto_approve
    else
      echo "  ✗ $st"; echo "ant evidence: FAILED (a feature spec, the outcome or the gauntlet changed since approval)"; exit 1
    fi ;;
  *unapproved*)
    if [ "$(approval_mode)" = auto ]; then
      auto_approve
    fi ;;
  *approved*)
    # A tier 1 waiver covers tier 1 only: from tier 2 up, approve again (auto)
    # so the outcome is asked for, or fail (a human approval is never replaced).
    if [ "$tier" -ge 2 ] && repo_file "$dir/approval" 2>/dev/null | grep -x 'outcome none (tier 1)' >/dev/null; then
      if [ "$(approval_mode)" = auto ] && [ "$(sed -n 's/^mode //p' "$dir/approval" 2>/dev/null)" = auto ]; then
        auto_approve
      else
        echo "  ✗ $name was approved at tier 1 with no outcome; tier $tier needs one: ant change outcome $name \"<who can do or see what>\", then approve again"
        echo "ant evidence: FAILED (approved at tier 1 without an outcome)"; exit 1
      fi
    fi ;;
  *) echo "  ✗ $st"; exit 1 ;;
esac
if [ -f "$dir/approval" ]; then
  if [ "$(sed -n 's/^mode //p' "$dir/approval")" = human ]; then
    approval="approval: human \"$(sed -n 's/^by //p' "$dir/approval")\""
  else
    approval="approval: auto -- no one reviewed the spec; review it after the fact (ant push-scope lists the commit)"
  fi
else
  approval="approval: not obtained -- claim correspondingly less"
fi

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
# S-evidence-024: cut(s, n) cuts to n characters, not bytes, in any locale:
# the awk runs under LC_ALL=C, where every awk counts bytes, and counts the
# bytes that do not continue a UTF-8 character. "…" marks a cut.
AWK_CUT='BEGIN { for (i = 128; i < 192; i++) cont[sprintf("%c", i)] = 1 }
function cut(s, n,   i, c, len) {
  len = length(s); c = 0
  for (i = 1; i <= len; i++) if (!(substr(s, i, 1) in cont) && ++c > n) return substr(s, 1, i - 1) "…"
  return s
}'
# S-evidence-024: a red layer's log -> "<count>\t<lines>": how many distinct
# lines start (after leading space and terminal escape sequences) with ✗,
# FAIL, ERROR or "not ok", and the first three, each cut to 120 characters,
# " · "-joined, "+<k> more" for the rest. The caller passes them through cell.
red_lines() {
  LC_ALL=C awk -v esc="$(printf '\033')" -v bel="$(printf '\007')" "$AWK_CUT"'
    { gsub(esc "\\][^" bel esc "]*(" bel "|" esc "\\\\)?", "")
      gsub(esc "\\[[0-9;?]*[A-Za-z]", "")
      gsub(/[\t\r\v\f]/, " "); sub(/^ +/, ""); sub(/ +$/, "") }
    /^(✗|FAIL|ERROR|not ok)/ && !seen[$0]++ { n++; if (n <= 3) out = out (n > 1 ? " · " : "") cut($0, 120) }
    END { if (n > 3) out = out " · +" (n - 3) " more"; printf "%d\t%s\n", n, out }' "$1" 2>/dev/null
}
# S-evidence-024: the earlier runs on this source tree in runs.tsv, oldest
# first, the latest five listed. head: one line of counts, layer names,
# results and times -- the trailer's text, so no log line -- cut to 500
# characters; body: "<time> <layer> red: <red lines>" per red layer. A layer
# can write runs.tsv, so every field is cleaned again here.
reruns_of() {  # head|body
  [ -f "$runs_file" ] || return 0
  LC_ALL=C awk -F'\t' -v t="$before" -v me="$run_id" -v mode="$1" "$AWK_CUT"'
  function when(r,   w) { w = r; sub(/\/.*/, "", w); gsub(/[^0-9TZ:-]/, "", w); return w }
  $1 == t && $2 != me {
    r = $2; if (!(r in secs)) { order[++k] = r; secs[r] = 0 }
    s = int($6 + 0); if (s > 0) secs[r] += s
    if ($4 == "pass") next
    l = $3; gsub(/[^A-Za-z0-9._-]/, "_", l); l = cut(l, 40)
    w = ($4 == "interrupted") ? "interrupted" : "red"
    nr = int($7 + 0)
    what[r] = what[r] (what[r] == "" ? "" : ", ") l " " w (w == "red" && nr > 0 ? " (" nr " red line" (nr > 1 ? "s" : "") ")" : "")
    if (w == "red" && $8 != "") body[r] = body[r] when(r) " " l " red: " cut($8, 500) "\n"
  }
  END {
    if (!k) exit
    from = (k > 5 ? k - 4 : 1)
    if (mode == "body") { for (i = from; i <= k; i++) printf "%s", body[order[i]]; exit }
    for (i = 1; i <= k; i++) total += secs[order[i]]
    line = sprintf("%d earlier run%s on this source tree, %ds in all:", k, (k > 1 ? "s" : ""), total)
    if (from > 1) line = line sprintf(" (%d older not listed)", from - 1)
    for (i = from; i <= k; i++) { r = order[i]; line = line sprintf("%s %s %ds %s", (i > from ? ";" : ""), when(r), secs[r], ((r in what) ? what[r] : "pass")) }
    print cut(line, 500)
  }' "$runs_file"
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

if ! bash "$ANT_HOME/libexec/ant-gauntlet.sh" lint; then
  echo "ant evidence: FAILED (.ant/gauntlet.conf failed lint; nothing ran)"; exit 1
fi

# Dependency manifests changed since the work began: tracked changes against
# the base, plus new untracked files.
MANIFESTS='package.json package-lock.json npm-shrinkwrap.json pnpm-lock.yaml yarn.lock bun.lockb
pyproject.toml setup.py setup.cfg poetry.lock uv.lock Pipfile Pipfile.lock requirements*.txt
go.mod go.sum Cargo.toml Cargo.lock pom.xml build.gradle build.gradle.kts gradle.lockfile build.sbt
Gemfile Gemfile.lock composer.json composer.lock Package.swift Package.resolved *.csproj packages.lock.json
mix.exs mix.lock pubspec.yaml pubspec.lock'
# The change's base (S-evidence-029): the recorded one, or on a branch the
# merge-base with the mainline when a rebase moved past it.
base="" base_scope=trunk base_how=""
IFS=$'\t' read -r base base_scope base_how <<<"$(change_base "$dir")" || :
[ -z "$base_how" ] || [ "$base_how" = recorded ] || echo "  - base: ${base:0:12} ($base_how)"

# The tier floor (S-evidence-011): a file this change has not committed yet
# (against HEAD, both ends of a rename, untracked) that matches a floor key in
# the working or HEAD's .ant/config (on a branch, the base's too) sets the
# lowest tier this run may claim. On a branch of its own (scope branch, S-evidence-030) the change's commits
# since its base count too -- the whole diff, as scripts/commit.sh sees it when
# the change lands: a WIP commit must not hide the floor. On the trunk only
# what is not committed: other sessions' commits are not this change's.
# Below it nothing runs, unless --because says why. Committed files are
# checked again by scripts/commit.sh over exactly what it commits.
floor_rev=HEAD
if [ "$base_scope" = branch ] && [ -n "$base" ]; then
  floor_rev="$base"
  # shellcheck disable=SC2034  # read by floor_holds (lib.sh)
  FLOOR_BASE_REV="$base"
fi
# On a branch what is not committed against HEAD counts too: a WIP-committed
# file the working tree takes back is in the commit that lands (review A r1,
# opus L3).
floor_out="$({ git -c core.quotePath=false diff -z --name-only --no-renames "$floor_rev" -- 2>/dev/null
  [ "$floor_rev" = HEAD ] || git -c core.quotePath=false diff -z --name-only --no-renames HEAD -- 2>/dev/null
  git -c core.quotePath=false ls-files -z --others --exclude-standard; } | sort -zu | tier_floor)" || {
  case "$floor_out" in "! .ant/config "*) conf_refuse ;; esac  # changed during the run (S-antchup-013)
  echo "  ✗ ${floor_out#! } does not compile (.ant/config) -- fix it; a floor that matches nothing is no floor"
  echo "ant evidence: FAILED (${floor_out#! } does not compile)"; exit 1; }
floor=0 floor_file="" floor_key="" tier_override=""
[ -z "$floor_out" ] || IFS=$'\t' read -r floor floor_key floor_file <<<"$floor_out"
[ "$floor" -eq 0 ] || echo "  - tier floor: $floor by $floor_file ($floor_key)"
if [ "$because_set" = 1 ] && [ "$tier" -ge "$floor" ]; then
  echo "  - --because not needed: tier $tier is at or above the floor $floor; nothing recorded"
fi
if [ "$tier" -lt "$floor" ]; then
  if [ "$because_set" = 1 ]; then
    tier_override="$tier below floor $floor ($floor_file): $(trim "$because")"
    echo "  ! tier override: $tier_override"
  else
    echo "  ✗ tier $tier is below the floor $floor set by $floor_file ($floor_key) -- run --tier $floor, or --because \"<why>\""
    echo "ant evidence: FAILED (tier below its floor; nothing ran)"; exit 1
  fi
fi
# unskippable= (S-evidence-012): names separated by spaces, tabs or commas,
# from the working .ant/config and HEAD's, each a layer of the gauntlet or
# "review"; a misspelt one fails the run.
unskippable=" $( { conf unskippable; git show HEAD:.ant/config 2>/dev/null | sed -n 's/^unskippable=//p' | head -1; } | tr ',[:space:]' '  ' | tr -s ' ') "
# Only the working names are checked against the working gauntlet: a name only
# HEAD holds is no layer now, so it cannot be skipped now (a rename lands).
for u in $(conf unskippable | tr ',[:space:]' '  '); do
  [ "$u" = review ] || awk -F'|' -v n="$u" '{ gsub(/^[ \t]+|[ \t]+$/, "", $1) } $1 == n { f = 1 } END { exit !f }' "$conf_file" || {
    echo "  ✗ unskippable names '$u', which is not a layer of .ant/gauntlet.conf (nor review)"
    echo "ant evidence: FAILED (unskippable names an unknown layer)"; exit 1; }
done

# Scenarios the change added (+), changed (~) or removed (-), and for each
# added or changed one the test files that name it.
scen_lines="" map_rows="" unmapped=0
# One pass over the test files: "<path>\t<id>" for every tag they name.
tag_index="$(test_files | while IFS= read -r t; do test_tags "$t" | sed "s|^|$t$(printf '\t')|"; done)"
if [ -n "$base" ]; then
  # By id across every changed feature, not file by file: a feature moved to
  # another directory or renamed keeps its scenarios.
  nowscan="" oldscan=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$f" ] && nowscan="$nowscan$(feature_scan "$f" | awk -F'\t' '$1 == "S" && $2 != "-"')
"
    oldscan="$oldscan$(git show "$base:$f" 2>/dev/null | feature_scan - | awk -F'\t' '$1 == "S" && $2 != "-"')
"
  done < <(changed_features "$base")
  while IFS="$(printf '\t')" read -r _ id _ title text; do
    [ -n "$id" ] || continue
    was="$(awk -F'\t' -v i="$id" '$2 == i { print $5 }' <<<"$oldscan")"
    if [ -z "$(awk -F'\t' -v i="$id" '$2 == i' <<<"$oldscan")" ]; then sign="+"
    elif [ "$was" != "$text" ]; then sign="~"
    else continue; fi
    scen_lines="${scen_lines:+$scen_lines }$sign$id"
    named="$(awk -F'\t' -v i="$id" '$2 == i { print $1 }' <<<"$tag_index" | tr '\n' ' ' | sed 's/ $//')"
    if [ -n "$named" ]; then map_rows="$map_rows| $id | $title | $named | mapped |\n"
    else map_rows="$map_rows| $id | $title | | UNMAPPED |\n"; unmapped=$((unmapped + 1)); fi
  done <<<"$nowscan"
  while IFS="$(printf '\t')" read -r _ id _ _ _; do
    [ -n "$id" ] || continue
    [ -n "$(awk -F'\t' -v i="$id" '$2 == i' <<<"$nowscan")" ] || scen_lines="${scen_lines:+$scen_lines }-$id"
  done <<<"$oldscan"
fi
changed_manifests=""
if [ -n "$base" ]; then
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    b="${f##*/}"
    for m in $MANIFESTS; do
      # shellcheck disable=SC2254
      case "$b" in $m) changed_manifests="${changed_manifests:+$changed_manifests }$f"; break ;; esac
    done
  done < <({ git diff --name-only "$base" --; git ls-files --others --exclude-standard; } | sort -u)
fi
deps_layer="$(conf deps_layer)"; deps_layer="${deps_layer:-deps}"
deps_seen=0

logs="$(logs_abs)/ant/$name"
rm -rf "$logs"; mkdir -p "$logs"
# S-evidence-023: the spec index is generated from the feature files, so it is
# written here, before the source state is read -- a run never goes red for a
# file nobody edits by hand, and the tree it records carries the index its
# specs produce. (An operator, 2026-11-19, after the third run in one
# day failed its specs layer on a stale index and had to start over.)
bash "$ANT_HOME/libexec/ant-spec.sh" index >/dev/null 2>&1 || true
before="$(source_tree)" || { echo "ant evidence: FAILED (cannot read the source state)"; exit 1; }
rows="" ran=0 skipped=0 bad=0 recorded=0 na="" unavail="" subst="" prop_rows=""
# S-evidence-024: one line per layer run, appended and never overwritten, so a
# rerun on the same source tree (after a flaky red) is counted with its cost.
runs_file="$dir/runs.tsv" run_id="$(date -u +%Y-%m-%dT%H:%M:%SZ)/$$" inflight="" start=$SECONDS
# A layer stopped by Ctrl-C or TERM is a cost too: its row says interrupted,
# not a run that never was. The layer runs in its own process group and the
# run waits on it, so the trap fires at once (TERM to this process alone, or
# `timeout`, still stops a 12-minute layer) and stops the whole group: TERM,
# then KILL for what is left after 5 s.
layer_pid="" pre_bang=""
on_signal() {  # <rc>
  local n=0
  # A signal between the fork and "layer_pid=$!" (bash runs traps between
  # commands) found no group to stop and left the layer running. $! already
  # names the child then; pre_bang tells it from an older background job.
  if [ -n "$inflight" ] && [ -z "$layer_pid" ] && [ -n "${!:-}" ] && [ "${!}" != "$pre_bang" ]; then layer_pid="$!"; fi
  if [ -n "$inflight" ] && [ -n "$layer_pid" ]; then
    kill -TERM -- "-$layer_pid" 2>/dev/null
    wait "$layer_pid" 2>/dev/null
    while kill -0 -- "-$layer_pid" 2>/dev/null && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
    kill -KILL -- "-$layer_pid" 2>/dev/null
  fi
  [ -z "$inflight" ] || printf '%s\t%s\t%s\tinterrupted\t%s\t%s\t0\t\n' "$before" "$run_id" "$inflight" "$1" "$((SECONDS - start))" >> "$runs_file"
  echo "ant evidence: FAILED (interrupted${inflight:+ during $inflight})"
  exit "$1"
}
# HUP (terminal closed, ssh dropped) and QUIT too: the layer is in a group of
# its own, so an untrapped signal would end this run and leave it running.
trap 'on_signal 129' HUP
trap 'on_signal 130' INT
trap 'on_signal 131' QUIT
trap 'on_signal 143' TERM

# S-evidence-039..043: the host's one heavy slot. Taken by heavy_take before
# the first layer that runs (a run that runs none never waits), given back by
# heavy_release on every way out: on_signal exits, and exit runs the EXIT trap.
# The lock is ant nightly's mkdir lock, with an owner file written whole (a
# rename) and a takeover lock so that takers of one stale lock go one at a
# time. heavy_slot= is read from HEAD's .ant/config only: a working edit
# cannot let a run skip the queue it is in.
slot_state=pending slot_mine=0 slot_guard=0 slot_wait=0 slot_for="" slot_over=""
slot_dir="" slot_lock="" slot_self_start="" slot_desc="" slot_who="" stale_from=""
o_pid="" o_start="" o_since="" o_repo="" o_change="" o_raw=""
heavy_committed="$(git show HEAD:.ant/config 2>/dev/null | sed -n 's/^heavy_slot=//p' | head -1 | sed 's/[[:space:]]*$//')"
if [ "$heavy_committed" = off ]; then slot_state=off
else
  [ "$(conf heavy_slot | sed 's/[[:space:]]*$//')" != off ] ||
    echo "  ! heavy_slot=off in the working .ant/config is not committed -- the committed value counts: the slot is taken"
  case "$heavy_committed" in ""|on) ;; *) echo "  ! heavy_slot=$(cell "${heavy_committed:0:40}") at HEAD is neither on nor off: the slot is taken" ;; esac
fi
# A process's start time in clock ticks since boot: field 22 of
# /proc/<pid>/stat, counted after the last ")" (the command name may hold
# spaces and parentheses). "-" where there is no /proc (macOS, the BSDs).
proc_start() {
  local l
  [ -r "/proc/$1/stat" ] || { echo -; return 0; }
  l="$(cat "/proc/$1/stat" 2>/dev/null)" || { echo -; return 0; }
  l="${l##*) }"
  # shellcheck disable=SC2086  # split into its fields on purpose
  set -- $l
  echo "${20:--}"
}
# Whether the owner's process still runs: 0 alive, 1 gone, 2 a reused pid.
# kill -0 plus the start time where /proc exists; kill -0 alone elsewhere,
# where a reused pid reads as alive (a wait, never two holders). Never a
# process listing: a pattern matches other processes.
slot_alive() {  # <pid> <start>
  local now
  [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -gt 0 ] || return 1
  kill -0 "$1" 2>/dev/null || return 1
  { [ -d /proc/self ] && [ "$2" != - ]; } || return 0
  now="$(proc_start "$1")"
  [ "$now" != - ] || return 1
  [ "$now" = "$2" ] || return 2
}
# The owner file, read whole and bounded; 1 when there is none.
slot_read() {
  local k v
  o_pid="" o_start="" o_since="" o_repo="" o_change="" o_raw=""
  [ -f "$slot_lock/owner" ] && [ ! -L "$slot_lock/owner" ] || return 1
  o_raw="$(head -c 4096 "$slot_lock/owner" 2>/dev/null)" || return 1
  while IFS='=' read -r k v; do
    case "$k" in
      pid) [[ "$v" =~ ^[0-9]{1,10}$ ]] && o_pid="$v" ;; start) [[ "$v" =~ ^([0-9]{1,20}|-)$ ]] && o_start="$v" ;;
      since) o_since="$(cell "${v:0:40}")" ;; repo) o_repo="$(cell "${v:0:300}")" ;; change) o_change="$(cell "${v:0:80}")" ;;
    esac
  done <<<"$o_raw"
  return 0
}
slot_write() {
  local t="$slot_lock/owner.$$"
  printf 'pid=%s\nstart=%s\nsince=%s\nrepo=%s\nchange=%s\n' "$$" "$slot_self_start" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${ROOT//$'\n'/ }" "$name" > "$t" &&
    mv -f "$t" "$slot_lock/owner"
}
# One try: 0 taken, 1 busy (slot_desc, slot_who say by whom), 3 try again now.
slot_try() {
  local rc why had=0 took=0 before
  if mkdir "$slot_lock" 2>/dev/null; then slot_mine=1; slot_write; return 0; fi
  if slot_read; then
    had=1
    slot_who="$o_change in $o_repo (pid $o_pid)" slot_desc="$o_change in $o_repo since $o_since (pid $o_pid)"
    slot_alive "$o_pid" "$o_start"; rc=$?
    case "$rc" in 0) return 1 ;; 1) why="pid $o_pid is gone" ;; *) why="pid $o_pid is another process now" ;; esac
    stale_from="$o_change in $o_repo ($why)"
  else
    [ -d "$slot_lock" ] || return 3  # given back since the mkdir
    # Between a holder's mkdir and its owner file, or a holder killed there.
    slot_who="an unnamed run (no owner file yet)" slot_desc="$slot_who"
    [ -n "$(find "$slot_lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] || return 1
    stale_from="an unnamed run (no owner file for over a minute)"
  fi
  # Stale. Under the takeover lock the owner is read again, and the lock goes
  # only if it is still the one judged stale: a taker that came first has
  # made a new one by then. A taker killed inside these few commands leaves
  # the takeover lock behind; it goes after a minute.
  # Test seam (test/heavy-slot.test.sh), ANT_HEAVY_TEST_STALL=1: hold here,
  # after the judgement, until $slot_dir/stall exists (30 s at most) -- the
  # window in which another taker can get in first. It touches only the
  # slot directory, and the run says it is on.
  if [ "${ANT_HEAVY_TEST_STALL:-}" = 1 ]; then
    echo "  ! ANT_HEAVY_TEST_STALL=1: holding before the takeover (a test seam)"
    : > "$slot_dir/stall.judged"; local n=0
    while [ ! -e "$slot_dir/stall" ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
  fi
  if ! mkdir "$slot_dir/takeover" 2>/dev/null; then
    [ -z "$(find "$slot_dir/takeover" -maxdepth 0 -mmin +1 2>/dev/null)" ] || rmdir "$slot_dir/takeover" 2>/dev/null
    return 3
  fi
  slot_guard=1 before="$o_raw"
  if [ -d "$slot_lock" ] && { if slot_read; then [ "$had" = 1 ] && [ "$o_raw" = "$before" ]; else [ "$had" = 0 ] && [ -n "$(find "$slot_lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; fi; }; then
    rm -rf "$slot_lock"
    if mkdir "$slot_lock" 2>/dev/null; then slot_mine=1; slot_write; took=1; fi
  fi
  rmdir "$slot_dir/takeover" 2>/dev/null; slot_guard=0
  [ "$took" = 1 ] || return 3
  slot_over="$stale_from"
  echo "ant evidence: took over the heavy slot from $stale_from"
}
heavy_release() {
  [ "$slot_guard" != 1 ] || rmdir "$slot_dir/takeover" 2>/dev/null
  [ "$slot_mine" = 1 ] || return 0
  # Only our own: the owner file names this process, or none was written yet.
  if slot_read; then [ "$o_pid" = "$$" ] && [ "$o_start" = "$slot_self_start" ] || return 0; fi
  rm -rf "$slot_lock"; slot_mine=0
}
heavy_take() {
  local t0=$SECONDS waited=0 r
  [ "$slot_state" = pending ] || return 0
  # A run started from a layer of a holder looks in the holder's directory
  # (its ANT_HEAVY_HELD, "<lock> <pid> <start>"): the layer's environment has
  # no XDG_RUNTIME_DIR, so the default would name another one (review r2 opus L1).
  local held_lock="${ANT_HEAVY_HELD:-}"; held_lock="${held_lock% * *}"
  if [ -n "${ANT_HEAVY_DIR:-}" ]; then slot_dir="$ANT_HEAVY_DIR"
  elif [ -n "${ANT_HEAVY_HELD:-}" ] && [ "$held_lock" != "$ANT_HEAVY_HELD" ] && [ "${held_lock%/lock}" != "$held_lock" ]; then slot_dir="${held_lock%/lock}"
  else slot_dir="${XDG_RUNTIME_DIR:-/tmp}/ant-heavy-$(id -u)"; fi
  case "$slot_dir" in /*) ;; *)
    echo "  ✗ ANT_HEAVY_DIR must be an absolute path (it is '$(cell "${slot_dir:0:120}")')"
    echo "ant evidence: FAILED (the heavy slot's directory is not an absolute path; nothing ran)"; exit 1 ;; esac
  # A trailing / would make the link test follow the link.
  while [ "$slot_dir" != / ] && [ "${slot_dir%/}" != "$slot_dir" ]; do slot_dir="${slot_dir%/}"; done
  [ -L "$slot_dir" ] || [ -e "$slot_dir" ] || { mkdir -p "$(dirname "$slot_dir")" 2>/dev/null; mkdir -m 700 "$slot_dir" 2>/dev/null; }
  # Another user who can write in it could plant a live holder or a takeover.
  if [ -L "$slot_dir" ] || [ ! -d "$slot_dir" ] || [ ! -O "$slot_dir" ] || [ -n "$(find "$slot_dir" -maxdepth 0 \( -perm -020 -o -perm -002 \) 2>/dev/null)" ]; then
    echo "  ✗ $(cell "${slot_dir:0:200}") is a link or not a directory of this user's (or others can write in it) -- chmod go-w it, remove it, or set ANT_HEAVY_DIR to a directory of your own"
    echo "ant evidence: FAILED (the heavy slot's directory is not usable; nothing ran)"; exit 1
  fi
  slot_lock="$slot_dir/lock" slot_self_start="$(proc_start "$$")"
  # A run started from a layer of the holder: its ANT_HEAVY_HELD names the
  # lock and its live owner exactly. Waiting would wait on itself.
  if [ -n "${ANT_HEAVY_HELD:-}" ] && slot_read && [ "$ANT_HEAVY_HELD" = "$slot_lock $o_pid $o_start" ] && slot_alive "$o_pid" "$o_start"; then
    slot_state=nested; return 0
  fi
  trap heavy_release EXIT
  while :; do
    slot_try; r=$?
    [ "$r" -ne 0 ] || break
    if [ "$r" -eq 3 ]; then sleep 0.2; continue; fi
    if [ "$no_wait" = 1 ]; then echo "ant evidence: BUSY (the heavy slot is held by $slot_desc; --no-wait)"; exit 75; fi
    # One line when the wait starts, none per poll.
    if [ "$waited" = 0 ]; then echo "ant evidence: waiting for the heavy slot held by $slot_desc"; waited=1 slot_for="$slot_who"; fi
    sleep 1
  done
  slot_wait=$((SECONDS - t0))
  if [ -n "$slot_over" ]; then slot_state=over
  elif [ "$waited" = 1 ]; then slot_state=waited
  else slot_state=at-once; fi
  # Named to the layers (gate_env_run keeps it), for a run started from one.
  export ANT_HEAVY_HELD="$slot_lock $$ $slot_self_start"
}
slot_line() {
  local where=""
  # Always named: a directory of one's own is a queue of one (review r2 opus L2).
  case "$slot_state" in off|pending) ;; *) where=" -- slot $(cell "${slot_dir:0:200}")" ;; esac
  printf '%s%s\n' "$(slot_line_state)" "$where"
}
slot_line_state() {
  case "$slot_state" in
    off) echo "off (heavy_slot=off at HEAD)" ;;
    pending) echo "not needed (no layer ran)" ;;
    nested) echo "held by the run this one is a layer of (ANT_HEAVY_HELD)" ;;
    at-once) echo "taken at once" ;;
    waited) echo "waited ${slot_wait}s for $slot_for" ;;
    over) echo "taken over from $slot_over${slot_for:+, after waiting ${slot_wait}s for $slot_for}" ;;
  esac
}

# S-evidence-022: the review is checked before any layer runs -- it needs no
# layer's result, and a record found wrong after a green make ci cost the whole
# run again. Its rows wait in rrows and follow the layers', as before.
rrows=""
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
review_bad="" review_text="" review_usage="" bud_row="" bud_override="" bud_stop="" bud_raise=""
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
  elif [ ! -f "$dir/review.md" ]; then
    review_bad="no .ant/work/$name/review.md -- tier $tier needs a review by $need model(s) other than the author (ant-mode skill: references/review.md)"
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
    elif [ "$n_models" -lt "$need" ]; then review_bad="review.md names no reviewer other than the author ($author)"
    elif [ -n "$missing" ]; then review_bad="review.md has no bucket for: $missing"
    elif ! load_ok "$hdr"; then review_bad="review.md: state the load the reviewers assumed, in the header -- \"- load: <users, requests, rows, how often it runs> (<source: README, deploy config>)\""
    elif ! review_items_ok "$text"; then review_bad="$items_bad"
    elif [ "$tier" -eq 4 ] && [ -z "$cross" ] && [ -n "$xv" ] && ! { [ "${xv%% *}" = unavailable ] && record_skip cross-vendor "$xv"; }; then
      review_bad="a cross-vendor review not done says \"unavailable\" and a reason"
    elif ! rounds_ok "$hdr"; then
      review_bad="$rd_bad"
    elif ! unverified_ok "$hdr"; then
      review_bad="$uv_bad"
    elif ! budget_ok "$hdr"; then
      review_bad="$bud_bad"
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
    elif ! [[ "$fm_cert" =~ ^(said|read|traced|tested|reproduced)$ ]]; then
      review_bad="failure-model.md: \"- certainty: <said | read | traced | tested | reproduced>\" -- how far that fact got (said so, read the line, traced the bad case, a test of the real code, reproduced in the running system)"
    elif [ -z "$fm_proof" ]; then review_bad="failure-model.md: \"- proved by: <the command that proves it>\", or \"none -- <why>\" below tested"
    elif none_word "${fm_proof%% -- *}" && case "$fm_cert" in tested|reproduced) true ;; *) false ;; esac; then
      review_bad="failure-model.md: certainty $fm_cert names the command that proves it -- \"- proved by: <command>\""
    elif none_word "${fm_proof%% -- *}" && none_word "${fm_proof#* -- }"; then
      review_bad="failure-model.md: \"- proved by: none -- <why no command proves it>\" -- the reason is not optional"
    elif [ -n "$fm_badmode" ]; then review_bad="failure-model.md: each mode under ## Modes is \"<how it can hurt> -- <the layer that covers it, or known limit: why>\": '$(cell "${fm_badmode:0:80}")'"
    elif [ "$fm_modes" -eq 0 ]; then review_bad="failure-model.md has no ## Modes item -- how can it hurt (race, partial write, hostile input, overflow, unbounded growth, failed rollback, an illegal state, duplicate delivery, a burst on recovery)?"
    else
      fm_row="safe because: $(cell "${fm_safe:0:200}") (certainty: $fm_cert; proved by: $(cell "${fm_proof:0:120}"); $fm_modes mode(s))"
      echo "  ✓ failure model: $fm_row"
      if none_word "${fm_proof%% -- *}"; then echo "  ! warning: the safety fact is unproven (certainty: $fm_cert) -- no command proves it"; fi
    fi
  fi
  [ -z "$review_bad" ] || echo "  ✗ $review_bad"
fi
# S-evidence-027: a UI walk's outcome per journey (.ant/work/<name>/walk), any
# tier: "VERIFIED <journey> -- <what was seen>", "NOT VERIFIED <journey> --
# needs: <the concrete prerequisite>", "INCONCLUSIVE <journey> -- needs: <what
# would decide it>". The last two are debt the commit carries and push-scope
# lists; they do not fail the run. "FAILED <journey> -- ..." (a walk that ran
# and failed, S-evidence-035) does: the journey is broken.
walk_rows=""
wn=0 won=0
if [ -z "$review_bad" ] && [ -f "$dir/walk" ]; then
  while IFS= read -r wl || [ -n "$wl" ]; do
    wl="$(trim "${wl%$'\r'}")"; [ -n "$wl" ] || continue
    case "$wl" in '#'*) continue ;; Outcome:*) won=$((won + 1)); continue ;; esac
    wn=$((wn + 1))
    if [[ "$wl" =~ ^(VERIFIED|NOT\ VERIFIED|INCONCLUSIVE|FAILED)\ (.+[^[:space:]])\ --\ (.*[^[:space:]])$ ]]; then
      wv="${BASH_REMATCH[1]}" wj="$(trim "${BASH_REMATCH[2]}")" wt="$(trim "${BASH_REMATCH[3]}")"
      if [ "$wv" = FAILED ]; then
        review_bad="UI walk failed: $(cell "${wj:0:80}") -- $(cell "${wt:0:160}") -- the journey is broken: fix it and walk it again (scripts/ui-walk.sh)"; break
      elif [ "$wv" != VERIFIED ]; then
        case "$(tr '[:upper:]' '[:lower:]' <<<"$wt")" in "needs: "*) ;; *)
          review_bad="walk: a $wv journey names its concrete prerequisite -- \"$wv <journey> -- needs: <what would make it verifiable>\": '$(cell "${wl:0:80}")'"; break ;; esac
        if none_word "${wt#*: }"; then review_bad="walk: \"needs:\" names a concrete prerequisite, not '$(cell "${wt#*: }")'"; break; fi
      elif none_word "$wt"; then review_bad="walk: a VERIFIED journey says what was seen: '$(cell "${wl:0:80}")'"; break
      fi
      walk_rows="$walk_rows| walk | $tier | walk | $wv: $(cell "${wj:0:80}") -- $(cell "${wt:0:160}") | | | |\n"
    else
      review_bad="walk: each line is \"VERIFIED|NOT VERIFIED|INCONCLUSIVE <journey> -- <what was seen | needs: ...>\": '$(cell "${wl:0:80}")'"; break
    fi
  done < "$dir/walk"
  [ -n "$review_bad" ] || [ "$wn" -gt 0 ] || [ "$won" -gt 0 ] || review_bad="walk: .ant/work/$name/walk names no journey -- remove it, or say how each journey came out"
  [ -z "$review_bad" ] || echo "  ✗ $review_bad"
  [ -n "$review_bad" ] || printf '%b' "$walk_rows" | sed -E 's/^\| walk \| [1-4] \| walk \| /  - walk: /; s/ \| \| \| \|$//'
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
fi
# S-evidence-032 / S-evidence-033: under ui_paths= a changed UI file is walked
# (a VERIFIED line citing the ui-walk directory that shows it) or recorded as
# not walked (NOT VERIFIED / INCONCLUSIVE: debt). A cited walk is checked
# against its directory whatever ui_paths= says.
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
ui_files=""
if [ -z "$review_bad" ] && [ -n "$(conf ui_paths)" ] && [ -n "$base" ]; then
  # shellcheck disable=SC2046  # the globs are space separated, and must not expand here
  ui_re="$(set -f; ui_glob_ere $(conf ui_paths))"
  ui_files="$({ git -c core.quotePath=false diff --name-only "$base" -- 2>/dev/null
    git -c core.quotePath=false ls-files --others --exclude-standard; } | sort -u | grep -E -- "$ui_re")"
fi
if [ -z "$review_bad" ] && [ -f "$dir/walk" ]; then
  while IFS= read -r wl || [ -n "$wl" ]; do
    wl="$(trim "${wl%$'\r'}")"
    [[ "$wl" =~ ^VERIFIED\ (.+[^[:space:]])\ --\ (.*)$ ]] || continue
    wj="$(trim "${BASH_REMATCH[1]}")"
    cited="$(grep -oE "\.ant/work/$name/ui/[A-Za-z0-9][A-Za-z0-9._-]*/" <<<"${BASH_REMATCH[2]}" | head -1)"
    if [ -z "$cited" ]; then
      [ -z "$ui_files" ] || { review_bad="UI unverified: VERIFIED $(cell "${wj:0:80}") cites no walk -- under ui_paths= a VERIFIED journey names the directory scripts/ui-walk.sh wrote (.ant/work/$name/ui/<dir>/), or it is NOT VERIFIED with what it needs"; break; }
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
    [ -z "$why" ] || { review_bad="UI unverified: $(cell "${wj:0:80}"): $why"; break; }
  done < "$dir/walk"
fi
if [ -z "$review_bad" ] && [ -n "$ui_files" ] && [ "$wn" -eq 0 ]; then
  review_bad="UI unverified: $(grep -c . <<<"$ui_files") changed UI file(s) ($(cell "$(head -1 <<<"$ui_files" | cut -c1-120)")) under ui_paths= and no walk -- walk each journey (scripts/ui-walk.sh --change $name --journey <journey> --base-url <url> --role <role> -- <command>), or write \"NOT VERIFIED <journey> -- needs: <what it would take>\" in .ant/work/$name/walk"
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
  fi
fi
case "$review_bad" in "UI unverified: "*) echo "  ✗ $review_bad" ;; esac
if [ -n "$review_bad" ]; then
  rm -f "$dir/EVIDENCE.md"  # a report from an earlier run must not outlive this verdict
  today=""; [ "$(evidence_mode)" != commit ] || today="$(evidence_dir)/$(date -u +%Y-%m-%d)-$name.md"
  [ -z "$today" ] || rm -f "$today"  # nor today's copy
  for f in "$dir/EVIDENCE.md" ${today:+"$today"}; do [ ! -e "$f" ] || echo "  ✗ the earlier $f could not be removed -- remove it by hand"; done
  echo "ant evidence: FAILED ($review_bad; nothing ran)"; exit 1
fi

# The layers the conf names: the report must account for every one of them
# before it may say PASS.
expected="$(grep -cvE '^[[:space:]]*(#|$)' "$conf_file")"
# `|| [ -n ... ]`: a last line with no newline is still a layer.
while IFS='|' read -r l_name l_tier l_expect l_cmd || [ -n "$l_name" ]; do
  l_name="$(trim "$l_name")"
  case "$l_name" in ""|\#*) continue ;; esac
  recorded=$((recorded + 1))
  l_tier="$(trim "$l_tier")" l_expect="$(trim "$l_expect")" l_cmd="$(trim "$l_cmd")"
  # The format was checked by `ant gauntlet lint` above: one set of rules.
  required=""
  if [ "$l_name" = "$deps_layer" ]; then
    deps_seen=1
    [ -n "$changed_manifests" ] && required=" (required: dependency manifests changed)"
  fi
  if [ "${l_tier%-*}" -gt "$tier" ] && [ -z "$required" ]; then
    rows="$rows| $l_name | $l_tier | $l_expect | not required (tier $l_tier) | | | |\n"; continue
  fi
  # A range lo-hi: a higher tier's layer covers this one above hi.
  if [ "$l_tier" != "${l_tier#*-}" ] && [ "${l_tier#*-}" -lt "$tier" ] && [ -z "$required" ]; then
    rows="$rows| $l_name | $l_tier | $l_expect | not required (tiers $l_tier) | | | |\n"; continue
  fi
  if kr="$(skip_reason "$l_name")"; then
    if [ "${unskippable#* "$l_name" }" != "$unskippable" ]; then
      echo "  ✗ $l_name is unskippable (.ant/config unskippable=) -- run it; its skip line says: $kr"; bad=$((bad + 1))
      rows="$rows| $l_name | $l_tier | $l_expect | FAIL: unskippable, not run ($kr) | | | |\n"
    elif ! record_skip "$l_name" "$kr"; then
      echo "  ✗ $l_name: a layer not run names its kind -- n-a, unavailable or substituted -- and a reason"; bad=$((bad + 1))
      rows="$rows| $l_name | $l_tier | $l_expect | FAIL: not run without a kind and a reason | | | |\n"
    else
      echo "  - $l_name: $s_kind: $s_reason"; skipped=$((skipped + 1))
      rows="$rows| $l_name | $l_tier | $l_expect | $s_kind: $s_reason | | | |\n"
    fi
    continue
  fi
  # layer_pid is empty until the fork returns: a signal before that has no
  # group to stop, and must not stop a stale one.
  # Before the clock starts: the wait is no layer's time (S-evidence-042).
  heavy_take
  start=$SECONDS inflight="$l_name" layer_pid="" pre_bang="${!:-}"
  # No stdin: the loop reads the conf from it, and a layer that reads stdin
  # (make, a test runner, cat) would swallow every layer after it.
  # In the background, under set -m: its own process group, which on_signal
  # can stop whole, and a wait that a signal interrupts at once.
  set -m
  ( exec < /dev/null > "$logs/$l_name.log" 2>&1; gate_env_run bash -c "$l_cmd" ) & layer_pid=$!
  set +m
  wait "$layer_pid"; rc=$?; layer_pid="" pre_bang="${!:-}"
  secs=$((SECONDS - start)); ran=$((ran + 1))
  result="pass"
  case "$l_expect" in
    pass) [ "$rc" -eq 0 ] || result="FAIL" ;;
    fail:*)
      want="${l_expect#fail:}"
      if [ "$rc" -eq 0 ]; then result="FAIL: the negative control passed -- it cannot see the defect"
      elif [ "$rc" -eq 126 ] || [ "$rc" -eq 127 ] || [ "$rc" -gt 128 ]; then
        result="FAIL: the control could not run (rc $rc) -- that is not a catch"
      elif ! grep -qE -- "$want" "$logs/$l_name.log"; then
        result="FAIL: the control failed for another reason (rc $rc; its log does not match /$want/)"
      fi ;;
  esac
  # S-evidence-031: a property layer says what it generated, reproducibly.
  if [ "$result" = pass ] && grep -qE '#[[:space:]]*property([[:space:]]|$)' <<< "$l_cmd"; then
    plines="$(grep -aE '^property: ' "$logs/$l_name.log")"
    PROP_LINE='^property: [^[:space:]]+ examples=[0-9]+( max_len=[0-9]+)? seed=[^[:space:]]+'
    if [ -z "$plines" ]; then
      result="FAIL: a property layer printed no 'property: <name> examples=<n> seed=<s>' line -- nothing says it generated anything"
    elif grep -qE '(^|[[:space:]])examples=0+([[:space:]]|$)' <<< "$plines"; then
      result="FAIL: a property ran examples=0 -- it checked nothing: $(cell "$(grep -m1 -E '(^|[[:space:]])examples=0+([[:space:]]|$)' <<< "$plines" | cut -c1-200)")"
    elif grep -vqE -- "$PROP_LINE" <<< "$plines"; then
      result="FAIL: a property line without examples= and seed= cannot be reproduced: $(cell "$(grep -m1 -vE -- "$PROP_LINE" <<< "$plines" | cut -c1-200)")"
    else
      while IFS= read -r pl; do prop_rows="$prop_rows- $l_name: $(cell "${pl#property: }")"$'\n'; done <<< "$plines"
    fi
  fi
  if [ "$result" = pass ]; then
    echo "  ✓ $l_name (rc=$rc, ${secs}s)$required"
  else
    bad=$((bad + 1))
    echo "  ✗ $l_name (rc=$rc, ${secs}s)$required -- ${result#FAIL: } -- ${logs#"$ROOT"/}/$l_name.log"
    tail -n 10 "$logs/$l_name.log" | sed 's/^/    /'
  fi
  rows="$rows| $l_name | $l_tier | $l_expect | $result | $rc | ${secs}s | ${logs#"$ROOT"/}/$l_name.log |\n"
  red_n=0 red=""
  if [ "$result" != pass ]; then red="$(red_lines "$logs/$l_name.log")"; red_n="${red%%$'\t'*}"; red="$(cell "${red#*$'\t'}")"; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$before" "$run_id" "$l_name" "${result%%:*}" "$rc" "$secs" "${red_n:-0}" "$red" >> "$runs_file"
  inflight=""
done < "$conf_file"
rows="$rows$rrows"
[ -z "$fm_row" ] || rows="$rows| failure model | $tier | failure-model.md | $fm_row | | | |\n"
rows="$rows$walk_rows$outcome_row"
after="$(source_tree)" || after="unreadable"
reruns="$(cell "$(reruns_of head)")" reruns_body="$(reruns_of body)"
[ -z "$reruns" ] || echo "  ! reruns: $reruns"

reasons=""
[ "$bad" -gt 0 ] && reasons="$bad layer(s) failed"
if [ -n "$changed_manifests" ] && [ "$deps_seen" -eq 0 ]; then
  echo "  ✗ dependency manifests changed ($changed_manifests) and there is no layer named $deps_layer -- add one (ant gauntlet suggest), or set deps_layer= in .ant/config"
  reasons="${reasons:+$reasons; }dependency manifests changed ($changed_manifests) and no layer named $deps_layer"
fi
if [ "$recorded" -ne "$expected" ]; then
  echo "  ✗ the report accounts for $recorded of the $expected layers in .ant/gauntlet.conf"
  reasons="${reasons:+$reasons; }$recorded of $expected layers accounted for"
fi
if [ "$unmapped" -gt 0 ]; then
  echo "  ✗ $unmapped added or changed scenario(s) no test names -- tag the test with the id"
  reasons="${reasons:+$reasons; }$unmapped scenario(s) UNMAPPED"
fi
[ "$ran" -eq 0 ] && reasons="${reasons:+$reasons; }nothing ran at tier $tier"
if [ "$before" != "$after" ]; then
  echo "  ✗ the source changed during the run ($before -> $after): its numbers describe no single state"
  reasons="${reasons:+$reasons; }source changed during the run"
fi

report="" 
if [ "$(evidence_mode)" = commit ]; then report="$(evidence_dir)/$(date -u +%Y-%m-%d)-$name.md"; fi
{
  echo "# EVIDENCE: $name"
  echo
  echo "- run: $(date -u +%Y-%m-%dT%H:%M:%SZ), tier $tier, \`ant evidence $name --tier $tier\`"
  echo "- source tree $before (HEAD $(git rev-parse -q --verify HEAD || echo none))"
  echo "- gauntlet $(gauntlet_hash) (.ant/gauntlet.conf)"
  echo "- ant: $ant_id"
  echo "- heavy slot: $(slot_line)"
  echo "- $approval"
  [ -z "$base" ] || echo "- base: $base ($base_how; $base_scope)"
  [ -z "$env_pass" ] || echo "- gate env passed: $env_pass (ANT_GATE_ENV_PASS)"
  echo "- scenarios: ${scen_lines:-none}"
  [ "$floor" -eq 0 ] || echo "- tier floor: $floor by $floor_file"
  [ -z "$tier_override" ] || echo "- tier override: $tier_override"
  [ -z "$bud_override" ] || echo "- budget override: $bud_override"
  [ -z "$bud_stop" ] || echo "- budget stop: $bud_stop"
  [ -z "$bud_raise" ] || echo "- budget raise: $bud_raise"
  [ -z "$report" ] || echo "- report: $report"
  [ -z "$review_usage" ] || echo "- review usage: $review_usage"
  [ -z "$reruns" ] || echo "- reruns: $reruns"
  if [ -z "$base" ]; then
    echo "- dependency manifests: not checked (no commit to compare with)"
  elif [ -z "$changed_manifests" ]; then
    echo "- dependency manifests: unchanged since ${base:0:12}"
  else
    echo "- dependency manifests changed since ${base:0:12}, audited by \`$deps_layer\`:"
    for f in $changed_manifests; do
      if git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
        echo "  - $f: $(git diff --shortstat "$base" -- "$f" | sed 's/^ *//')"
      else
        echo "  - $f: new, untracked"
      fi
    done
  fi
  echo
  echo "| layer | tier | expect | result | rc | time | log |"
  echo "|---|---|---|---|---|---|---|"
  printf '%b' "$rows"
  echo
  if [ -n "$prop_rows" ]; then
    echo "## Property runs"
    echo
    printf '%s' "$prop_rows"
    echo
  fi
  echo "## Spec -> test"
  echo
  if [ -z "$map_rows" ]; then echo "No scenario was added or changed since ${base:0:12}."
  else
    echo "| scenario | title | tests | status |"
    echo "|---|---|---|---|"
    printf '%b' "$map_rows"
  fi
  echo
  if [ -n "$reruns_body" ]; then
    echo "## Earlier runs on this source tree"
    echo
    echo "Red lines from the layers' logs; they stay in this report and never reach the commit trailer."
    while IFS= read -r l; do [ -z "$l" ] || echo "- $(cell "$l")"; done <<<"$reruns_body"
    echo
  fi
  echo "## Layers not run"
  echo
  echo "### N-A"; printf '%b' "${na:-none\n}"
  echo "### UNAVAILABLE"; printf '%b' "${unavail:-none\n}"
  echo "### SUBSTITUTED"; printf '%b' "${subst:-none\n}"
  echo
  # Quoted: no line of it can read as a heading, a row or the verdict.
  if [ -n "$review_text" ]; then
    echo "## Review"
    echo
    sed 's/^/> /' <<<"$review_text"
    echo
  fi
  if [ -n "$fm_row" ]; then
    echo "## Failure model"
    echo
    sed 's/^/> /' <<<"$fm_text"
    echo
  fi
  echo "## Honest notes"
  echo
  if [ -s "$dir/notes.md" ]; then cat "$dir/notes.md"; else echo "none written (.ant/work/$name/notes.md)"; fi
  echo
  if [ -z "$reasons" ]; then echo "verdict: PASS ($ran run, $skipped not run${tier_override:+, tier override $tier<$floor})"
  else echo "verdict: FAILED ($reasons)"; fi
} > "$dir/EVIDENCE.md"
# The committed copy leaves out the red lines (S-evidence-024): log text can
# carry a secret, and that section is for this machine only.
if [ -n "$report" ]; then
  mkdir -p "$(dirname "$report")"
  awk -v w=".ant/work/$name/EVIDENCE.md" '/^## Earlier runs on this source tree$/ {
      print; print ""; print "Left out of this copy: the red lines stay in " w "."; print ""; skip = 1; next }
    /^## / { skip = 0 } !skip' "$dir/EVIDENCE.md" > "$report"
fi

echo "  report: $dir/EVIDENCE.md${report:+ (and $report)}"
# S-review-budget-007: what waits for the operator, before the verdict line.
if review_pending_any && have python3; then review_budget_py reminder; fi
if [ -z "$reasons" ]; then echo "ant evidence: PASS ($ran run, $skipped not run${tier_override:+, tier override $tier<$floor})"
else echo "ant evidence: FAILED ($reasons)"; exit 1; fi
