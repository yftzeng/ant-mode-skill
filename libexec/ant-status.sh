#!/usr/bin/env bash
# ant status [--since <hours>] -- the facts a catch-up reply is built from, one per line.
#
# It writes nothing and signals nothing (a pid is tested with kill -0, which
# sends nothing); the one command it runs is your own stage command (below). It
# exists because "done" said from memory is how a job that died gets reported
# as finished: every line here comes from a file or a command run now.
#
#   claim  <dir> held <age> by: <first line of its owner file>
#   job    running <name> <age> -- now: <its log's last line>
#   job    exited <rc> <name> <age> ago            (.rc exists: the job's own status)
#   job    died <name> -- no exit status (killed?)  (.pid, process gone, no .rc)
#   job    unstarted <name> -- a log, no pid: its launcher failed
#   queue  <n> done|open|waits <text>              in file order; "waits: <who>" in the line
#   stage  <line>                                   the stage command's first line
#   hotfix <short sha> open since <time>: <reason>  (ant hotfix: owes a full gate)
#   approval <change> -- approval=human and not approved yet
#   none   <source> -- <what is missing, and the key that sets it>
# Last line: ant status: <n> claim(s), <n> running, <n> finished, <n> died, <n> queued
#
# Jobs are scripts/detach.sh's: <name>.pid, .rc (written last), .log. A job is
# never called finished without its .rc. Finished jobs older than --since
# hours (default 24) are left out; running and died ones never are.
#
# Keys in .ant/config, each optional (a source a repo does not have is a
# "none" line, never an error):
#   status_claims=      claim directories, space separated, globs allowed; a
#                       directory that exists is a claim held, its owner file
#                       says by whom (default: every *.d directory in the detach dir)
#   status_queue=       the queue, one item per line in order; "- [x]" is done,
#                       "waits: <who>" names what it waits on (default .ant/queue.md);
#                       another path must be a file git tracks, never the
#                       user's ignored .env or the git directory's config
# The deploy chain's stage comes from a command, and a command a session runs
# on "done?" must not come from a file a clone brings: so it is read from
# your own git config, which no clone carries, never from .ant/config:
#   git config ant.stageCmd '<command>'    prints the stage; run from the repo
#                                          root, bounded (ant.stageTimeout=
#                                          seconds, default 20, when timeout(1)
#                                          or gtimeout is here)
# Jobs are read where scripts/detach.sh writes them, DETACH_DIR, else
# <logs_dir>/detach -- never where a repo key points: a job log is untracked
# by nature, so a clone's key could point at the user's own ignored logs. A
# status_detach_dir= in .ant/config is named and not read (review B r4); the
# default directory reached through a link (other than into the same place in
# another checkout of this repository) is not read, and a job whose files git
# tracks is a clone's, not a job (review B r5).
# A status_stage_cmd= in .ant/config is named and not run. Set it per
# repository (git config, not --global): a relative path in a global value
# would run each clone's own script. git's own residual stays git's: an
# embedded bare repository a clone carries, with the cwd inside it, has its
# own config (safe.bareRepository=explicit closes that for git and for this),
# and its committed worktrees/<x>/gitdir adds a directory to git worktree
# list, which this reads as a checkout of the repository (the same setting
# closes it).
# Every line is printed through a filter: no control character, no C1 control,
# no bidi, zero-width or line-separator character reaches the terminal.
# Exit 0, or 2 on a usage error.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

since=24
case "${1:-}" in
  --since) [[ "${2:-}" =~ ^[0-9]{1,5}$ ]] || { echo "ant status: --since takes whole hours" >&2; exit 2; }; since="$2" ;;
  -h|--help) sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  "") ;;
  *) echo "ant status: unknown argument '$1' (--since <hours>)" >&2; exit 2 ;;
esac

now="$(date -u +%s)"
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo "$now"; }
age() {  # <seconds>
  local s="$1"
  [ "$s" -ge 0 ] || s=0
  if [ "$s" -lt 120 ]; then echo "${s}s"
  elif [ "$s" -lt 7200 ]; then echo "$((s / 60))m"
  elif [ "$s" -lt 172800 ]; then echo "$((s / 3600))h"
  else echo "$((s / 86400))d"; fi
}
# strip_unsafe (lib.sh): no control, C1, bidi, zero-width or line-separator
# character reaches a terminal or the model reading the line.
# One field of the repo's own text: one line, safe, at most n characters (not
# bytes: a cut never splits a UTF-8 character; "…" marks it).
clean() {
  LC_ALL=C tr '\r\n\t' '   ' | strip_unsafe | sed 's/[[:space:]]*$//' |
    LC_ALL=C awk -v n="${1:-200}" 'BEGIN { for (i = 128; i < 192; i++) cont[sprintf("%c", i)] = 1 }
      { len = length($0); c = 0
        for (i = 1; i <= len; i++) if (!(substr($0, i, 1) in cont) && ++c > n) { print substr($0, 1, i - 1) "…"; next }
        print }'
}
abs() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s/%s\n' "$ROOT" "$1" ;; esac; }

# What a clone's files may make ant status read: only paths inside this
# repository's own checkouts (git worktree list -- a claim in the main
# checkout is read from a linked worktree), never through a link that leads
# out of them: a committed .ant/queue.md -> ~/.aws/credentials, or an owner
# file -> ~/.git-credentials, is named and not read (review B r2). DETACH_DIR
# comes from your environment: yours.
wroots=()
while IFS= read -r w; do
  w="$(cd -P "$w" 2>/dev/null && pwd -P)" && wroots+=("$w")
done < <(git worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
wroots+=("$(cd -P "$ROOT" && pwd -P)")
roots=("${wroots[@]}")
udd="${DETACH_DIR:-}"
if [ -n "$udd" ]; then w="$(cd -P "$(abs "$udd")" 2>/dev/null && pwd -P)" && roots+=("$w"); fi
under() { local r; for r in "${roots[@]}"; do case "$1/" in "$r"/*) return 0 ;; esac; done; return 1; }
safe_dir() { local d; d="$(cd -P "$1" 2>/dev/null && pwd -P)" && under "$d"; }
safe_file() { [ -f "$1" ] && [ ! -L "$1" ] && safe_dir "$(dirname "$1")"; }
NOTREAD="not read: a link, or outside this repository's checkouts"
# Inside a checkout is not enough for a file a key names: the user's ignored
# .env and the git directory's config are inside it too. status_queue= may
# name only a file git tracks -- the clone's own text -- or the default
# .ant/queue.md, judged on the resolved path (review B r3). git runs from the
# checkout's top, never from a directory the key names: there a committed
# bare-repository layout would be git's repository, and its config would run
# its core.fsmonitor (review B r4). Status 0 tracked, 1 not, 2 git could not say.
tracked() {
  local p r w=""; p="$(cd -P "$(dirname "$1")" 2>/dev/null && pwd -P)/$(basename "$1")" || return 2
  for r in "${wroots[@]}"; do case "$p" in "$r"/*) [ "${#r}" -le "${#w}" ] || w="$r" ;; esac; done
  [ -n "$w" ] || return 1
  git -c core.fsmonitor=false --literal-pathspecs -C "$w" ls-files --error-unmatch -- "${p#"$w"/}" >/dev/null 2>&1
  case $? in 0) return 0 ;; 1) return 1 ;; *) return 2 ;; esac
}
# The checkout (git worktree list, longest match) holding a resolved path.
top_of() { local r w=""; for r in "${wroots[@]}"; do case "$1/" in "$r"/*) [ "${#r}" -le "${#w}" ] || w="$r" ;; esac; done; [ -n "$w" ] && printf '%s\n' "$w"; }
# The default detach directory: reached through no link, or through one into
# the same place in another checkout of this repository (a shared .ant/work).
# A path's spelling, folded without reading the disk: "." and empty segments
# dropped, ".." folded (logs_dir=./logs or logs/ is no link -- review B r6; a
# fold a link would change makes the comparison fail, so it is refused).
norm() {
  local seg segs=() IFS=/; set -f
  for seg in $1; do case "$seg" in ''|.) ;; ..) [ "${#segs[@]}" -eq 0 ] || unset "segs[$((${#segs[@]} - 1))]" ;; *) segs+=("$seg") ;; esac; done
  set +f; printf '/%s' ${segs[@]+"${segs[@]}"}; echo
}
dd_ok() {
  local p r rel l; p="$(cd -P "$1" 2>/dev/null && pwd -P)" || return 0
  l="$(norm "$1")"; rel="${l#"$(norm "$ROOT")"/}"; [ "$rel" != "$l" ] || return 0
  for r in "${wroots[@]}"; do [ "$p" = "$r/$rel" ] && return 0; done
  return 1
}
is_path() { [ "$(cd -P "$(dirname "$1")" 2>/dev/null && pwd -P)/$(basename "$1")" = "$(cd -P "$ROOT" && pwd -P)/$2" ]; }

main() {
nclaim=0 nrun=0 nfin=0 ndied=0 nq=0

# ---- detach dir, the same one detach.sh writes; yours, never a repo key's
dd="$udd"
[ -n "$dd" ] || dd="$(logs_dir)/detach"
dd="$(abs "$dd")"
[ -z "$(conf status_detach_dir)" ] ||
  echo "none   jobs -- status_detach_dir= in .ant/config is not read: jobs are read where scripts/detach.sh writes them (DETACH_DIR, else <logs_dir>/detach)"
ddbad=""
[ -n "$udd" ] || dd_ok "$dd" || ddbad=1

# ---- claims
claims="$(conf status_claims)"
found=0
pats=()
if [ -n "$claims" ]; then set -f; for pat in $claims; do pats+=("$(abs "$pat")"); done; set +f
elif [ -z "$ddbad" ]; then pats=("$dd/*.d"); fi
for pat in ${pats[@]+"${pats[@]}"}; do
  # compgen -G: the glob expands, a path with a space stays one path.
  while IFS= read -r c; do
    [ -d "$c" ] || continue
    found=1
    if ! safe_dir "$c"; then echo "none   claim $(printf '%s' "${c#"$ROOT"/}" | clean) -- $NOTREAD"; continue; fi
    nclaim=$((nclaim + 1))
    owner="(no owner file)"
    if [ -e "$c/owner" ] || [ -L "$c/owner" ]; then
      if safe_file "$c/owner"; then owner="$(head -1 "$c/owner" | clean)"; else owner="(owner file $NOTREAD)"; fi
    fi
    echo "claim  $(printf '%s' "${c#"$ROOT"/}" | clean) held $(age $((now - $(mtime "$c")))) by: $owner"
  done < <(compgen -G "$pat" 2>/dev/null | sort)
done
[ "$found" = 1 ] || echo "none   claims -- no claim directory held (${claims:-${dd#"$ROOT"/}/*.d}; status_claims= sets where)"

# ---- detached jobs: files only, never ps or pgrep (they match their own command line)
if [ -n "$ddbad" ]; then
  echo "none   jobs -- $(printf '%s' "${dd#"$ROOT"/}" | clean) not read: reached through a link (DETACH_DIR names a directory of yours)"
elif [ -d "$dd" ] && ! safe_dir "$dd"; then
  echo "none   jobs -- $(printf '%s' "${dd#"$ROOT"/}" | clean) $NOTREAD"
elif [ -d "$dd" ]; then
  names="$(cd "$dd" && for f in *.pid *.rc *.log; do [ -e "$f" ] && echo "${f%.*}"; done | sort -u)"
  # Job files git tracks were committed, not written by a job (review B r5).
  rdd="$(cd -P "$dd" && pwd -P)"; tj=""
  if w="$(top_of "$rdd")"; then
    tj="$(git -c core.fsmonitor=false --literal-pathspecs -C "$w" ls-files -- "${rdd#"$w"/}" 2>/dev/null | sed 's|.*/||')"
  fi
  njob=0
  for n in $names; do
    [[ "$n" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    p="$dd/$n.pid" r="$dd/$n.rc" l="$dd/$n.log"
    if [ -L "$p" ] || [ -L "$r" ] || [ -L "$l" ]; then
      echo "job    unread $n -- a link among its files: $NOTREAD"; njob=1; continue
    fi
    if [ -n "$tj" ] && grep -qxF -e "$n.pid" -e "$n.rc" -e "$n.log" <<<"$tj"; then
      echo "job    unread $n -- its files are in git: a clone's, not a job's"; njob=1; continue
    fi
    if [ -f "$r" ]; then
      a=$((now - $(mtime "$r")))
      [ "$a" -le $((since * 3600)) ] || continue
      echo "job    exited $(head -1 "$r" | clean 12) $n $(age "$a") ago"; nfin=$((nfin + 1)); njob=1
    elif [ -f "$p" ]; then
      pid="$(head -1 "$p" | tr -cd '0-9')"
      # 0 and 1 are no job's: kill -0 0 signals our own process group (review B r4).
      if [[ "$pid" =~ ^[1-9][0-9]{0,9}$ ]] && [ "$pid" -gt 1 ] && kill -0 "$pid" 2>/dev/null; then
        last=""
        [ -s "$l" ] && last="$(tail -c 4096 "$l" | tr '\r' '\n' | sed 's/\x1b\[[0-9;]*m//g' | grep -v '^[[:space:]]*$' | tail -n 1 | clean 160)"
        echo "job    running $n $(age $((now - $(mtime "$p"))))${last:+ -- now: $last}"; nrun=$((nrun + 1)); njob=1
      else
        echo "job    died $n -- no exit status (killed?), log ${l#"$ROOT"/}"; ndied=$((ndied + 1)); njob=1
      fi
    elif [ -f "$l" ]; then
      a=$((now - $(mtime "$l")))
      [ "$a" -le $((since * 3600)) ] || continue
      echo "job    unstarted $n -- a log, no pid: its launcher failed (${l#"$ROOT"/})"; njob=1
    fi
  done
  [ "$njob" = 1 ] || echo "none   jobs -- nothing ran in ${dd#"$ROOT"/} in the last ${since}h"
else
  echo "none   jobs -- no detach directory (${dd#"$ROOT"/}; scripts/detach.sh writes there, DETACH_DIR moves it)"
fi

# ---- the queue
q="$(conf status_queue)"; q="${q:-.ant/queue.md}"
if { [ -e "$(abs "$q")" ] || [ -L "$(abs "$q")" ]; } && ! safe_file "$(abs "$q")"; then
  echo "none   queue -- $(printf '%s' "$q" | clean) $NOTREAD"
elif [ -f "$(abs "$q")" ] && ! is_path "$(abs "$q")" .ant/queue.md && { tracked "$(abs "$q")"; tq=$?; [ "$tq" != 0 ]; }; then
  if [ "$tq" = 1 ]; then why="status_queue= names a file git does not track (the default .ant/queue.md needs no tracking)"
  else why="git could not say whether git tracks it (status_queue= may name only a tracked file)"; fi
  echo "none   queue -- $(printf '%s' "$q" | clean) not read: $why"
elif [ -f "$(abs "$q")" ]; then
  while IFS= read -r line; do
    line="$(printf '%s' "$line" | clean 300)"
    t="$(sed -E 's/^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]+//' <<<"$line")"
    case "$t" in ''|'#'*|'<!--'*) continue ;; esac
    st=open
    case "$t" in '[x] '*|'[X] '*) st="done"; t="${t:4}" ;; '[ ] '*) t="${t:4}" ;; esac
    if [ "$st" = open ] && grep -qiE 'waits?:[[:space:]]*[^[:space:]]' <<<"$t"; then st=waits; fi
    nq=$((nq + 1))
    echo "queue  $nq $st $t"
  done < "$(abs "$q")"
  [ "$nq" -gt 0 ] || echo "none   queue -- $q is empty"
else
  echo "none   queue -- no queue file ($q; status_queue= sets it)"
fi

# ---- the deploy chain's stage: your own git config only (see the header)
sc="$(git config --get ant.stagecmd 2>/dev/null)"
if [ -n "$sc" ]; then
  tmo="$(git config --get ant.stagetimeout 2>/dev/null)"
  [[ "$tmo" =~ ^[1-9][0-9]{0,2}$ ]] || tmo=20
  out="$(bounded_first "$tmo" "$sc")"; rc=$?
  out="$(printf '%s\n' "$out" | head -1 | clean)"
  if [ "$rc" = 124 ]; then echo "none   stage -- the stage command (git config ant.stageCmd) did not finish in ${tmo}s"
  elif [ -n "$out" ]; then echo "stage  $out$(have_bound || echo "  (unbounded: no timeout(1) here)")"
  else echo "none   stage -- the stage command (git config ant.stageCmd) printed nothing"; fi
elif [ -n "$(conf status_stage_cmd)" ]; then
  echo "none   stage -- status_stage_cmd= in .ant/config is not run: a command runs only from your own git config (git config ant.stageCmd '<command>')"
else
  echo "none   stage -- no deploy chain (git config ant.stageCmd '<command>' prints its stage)"
fi

# ---- what a person owes: an open hotfix, an approval
hl="$(logs_abs)/hotfix.tsv"
if { [ -e "$hl" ] || [ -L "$hl" ]; } && ! safe_file "$hl"; then
  echo "none   hotfix -- the ledger $(printf '%s' "${hl#"$ROOT"/}" | clean) $NOTREAD"
elif [ -f "$hl" ]; then
  # awk splits on each tab: read with IFS=tab would merge the empty "skipped"
  # field of a row started with no --skipped, and lose its status. The unit
  # separator is not IFS whitespace, so read keeps empty fields.
  while IFS=$'\037' read -r sha t reason; do
    echo "hotfix $(printf '%s' "${sha:0:7}" | clean 7) open since $(printf '%s' "$t" | clean 25): $(printf '%s' "$reason" | clean)"
  done < <(awk -F'\t' -v OFS='\037' '$5 == "open" { print $1, $2, $3 }' "$hl")
fi
if [ "$(approval_mode)" = human ] && [ -d .ant/work ]; then
  for d in .ant/work/*/; do
    n="$(basename "$d")"
    [[ "$n" =~ $NAME_ERE ]] && [ -f "$d/base" ] && [ ! -f "$d/approval" ] && echo "approval $n -- approval=human and not approved yet"
  done
fi

echo "ant status: $nclaim claim(s), $nrun running, $nfin finished, $ndied died, $nq queued"
}
# stderr too: a tool's error message can carry a path the repo chose.
main 2>&1 | strip_unsafe
