#!/usr/bin/env bash
# ant status [--since <hours>] -- the facts a catch-up reply is built from, one per line.
#
# Read-only: it reads files and runs status_stage_cmd=, nothing else; it never
# signals a process (a pid is tested with kill -0, which sends nothing). It
# exists because "done" said from memory is how a job that died gets reported
# as finished: every line here comes from a file or a command run now.
#
#   claim  <dir> held <age> by: <first line of its owner file>
#   job    running <name> <age> -- now: <its log's last line>
#   job    exited <rc> <name> <age> ago            (.rc exists: the job's own status)
#   job    died <name> -- no exit status (killed?)  (.pid, process gone, no .rc)
#   job    unstarted <name> -- a log, no pid: its launcher failed
#   queue  <n> done|open|waits <text>              in file order; "waits: <who>" in the line
#   stage  <line>                                   status_stage_cmd='s first line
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
#   status_detach_dir=  where detach.sh writes (default: $DETACH_DIR, else <logs_dir>/detach)
#   status_queue=       the queue, one item per line in order; "- [x]" is done,
#                       "waits: <who>" names what it waits on (default .ant/queue.md)
#   status_stage_cmd=   prints the deploy chain's current stage (default: none)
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
# One line of the repo's own text, safe to print: no control characters, bounded.
clean() { LC_ALL=C tr -d '\000-\010\013-\037\177' | tr '\r\n\t' '   ' | sed 's/[[:space:]]*$//' | cut -c1-"${1:-200}"; }
abs() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s/%s\n' "$ROOT" "$1" ;; esac; }

nclaim=0 nrun=0 nfin=0 ndied=0 nq=0

# ---- detach dir, the same one detach.sh writes
dd="${DETACH_DIR:-}"
[ -n "$dd" ] || dd="$(conf status_detach_dir)"
[ -n "$dd" ] || dd="$(logs_dir)/detach"
dd="$(abs "$dd")"

# ---- claims
claims="$(conf status_claims)"
found=0
pats=()
if [ -n "$claims" ]; then set -f; for pat in $claims; do pats+=("$(abs "$pat")"); done; set +f
else pats=("$dd/*.d"); fi
for pat in "${pats[@]}"; do
  # compgen -G: the glob expands, a path with a space stays one path.
  while IFS= read -r c; do
    [ -d "$c" ] || continue
    found=1; nclaim=$((nclaim + 1))
    owner="(no owner file)"
    [ -f "$c/owner" ] && owner="$(head -1 "$c/owner" | clean)"
    echo "claim  ${c#"$ROOT"/} held $(age $((now - $(mtime "$c")))) by: $owner"
  done < <(compgen -G "$pat" 2>/dev/null | sort)
done
[ "$found" = 1 ] || echo "none   claims -- no claim directory held (${claims:-${dd#"$ROOT"/}/*.d}; status_claims= sets where)"

# ---- detached jobs: files only, never ps or pgrep (they match their own command line)
if [ -d "$dd" ]; then
  names="$(cd "$dd" && for f in *.pid *.rc *.log; do [ -e "$f" ] && echo "${f%.*}"; done | sort -u)"
  njob=0
  for n in $names; do
    [[ "$n" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    p="$dd/$n.pid" r="$dd/$n.rc" l="$dd/$n.log"
    if [ -f "$r" ]; then
      a=$((now - $(mtime "$r")))
      [ "$a" -le $((since * 3600)) ] || continue
      echo "job    exited $(head -1 "$r" | clean 12) $n $(age "$a") ago"; nfin=$((nfin + 1)); njob=1
    elif [ -f "$p" ]; then
      pid="$(head -1 "$p" | tr -cd '0-9')"
      if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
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
  echo "none   jobs -- no detach directory (${dd#"$ROOT"/}; scripts/detach.sh writes there, status_detach_dir= moves it)"
fi

# ---- the queue
q="$(conf status_queue)"; q="${q:-.ant/queue.md}"
if [ -f "$(abs "$q")" ]; then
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

# ---- the deploy chain's stage
sc="$(conf status_stage_cmd)"
if [ -n "$sc" ]; then
  if command -v timeout >/dev/null 2>&1; then out="$(timeout 20 bash -c "$sc" 2>/dev/null | head -1 | clean)"
  else out="$(bash -c "$sc" 2>/dev/null | head -1 | clean)"; fi
  if [ -n "$out" ]; then echo "stage  $out"; else echo "none   stage -- status_stage_cmd printed nothing"; fi
else
  echo "none   stage -- no deploy chain (status_stage_cmd= prints its stage)"
fi

# ---- what a person owes: an open hotfix, an approval
hl="$(logs_abs)/hotfix.tsv"
if [ -f "$hl" ]; then
  while IFS=$'\t' read -r sha t reason _skipped st; do
    [ "$st" = open ] || continue
    echo "hotfix ${sha:0:7} open since $(printf '%s' "$t" | clean 25): $(printf '%s' "$reason" | clean)"
  done < "$hl"
fi
if [ "$(approval_mode)" = human ] && [ -d .ant/work ]; then
  for d in .ant/work/*/; do
    n="$(basename "$d")"
    [[ "$n" =~ $NAME_ERE ]] && [ -f "$d/base" ] && [ ! -f "$d/approval" ] && echo "approval $n -- approval=human and not approved yet"
  done
fi

echo "ant status: $nclaim claim(s), $nrun running, $nfin finished, $ndied died, $nq queued"
