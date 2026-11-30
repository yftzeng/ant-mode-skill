#!/usr/bin/env bash
# ant stale <fix-string> [--deployed <sha>] -- before stating a backlog entry,
# a comment or a lesson as fact: is it already fixed, and is the fix deployed?
#
#   exit 0  fixed and deployed
#   exit 1  the string was never committed: not fixed (or fixed in other words)
#   exit 3  fixed, NOT deployed -- fixed but not deployed is not fixed
#   exit 4  fixed, deployed state unknown -- said, not assumed
#
# The deployed commit comes from --deployed, else `deployed_sha_cmd` in
# .ant/config (for example a curl of the service's version endpoint) -- run
# only in a repository you trusted (git config --global --add ant.trustedRepo
# <its top-level directory>; ant status --help says how trust is judged): the
# backlog method runs ant stale on "what next", in whatever repository the
# session is in, and a clone's .ant/config is the clone's.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

needle="${1:-}"
[ -n "$needle" ] || { echo "ant stale: give the string the fix introduced" >&2; exit 2; }
deployed=""
[ "${2:-}" = "--deployed" ] && deployed="${3:-}"
cd "$ROOT" || exit 2

# No textconv a config names, no lazy fetch: a search runs no program a
# repository's git config (a tarball's) chooses (review B r7).
fix="$(GIT_NO_LAZY_FETCH=1 git log --no-textconv -S"$needle" --reverse --format=%H 2>/dev/null | head -1)"
if [ -z "$fix" ]; then
  echo "ant stale: not found in history -- not fixed (or fixed in other words: try another string)"
  exit 1
fi
echo "  fix: $(git log -1 --format='%h %cs %s' "$fix")"

why="no --deployed, no deployed_sha_cmd"
if [ -z "$deployed" ]; then
  cmd=""
  if ! repo_trusted; then
    echo "  - not trusted: .ant/config is not read here (deployed_sha_cmd=) -- to trust this repository (your call, never the repo's): $(trust_hint)"
    why="no --deployed; .ant/config not read: this repository is not trusted"
  else
    cmd="$(conf deployed_sha_cmd)"
  fi
  if [ -n "$cmd" ]; then
    deployed="$(bash -c "$cmd" 2>/dev/null | head -1)"
    why="no --deployed; deployed_sha_cmd printed nothing"
  fi
fi
if [ -z "$deployed" ]; then
  echo "ant stale: fixed in ${fix:0:12}, deployed state unknown ($why)"
  exit 4
fi
if ! [[ "$deployed" =~ ^[0-9a-f]{7,40}$ ]]; then
  echo "ant stale: fixed in ${fix:0:12}, deployed state unknown ('$deployed' is not a commit id: a ref name would resolve to this clone, not the deploy)"
  exit 4
fi
if ! git cat-file -e "$deployed^{commit}" 2>/dev/null; then
  echo "ant stale: fixed in ${fix:0:12}, deployed state unknown ($deployed is not in this clone -- fetch first)"
  exit 4
fi
if git merge-base --is-ancestor "$fix" "$deployed"; then
  echo "ant stale: fixed in ${fix:0:12} and deployed (${deployed:0:12} contains it)"
else
  echo "ant stale: fixed in ${fix:0:12}, NOT deployed (${deployed:0:12} does not contain it)"
  exit 3
fi
