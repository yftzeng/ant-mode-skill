#!/usr/bin/env bash
# ant post-deploy [--expect <sha>] -- after a deploy lands: the commit the
# service reports is the one shipped (HEAD unless --expect), and the repo's own
# check passes against it.
#
# .ant/config:
#   deployed_sha_cmd=<command>   prints the deployed commit (shared with ant stale)
#   post_deploy=<command>        the repo's post-deploy check; runs with
#                                EXPECT_SHA=<full expected commit> exported
#   deployed_wait=<seconds>      read the deployed commit again every 3 s until
#                                it is the expected one (default 0: read once)
#
# Fails closed: no deployed_sha_cmd, one that prints nothing or something that
# is not a commit id (7-40 hex -- "dev", "HEAD", a tag would resolve), a commit
# not in this clone, another commit deployed (the check does not run), no
# post_deploy, or a check that exits non-zero. The check's output goes to
# post-deploy.log under the logs directory.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fail() { echo "ant post-deploy: FAILED ($*)"; exit 1; }

expect="HEAD"
while [ $# -gt 0 ]; do
  case "$1" in
    --expect) [ -n "${2:-}" ] || fail "--expect needs a commit"; expect="$2"; shift 2 ;;
    *) fail "unknown argument '$1' -- usage: ant post-deploy [--expect <sha>]" ;;
  esac
done
cd "$ROOT" || exit 2
want="$(git rev-parse -q --verify "$expect^{commit}" 2>/dev/null)" ||
  fail "$expect is not a commit in this clone"

cmd="$(conf deployed_sha_cmd)"
[ -n "$cmd" ] || fail "no deployed_sha_cmd= in .ant/config -- nothing can read what is deployed"
wait_s="$(conf deployed_wait)"
case "$wait_s" in ''|*[!0-9]*) wait_s=0 ;; esac
# Inside the wait an unreadable answer is "not yet": mid-flip the service can
# refuse the connection or answer 502. The last reason is the one reported.
start=$SECONDS have="" why=""
while :; do
  got="$(bash -c "$cmd" 2>/dev/null | head -1 | tr -d '[:space:]')"
  have="" why=""
  if [ -z "$got" ]; then why="deployed_sha_cmd printed nothing -- the deployed commit could not be read"
  # A ref name would resolve too: an unstamped build reporting "dev" must not
  # pass because this clone has a dev branch.
  elif ! [[ "$got" =~ ^[0-9a-f]{7,40}$ ]]; then why="deployed_sha_cmd printed '$got', not a commit id (7-40 hex)"
  else
    have="$(git rev-parse -q --verify "$got^{commit}" 2>/dev/null)" ||
      fail "deployed $got is not in this clone -- fetch first"
    [ "$have" = "$want" ] && break
  fi
  [ $((SECONDS - start)) -lt "$wait_s" ] || break
  sleep 3
done
[ -n "$have" ] || fail "$why"
echo "  deployed: $(git log -1 --format='%h %cs %s' "$have")"
[ "$have" = "$want" ] ||
  fail "deployed ${have:0:12} is not the expected ${want:0:12} after $((SECONDS - start))s -- the deploy did not land, or another one followed"

check="$(conf post_deploy)"
[ -n "$check" ] || fail "no post_deploy= in .ant/config -- nothing checks what was deployed"
log="$(logs_abs)/post-deploy.log"
mkdir -p "$(dirname "$log")"
EXPECT_SHA="$want" bash -c "$check" > "$log" 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then
  # Every failing line, then the last one: a tail alone can miss a failure
  # reported early in a long check.
  { grep -E '✗|FAIL|ERROR' "$log" | head -n 20; tail -n 1 "$log"; } | sed 's/^/    /'
  fail "post_deploy rc=$rc -- ${log#"$ROOT"/}"
fi
echo "  ✓ post_deploy -- ${log#"$ROOT"/}"
echo "    $(tail -n 1 "$log")"
echo "ant post-deploy: PASS (deployed ${have:0:7}; post_deploy rc=0)"
