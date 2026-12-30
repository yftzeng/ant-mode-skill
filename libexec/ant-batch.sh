#!/usr/bin/env bash
# ant batch changes | bisect -- <check...>   (feature: batch)
#
# A batch: the first-parent commits since the newest one whose tree has a
# passing verdict of the full run's layer (ant verdict). A repository that
# gates each change alone and its mainline once per batch asks, when that run
# is red, which change broke it:
#
#   ant batch changes                 the batch, oldest first, with each commit's trailers
#   ant batch bisect -- <check...>    the first commit of the batch on which <check> fails
#
# bisect runs <check> at commits of the batch in the scratch worktree
# <parent>/<repo>-wt-bisect: made (plain, detached) and removed, unless it
# exists -- then it must be a clean worktree of this repository, and is kept
# (make it first when the check needs more than a checkout, e.g. a database).
# Binary search, since each change lands as one commit on the first-parent
# line. It assumes <check> passes on the green base and fails on HEAD, and
# refuses when either does not hold. A probe that gives no verdict stops it
# with no culprit: the check left the worktree dirty, exited 124 or more
# (timed out, cannot test, not run, killed), or exited non-zero with a line
# matching batch_noverdict= (a guard that refused to run it). One bisect per
# repository: a lock in the git common directory, refused, never waited on.
#
# .ant/config, read only in a repository the user trusts (ant.trustedRepo):
#   batch_layer=      the full run's verdict layer (default ci)
#   batch_trailers=   comma list of trailer keys shown per commit (default Change)
#   batch_noverdict=  ERE: an output line of a failed check that means "no verdict"
# BATCH_LIMIT (1-10000, default 200): how many first-parent commits are searched.
# ant batch runs no command from .ant/config; the check is the caller's.
# Exit: 0 listed / culprit named; 2 refused, usage, or no culprit; 130 interrupted.
set -uo pipefail
# The repository is the one the command runs in: a GIT_DIR exported by a hook
# would point every git call of the bisect, checkout included, at the main
# checkout (review r1 opus M3).
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

me="ant batch"
usage() { sed -n '9,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die() { printf '%s\n' "$me: $*" | strip_unsafe; exit 2; }
sub="${1:-}"
case "$sub" in changes|bisect) shift ;; *) usage ;; esac
if [ "$sub" = changes ]; then [ $# = 0 ] || usage
else
  [ "${1:-}" = -- ] && shift
  [ $# -ge 1 ] || usage
fi

repo_trusted || die "this repository is not trusted -- its .ant/config is not read; trust it with: $(trust_hint)"
LAYER="$(conf batch_layer)"; LAYER="${LAYER:-ci}"
[[ "$LAYER" =~ ^[a-z][a-z0-9-]{0,31}$ ]] || die "batch_layer=$LAYER is not a layer name ([a-z][a-z0-9-]{0,31})"
TRAILERS="$(conf batch_trailers)"; TRAILERS="${TRAILERS:-Change}"
[[ "$TRAILERS" =~ ^[A-Za-z][A-Za-z0-9-]*(,[A-Za-z][A-Za-z0-9-]*)*$ ]] || die "batch_trailers=$TRAILERS is not a comma list of trailer keys"
NOVERDICT="$(conf batch_noverdict)"
if [ -n "$NOVERDICT" ]; then
  grep -E -- "$NOVERDICT" < /dev/null > /dev/null 2>&1; [ $? != 2 ] || die "batch_noverdict=$NOVERDICT is not an ERE grep -E reads"
fi
LIMIT="${BATCH_LIMIT:-200}"
[[ "$LIMIT" =~ ^[1-9][0-9]{0,4}$ ]] && [ "$LIMIT" -le 10000 ] || die "BATCH_LIMIT=$LIMIT is not a count of 1-10000"
# %(trailers:key=A,key=B,...): the keys batch_trailers= names, on one line.
TFMT="%(trailers:key=${TRAILERS//,/,key=},separator=%x20,unfold)"

subject() { git log -1 --format='%h %s' "$1" | strip_unsafe; }
trailers() { git log -1 --format="  $TFMT" "$1" | strip_unsafe | sed '/^  $/d'; }

# The newest first-parent ancestor of HEAD (HEAD included) within LIMIT whose
# tree has a passing verdict of LAYER; rc 1 when none.
last_green() {
  local c t
  while IFS= read -r c; do
    t="$(git rev-parse "$c^{tree}")"
    if bash "$ANT_HOME/libexec/ant-verdict.sh" check "$LAYER" "$t" > /dev/null 2>&1; then printf '%s\n' "$c"; return 0; fi
  done < <(git rev-list --first-parent -n "$LIMIT" HEAD)
  return 1
}

cmd_changes() {
  local g c n
  if ! g="$(last_green)"; then
    echo "batch: no tree among the last $LIMIT commits has a passing $LAYER verdict -- every one of them is in the batch"
    git log --first-parent -n "$LIMIT" --format='  %h %s' HEAD | strip_unsafe
    echo "$me: $(git rev-list --first-parent -n "$LIMIT" HEAD | wc -l | tr -d ' ') commit(s), no green base"
    return 0
  fi
  if [ "$g" = "$(git rev-parse HEAD)" ]; then
    echo "$me: the batch is empty -- HEAD's tree has a passing $LAYER verdict"
    return 0
  fi
  echo "batch: since $(subject "$g") (its tree has a passing $LAYER verdict)"
  n=0
  while IFS= read -r c; do
    echo "  $(subject "$c")"
    trailers "$c" | sed 's/^/    /'
    n=$((n + 1))
  done < <(git rev-list --first-parent --reverse "$g..HEAD")
  echo "$me: $n commit(s) since $(git rev-parse --short "$g")"
}

cmd_bisect() {
  local g lo hi mid sha gc orig="" lock lp wtl
  own=0 wt="" log="" lock=""
  g="$(last_green)" || { echo "batch: no green base to bisect from (ant batch changes)"; echo "$me bisect: FAILED"; exit 2; }
  commits=()
  while IFS= read -r sha; do commits+=("$sha"); done < <(git rev-list --first-parent --reverse "$g..HEAD")
  [ "${#commits[@]}" -gt 0 ] || { echo "batch: the batch is empty -- nothing to bisect"; echo "$me bisect: FAILED"; exit 2; }
  wt="$(dirname "$ROOT")/$(basename "$ROOT")-wt-bisect"
  gc="$(git_common_real "$ROOT")" || { echo "batch: this repository's git directory cannot be resolved"; echo "$me bisect: FAILED"; exit 2; }
  # One bisect per repository: a second one would probe in the first one's
  # worktree while it moves (review r1 opus M2). Refused, never waited on.
  lock="$gc/ant-batch-bisect.lock"
  if ! mkdir "$lock" 2> /dev/null; then
    lp="$(head -c 20 "$lock/pid" 2> /dev/null | tr -cd '0-9')"
    if [ -n "$lp" ] && kill -0 "$lp" 2> /dev/null; then
      echo "batch: another bisect holds $lock (pid $lp, running) -- wait for it" | strip_unsafe
    else
      echo "batch: $lock is held (pid ${lp:-none}, not running here) -- if no bisect runs, remove it: rm -f $lock/pid; rmdir $lock" | strip_unsafe
    fi
    echo "$me bisect: FAILED"; exit 2
  fi
  echo "$$" > "$lock/pid"
  # Set before anything is made, so an interrupt at any point removes what this
  # run made, puts a kept worktree back, and gives back the lock.
  cleanup() {
    if [ "$own" = 1 ]; then
      git worktree remove --force "$wt" > /dev/null 2>&1 || echo "batch: $wt could not be removed -- remove it: git worktree remove --force $wt" | strip_unsafe
    elif [ -n "$orig" ] && [ -z "$(git -C "$wt" status --porcelain 2> /dev/null)" ]; then
      git -C "$wt" checkout -q "$orig" 2> /dev/null || echo "batch: $wt is left at $(git -C "$wt" rev-parse --short HEAD 2> /dev/null), not back on $orig" | strip_unsafe
    elif [ -n "$orig" ]; then
      echo "batch: $wt is left dirty at $(git -C "$wt" rev-parse --short HEAD 2> /dev/null); it was on $orig" | strip_unsafe
    fi
    [ -z "$log" ] || rm -f "$log"
    # Only this run's lock: a second pass (a signal during cleanup) must not
    # remove a lock another bisect took meanwhile.
    if [ "$(head -c 20 "$lock/pid" 2> /dev/null)" = "$$" ]; then rm -f "$lock/pid"; rmdir "$lock" 2> /dev/null; fi
  }
  stop() { cleanup; trap - INT TERM HUP; echo "$me bisect: FAILED"; exit 2; }
  trap 'cleanup; trap - INT TERM HUP; echo "batch: interrupted"; echo "$me bisect: FAILED"; exit 130' INT TERM HUP
  log="$(mktemp "${TMPDIR:-/tmp}/ant-batch.XXXXXX")" || { echo "batch: no temporary file for the check's output"; stop; }
  if [ ! -e "$wt" ] && [ ! -L "$wt" ]; then
    own=1
    if ! git worktree add -q --detach "$wt" HEAD > "$log" 2>&1; then
      own=0; echo "batch: git worktree add $wt failed: $(head -1 "$log" | strip_unsafe)"; stop
    fi
  else
    # A worktree of this repository that git lists: a link, another
    # repository's checkout or a copy of another worktree is refused.
    if [ -L "$wt" ] || [ "$(git_common_real "$wt" 2>/dev/null)" != "$gc" ] || [ "$(git -C "$wt" rev-parse --show-toplevel 2>/dev/null)" != "$(real_dir "$wt")" ] \
      || ! { wtl="$(git worktree list --porcelain)" && grep -qxF "worktree $(real_dir "$wt")" <<<"$wtl"; }; then
      echo "batch: $wt is not a worktree of this repository" | strip_unsafe; stop
    fi
    [ -z "$(git -C "$wt" status --porcelain 2> /dev/null)" ] || { echo "batch: $wt has uncommitted work" | strip_unsafe; stop; }
    orig="$(git -C "$wt" symbolic-ref -q --short HEAD || git -C "$wt" rev-parse HEAD)"
  fi
  # <sha> <check...> -> 0 pass, 1 fail; a probe with no verdict stops here.
  verdict_at() {
    local s="$1" r=0 line; shift
    git -C "$wt" checkout -q --detach "$s" 2> /dev/null || { echo "batch: $(git rev-parse --short "$s") cannot be checked out in $wt"; stop; }
    (cd "$wt" && "$@") > "$log" 2>&1 < /dev/null || r=$?
    # Dirt would ride along into the next commit (git carries it when it can).
    if [ -n "$(git -C "$wt" status --porcelain 2> /dev/null)" ]; then
      echo "batch: the check left $wt dirty at $(git rev-parse --short "$s") -- make the check clean up after itself"; stop
    fi
    # 124 (timeout(1) expired), 125 (git bisect run's "cannot test"), 126-255
    # (not run, or killed: a signal, OOM): no answer about the commit
    # (review r1 opus M1, r2 opus M1).
    if [ "$r" -ge 124 ]; then
      echo "batch: the check gave no verdict at $(git rev-parse --short "$s"): exit $r (timed out, cannot test, not run or killed) -- rerun the bisect"; stop
    fi
    if [ "$r" != 0 ] && [ -n "$NOVERDICT" ] && line="$(grep -E -m 1 -- "$NOVERDICT" "$log")"; then
      echo "batch: the check gave no verdict at $(git rev-parse --short "$s"): $(printf '%s\n' "$line" | strip_unsafe) -- rerun the bisect once that clears"
      stop
    fi
    [ "$r" = 0 ]
  }
  tail_log() { echo "  the check's last lines:"; tail -n 5 "$log" | strip_unsafe | sed 's/^/    /'; }
  echo "batch: ${#commits[@]} commit(s) since $(git rev-parse --short "$g"); checking the ends"
  if ! verdict_at "$g" "$@"; then
    echo "batch: the check fails on the green base $(git rev-parse --short "$g") too -- it does not tell the batch apart"; tail_log; stop
  fi
  if verdict_at "${commits[${#commits[@]}-1]}" "$@"; then
    echo "batch: the check passes on HEAD -- it is not what turned the batch red"; tail_log; stop
  fi
  lo=-1 hi=$(( ${#commits[@]} - 1 ))   # the check passes at lo (-1 = the base), fails at hi
  while (( hi - lo > 1 )); do
    mid=$(( (lo + hi) / 2 ))
    if verdict_at "${commits[$mid]}" "$@"; then lo=$mid; echo "  pass  $(subject "${commits[$mid]}")"
    else hi=$mid; echo "  FAIL  $(subject "${commits[$mid]}")"; fi
  done
  sha="${commits[$hi]}"
  cleanup; trap - INT TERM HUP
  echo "batch: first red commit $(subject "$sha")"
  trailers "$sha"
  echo "  revert: git revert --no-commit $(git rev-parse --short "$sha") && scripts/commit.sh -F - -- <paths>; or fix forward"
  echo "$me bisect: OK"
}

case "$sub" in
  changes) cmd_changes ;;
  bisect) cmd_bisect "$@" ;;
esac
