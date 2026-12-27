# shellcheck shell=bash
# The host's heavy slot, read by ant evidence (which takes it) and ant slot
# (which shows it and releases a land hold): S-evidence-039..045, 052..055.
# Sourced after lib.sh and ant-records.sh (cell), never executed. The caller
# sets slot_dir and slot_lock.

# Read by the callers (shellcheck sees only this file).
# shellcheck disable=SC2034
o_pid="" o_start="" o_since="" o_repo="" o_repo_id="" o_change="" o_raw=""
o_hold="" o_deadline="" o_until="" o_batch="" hold_why=""
# A land hold is stale when its deadline is further ahead than this: the
# most land_hold_minutes= allows (a clock set back, an owner file ant did not
# write).
LAND_HOLD_MAX_MIN=240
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
# The repository's identity in an owner file (repo_id=): its git common
# directory, absolute and with links resolved, so every worktree of one
# repository is the same holder (S-evidence-053/054). Empty outside one.
repo_id_here() {
  local d
  d="$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)" || d=""
  [ -n "$d" ] || return 0
  d="${d//$'\n'/ }"; cell "${d:0:300}"
}
# The owner file, read whole and bounded; 1 when there is none. A number is
# a number only as ant writes it: no sign, no leading zero (bash would read
# one as octal, S-evidence-041/055); any other value is read as none.
slot_read() {
  local k v
  o_pid="" o_start="" o_since="" o_repo="" o_repo_id="" o_change="" o_raw=""
  o_hold="" o_deadline="" o_until="" o_batch=""
  [ -f "$slot_lock/owner" ] && [ ! -L "$slot_lock/owner" ] || return 1
  o_raw="$(head -c 4096 "$slot_lock/owner" 2>/dev/null)" || return 1
  while IFS='=' read -r k v; do
    case "$k" in
      pid) [[ "$v" =~ ^[1-9][0-9]{0,9}$ ]] && o_pid="$v" ;; start) [[ "$v" =~ ^(0|[1-9][0-9]{0,19}|-)$ ]] && o_start="$v" ;;
      since) o_since="$(cell "${v:0:40}")" ;; repo) o_repo="$(cell "${v:0:300}")" ;; change) o_change="$(cell "${v:0:80}")" ;;
      repo_id) o_repo_id="$(cell "${v:0:300}")" ;;
      hold) [ "$v" != land ] || o_hold=land ;; deadline) [[ "$v" =~ ^(0|[1-9][0-9]{0,11})$ ]] && o_deadline="$v" ;;
      until) o_until="$(cell "${v:0:40}")" ;; batch) o_batch="$(cell "${v:0:300}")" ;;
    esac
  done <<<"$o_raw"
  return 0
}
# A land hold just read (S-evidence-055): 0 while it holds, 1 stale with
# hold_why saying why. Its pid is never looked at: a hold has no live process.
hold_live() {
  local now
  now="$(date +%s)"
  if [ -z "$o_deadline" ]; then hold_why="its land hold has no readable deadline"; return 1; fi
  if [ "$now" -ge "$o_deadline" ]; then hold_why="its land hold passed its deadline $o_until"; return 1; fi
  if [ $((10#$o_deadline - now)) -gt $((LAND_HOLD_MAX_MIN * 60)) ]; then hold_why="its land hold's deadline is more than $LAND_HOLD_MAX_MIN minutes ahead"; return 1; fi
  return 0
}
# The holder just read, as the waiting and BUSY lines name it.
slot_holder() {
  if [ "$o_hold" = land ]; then echo "$o_change in $o_repo until its land (since $o_since, until $o_until)"
  else echo "$o_change in $o_repo since $o_since (pid $o_pid)"; fi
}
# The slot's directory, found as ant evidence finds it (S-evidence-039):
# ANT_HEAVY_DIR, else the one a holder named to its layers in ANT_HEAVY_HELD
# ("<lock> <pid> <start>"; a layer has no XDG_RUNTIME_DIR), else
# XDG_RUNTIME_DIR or /tmp. Sets slot_dir, a trailing / dropped; 1 with a
# line when it is not an absolute path.
slot_dir_find() {
  local held_lock="${ANT_HEAVY_HELD:-}"; held_lock="${held_lock% * *}"
  if [ -n "${ANT_HEAVY_DIR:-}" ]; then slot_dir="$ANT_HEAVY_DIR"
  elif [ -n "${ANT_HEAVY_HELD:-}" ] && [ "$held_lock" != "$ANT_HEAVY_HELD" ] && [ "${held_lock%/lock}" != "$held_lock" ]; then slot_dir="${held_lock%/lock}"
  else slot_dir="${XDG_RUNTIME_DIR:-/tmp}/ant-heavy-$(id -u)"; fi
  case "$slot_dir" in /*) ;; *)
    echo "  ✗ ANT_HEAVY_DIR must be an absolute path (it is '$(cell "${slot_dir:0:120}")')"; return 1 ;; esac
  # A trailing / would make the link test follow the link.
  while [ "$slot_dir" != / ] && [ "${slot_dir%/}" != "$slot_dir" ]; do slot_dir="${slot_dir%/}"; done
  slot_lock="$slot_dir/lock"
}
# 1 with a line when <dir> is a link, not a directory of this user's, or one
# others can write in: another user could plant a live holder or a takeover.
slot_dir_ok() {  # <dir> <fix>
  if [ -L "$1" ] || [ ! -d "$1" ] || [ ! -O "$1" ] || [ -n "$(find "$1" -maxdepth 0 \( -perm -020 -o -perm -002 \) 2>/dev/null)" ]; then
    echo "  ✗ $(cell "${1:0:200}") is a link or not a directory of this user's (or others can write in it) -- $2"; return 1
  fi
}
