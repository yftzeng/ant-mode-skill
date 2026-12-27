#!/usr/bin/env bash
# ant status [--since <hours>] -- the facts a catch-up reply is built from, one per line.
#
# It writes nothing and signals nothing (a pid is tested with kill -0, which
# sends nothing); the one command it runs is your own stage command (below),
# and only in a repository you trusted (below), besides ant's own backlog
# counter for the task list mirror's digest. It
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
#   tasks  mirror fresh|stale|unknown ...           the session task list mirror (ant backlog tasks)
#   none   <source> -- <what is missing, and the key that sets it>
# Last line: ant status: <n> claim(s), <n> running, <n> finished, <n> died, <n> queued
# In a repository you have not trusted, only these three:
#   git    branch <name> at <short sha>             what git itself reports
#   trust  not trusted -- ...: <the command that trusts it>
#   ant status: not trusted -- only what git reports
#
# Jobs are scripts/detach.sh's: <name>.pid, .rc (written last), .log. A job is
# never called finished without its .rc. Finished jobs older than --since
# hours (default 24) are left out; running and died ones never are.
#
# Trust (like git's safe.directory): a repository's own sources -- the keys
# in its .ant/config, the queue, claim and owner files, job files, the hotfix
# ledger, approvals -- are read, and the stage command run, only in a
# repository you trusted:
#   git config --global --add ant.trustedRepo <its top-level directory>
# the real path, matched exactly (no glob); a linked worktree is trusted
# through its main checkout, when that checkout's own git lists it. Only your
# global or system git config counts: a clone brings no git config, a tarball
# can bring .git/config, and .ant/config is the repository's own file. The
# skill runs ant status on "done?" in whatever repository the session is in,
# so a clone you never read must not choose what it prints or runs; in an
# untrusted one not even DETACH_DIR is read. Trusting a repository is the
# user's call, never the agent's.
#
# Keys in .ant/config, each optional (a source a repo does not have is a
# "none" line, never an error):
#   status_claims=      claim directories, space separated, globs allowed; a
#                       directory that exists is a claim held, its owner file
#                       says by whom (default: every *.d directory in the detach dir)
#   status_queue=       the queue, one item per line in order; "- [x]" is done,
#                       "waits: <who>" names what it waits on (default .ant/queue.md)
# The deploy chain's stage comes from a command, read from your own git
# config, never from .ant/config:
#   git config ant.stageCmd '<command>'    prints the stage; run from the repo
#                                          root, bounded (ant.stageTimeout=
#                                          seconds, default 20, when timeout(1)
#                                          or gtimeout is here)
# Set it per repository (git config, not --global): a relative path in a
# global value would run each clone's own script. A status_stage_cmd= in
# .ant/config is named and not run.
# Jobs are read where scripts/detach.sh writes them, DETACH_DIR, else
# <logs_dir>/detach; a status_detach_dir= in .ant/config is named and not read
# (a reader elsewhere than the writer reports jobs that never ran there).
# Inside a trusted repository its config is yours, as its gate= is: what is
# kept there is what guards against no one's config -- every line through a
# filter (no control character, no C1 control, no bidi, zero-width or
# line-separator character reaches the terminal), each field capped, the stage
# command bounded, a pid of 0 or 1 no job's, and reads kept inside this
# repository's checkouts and DETACH_DIR, through no link out of them. The two
# keys named and not used are not distrust: the stage command lives in your
# git config by design, and jobs are where detach.sh writes them.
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

# Reads stay inside this repository's checkouts (git worktree list -- a claim
# in the main checkout is read from a linked worktree) and DETACH_DIR, never
# through a link out of them (review B r2). Set once trusted: in an untrusted
# repository not even git worktree list runs.
wroots=() roots=() udd="${DETACH_DIR:-}"
set_roots() {
  local w
  while IFS= read -r w; do
    w="$(real_dir "$w")" && wroots+=("$w")
  done < <(git worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  wroots+=("$(real_dir "$ROOT")")
  roots=("${wroots[@]}")
  if [ -n "$udd" ]; then w="$(real_dir "$(abs "$udd")")" && roots+=("$w"); fi
}
under() { local r; for r in "${roots[@]}"; do case "$1/" in "$r"/*) return 0 ;; esac; done; return 1; }
safe_dir() { local d; d="$(real_dir "$1")" && under "$d"; }
# A file goes through lib.sh repo_file (S-antchup-012) with these roots: the
# one reader, capped (a committed link to a special file read forever).
rfile() { repo_file "$1" "${2:-}" "${roots[@]}"; }
NOTREAD="not read: a link, not a regular file, over its size cap, or outside this repository's checkouts"

# What git itself reports, and nothing of the repository's own: the one fact
# printed where the repository is not trusted. rev-parse and symbolic-ref run
# no program a config names.
git_line() {
  local b h
  b="$(git symbolic-ref -q --short HEAD 2>/dev/null)"
  h="$(GIT_NO_LAZY_FETCH=1 git rev-parse -q --verify --short HEAD 2>/dev/null)"
  if [ -n "$b" ] && [ -n "$h" ]; then echo "git    branch $(printf '%s' "$b" | clean) at $h"
  elif [ -n "$b" ]; then echo "git    branch $(printf '%s' "$b" | clean), no commit yet"
  else echo "git    detached at ${h:-?}"; fi
}

main() {
nclaim=0 nrun=0 nfin=0 ndied=0 nq=0

# ---- trust first: nothing of an untrusted repository's own is read or run
if ! repo_trusted; then
  git_line
  echo "trust  not trusted -- its .ant/config, queue, claims, jobs, hotfix ledger, approvals and stage command are not read; to trust it (your call, never the repo's): $(trust_hint)"
  echo "ant status: not trusted -- only what git reports"
  return 0
fi
# S-antchup-013: a trusted repository's .ant/config is its policy here too.
conf_guard
set_roots

# ---- detach dir, the same one detach.sh writes
dd="$udd"
[ -n "$dd" ] || dd="$(logs_dir)/detach"
dd="$(abs "$dd")"
[ -z "$(conf status_detach_dir)" ] ||
  echo "none   jobs -- status_detach_dir= in .ant/config is not read: jobs are read where scripts/detach.sh writes them (DETACH_DIR, else <logs_dir>/detach)"

# ---- claims
claims="$(conf status_claims)"
cdd=""
found=0
pats=()
if [ -n "$claims" ]; then set -f; for pat in $claims; do pats+=("$(abs "$pat")"); done; set +f
else cdd="$(claim_detach_dir)"; pats=("$cdd/*.d"); fi
for pat in ${pats[@]+"${pats[@]}"}; do
  # compgen -G: the glob expands, a path with a space stays one path.
  while IFS= read -r c; do
    [ -d "$c" ] || continue
    found=1
    if ! safe_dir "$c"; then echo "none   claim $(printf '%s' "${c#"$ROOT"/}" | clean) -- $NOTREAD"; continue; fi
    nclaim=$((nclaim + 1))
    owner="(no owner file)"
    orc=0; ot="$(rfile "$c/owner" 4096)" || orc=$?
    if [ "$orc" -eq 0 ]; then owner="$(head -1 <<<"$ot" | clean)"
    elif [ "$orc" -eq 2 ]; then owner="(owner file $NOTREAD)"; fi
    echo "claim  $(printf '%s' "${c#"$ROOT"/}" | clean) held $(age $((now - $(mtime "$c")))) by: $owner"
  done < <(compgen -G "$pat" 2>/dev/null | sort)
done
[ "$found" = 1 ] || echo "none   claims -- no claim directory held (${claims:-${cdd#"$ROOT"/}/*.d}; status_claims= sets where)"

# ---- detached jobs: files only, never ps or pgrep (they match their own command line)
if [ -d "$dd" ] && ! safe_dir "$dd"; then
  echo "none   jobs -- $(printf '%s' "${dd#"$ROOT"/}" | clean) $NOTREAD"
elif [ -d "$dd" ]; then
  njob=0
  # One name a line, read as a line: a file named "*.log" is no glob here.
  while IFS= read -r n; do
    [[ "$n" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    p="$dd/$n.pid" r="$dd/$n.rc" l="$dd/$n.log"
    if [ -L "$p" ] || [ -L "$r" ] || [ -L "$l" ]; then
      echo "job    unread $n -- a link among its files: $NOTREAD"; njob=1; continue
    fi
    if [ -f "$r" ]; then
      a=$((now - $(mtime "$r")))
      [ "$a" -le $((since * 3600)) ] || continue
      echo "job    exited $(rfile "$r" 4096 | head -1 | clean 12) $n $(age "$a") ago"; nfin=$((nfin + 1)); njob=1
    elif [ -f "$p" ]; then
      pid="$(rfile "$p" 4096 | head -1 | tr -cd '0-9')"
      # 0 and 1 are no job's: kill -0 0 signals our own process group (review B r4).
      if [[ "$pid" =~ ^[1-9][0-9]{0,9}$ ]] && [ "$pid" -gt 1 ] && kill -0 "$pid" 2>/dev/null; then
        last=""
        [ -s "$l" ] && repo_file_ok "$l" "${roots[@]}" && last="$(tail -c 4096 "$l" | tr '\r' '\n' | sed 's/\x1b\[[0-9;]*m//g' | grep -v '^[[:space:]]*$' | tail -n 1 | clean 160)"
        echo "job    running $n $(age $((now - $(mtime "$p"))))${last:+ -- now: $last}"; nrun=$((nrun + 1)); njob=1
      else
        echo "job    died $n -- no exit status (killed?), log ${l#"$ROOT"/}"; ndied=$((ndied + 1)); njob=1
      fi
    elif [ -f "$l" ]; then
      a=$((now - $(mtime "$l")))
      [ "$a" -le $((since * 3600)) ] || continue
      echo "job    unstarted $n -- a log, no pid: its launcher failed (${l#"$ROOT"/})"; njob=1
    fi
  done < <(cd "$dd" && for f in *.pid *.rc *.log; do [ -e "$f" ] && printf '%s\n' "${f%.*}"; done | sort -u)
  [ "$njob" = 1 ] || echo "none   jobs -- nothing ran in ${dd#"$ROOT"/} in the last ${since}h"
else
  echo "none   jobs -- no detach directory (${dd#"$ROOT"/}; scripts/detach.sh writes there, DETACH_DIR moves it)"
fi

# ---- the queue
q="$(conf status_queue)"; q="${q:-.ant/queue.md}"
qrc=0; qt="$(rfile "$(abs "$q")")" || qrc=$?
if [ "$qrc" -eq 2 ]; then
  echo "none   queue -- $(printf '%s' "$q" | clean) $NOTREAD"
elif [ "$qrc" -eq 0 ]; then
  while IFS= read -r line; do
    line="$(printf '%s' "$line" | clean 300)"
    t="$(sed -E 's/^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]+//' <<<"$line")"
    case "$t" in ''|'#'*|'<!--'*) continue ;; esac
    st=open
    case "$t" in '[x] '*|'[X] '*) st="done"; t="${t:4}" ;; '[ ] '*) t="${t:4}" ;; esac
    if [ "$st" = open ] && grep -qiE 'waits?:[[:space:]]*[^[:space:]]' <<<"$t"; then st=waits; fi
    nq=$((nq + 1))
    echo "queue  $nq $st $t"
  done <<<"$qt"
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
hl="$(logs_abs)/hotfix.tsv" hrc=0
if { [ -e "$hl" ] || [ -L "$hl" ]; } && git_tracks "$hl"; then hrc=2; else ht="$(rfile "$hl")" || hrc=$?; fi
if [ "$hrc" -eq 2 ]; then
  echo "none   hotfix -- the ledger $(printf '%s' "${hl#"$ROOT"/}" | clean) $NOTREAD (or tracked by git)"
elif [ "$hrc" -eq 0 ]; then
  # awk splits on each tab: read with IFS=tab would merge the empty "skipped"
  # field of a row started with no --skipped, and lose its status. The unit
  # separator is not IFS whitespace, so read keeps empty fields.
  while IFS=$'\037' read -r sha t reason; do
    echo "hotfix $(printf '%s' "${sha:0:7}" | clean 7) open since $(printf '%s' "$t" | clean 25): $(printf '%s' "$reason" | clean)"
  done < <(awk -F'\t' -v OFS='\037' '$5 == "open" { print $1, $2, $3 }' <<<"$ht")
fi
if [ "$(approval_mode)" = human ] && [ -d .ant/work ]; then
  for d in .ant/work/*/; do
    n="$(basename "$d")"
    [[ "$n" =~ $NAME_ERE ]] && [ -f "$d/base" ] && [ ! -f "$d/approval" ] && echo "approval $n -- approval=human and not approved yet"
  done
fi

# ---- the session task list mirror (S-antchup-018): the digest a session last
# applied (ant backlog tasks --applied) against the one the plans give now.
# The list itself is the assistant's and no shell can read it; the record is
# a local file, read as the hotfix ledger is.
mf="$(logs_abs)/ant/tasks-mirror" mrc=0 mt=""
if { [ -e "$mf" ] || [ -L "$mf" ]; } && git_tracks "$mf"; then mrc=2; else mt="$(rfile "$mf" 64)" || mrc=$?; fi
mt="$(printf '%s' "$mt" | head -1 | tr -d '[:space:]')"
if [ "$mrc" -eq 1 ]; then
  echo "none   tasks -- no task list mirror recorded here (ant backlog tasks prints one; --applied <digest> records it)"
elif [ "$mrc" -ne 0 ] || ! [[ "$mt" =~ ^[0-9a-f]{16}$ ]]; then
  echo "none   tasks -- $(printf '%s' "${mf#"$ROOT"/}" | clean) not read: a link, not a regular file, over 64 bytes, tracked by git, or not 16 hex"
elif ! have python3; then
  echo "tasks  mirror unknown -- no python3 here to run the backlog counter"
else
  # ant's own counter (the plugin's copy), never a program of the repository's.
  mo="$(PYTHONDONTWRITEBYTECODE=1 python3 "$ANT_HOME/kit/scripts/_backlog_ranking.py" --root "$ROOT" --name "ant backlog" facts --tasks 2>&1)"
  cur="$(sed -n 's/^DIGEST \([0-9a-f]\{16\}\)$/\1/p' <<<"$mo" | head -1)"
  if [ -z "$cur" ]; then echo "tasks  mirror unknown -- the backlog counter gave no digest: $(tail -n 1 <<<"$mo" | clean 160)"
  elif [ "$cur" = "$mt" ]; then echo "tasks  mirror fresh $mt"
  else echo "tasks  mirror stale -- applied $mt, the plans now give $cur: run ant backlog tasks, apply it, then --applied $cur"; fi
fi

echo "ant status: $nclaim claim(s), $nrun running, $nfin finished, $ndied died, $nq queued"
}
# stderr too: a tool's error message can carry a path the repo chose.
main 2>&1 | strip_unsafe
