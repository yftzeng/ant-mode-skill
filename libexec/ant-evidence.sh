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
# Waiters queue by plan rank, then arrival (S-evidence-044/045): a ticket each
# in <slot dir>/queue, and only the best live one tries the lock. The rank:
# --rank <n|plan>, else .ant/work/<name>/plan, else last.
# --hold-to-land (S-evidence-052..055): a pass keeps the slot as a land hold
# until ant slot release <name> (the land script, on every way out) or its
# deadline, land_hold_minutes= at HEAD (default 30); the holder's own rerun
# takes it over at once. Off by default.
#
# Dependency manifests are diffed against the same base. When one changed, the
# layer named by `deps_layer=` in .ant/config (default deps) runs whatever its
# tier, or is skipped with a reason.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=./ant-records.sh
. "$(dirname "${BASH_SOURCE[0]}")/ant-records.sh"
# shellcheck source=./heavy-slot.sh
. "$(dirname "${BASH_SOURCE[0]}")/heavy-slot.sh"

name="${1:-}"
[[ "$name" =~ $NAME_ERE ]] || { echo "ant evidence: '$name' is not a plain name" >&2; exit 2; }
tier="" because="" because_set=0 no_wait=0 rank_arg="" rank_set=0 batch_member=0 batch_arg="" batch_set=0 hold_to_land=0
shift
while [ $# -gt 0 ]; do
  case "$1" in
    --tier) tier="${2:-}"; shift 2 || shift ;;
    --because) because="${2-}"; because_set=1; shift 2 || shift ;;
    --no-wait) no_wait=1; shift ;;
    --hold-to-land) hold_to_land=1; shift ;;
    --rank) rank_arg="${2-}"; rank_set=1; shift 2 || shift ;;
    --batch-member) batch_member=1; shift ;;
    --batch) batch_arg="${2-}"; batch_set=1; shift 2 || shift ;;
    *) echo "ant evidence: unknown argument '$1' -- ant evidence <name> --tier N [--because \"<why>\"] [--no-wait] [--rank <n|plan>] [--hold-to-land] [--batch-member | --batch <member dir>[,...]]" >&2; exit 2 ;;
  esac
done
[ "$batch_member" = 0 ] || [ "$batch_set" = 0 ] || { echo "ant evidence: --batch-member and --batch are two ends of one batch -- give one" >&2; exit 2; }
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
    { $0 = substr($0, 1, 4096)
      gsub(esc "\\][^" bel esc "]*(" bel "|" esc "\\\\)?", "")
      gsub(esc "\\[[0-9;?]*[A-Za-z]", "")
      gsub(/[\t\r\v\f]/, " "); sub(/^ +/, ""); i = length($0); while (i > 0 && substr($0, i, 1) == " ") i--; $0 = substr($0, 1, i) }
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
unskippable="$(unskippable_names)"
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
# A batch top refuses a failed write (S-evidence-047); any other run goes on.
idx_rc=0; bash "$ANT_HOME/libexec/ant-spec.sh" index >/dev/null 2>&1 || idx_rc=$?
before="$(source_tree)" || { echo "ant evidence: FAILED (cannot read the source state)"; exit 1; }
rows="" ran=0 skipped=0 bad=0 recorded=0 b_wait=0 na="" unavail="" subst="" prop_rows=""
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
  # A land hold written just before the signal goes too: an interrupt keeps
  # nothing (S-evidence-052); the EXIT trap removes it as the run's own.
  [ "${slot_held:-0}" != 1 ] || slot_mine=1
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
slot_state=pending slot_mine=0 slot_held=0 slot_guard=0 slot_wait=0 slot_for="" slot_over=""
slot_dir="" slot_lock="" slot_self_start="" slot_desc="" slot_who="" stale_from=""
# Set by heavy-slot.sh, declared here for shellcheck.
o_pid="" o_start="" o_repo="" o_repo_id="" o_change="" o_raw="" o_hold="" hold_why=""
q_dir="" q_mine="" q_next="" my_arrival="" my_rank=last my_rank_src="none declared"
heavy_committed="$(git show HEAD:.ant/config 2>/dev/null | sed -n 's/^heavy_slot=//p' | head -1 | sed 's/[[:space:]]*$//')"
if [ "$heavy_committed" = off ]; then slot_state=off
else
  [ "$(conf heavy_slot | sed 's/[[:space:]]*$//')" != off ] ||
    echo "  ! heavy_slot=off in the working .ant/config is not committed -- the committed value counts: the slot is taken"
  case "$heavy_committed" in ""|on) ;; *) echo "  ! heavy_slot=$(cell "${heavy_committed:0:40}") at HEAD is neither on nor off: the slot is taken" ;; esac
fi
# S-evidence-052: land_hold_minutes= from HEAD's .ant/config, as heavy_slot=.
land_min=30
if [ "$hold_to_land" = 1 ]; then
  land_committed="$(git show HEAD:.ant/config 2>/dev/null | sed -n 's/^land_hold_minutes=//p' | head -1 | sed 's/[[:space:]]*$//')"
  if [[ "$land_committed" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$land_committed" -le "$LAND_HOLD_MAX_MIN" ]; then land_min="$land_committed"
  elif [ -n "$land_committed" ]; then echo "  ! land_hold_minutes=$(cell "${land_committed:0:40}") at HEAD is not a whole number 1-$LAND_HOLD_MAX_MIN -- the default, 30"; fi
fi
slot_write() {
  local t="$slot_lock/owner.$$"
  printf 'pid=%s\nstart=%s\nsince=%s\nrepo=%s\nchange=%s\n' "$$" "$slot_self_start" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${ROOT//$'\n'/ }" "$name" > "$t" &&
    mv -f "$t" "$slot_lock/owner"
}
# The owner just read is a land hold of this run's own change, from this
# repository: its identity, the git common directory, so a rerun from another
# worktree of it counts too (S-evidence-053; ant slot release compares the same).
my_repo_id="$(repo_id_here)"
slot_own_hold() { [ "$o_hold" = land ] && [ "$o_change" = "$name" ] && [ -n "$my_repo_id" ] && [ "$o_repo_id" = "$my_repo_id" ]; }
# S-evidence-052: a pass of a land-bound run keeps the lock it owns as a land
# hold, its owner file rewritten whole; the EXIT trap then leaves it.
slot_hold() {
  local now dl t until_
  [ "$slot_mine" = 1 ] && slot_read && [ "$o_pid" = "$$" ] && [ "$o_start" = "$slot_self_start" ] || return 1
  now="$(date +%s)"; dl=$((now + land_min * 60))
  until_="$(date -u -d "@$dl" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$dl" +%Y-%m-%dT%H:%M:%SZ)"
  t="$slot_lock/owner.$$"
  printf 'hold=land\npid=%s\nstart=%s\nsince=%s\nrepo=%s\nrepo_id=%s\nchange=%s\nheld=%s\ndeadline=%s\nuntil=%s\nbatch=%s\n' "$$" "$slot_self_start" \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${ROOT//$'\n'/ }" "$my_repo_id" "$name" "$now" "$dl" "$until_" "${b_names[*]+${b_names[*]}}" > "$t" &&
    mv -f "$t" "$slot_lock/owner" || return 1
  slot_held=1 slot_mine=0
  # Test seam (test/land-hold.test.sh), ANT_HEAVY_TEST_STALL=hold: hold here,
  # the hold written, until $slot_dir/stall exists (30 s at most) -- the
  # window in which an interrupt must still give the slot back.
  if [ "${ANT_HEAVY_TEST_STALL:-}" = hold ]; then
    echo "  ! ANT_HEAVY_TEST_STALL=hold: holding after the hold is written (a test seam)"
    : > "$slot_dir/stall.held"; local n=0
    while [ ! -e "$slot_dir/stall" ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
  fi
  echo "  - the heavy slot is kept as a land hold of $name until $until_: ant slot release $name when the land ends"
}
# One try: 0 taken, 1 busy (slot_desc, slot_who say by whom), 3 try again now.
slot_try() {
  local rc why had=0 took=0 before
  if mkdir "$slot_lock" 2>/dev/null; then slot_mine=1; slot_write; return 0; fi
  if slot_read; then
    had=1 slot_desc="$(slot_holder)"
    if [ "$o_hold" = land ]; then
      # S-evidence-053/055: a land hold is judged by its deadline, never its
      # pid; the holding change's own rerun takes it over at once.
      slot_who="$o_change in $o_repo (land hold)"
      if slot_own_hold; then why="its own land hold"
      elif hold_live; then return 1
      else why="$hold_why"; fi
    else
      slot_who="$o_change in $o_repo (pid $o_pid)"
      slot_alive "$o_pid" "$o_start"; rc=$?
      case "$rc" in 0) return 1 ;; 1) why="pid $o_pid is gone" ;; *) why="pid $o_pid is another process now" ;; esac
      [ -n "$o_pid" ] || why="no readable pid"
    fi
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
# S-evidence-044: the rank, first found: --rank, else the first line of
# .ant/work/<name>/plan; a number 1-9999, or a plan name looked up in this
# repository's ant backlog show --plans. Anything else is last.
rank_resolve() {
  local v="" src="" r=""
  if [ "$rank_set" = 1 ]; then v="$rank_arg" src="--rank"
  elif [ -L "$dir/plan" ]; then
    my_rank_src=".ant/work/$name/plan"
    echo "  ! .ant/work/$name/plan is a link: not read -- the default rank, last"; return 0
  elif [ -f "$dir/plan" ]; then
    # A plan file the repository brings is its content, not this run's
    # declaration (review r2/r3 opus lens): read only when no part of the
    # path is a link and git tracks nothing under .ant/work in any case.
    # Closed on any doubt: a git error reads as tracked.
    local tracked
    if [ -L "$ROOT/.ant" ] || [ -L "$ROOT/.ant/work" ] || [ -L "$dir" ] ||
       ! tracked="$(git ls-files -- ':(icase).ant/work' 2>/dev/null)" || [ -n "$tracked" ]; then
      my_rank_src=".ant/work/$name/plan"
      echo "  ! .ant/work/$name/plan is not read: .ant/work is a link or holds files git tracks (repository content, not a declaration) -- the default rank, last"; return 0
    fi
    v="$(head -c 200 "$dir/plan" 2>/dev/null | head -n 1)"; v="${v//[[:space:]]/}"; src=".ant/work/$name/plan"
  else return 0; fi
  my_rank_src="$src"
  if [[ "$v" =~ ^[1-9][0-9]{0,3}$ ]]; then my_rank="$v"; return 0; fi
  # All digits is a number out of range, never a plan name.
  if [[ "$v" =~ $NAME_ERE ]] && [[ ! "$v" =~ ^[0-9]+$ ]] && [ "${#v}" -le 80 ]; then
    my_rank_src="plan $v"
    # Only a trusted repository's backlog ranks a run (review r1 opus lens L3);
    # -I: no json.py from the repository's directory is imported (lens M1).
    if ! repo_trusted; then echo "  ! plan '$v' is not looked up: this repository is not trusted -- the default rank, last"; return 0; fi
    r="$("$ANT_HOME/bin/ant" backlog show --plans 2>/dev/null </dev/null | sed -n 's/^PLAN //p' | python3 -I -c '
import json, sys
for l in sys.stdin:
    try: d = json.loads(l)
    except ValueError: continue
    if isinstance(d, dict) and d.get("name") == sys.argv[1] and type(d.get("rank")) is int:
        print(d["rank"]); break' "$v" 2>/dev/null)"
    if [[ "$r" =~ ^[1-9][0-9]{0,3}$ ]]; then my_rank="$r"
    else echo "  ! plan '$v' is not in ant backlog show --plans here -- the default rank, last"; fi
    return 0
  fi
  echo "  ! $src: rank '$(cell "${v:0:40}")' is neither a whole number 1-9999 nor a plan name -- the default rank, last"
}
rank_key() { if [ "$1" = last ]; then echo 10000; else echo "$1"; fi; }
# A ticket, read whole and bounded: 1 when it does not parse (S-evidence-045).
t_rank="" t_arrival="" t_pid="" t_start="" t_repo="" t_change=""
q_read() {  # <file>
  local k v raw base="${1##*/t.}"
  t_rank="" t_arrival="" t_pid="" t_start="" t_repo="" t_change=""
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  raw="$(head -c 4096 "$1" 2>/dev/null)" || return 1
  while IFS='=' read -r k v; do
    case "$k" in
      rank) [[ "$v" =~ ^([1-9][0-9]{0,3}|last)$ ]] && t_rank="$v" ;; arrival) [[ "$v" =~ ^(0|[1-9][0-9]{0,11})$ ]] && t_arrival="$v" ;;
      pid) [[ "$v" =~ ^[1-9][0-9]{0,9}$ ]] && t_pid="$v" ;; start) [[ "$v" =~ ^(0|[1-9][0-9]{0,19}|-)$ ]] && t_start="$v" ;;
      repo) t_repo="$(cell "${v:0:300}")" ;; change) t_change="$(cell "${v:0:80}")" ;;
    esac
  done <<<"$raw"
  [ -n "$t_rank" ] && [ -n "$t_arrival" ] && [ -n "$t_start" ] && [ -n "$t_pid" ] && [ "$t_pid" = "$base" ]
}
q_write() {
  local t="$q_dir/.t.$$"
  printf 'rank=%s\narrival=%s\npid=%s\nstart=%s\nrepo=%s\nchange=%s\n' "$my_rank" "$my_arrival" "$$" "$slot_self_start" "${ROOT//$'\n'/ }" "$name" > "$t" &&
    mv -f "$t" "$q_mine"
}
# Every poll: the ticket is refreshed, or written again (with its first
# arrival) when another run removed it as stale.
q_touch() {
  if q_read "$q_mine" && [ "$t_start" = "$slot_self_start" ] && [ "$t_arrival" = "$my_arrival" ]; then touch "$q_mine" 2>/dev/null || q_write
  else q_write; fi
}
# 0 when a live ticket is better than this run's (q_next says whose).
# Dead and unrefreshed tickets go; ones that do not parse are skipped.
q_best() {
  local f mk bk="" ba="" bp="" k
  q_next=""; mk="$(rank_key "$my_rank")"
  for f in "$q_dir"/t.*; do
    [ "$f" != "$q_mine" ] && [ -e "$f" ] || continue
    q_read "$f" || continue
    if [ -n "$(find "$f" -maxdepth 0 -mmin +1 2>/dev/null)" ] || ! slot_alive "$t_pid" "$t_start"; then rm -f "$f"; continue; fi
    k="$(rank_key "$t_rank")"
    # Better than this run: a lower rank, then an earlier arrival, then a lower pid.
    { [ "$k" -lt "$mk" ] || { [ "$k" -eq "$mk" ] && { [ "$t_arrival" -lt "$my_arrival" ] || { [ "$t_arrival" -eq "$my_arrival" ] && [ "$t_pid" -lt "$$" ]; }; }; }; } || continue
    if [ -z "$bk" ] || [ "$k" -lt "$bk" ] || { [ "$k" -eq "$bk" ] && { [ "$t_arrival" -lt "$ba" ] || { [ "$t_arrival" -eq "$ba" ] && [ "$t_pid" -lt "$bp" ]; }; }; }; then
      bk="$k" ba="$t_arrival" bp="$t_pid" q_next="$t_change in $t_repo (rank $t_rank, pid $t_pid)"
    fi
  done
  [ -n "$bk" ]
}
heavy_release() {
  [ -z "$q_mine" ] || rm -f "$q_mine" "$q_dir/.t.$$" 2>/dev/null
  [ "$slot_guard" != 1 ] || rmdir "$slot_dir/takeover" 2>/dev/null
  [ "$slot_mine" = 1 ] || return 0
  # Only our own: the owner file names this process, or none was written yet.
  if slot_read; then [ "$o_pid" = "$$" ] && [ "$o_start" = "$slot_self_start" ] || return 0; fi
  rm -rf "$slot_lock"; slot_mine=0
}
heavy_take() {
  local t0=$SECONDS waited=0 r d
  [ "$slot_state" = pending ] || return 0
  # A run started from a layer of a holder looks in the holder's directory
  # (its ANT_HEAVY_HELD): the layer's environment has no XDG_RUNTIME_DIR, so
  # the default would name another one (review r2 opus L1).
  slot_dir_find || { echo "ant evidence: FAILED (the heavy slot's directory is not an absolute path; nothing ran)"; exit 1; }
  [ -L "$slot_dir" ] || [ -e "$slot_dir" ] || { mkdir -p "$(dirname "$slot_dir")" 2>/dev/null; mkdir -m 700 "$slot_dir" 2>/dev/null; }
  slot_dir_ok "$slot_dir" "chmod go-w it, remove it, or set ANT_HEAVY_DIR to a directory of your own" ||
    { echo "ant evidence: FAILED (the heavy slot's directory is not usable; nothing ran)"; exit 1; }
  slot_self_start="$(proc_start "$$")"
  # A run started from a layer of the holder: its ANT_HEAVY_HELD names the
  # lock and its live owner exactly. Waiting would wait on itself.
  if [ -n "${ANT_HEAVY_HELD:-}" ] && slot_read && [ "$ANT_HEAVY_HELD" = "$slot_lock $o_pid $o_start" ] && slot_alive "$o_pid" "$o_start"; then
    slot_state=nested; return 0
  fi
  q_dir="$slot_dir/queue"
  [ -L "$q_dir" ] || [ -e "$q_dir" ] || mkdir -m 700 "$q_dir" 2>/dev/null
  if [ -L "$q_dir" ] || [ ! -d "$q_dir" ] || [ ! -O "$q_dir" ] || [ -n "$(find "$q_dir" -maxdepth 0 \( -perm -020 -o -perm -002 \) 2>/dev/null)" ]; then
    echo "  ✗ $(cell "${q_dir:0:200}") is a link or not a directory of this user's (or others can write in it) -- chmod go-w it, or remove it"
    echo "ant evidence: FAILED (the heavy slot's queue is not usable; nothing ran)"; exit 1
  fi
  rank_resolve
  trap heavy_release EXIT
  q_mine="$q_dir/t.$$" my_arrival="$(date +%s)"; q_write
  while :; do
    q_touch
    # Behind a better live ticket: no try at the lock (r 2) -- unless the lock
    # is this change's own land hold, which the queue may be waiting on.
    if [ -d "$slot_lock" ] && slot_read && slot_own_hold; then slot_try; r=$?
    elif q_best; then r=2; else slot_try; r=$?; fi
    [ "$r" -ne 0 ] || break
    if [ "$r" -eq 3 ]; then sleep 0.2; continue; fi
    if [ "$r" -eq 2 ]; then
      # Named by the holder while there is one, else by the waiter next in line.
      if [ -d "$slot_lock" ] && slot_read && [ -n "$o_pid" ]; then
        slot_who="$o_change in $o_repo (pid $o_pid)" slot_desc="held by $(slot_holder)"
        [ "$o_hold" != land ] || slot_who="$o_change in $o_repo (land hold)"
      else slot_who="$q_next" slot_desc="next for $q_next"; fi
    else slot_desc="held by $slot_desc"; fi
    if [ "$no_wait" = 1 ]; then echo "ant evidence: BUSY (the heavy slot is $slot_desc; --no-wait)"; exit 75; fi
    # One line when the wait starts, none per poll.
    if [ "$waited" = 0 ]; then
      case "$slot_desc" in
        "next for "*) echo "ant evidence: waiting for the heavy slot: next is $q_next" ;;
        *" until its land (since "*) d="${slot_desc#held by }"; echo "ant evidence: waiting for the heavy slot: ${d%% until its land (since *} holds it until its land${d##* until its land}" ;;
        *) echo "ant evidence: waiting for the heavy slot $slot_desc" ;;
      esac
      waited=1 slot_for="$slot_who"
    fi
    sleep 1
  done
  rm -f "$q_mine"; q_mine=""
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
  local rk=""
  case "$slot_state" in at-once|waited|over) rk="; rank $my_rank ($my_rank_src)" ;; esac
  printf '%s%s%s\n' "$(slot_line_state)" "$rk" "$where"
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

# S-evidence-046: a hash of the change's records -- every file a run's checks
# read from .ant/work/<name>, the UI walks found whole (no word splitting).
batch_digest() {  # <change dir>
  local f
  { for f in base approval outcome walk review.md failure-model.md notes.md review-pending.md skip plan; do printf '%s\0' "$f"; done
    (cd "$1" && find -L ui -mindepth 2 -maxdepth 2 -name walk.md -print0 2>/dev/null | LC_ALL=C sort -z)
  } | while IFS= read -r -d '' f; do
    [ -e "$1/$f" ] || [ -L "$1/$f" ] || continue
    printf '%s\0' "$f"
    # A FIFO or a device would hang the read: only a regular file is read.
    if [ -f "$1/$f" ]; then cat "$1/$f" 2>/dev/null || printf 'unreadable'; else printf 'not a file'; fi
    printf '\0'
  done | git hash-object --stdin
}
# A member's records as its checks begin: an edit while it runs is not checked.
b_dig0=""; [ "$batch_member" = 0 ] || b_dig0="$(batch_digest "$dir")"
# S-evidence-022 / S-review-setup-023: the records are checked before any layer
# runs, by the checks ant review lint runs too (libexec/ant-records.sh).
record_checks first
if [ -n "$review_bad" ]; then
  rm -f "$dir/EVIDENCE.md"  # a report from an earlier run must not outlive this verdict
  today=""; [ "$(evidence_mode)" != commit ] || today="$(evidence_dir)/$(date -u +%Y-%m-%d)-$name.md"
  [ -z "$today" ] || rm -f "$today"  # nor today's copy
  for f in "$dir/EVIDENCE.md" ${today:+"$today"}; do [ ! -e "$f" ] || echo "  ✗ the earlier $f could not be removed -- remove it by hand"; done
  echo "  run: ant review lint $name --tier $tier to see all record errors"
  echo "ant evidence: FAILED ($review_bad; nothing ran)"; exit 1
fi

# S-evidence-046..049: a batch. A member runs every check but the layers and
# ends BATCH-READY; the top names its members, checked here before any layer
# runs, runs the layers once on its own tree (the stack), and only a pass
# turns each member's report into a PASS that names both trees.
# S-evidence-050/051: a red layer of a batch top -> one hint naming the change
# (a member, or the top) whose changed paths its red lines name. Inputs: each
# change's paths over its stack range from git (P), this layer's rows of the
# top's and members' runs.tsv (R: a line red then green on one tree is
# flaky), the layer's log (L). Only git's paths and counts are printed.
batch_blame() {  # <layer>
  local l="$1" i k rfs=()
  [ ! -f "$runs_file" ] || [ -L "$runs_file" ] || rfs+=("$runs_file")
  for i in "${!b_dirs[@]}"; do [ ! -f "${b_dirs[$i]}/runs.tsv" ] || [ -L "${b_dirs[$i]}/runs.tsv" ] || rfs+=("${b_dirs[$i]}/runs.tsv"); done
  LC_ALL=C awk -F'\t' -v layer="$l" -v me="$run_id" -v esc="$(printf '\033')" -v bel="$(printf '\007')" "$AWK_CUT"'
  function norm(s) { gsub(/[^A-Za-z_.\/-]/, "", s); return s }
  function words(s, out,   n, j, w, a) {
    n = split(s, a, /[^A-Za-z0-9_.\/-]+/)
    for (j = 1; j <= n; j++) { w = a[j]; sub(/^(\.\/)+/, "", w); sub(/\.+$/, "", w)
      if (length(w) >= 3 && w ~ /[.\/]/) out[w] = 1 }
  }
  function name_of(w,   k, s, j) {  # hits[k] = the path of change k that w names
    for (k = 1; k <= nk; k++) {
      if ((w, k) in suf) { if (!(k in hits)) { hits[k] = suf[w, k]; nh++ }; continue }
      if (substr(w, 1, 1) != "/") continue
      s = w
      while ((j = index(s, "/")) > 0) { s = substr(s, j + 1); if ((s, k) in full) { if (!(k in hits)) { hits[k] = full[s, k]; nh++ }; break } }
    }
  }
  mode == "P" {
    k = $1 + 0; if (k > nk) nk = k; nm[k] = $2; p = $3
    if (p == "" || substr(p, 1, 1) == "\"" || index(p, "|")) next
    if (!((p, k) in full)) full[p, k] = p
    s = p; if (!((s, k) in suf)) suf[s, k] = p
    while ((j = index(s, "/")) > 0) { s = substr(s, j + 1); if (!((s, k) in suf)) suf[s, k] = p }
    next
  }
  mode == "R" {
    if ($3 != layer || $2 == me) next
    if ($4 == "pass") green[$1] = 1
    else if ($4 == "FAIL" && $8 != "" && nf < 1000) { ft[++nf] = $1; fv[nf] = substr($8, 1, 2000) }
    next
  }
  mode == "L" {
    # Cut first (review r2, security lens M2): the space trim below retries
    # at every position of a long run of spaces.
    $0 = substr($0, 1, 4096)
    gsub(esc "\\][^" bel esc "]*(" bel "|" esc "\\\\)?", ""); gsub(esc "\\[[0-9;?]*[A-Za-z]", "")
    # The trailing spaces by a scan from the end (review r3): sub(/ +$/) tries
    # the pattern at every space of a run.
    gsub(/[\t\r\v\f]/, " "); sub(/^ +/, ""); i = length($0); while (i > 0 && substr($0, i, 1) == " ") i--; $0 = substr($0, 1, i)
    # Bounded (review r1, security lens M1): a red line is cut to 120
    # characters, a location to 512, and at most 1000 of each are read, so
    # a hostile log costs time linear in its size.
    if ($0 ~ /^(✗|FAIL|ERROR|not ok)/) { if (nr < 1000 && !dup[$0]++) red[++nr] = cut($0, 120); next }
    if (nl >= 1000) next
    $0 = substr($0, 1, 600)
    if (match($0, /^[A-Za-z0-9_.\/-]+\.[A-Za-z0-9]+:[0-9]+/) && RLENGTH <= 512) { w = substr($0, RSTART, RLENGTH); sub(/:[0-9]+$/, "", w); nl++; words(w, loc) }
    else if (match($0, /^File "[^"]+", line [0-9]+/) && RLENGTH <= 512) { w = substr($0, 7, RLENGTH - 6); sub(/", line [0-9]+$/, "", w); nl++; words(w, loc) }
  }
  END {
    for (j = 1; j <= nf; j++) if (ft[j] in green) {
      { nq = split(fv[j], parts, " · "); for (q = 1; q <= nq; q++) { parts[q] = substr(parts[q], 1, 512); v = norm(parts[q]); if (v != "") fl[v] = 1; words(parts[q], fw) } }
    }
    flaky = 0
    for (r = 1; r <= nr; r++) {
      split("", ws); words(red[r], ws); isf = (norm(red[r]) in fl)
      if (!isf) for (w in ws) if (w in fw) { isf = 1; break }
      if (isf) { flaky++; continue }
      for (w in ws) name_of(w)
    }
    how = ""
    if (!nh && !flaky) { for (w in loc) name_of(w); how = ", from a location line" }
    n = 0; for (k = 1; k <= nk; k++) if (k in hits) { n++; one = k; names = names (n > 1 ? ", " : "") nm[k]; paths = paths (n > 1 ? "; " : "") nm[k] ": " hits[k] }
    if (n == 1) print "likely " nm[one] " (" hits[one] ")" how
    else if (n > 1) print "likely one of " names " (" paths ")" how
    else if (flaky) print "flaky-or-unattributed (" flaky " red line(s) were red, then green, on one tree in an earlier run)"
    else print "unattributed (no red line names a path a change in the batch changed)"
  }' mode=P <(
    for i in "${!b_dirs[@]}"; do
      k=$((i + 1))
      git -c core.quotePath=false diff --no-renames --ignore-submodules=none --name-only "${b_froms[$i]}" "${b_trees[$i]}" -- 2>/dev/null | sed "s|^|$k	${b_names[$i]}	|"
    done
    git -c core.quotePath=false diff --no-renames --ignore-submodules=none --name-only "${last_commit}" HEAD -- 2>/dev/null | sed "s|^|$(( ${#b_dirs[@]} + 1 ))	$name	|"
  ) mode=R ${rfs[@]+"${rfs[@]}"} mode=L "$logs/$l.log"
}
# A feature spec that <to> changes from <from> only by appending lines to its
# Revisions (every other line as it was, the old Revisions lines the first of
# the new: append-only, as ant spec lint reads it). Read from the real blobs;
# a file missing on either side, not a plain text file (mode 100644, no NUL)
# on both, or outside the features directories of HEAD's config and of
# <from>'s (the top cannot widen them), is not. Unglobbed: features=* is literal.
revisions_appended() {  # <from> <to> <path>
  local s old new n
  [ "$(set -f; h="" b=""
    for d in $(features_dirs); do case "$3" in "${d%/}"/*.md) h=1 ;; esac; done
    for d in $(base_features_dirs "$1"); do case "$3" in "${d%/}"/*.md) b=1 ;; esac; done
    echo "$h$b")" = 11 ] || return 1
  for s in "$1" "$2"; do
    [ "$(git ls-tree "$s" -- "$3" 2>/dev/null | cut -c1-6)" = 100644 ] || return 1
    [ "$(git cat-file blob "$s:$3" 2>/dev/null | tr -cd '\000' | wc -c | tr -d ' ')" = 0 ] || return 1
  done
  old="$(git cat-file blob "$1:$3" 2>/dev/null)" && new="$(git cat-file blob "$2:$3" 2>/dev/null)" || return 1
  local rest='/^## / { r = ($0 ~ /^## Revisions/); print; next } !(r && /^- /)'
  [ "$(awk "$rest" <<<"$old")" = "$(awk "$rest" <<<"$new")" ] || return 1
  old="$(feature_revisions - <<<"$old")" new="$(feature_revisions - <<<"$new")"
  n="$(printf '%s' "$old" | grep -c '^')"
  [ "$(printf '%s\n' "$new" | head -n "$n")" = "$old" ]
}
# <path> is the spec index (batchidx, S-evidence-047): index= names exactly it
# in the working .ant/config and in <from>'s (the top cannot widen it), and it
# is a plain text file in <to> and HEAD. Derived from the feature files and
# test tags, it is not code; HEAD's copy is current because this run wrote
# the index before reading the tree and the top's tree is a commit's tree.
spec_index_at() {  # <from> <to> <path>
  local idx b t
  idx="$(index_path)"
  [ -n "$idx" ] && [ "$idx" = "$3" ] || return 1
  b="$(git show "$1:.ant/config" 2>/dev/null)" || return 1
  if grep -q '^index=' <<<"$b"; then b="$(sed -n 's/^index=//p' <<<"$b" | head -n 1)"; else b=specs/README.md; fi
  [ "$b" = "$3" ] || return 1
  for t in "$2" HEAD; do
    [ "$(git ls-tree "$t" -- "$3" 2>/dev/null | cut -c1-6)" = 100644 ] || return 1
    [ "$(git cat-file blob "$t:$3" 2>/dev/null | tr -cd '\000' | wc -c | tr -d ' ')" = 0 ] || return 1
  done
}
batch_fail() {  # <reason> -- nothing ran
  rm -f "$dir/EVIDENCE.md"
  echo "  ✗ $1"
  echo "ant evidence: FAILED (batch: $1; nothing ran)"; exit 1
}
b_dirs=() b_names=() b_trees=() b_digests=() b_evs=() b_tmps=() b_froms=() b_manifests="" red_layers=()
if [ "$batch_member" = 1 ] || [ "$batch_set" = 1 ]; then
  [ "$(evidence_mode)" != commit ] || batch_fail "evidence=commit and a batch do not go together: a member's committed report would be another worktree's file"
  head_tree="$(git rev-parse -q --verify 'HEAD^{tree}' || echo none)"
  if [ "$batch_member" = 1 ]; then
    [ "$before" = "$head_tree" ] || batch_fail "a batch member's tree is a commit's tree -- commit everything of $name first"
  else
    # spec_index_at exempts the members' copies of the index: HEAD's must be
    # the one this run wrote. (A git-ignored feature file still feeds it: known limit.)
    b_idx="$(index_path)"
    [ "$idx_rc" = 0 ] && { [ -z "$b_idx" ] || git diff --quiet HEAD -- ":(literal)$b_idx" 2>/dev/null; } \
      || batch_fail "the spec index is not the one the stacked specs produce (ant spec index failed, or rewrote it) -- run ant spec index and commit the index"
    [ "$before" = "$head_tree" ] || batch_fail "the batch top's tree is a commit's tree -- commit everything of $name first"
  fi
fi
if [ "$batch_set" = 1 ]; then
  case "$batch_arg" in *$'\n'*|*$'\r'*) batch_fail "a batch names 1 to 3 members, on one line" ;; esac
  IFS=',' read -r -a b_list <<<"$batch_arg"
  { [ "${#b_list[@]}" -ge 1 ] && [ "${#b_list[@]}" -le 3 ]; } || batch_fail "a batch names 1 to 3 members (--batch <member dir>[,<member dir>...], bottom of the stack first)"
  my_common="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)"
  # Newest first: a member's place is the newest commit below HEAD with its tree.
  hist_trees="$(git log --format=%T HEAD --)" hist_commits="$(git log --format=%H HEAD --)"
  last_pos="" last_commit=""
  for d in "${b_list[@]}"; do
    [ -n "$d" ] || batch_fail "a batch names 1 to 3 members, and one of them is empty"
    shown="$(cell "$d")"
    while [ "$d" != "${d%/}" ]; do d="${d%/}"; done
    [ ! -L "$d" ] || batch_fail "member $shown is a link -- name the change directory itself"
    { [ -d "$d" ] && [ -f "$d/base" ]; } || batch_fail "member $shown is not a change directory (.ant/work/<name> with a base file)"
    d="$(cd "$d" && pwd -P)"
    m="${d##*/}"
    { [[ "$m" =~ $NAME_ERE ]] && [ "${d%/.ant/work/*}/.ant/work/$m" = "$d" ]; } || batch_fail "member $shown is not a change directory (.ant/work/<name> with a base file)"
    wt="${d%/.ant/work/*}"
    their="$(cd "$wt" 2>/dev/null && t="$(git rev-parse --show-toplevel 2>/dev/null)" && [ "$(cd "$t" && pwd -P)" = "$wt" ] && cd "$(git rev-parse --git-common-dir)" && pwd -P)" || their=""
    [ -n "$their" ] && [ "$their" = "$my_common" ] || batch_fail "member $m ($shown) is not a worktree of this repository"
    [ "$m" != "$name" ] || batch_fail "member $m is the top: the top is not named twice"
    for o in ${b_names[@]+"${b_names[@]}"}; do [ "$o" != "$m" ] || batch_fail "member $m is named twice"; done
    ev="$d/EVIDENCE.md"
    { [ -f "$ev" ] && [ ! -L "$ev" ]; } || batch_fail "member $m has no report (ant evidence $m --tier N --batch-member in its worktree)"
    [[ "$(tail -n 1 "$ev")" == "verdict: BATCH-READY ("* ]] || batch_fail "member $m's report is not BATCH-READY (ant evidence $m --tier N --batch-member in its worktree)"
    m_tier="$(sed -n 's/^- run: .*, tier \([1234]\),.*/\1/p' "$ev" | head -n 1)"
    [ -n "$m_tier" ] && [ "$m_tier" -le "$tier" ] || batch_fail "member $m ran at tier ${m_tier:-?}, above the batch's tier $tier -- run the top at tier ${m_tier:-?}"
    [ "$(sed -n 's/^- gauntlet \([0-9a-f]*\) .*/\1/p' "$ev" | head -n 1)" = "$(gauntlet_hash)" ] || batch_fail "member $m ran under another gauntlet than this run's -- run it again"
    m_dig="$(sed -n 's/^- batch member digest \([0-9a-f]\{40,64\}\)$/\1/p' "$ev" | head -n 1)"
    [ -n "$m_dig" ] && [ "$m_dig" = "$(batch_digest "$d")" ] || batch_fail "member $m: its records changed since its run (approval, outcome, walk, review, failure model or notes) -- run it again"
    m_tree="$(sed -n 's/^- source tree \([0-9a-f]\{40,64\}\) .*/\1/p' "$ev" | head -n 1)"
    pos="$(grep -nxF -- "$m_tree" <<<"$hist_trees" | head -n 1 | cut -d: -f1)"
    [ -n "$m_tree" ] && [ -n "$pos" ] && [ "$pos" -gt 1 ] || batch_fail "member $m: its tree ${m_tree:0:12} is not the tree of a commit below HEAD -- stack it under $name, or run it again"
    [ -z "$last_pos" ] || [ "$pos" -lt "$last_pos" ] || batch_fail "member $m is out of stack order: name the members bottom first, each above the one before"
    # What the member changed -- from the member under it (the bottom one: from
    # its recorded base) to its own tree, every commit of it -- is in the top's
    # tree as the member left it: a later commit that undoes or edits it would
    # leave the member's code unseen by any layer. A diff that fails refuses.
    m_commit="$(sed -n "${pos}p" <<<"$hist_commits")"
    if [ -n "${last_commit:-}" ]; then m_from="$last_commit"
    else
      m_from="$(head -c 128 "$d/base" | tr -d '\n')"
      [[ "$m_from" =~ ^[0-9a-f]{7,64}$ ]] && git merge-base --is-ancestor "$m_from" "$m_commit" 2>/dev/null \
        || batch_fail "member $m: its recorded base is not below its commit -- start it from the stack's base"
    fi
    m_list="$(mktemp)"
    git diff --no-renames --ignore-submodules=none --name-only -z "$m_from" "$m_tree" -- > "$m_list" 2>/dev/null || { rm -f "$m_list"; batch_fail "member $m: what it changed cannot be read (git diff ${m_from:0:12} ${m_tree:0:12})"; }
    m_moved=""
    while IFS= read -r -d '' p; do
      git diff --quiet --ignore-submodules=none "$m_tree" HEAD -- ":(literal)$p" 2>/dev/null \
        || { revisions_appended "$m_from" "$m_tree" "$p" && revisions_appended "$m_tree" HEAD "$p"; } \
        || spec_index_at "$m_from" "$m_tree" "$p" \
        || { m_moved="$p"; break; }
    done < "$m_list"
    # Nothing between its from-point and its tree: a base recorded after its
    # code was committed, and its code would go unchecked here.
    [ -s "$m_list" ] || { rm -f "$m_list"; batch_fail "member $m changed nothing since ${m_from:0:12} (its base, or the member under it) -- a base recorded after its code leaves the code unchecked: start it with ant change new $m --base <the commit before its code>"; }
    rm -f "$m_list"
    [ -z "$m_moved" ] || batch_fail "member $m: $(cell "$m_moved") changed above it in the stack -- the layers would not run its code as it is; fold the edit into $m, or batch them apart"
    last_commit="$m_commit"
    last_pos="$pos"
    ! grep -q '^- dependency manifests changed since ' <<<"$(sed -n '1,/^## /p' "$ev")" || b_manifests="$b_manifests $m"
    b_dirs+=("$d") b_names+=("$m") b_trees+=("$m_tree") b_digests+=("$m_dig") b_evs+=("$(git hash-object -- "$ev")")
    b_froms+=("$m_from")
  done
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
    [ -z "$b_manifests" ] || required=" (required: dependency manifests changed in batch member(s)$b_manifests)"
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
      # shellcheck disable=SC2154  # set by record_checks / record_skip (ant-records.sh)
      echo "  - $l_name: $s_kind: $s_reason"; skipped=$((skipped + 1))
      rows="$rows| $l_name | $l_tier | $l_expect | $s_kind: $s_reason | | | |\n"
    fi
    continue
  fi
  # S-evidence-046: a member's layers run in the batch top's run.
  if [ "$batch_member" = 1 ]; then
    rows="$rows| $l_name | $l_tier | $l_expect | batch: runs in the batch top's run | | | |\n"; b_wait=$((b_wait + 1)); continue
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
  if [ "$result" != pass ]; then red="$(red_lines "$logs/$l_name.log")"; red_n="${red%%$'\t'*}"; red="$(cell "${red#*$'\t'}")"; red_layers+=("$l_name"); fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$before" "$run_id" "$l_name" "${result%%:*}" "$rc" "$secs" "${red_n:-0}" "$red" >> "$runs_file"
  inflight=""
done < "$conf_file"
# The conf's layers alone: what a passing batch gives its members (S-evidence-048).
layer_rows="$rows"
# shellcheck disable=SC2154  # set by record_checks / record_skip (ant-records.sh)
rows="$rows$rrows"
[ -z "$fm_row" ] || rows="$rows| failure model | $tier | failure-model.md | $fm_row | | | |\n"
# shellcheck disable=SC2154  # set by record_checks / record_skip (ant-records.sh)
rows="$rows$walk_rows$outcome_row"
after="$(source_tree)" || after="unreadable"
reruns="$(cell "$(reruns_of head)")" reruns_body="$(reruns_of body)"
[ -z "$reruns" ] || echo "  ! reruns: $reruns"
blame_rows=""
if [ "${#b_dirs[@]}" -gt 0 ] && [ "${#red_layers[@]}" -gt 0 ]; then
  for l in "${red_layers[@]}"; do
    h="$(cell "$(batch_blame "$l" | strip_unsafe)")"
    [ -n "$h" ] || h="unattributed (the attribution could not be read)"
    echo "  ! batch attribution: $l: $h"
    blame_rows="$blame_rows- $l: $h"$'\n'
  done
fi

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
[ "$ran" -eq 0 ] && [ "$batch_member" = 0 ] && reasons="${reasons:+$reasons; }nothing ran at tier $tier"
if [ "$before" != "$after" ]; then
  echo "  ✗ the source changed during the run ($before -> $after): its numbers describe no single state"
  reasons="${reasons:+$reasons; }source changed during the run"
fi

if [ "$batch_member" = 1 ] && [ "$(batch_digest "$dir")" != "$b_dig0" ]; then
  echo "  ✗ the records of $name changed during the run"
  reasons="${reasons:+$reasons; }records changed during the run"
fi
# S-evidence-048: a member edited while the layers ran is not what was checked.
if [ -z "$reasons" ]; then
  for i in "${!b_dirs[@]}"; do
    if [ "$(batch_digest "${b_dirs[$i]}")" != "${b_digests[$i]}" ] || [ -L "${b_dirs[$i]}/EVIDENCE.md" ] \
       || [ "$(git hash-object -- "${b_dirs[$i]}/EVIDENCE.md" 2>/dev/null)" != "${b_evs[$i]}" ]; then
      echo "  ✗ batch member ${b_names[$i]} changed during the run (its records or its report)"
      reasons="${reasons:+$reasons; }batch member ${b_names[$i]} changed during the run"
    fi
  done
fi
b_line="" b_all=""
if [ "${#b_dirs[@]}" -gt 0 ]; then
  b_all="$(printf '%s, ' "${b_names[@]}")$name"
  b_line="top of $(( ${#b_dirs[@]} + 1 )) ($b_all)"
fi
notrun_text="$(printf '### N-A\n'; printf '%b' "${na:-none\n}"; printf '### UNAVAILABLE\n'; printf '%b' "${unavail:-none\n}"; printf '### SUBSTITUTED\n'; printf '%b' "${subst:-none\n}")"
run_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# S-evidence-048: a passing top writes each member's new report beside the old
# one, from a copy whose hash is the one checked before the layers (a report
# rewritten meanwhile is never the one promoted), before its own report; any
# failure fails the top and leaves every member as it was.
if [ -z "$reasons" ] && [ "${#b_dirs[@]}" -gt 0 ]; then
  lr="$(mktemp)" nr="$(mktemp)"
  printf '%b' "$layer_rows" > "$lr"; printf '%s\n' "$notrun_text" > "$nr"
  for i in "${!b_dirs[@]}"; do
    d="${b_dirs[$i]}" k=$((i + 1)) tmp="" cp_=""
    if tmp="$(mktemp "$d/.EVIDENCE.md.XXXXXX")" && cp_="$(mktemp "$d/.EVIDENCE.md.XXXXXX")" \
       && [ ! -L "$d/EVIDENCE.md" ] && cat "$d/EVIDENCE.md" > "$cp_" \
       && [ "$(git hash-object -- "$cp_")" = "${b_evs[$i]}" ] && [ "$(batch_digest "$d")" = "${b_digests[$i]}" ] \
       && awk -v bl="- batch: member $k of $(( ${#b_dirs[@]} + 1 )) ($b_all) -- layers ran on tree $before in the run of $name at $run_at" \
        -v vl="verdict: PASS (batch $name: $ran run, $skipped not run)" -v lr="$lr" -v nr="$nr" '
      BEGIN { while ((getline l < lr) > 0) L[++nl] = l; while ((getline l < nr) > 0) N[++nn] = l }
      { line[NR] = $0 }
      END {
        for (j = 1; j <= NR; j++) {
          l = line[j]
          if (j == NR) { print vl; continue }
          if (!tbl && l ~ /^\| layer \| tier \|/) { tbl = 1; print l; continue }
          if (tbl == 1 && l ~ /^\|---/) { print l; tbl = 2; for (x = 1; x <= nl; x++) print L[x]; skip = nl; continue }
          if (tbl == 2 && skip > 0 && l ~ /^\| /) { skip--; continue }
          if (!nrd && l == "## Layers not run") { print l; print ""; for (x = 1; x <= nn; x++) print N[x]; drop = 1; nrd = 1; continue }
          if (drop && l ~ /^## /) drop = 0
          if (drop) { if (l == "" && line[j + 1] ~ /^## /) print ""; continue }
          if (!hs && l == "- heavy slot: not needed (no layer ran)") { hs = 1; print "- heavy slot: not needed here (the layers ran in the batch top'"'"'s run)"; continue }
          print l
          if (!src && l ~ /^- source tree /) { print bl; src = 1 }
        }
      }' "$cp_" > "$tmp" && chmod "$(printf '%o' $(( 0666 & ~$(umask) )))" "$tmp"; then
      rm -f "$cp_"; b_tmps+=("$tmp")
    else
      rm -f "$tmp" "$cp_"
      echo "  ✗ batch member ${b_names[$i]} changed during the run, or its report could not be written"
      reasons="${reasons:+$reasons; }batch member ${b_names[$i]} changed during the run, or its report could not be written"
      break
    fi
  done
  rm -f "$lr" "$nr"
  if [ -n "$reasons" ]; then for t in ${b_tmps[@]+"${b_tmps[@]}"}; do rm -f "$t"; done; b_tmps=(); fi
fi
report="" 
if [ "$(evidence_mode)" = commit ]; then report="$(evidence_dir)/$(date -u +%Y-%m-%d)-$name.md"; fi
{
  echo "# EVIDENCE: $name"
  echo
  echo "- run: $run_at, tier $tier, \`ant evidence $name --tier $tier\`"
  echo "- source tree $before (HEAD $(git rev-parse -q --verify HEAD || echo none))"
  echo "- gauntlet $(gauntlet_hash) (.ant/gauntlet.conf)"
  echo "- ant: $ant_id"
  echo "- heavy slot: $(slot_line)"
  echo "- $approval"
  [ -z "$base" ] || echo "- base: $base ($base_how; $base_scope)"
  [ -z "$env_pass" ] || echo "- gate env passed: $env_pass (ANT_GATE_ENV_PASS)"
  [ "$batch_member" = 0 ] || echo "- batch member digest $b_dig0"
  [ -z "$b_line" ] || echo "- batch: $b_line"
  for i in "${!b_dirs[@]}"; do echo "- batch member: ${b_names[$i]} tree ${b_trees[$i]}"; done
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
  printf '%s\n' "$notrun_text"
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
    # shellcheck disable=SC2154  # set by record_checks / record_skip (ant-records.sh)
    sed 's/^/> /' <<<"$fm_text"
    echo
  fi
  if [ -n "$blame_rows" ]; then
    echo "## Batch attribution"
    echo
    echo "A hint from the red lines, never a verdict (S-evidence-050): drop the change it names and run the top again."
    echo
    printf '%s' "$blame_rows"
    echo
  fi
  echo "## Honest notes"
  echo
  if [ -s "$dir/notes.md" ]; then cat "$dir/notes.md"; else echo "none written (.ant/work/$name/notes.md)"; fi
  echo
  if [ -n "$reasons" ]; then echo "verdict: FAILED ($reasons)"
  elif [ "$batch_member" = 1 ]; then echo "verdict: BATCH-READY ($b_wait layer(s) wait for the batch top)"
  else echo "verdict: PASS ($ran run, $skipped not run${tier_override:+, tier override $tier<$floor})"; fi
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
# S-evidence-048: the members' new reports were written whole beside the old
# ones; only now, the top's report written, are they renamed over them.
for i in "${!b_tmps[@]}"; do
  if [ -z "$reasons" ] && mv -f "${b_tmps[$i]}" "${b_dirs[$i]}/EVIDENCE.md"; then
    echo "  ✓ batch member ${b_names[$i]}: PASS (layers ran on ${before:0:12})"
  else
    rm -f "${b_tmps[$i]}"; echo "  ✗ batch member ${b_names[$i]}: its report could not be renamed into place"
    reasons="${reasons:+$reasons; }batch member ${b_names[$i]}'s report not written"
  fi
done
if [ "${#b_tmps[@]}" -gt 0 ] && [ -n "$reasons" ]; then
  { sed '$d' "$dir/EVIDENCE.md"; echo "verdict: FAILED ($reasons)"; } > "$dir/.EVIDENCE.md.v" && mv -f "$dir/.EVIDENCE.md.v" "$dir/EVIDENCE.md"
fi
# S-evidence-052: a land-bound pass keeps the slot it took; any other way
# out gives it back (the EXIT trap).
if [ "$hold_to_land" = 1 ] && [ -z "$reasons" ]; then
  if [ "$slot_mine" = 1 ]; then slot_hold || echo "  ! --hold-to-land: no land hold (the slot's owner file is not this run's)"
  else echo "  ! --hold-to-land: no land hold ($(slot_line_state))"; fi
fi
if [ -n "$reasons" ]; then echo "ant evidence: FAILED ($reasons)"; exit 1
elif [ "$batch_member" = 1 ]; then echo "ant evidence: BATCH-READY ($b_wait layer(s) wait for the batch top)"
else echo "ant evidence: PASS ($ran run, $skipped not run${tier_override:+, tier override $tier<$floor})"; fi
