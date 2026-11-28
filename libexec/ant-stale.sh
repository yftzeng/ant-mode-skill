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
# .ant/config (for example a curl of the service's version endpoint).
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

needle="${1:-}"
[ -n "$needle" ] || { echo "ant stale: give the string the fix introduced" >&2; exit 2; }
deployed=""
[ "${2:-}" = "--deployed" ] && deployed="${3:-}"
cd "$ROOT" || exit 2

fix="$(git log -S"$needle" --reverse --format=%H 2>/dev/null | head -1)"
if [ -z "$fix" ]; then
  echo "ant stale: not found in history -- not fixed (or fixed in other words: try another string)"
  exit 1
fi
echo "  fix: $(git log -1 --format='%h %cs %s' "$fix")"

if [ -z "$deployed" ]; then
  cmd="$(conf deployed_sha_cmd)"
  [ -n "$cmd" ] && deployed="$(bash -c "$cmd" 2>/dev/null | head -1)"
fi
if [ -z "$deployed" ]; then
  echo "ant stale: fixed in ${fix:0:12}, deployed state unknown (no --deployed, no deployed_sha_cmd)"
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
