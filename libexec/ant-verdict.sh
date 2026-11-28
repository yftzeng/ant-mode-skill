#!/usr/bin/env bash
# ant verdict tree
# ant verdict record <layer> [<tree>] --rc N [--cmd "<command>"] [--run <id>] [--build <id>]
# ant verdict check  <layer> [<tree>] [--run <id>] [--build <id>] [--max-age <hours>] [--equiv]
# ant verdict run    <layer> [--run <id>] [--build <id>] -- <command...>
# ant verdict prune
#
# A tree verdict store (feature: verdict): "this layer passed on exactly this
# git tree", so a later step on the same tree can say so instead of running the
# layer again. A reuse is a claim made on someone else's evidence, so every
# doubt reads as "run it": check is rc 0 only when nothing is in doubt.
#
# tree    the working state as a tree id -- HEAD plus every tracked and
#         untracked, not ignored file, without .ant/work, logs_dir and the
#         evidence directory: ant evidence's source tree. On a clean checkout
#         that is HEAD^{tree}.
# record  writes .ant/work/verdicts/<tree>.<layer>. --rc is mandatory (a
#         caller that forgets it must not record a pass). With <tree> given,
#         the working state must still be that tree: the caller measured it
#         before its command ran, and a tree that moved meanwhile means the
#         command did not run on it -- refused, nothing written. --cmd, --run
#         and --build are one line each, no control character.
# check   rc 0 only when a record for exactly <tree> and <layer> exists, every
#         key appears once, its rc is 0, it is younger than the age limit
#         (verdict_max_age_hours= in .ant/config, 1-8760, default 24; --max-age
#         only tightens it) and not from the future, and --run / --build, when
#         given, are the record's. --equiv also accepts a passing record of
#         another tree when the caller's --build equals the record's and every
#         path that differs between the two trees matches
#         verdict_neutral_<layer>= (an ERE, read from the working .ant/config
#         and HEAD's: a path is neutral only under both); no such key, no
#         equivalence. Anything else is rc 1 with the reason.
# run     measures the tree, runs the command, and records its own exit
#         status on that tree: the form to prefer, since record writes what the
#         caller says. It exits with the command's status.
# prune   removes the records past the age limit (record does it too).
#
# Limits: a record is a claim by a process of this user; another process of
# the same user can write one (record with --rc 0, or by hand). A store that
# git tracks is refused, so a cloned repo cannot ship its own verdicts.
#
# The store is .ant/work/verdicts under the repo root, always: no variable
# moves it, and a store, record or .ant/work that is a symlink, or a record
# another user owns, is refused (record) or not reused (check).
# Exit: 0 recorded / reused / printed; 1 refused / no reuse; 2 usage.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

STORE="$ROOT/.ant/work/verdicts"
usage() { sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
valid_layer() { [[ "$1" =~ ^[a-z][a-z0-9-]{0,31}$ ]]; }
valid_tree() { [[ "$1" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]]; }
valid_run() { [[ "$1" =~ ^[A-Za-z0-9._:-]{1,64}$ ]]; }
valid_build() { [[ "$1" =~ ^[A-Za-z0-9._:@/+=-]{1,128}$ ]]; }
# One line of printable text: a newline in --cmd could forge a second "rc" line.
one_line() { [ "$(printf '%s' "$1" | LC_ALL=C tr -d '[:cntrl:]')" = "$1" ]; }
max_age_hours() {
  local v; v="$(conf verdict_max_age_hours)"
  [[ "$v" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$v" -le 8760 ] || v=24
  echo "$v"
}
store_ok() {  # real directories (or absent), never symlinks, and nothing in it tracked by git
  [ ! -L "$ROOT/.ant" ] && [ ! -L "$ROOT/.ant/work" ] && [ ! -L "$STORE" ] &&
    [ -z "$(git ls-files -- .ant/work/verdicts 2>/dev/null | head -1)" ]
}
now_epoch() { date -u +%s; }
# The tree leaves out evidence_dir= and a relative logs_dir= (source_tree). A
# value that would hide source -- ".", "..", a pathspec, a directory git
# tracks files in (for evidence_dir: anything but its <date>-<change>.md
# reports) -- would make a changed tree read as the recorded one, so it is
# refused rather than measured: one definition of the tree, ant evidence's,
# and no reuse on a config that bends it (review r2, opus M4). Prints why.
tree_hides() {
  local k v c f
  for k in evidence_dir logs_dir; do
    if [ "$k" = evidence_dir ]; then v="$(evidence_dir)"; else v="$(logs_dir)"; case "$v" in /*) continue ;; esac; fi
    v="${v%/}"
    [ -n "$v" ] || { echo "$k= is empty"; return 0; }
    case "$v" in :*|*'*'*|*'?'*|*'['*|*'\'*) echo "$k=$v is a pathspec, not a directory: it would hide source from the tree"; return 0 ;; esac
    local IFS=/
    for c in $v; do
      case "$c" in ""|.|..) echo "$k=$v steps out of a plain directory: it would hide source from the tree"; return 0 ;; esac
    done
    unset IFS
    if [ "$k" = evidence_dir ]; then
      f="$({ git ls-files -- "$v"; git ls-files --others --exclude-standard -- "$v"; } 2>/dev/null |
        grep -vE "^$(printf '%s' "$v" | sed 's/[.]/\\./g')/[0-9]{4}-[0-9]{2}-[0-9]{2}-[a-z0-9][a-z0-9-]*\.md\$" | head -1)"
    else
      f="$(git ls-files -- "$v" 2>/dev/null | head -1)"
    fi
    [ -z "$f" ] || { echo "$k=$v would hide $(printf '%s' "$f" | LC_ALL=C tr -d '[:cntrl:]' | cut -c1-120) from the tree"; return 0; }
  done
  return 1
}

# A record's keys, each exactly once, or rc 1. Prints "key<TAB>value" lines.
read_record() {  # <file>
  [ -f "$1" ] && [ ! -L "$1" ] && [ -O "$1" ] || return 1
  LC_ALL=C awk '
    { sp = index($0, " "); if (sp < 2) { bad = 1; exit }
      k = substr($0, 1, sp - 1); v = substr($0, sp + 1)
      if (k !~ /^[a-z]+$/ || (k in seen)) { bad = 1; exit }
      seen[k] = 1; printf "%s\t%s\n", k, v }
    END { exit bad }' "$1"
}
field() { sed -n "s/^$1$(printf '\t')//p" <<<"$2"; }

# A record passes for <layer> when its own keys say so; rp_why says why it
# does not. Sets r_time r_cmd r_commit r_run r_build r_epoch r_tree. Globals,
# not output: it must run in this shell.
record_passes() {  # <file> <layer> <run> <build> <max age hours>
  local rec now
  rp_why=""
  rec="$(read_record "$1")" || { rp_why="the record is unreadable (a key missing, repeated or malformed, a symlink, or another user's)"; return 1; }
  r_tree="$(field tree "$rec")" r_time="$(field time "$rec")" r_cmd="$(field cmd "$rec")"
  r_commit="$(field commit "$rec")" r_run="$(field run "$rec")" r_build="$(field build "$rec")" r_epoch="$(field epoch "$rec")"
  [ "$(field layer "$rec")" = "$2" ] || { rp_why="the record names another layer"; return 1; }
  valid_tree "$r_tree" || { rp_why="the record names no tree"; return 1; }
  [ "$(field rc "$rec")" = 0 ] || { rp_why="$2 on tree ${r_tree:0:12} ended rc=$(field rc "$rec" | cut -c1-8)"; return 1; }
  # No leading zero: bash would read it as octal (review r1, opus L2).
  [[ "$r_epoch" =~ ^[1-9][0-9]{0,11}$ ]] || { rp_why="the record has no time"; return 1; }
  [[ "$r_time" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] && [[ "$r_commit" =~ ^([0-9a-f]{40}|[0-9a-f]{64}|none)$ ]] ||
    { rp_why="the record's time or commit is malformed"; return 1; }
  now="$(now_epoch)"
  [ "$r_epoch" -le $((now + 300)) ] || { rp_why="the record is from the future ($r_time)"; return 1; }
  [ $((now - r_epoch)) -le $(($5 * 3600)) ] || { rp_why="$2 on tree ${r_tree:0:12} is older than $5 h ($r_time)"; return 1; }
  if [ -n "$3" ] && [ "$r_run" != "$3" ]; then rp_why="$2 on tree ${r_tree:0:12} is from run '${r_run:-none}', not $3"; return 1; fi
  if [ -n "$4" ] && [ "$r_build" != "$4" ]; then rp_why="$2 on tree ${r_tree:0:12} was built as '${r_build:-none}', not $4"; return 1; fi
  return 0
}

prune() {  # <max age hours> -- best effort; a record it cannot read is left
  local f e now lim
  store_ok && [ -d "$STORE" ] || return 0
  now="$(now_epoch)" lim=$(($1 * 3600))
  for f in "$STORE"/*.*; do
    [ -f "$f" ] && [ ! -L "$f" ] && [ -O "$f" ] || continue
    e="$(sed -n 's/^epoch //p' "$f" | head -1)"
    [[ "$e" =~ ^[1-9][0-9]{0,11}$ ]] || continue
    [ $((now - e)) -le "$lim" ] || rm -f "$f"
  done
}

# Whether every path between two trees is neutral for <layer> under both
# configs. Prints the count of differing paths; rc 1 (and the reason) if not.
neutral_between() {  # <layer> <tree a> <tree b>
  local key="verdict_neutral_$1" w h n=0 f e rc
  w="$(conf "$key")"
  h="$(git show HEAD:.ant/config 2>/dev/null | sed -n "s/^$key=//p" | head -1)"
  [ -n "$w" ] && [ -n "$h" ] || { echo "$key= is not set in both the working and HEAD's .ant/config"; return 1; }
  for e in "$w" "$h"; do
    rc=0; grep -qE -- "$e" </dev/null 2>/dev/null || rc=$?
    [ "$rc" -lt 2 ] || { echo "$key= does not compile"; return 1; }
  done
  git cat-file -e "$2^{tree}" 2>/dev/null && git cat-file -e "$3^{tree}" 2>/dev/null || { echo "a tree is not in this repo"; return 1; }
  while IFS= read -r -d '' f; do
    n=$((n + 1))
    # A path with a newline or another control character is never neutral: the
    # ERE is matched per line (review r1, sonnet M3).
    [ "$(printf '%s' "$f" | LC_ALL=C tr -d '[:cntrl:]')" = "$f" ] || { echo "a path with a control character is not neutral for $1"; return 1; }
    printf '%s\n' "$f" | grep -qE -- "$w" && printf '%s\n' "$f" | grep -qE -- "$h" ||
      { echo "$(printf '%s' "$f" | LC_ALL=C tr -d '[:cntrl:]' | cut -c1-120) is not neutral for $1"; return 1; }
  done < <(git -c core.quotePath=false diff-tree -r -z --name-only --no-renames "$2" "$3")
  echo "$n"
}

cmd="${1:-}"
[ $# -gt 0 ] && shift
case "$cmd" in
  tree)
    [ $# -eq 0 ] || usage
    if why="$(tree_hides)"; then echo "ant verdict: $why -- refused" >&2; exit 2; fi
    source_tree || { echo "ant verdict: cannot read the working state" >&2; exit 2; }
    exit 0 ;;
  prune)
    [ $# -eq 0 ] || usage
    prune "$(max_age_hours)"; echo "ant verdict: pruned records older than $(max_age_hours) h"; exit 0 ;;
  record|check|run) ;;
  *) usage ;;
esac

layer="${1:-}"
[ $# -gt 0 ] && shift
valid_layer "$layer" || { echo "ant verdict: bad layer '$layer'" >&2; exit 2; }
tree="" rc_val="" rc_set=0 run="" build="" command="" age="" equiv=0
if [ $# -gt 0 ] && [[ "$1" != --* ]]; then tree="$1"; shift; fi
argv=()
while [ $# -gt 0 ]; do
  case "$1" in
    --rc|--cmd|--run|--build|--max-age) [ $# -ge 2 ] || { echo "ant verdict: $1 needs a value" >&2; exit 2; } ;;
  esac
  case "$1" in
    --rc) rc_val="$2"; rc_set=1; shift 2 ;;
    --cmd) command="$2"; shift 2 ;;
    --run) run="$2"; shift 2 ;;
    --build) build="$2"; shift 2 ;;
    --max-age) age="$2"; shift 2 ;;
    --equiv) equiv=1; shift ;;
    --) [ "$cmd" = run ] || usage; shift; argv=("$@"); break ;;
    *) usage ;;
  esac
done
[ -z "$tree" ] || valid_tree "$tree" || { echo "ant verdict: bad tree '$tree'" >&2; exit 2; }
[ -z "$run" ] || valid_run "$run" || { echo "ant verdict: bad --run '$run'" >&2; exit 2; }
[ -z "$build" ] || valid_build "$build" || { echo "ant verdict: bad --build" >&2; exit 2; }

if why="$(tree_hides)"; then
  if [ "$cmd" = check ]; then echo "ant verdict: no reuse -- $why"; else echo "ant verdict: $why -- nothing recorded"; fi
  exit 1
fi

if [ "$cmd" = run ]; then
  [ -z "$tree" ] && [ "$rc_set" = 0 ] && [ -z "$command" ] && [ -z "$age" ] && [ "$equiv" = 0 ] && [ "${#argv[@]}" -gt 0 ] || usage
  command="${argv[*]}"
  one_line "$command" || { echo "ant verdict: the command takes one line of text, no control character" >&2; exit 2; }
  t0="$(source_tree)" || { echo "ant verdict: cannot read the working state -- nothing run"; exit 2; }
  # The gate's environment, as every layer gets: MAKEFLAGS=i or a BASH_ENV in
  # the caller's shell must not turn a failing command into a recorded pass
  # (review r2, opus M3).
  gate_env_run "${argv[@]}"; rc=$?
  bash "${BASH_SOURCE[0]}" record "$layer" "$t0" --rc "$(( rc > 255 ? 255 : rc ))" --cmd "$command" ${run:+--run "$run"} ${build:+--build "$build"} >&2 || true
  exit "$rc"
fi

if [ "$cmd" = record ]; then
  [[ "$rc_val" =~ ^[0-9]{1,3}$ ]] && [ "$((10#$rc_val))" -le 255 ] || { echo "ant verdict: record needs --rc <the layer's exit status, a number>" >&2; exit 2; }
  [ "$equiv" = 0 ] && [ -z "$age" ] || usage
  one_line "$command" || { echo "ant verdict: --cmd takes one line of text, no control character" >&2; exit 2; }
  store_ok || { echo "ant verdict: the store or .ant/work is a symlink -- nothing recorded"; exit 1; }
  now="$(source_tree)" || { echo "ant verdict: cannot read the working state -- nothing recorded"; exit 1; }
  if [ -z "$tree" ]; then
    tree="$now"
  elif [ "$tree" != "$now" ]; then
    echo "ant verdict: the tree moved while $layer ran (${tree:0:12} -> ${now:0:12}) -- nothing recorded"
    exit 1
  fi
  mkdir -p "$STORE" || exit 1
  prune "$(max_age_hours)"
  tmp="$(mktemp "$STORE/.rec.XXXXXX")" || exit 1
  {
    printf 'time %s\nepoch %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(now_epoch)"
    printf 'layer %s\ntree %s\n' "$layer" "$tree"
    printf 'cmd %s\n' "${command:-unknown}"
    printf 'rc %s\n' "$((10#$rc_val))"
    printf 'commit %s\n' "$(git rev-parse -q --verify HEAD || echo none)"
    [ -z "$run" ] || printf 'run %s\n' "$run"
    [ -z "$build" ] || printf 'build %s\n' "$build"
    printf 'ant %s\n' "$(cat "$ANT_HOME/VERSION" 2>/dev/null || echo unknown)"
  } > "$tmp" && mv -f "$tmp" "$STORE/$tree.$layer" || { rm -f "$tmp"; exit 1; }
  echo "ant verdict: recorded $layer rc=$((10#$rc_val)) on tree ${tree:0:12}${run:+ (run $run)}${build:+ (build $build)}"
  exit 0
fi

# check
[ "$rc_set" = 0 ] && [ -z "$command" ] || usage
lim="$(max_age_hours)"
if [ -n "$age" ]; then
  [[ "$age" =~ ^[1-9][0-9]{0,3}$ ]] || { echo "ant verdict: --max-age takes hours (1-8760)" >&2; exit 2; }
  [ "$age" -ge "$lim" ] || lim="$age"
fi
if [ -z "$tree" ]; then
  tree="$(source_tree)" || { echo "ant verdict: no reuse -- cannot read the working state"; exit 1; }
fi
store_ok || { echo "ant verdict: no reuse -- the store or .ant/work is a symlink"; exit 1; }
[ -d "$STORE" ] || { echo "ant verdict: no reuse -- no verdict store (.ant/work/verdicts)"; exit 1; }
f="$STORE/$tree.$layer"
if [ -e "$f" ] || [ -L "$f" ]; then
  # An exact record decides alone: a red or doubtful verdict on this very
  # tree is never overridden by an equivalent one.
  if record_passes "$f" "$layer" "$run" "$build" "$lim"; then
    if [ "$r_tree" = "$tree" ]; then
      echo "ant verdict: $layer passed on tree ${tree:0:12} at $r_time ($r_cmd, commit ${r_commit:0:12})"
      exit 0
    fi
    rp_why="the $layer record for ${tree:0:12} names another tree"
  fi
  echo "ant verdict: no reuse -- $rp_why"; exit 1
fi
why="no $layer verdict for tree ${tree:0:12}"
if [ "$equiv" = 1 ]; then
  [ -n "$build" ] || { echo "ant verdict: no reuse -- $why; --equiv needs --build (the same build is half of the claim)"; exit 1; }
  # Newest first, at most 50: the store is pruned by age, so this is the
  # recent past, not history.
  ew=""
  while IFS= read -r g; do
    [ -n "$g" ] || continue
    record_passes "$g" "$layer" "$run" "$build" "$lim" || continue
    [ "$(basename "$g")" = "$r_tree.$layer" ] || continue
    if n="$(neutral_between "$layer" "$r_tree" "$tree")"; then
      echo "ant verdict: $layer reused from tree ${r_tree:0:12} (passed at $r_time, $r_cmd, commit ${r_commit:0:12}) -- $n path(s) differ, all neutral (verdict_neutral_$layer=), build $build the same"
      exit 0
    fi
    ew="${ew:-$n}"
  done < <(for g in "$STORE"/*."$layer"; do
             [ -f "$g" ] && printf '%s\t%s\n' "$(sed -n 's/^epoch //p' "$g" | head -1)" "$g"
           done | sort -rn | head -50 | cut -f2-)
  echo "ant verdict: no reuse -- $why; no equivalent tree${ew:+ ($ew)}"
  exit 1
fi
echo "ant verdict: no reuse -- $why"
exit 1
