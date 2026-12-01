#!/usr/bin/env bash
# ant stale <fix-string> [--deployed <sha>] -- before stating a backlog entry,
# a comment or a lesson as fact: is it already fixed, and is the fix deployed?
#
#   exit 0  fixed and deployed
#   exit 1  the string was never committed: not fixed (or fixed in other words)
#   exit 3  fixed, NOT deployed -- fixed but not deployed is not fixed
#   exit 4  fixed, deployed state unknown -- said, not assumed; or the history
#           could not be searched (fixed or not is unknown): a search git
#           could not finish, HEAD on no commit while some ref exists, or a
#           string a shallow clone does not find (a repository with no ref at
#           all is exit 1)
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

# S-antchup-013: a trusted repository's .ant/config is its policy; one not read stops here.
trusted=""; if repo_trusted; then conf_guard; trusted=1; fi
# In a repository you have not trusted git fetches nothing: a fetch runs what
# the repository's git config (a tarball's) names, such as core.sshCommand
# (review B r8). In yours, a partial clone fetches what the search needs.
[ -n "$trusted" ] || export GIT_NO_LAZY_FETCH=1
if ! git rev-parse -q --verify HEAD > /dev/null 2>&1; then
  # No commit anywhere is no history; HEAD on no commit while other refs hold
  # history (an orphan branch, a remote HEAD naming a missing branch) is not
  # searchable from HEAD: unknown, never "not fixed" (review B r10).
  if [ -z "$(git for-each-ref --count=1 --format='%(refname)' 2>/dev/null)" ]; then
    echo "ant stale: not found in history -- not fixed (the repository has no commits)"
    exit 1
  fi
  echo "ant stale: HEAD names no commit while other refs hold history -- whether it is fixed is unknown (check out the branch first)"
  exit 4
fi
# No textconv, no signature check, no order file, no mailmap (--no-use-mailmap:
# the spelling git has had since 1.8.2): the search runs
# no program and reads no file a config names -- a gpg.program, a FIFO or
# /dev/zero as diff.orderFile or mailmap.file (review B r7, r8, r9). git's own
# status is read: a search git could not finish (a partial clone that may not
# fetch, missing objects) is no answer, never "not fixed".
found="$(git log --no-textconv --no-show-signature --no-use-mailmap -O/dev/null -S"$needle" --reverse --format=%H 2>/dev/null)"; src=$?
fix="${found%%$'\n'*}"
if [ "$src" -ne 0 ]; then
  note=""; [ -n "$trusted" ] || note="; in a repository not trusted git fetches nothing, so a partial clone cannot be searched"
  echo "ant stale: the history could not be searched (git log exit $src$note) -- whether it is fixed is unknown"
  exit 4
fi
if [ -z "$fix" ]; then
  # A shallow clone lacks the history before its cut: absent is unknown there.
  if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
    hint=""; [ -z "$trusted" ] || hint=": git fetch --unshallow"
    echo "ant stale: not found in this shallow clone's history -- whether it is fixed is unknown (the history before the cut is not here$hint)"
    exit 4
  fi
  echo "ant stale: not found in history -- not fixed (or fixed in other words: try another string)"
  exit 1
fi
# The subject is the repository's text: capped, through the filter ant status uses.
echo "  fix: $(git log -1 --no-show-signature --no-use-mailmap --format='%h %cs %s' "$fix" | head -c 300 | strip_unsafe)"

why="no --deployed, no deployed_sha_cmd"
if [ -z "$deployed" ]; then
  cmd=""
  if [ -z "$trusted" ]; then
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
  echo "ant stale: fixed in ${fix:0:12}, deployed state unknown ('$(printf '%s' "${deployed:0:40}" | LC_ALL=C tr -cd '[:alnum:] ._/:-')' is not a commit id: a ref name would resolve to this clone, not the deploy)"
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
