#!/usr/bin/env bash
# ant slot show | release <name> [--force "<why>"] -- the host's heavy slot
# (S-evidence-054). show: who holds it, one line. release: the project's land
# script gives back the land hold a land-bound pass kept (ant evidence
# --hold-to-land, S-evidence-052), on every way out of the land. Only the
# holding change releases its hold; --force "<why>" releases another change's
# hold and says so; a live run's lock is never removed here.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=./ant-records.sh
. "$(dirname "${BASH_SOURCE[0]}")/ant-records.sh"
# shellcheck source=./heavy-slot.sh
. "$(dirname "${BASH_SOURCE[0]}")/heavy-slot.sh"

# Set by heavy-slot.sh, declared here for shellcheck.
o_pid="" o_start="" o_since="" o_repo="" o_repo_id="" o_change="" o_raw="" o_hold="" hold_why=""
slot_dir="" slot_lock=""
usage() { echo "ant slot show | release <name> [--force \"<why>\"]" >&2; exit 2; }
sub="${1:-}"; [ $# -gt 0 ] && shift
name="" force=0 why=""
case "$sub" in
  show) [ $# -eq 0 ] || usage ;;
  release)
    name="${1:-}"; [ $# -gt 0 ] && shift
    [[ "$name" =~ $NAME_ERE ]] || { echo "ant slot: '$(cell "${name:0:80}")' is not a plain name" >&2; exit 2; }
    while [ $# -gt 0 ]; do
      case "$1" in
        --force) [ $# -ge 2 ] || usage; force=1 why="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    if [ "$force" = 1 ]; then
      case "$why" in *$'\n'*|*$'\r'*) echo "ant slot: --force takes one line" >&2; exit 2 ;; esac
      [ -n "${why//[[:space:]]/}" ] || { echo "ant slot: --force needs a reason" >&2; exit 2; }
      why="$(cell "${why:0:200}")"
    fi ;;
  *) usage ;;
esac

slot_dir_find || { echo "ant slot: FAILED (the heavy slot's directory is not an absolute path)"; exit 1; }
echo "  - slot $(cell "${slot_dir:0:200}")"
if [ ! -e "$slot_dir" ] && [ ! -L "$slot_dir" ]; then
  [ "$sub" = show ] && { echo "ant slot: FREE"; exit 0; }
  # The verdict line names it: a land script run with another ANT_HEAVY_DIR
  # or XDG_RUNTIME_DIR than its evidence run looks in another directory.
  echo "ant slot: FREE (nothing to release: no slot directory $(cell "${slot_dir:0:200}"))"; exit 0
fi
slot_dir_ok "$slot_dir" "chmod go-w it, remove it, or set ANT_HEAVY_DIR to a directory of your own" ||
  { echo "ant slot: FAILED (the heavy slot's directory is not usable)"; exit 1; }

# The lock's state, read once: free, a land hold, a live run, or stale.
judge() {
  state=free holder=""
  [ -d "$slot_lock" ] || return 0
  if ! slot_read; then
    state=unnamed holder="an unnamed run (no owner file yet)"; return 0
  fi
  holder="$(slot_holder)"
  if [ "$o_hold" = land ]; then
    if hold_live; then state=hold; else state=stale; fi
  elif slot_alive "$o_pid" "$o_start"; then state=live
  else state=stale hold_why="its run is gone"; fi
}
judge

if [ "$sub" = show ]; then
  case "$state" in
    free) echo "ant slot: FREE" ;;
    hold) echo "ant slot: LAND HOLD ($holder)" ;;
    live) echo "ant slot: HELD (by $holder)" ;;
    unnamed) echo "ant slot: HELD (by $holder)" ;;
    stale) echo "ant slot: STALE ($o_change in $o_repo: $hold_why; the next run takes it over)" ;;
  esac
  exit 0
fi

[ "$state" != free ] || { echo "ant slot: FREE (nothing to release)"; exit 0; }
if [ "$o_hold" != land ]; then
  if [ "$force" = 1 ] && [ "$state" = live ]; then
    echo "ant slot: REFUSED (a live run holds the heavy slot, $o_change in $o_repo (pid $o_pid): stop that run; --force releases only a land hold)"; exit 1
  fi
  echo "ant slot: NOT HELD by $name (the heavy slot is held by $holder; nothing released)"; exit 0
fi
# Only the holder: the same change from the same repository (its identity,
# so any worktree of it), as the own-rerun takeover judges it (S-evidence-053).
my_repo_id="$(repo_id_here)" own=0
[ "$o_change" = "$name" ] && [ -n "$my_repo_id" ] && [ "$o_repo_id" = "$my_repo_id" ] && own=1
if [ "$own" = 0 ] && [ "$force" = 0 ]; then
  echo "ant slot: NOT HELD by $name (the heavy slot is held by $holder; nothing released)"; exit 0
fi

# Under the takeover lock (S-evidence-041), and only the owner file judged:
# a lock a taker made meanwhile has another one.
judged="$o_raw" h_change="$o_change" h_repo="$o_repo" h_since="$o_since"
# Test seam (test/land-hold.test.sh), ANT_HEAVY_TEST_STALL=1: hold here, after
# the judgement, until $slot_dir/stall exists (30 s at most).
if [ "${ANT_HEAVY_TEST_STALL:-}" = 1 ]; then
  echo "  ! ANT_HEAVY_TEST_STALL=1: holding before the release (a test seam)"
  : > "$slot_dir/stall.judged"; n=0
  while [ ! -e "$slot_dir/stall" ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
fi
n=0
until mkdir "$slot_dir/takeover" 2>/dev/null; do
  # A takeover lock a killed taker left goes after a minute (as in ant evidence).
  [ -z "$(find "$slot_dir/takeover" -maxdepth 0 -mmin +1 2>/dev/null)" ] || { rmdir "$slot_dir/takeover" 2>/dev/null; continue; }
  n=$((n + 1))
  [ "$n" -lt 50 ] || { echo "ant slot: BUSY (another taker holds the takeover lock; try again)"; exit 75; }
  sleep 0.1
done
trap 'rmdir "$slot_dir/takeover" 2>/dev/null' EXIT
if [ -d "$slot_lock" ] && slot_read && [ "$o_raw" = "$judged" ]; then
  rm -rf "$slot_lock"
else
  judge
  if [ "$state" = free ]; then echo "ant slot: FREE (nothing to release)"
  else echo "ant slot: NOT HELD by $name (the heavy slot is held by $holder; nothing released)"; fi
  exit 0
fi
if [ "$own" = 1 ]; then echo "ant slot: RELEASED (the land hold of $h_change in $h_repo, since $h_since)"
else echo "ant slot: RELEASED by force (the land hold of $h_change in $h_repo, since $h_since: $why)"; fi
