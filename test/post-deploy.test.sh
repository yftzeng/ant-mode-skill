#!/usr/bin/env bash
# ant post-deploy and its doctor notices, in a throwaway repo. The deployed
# commit is a file the test writes; the check is a one-line command.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/repo"
mkdir -p "$R"
cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo one > f && git add f && git commit -q --no-verify -m one
OLD="$(git rev-parse HEAD)"
echo two > f && git commit -q --no-verify -am two
# shellcheck disable=SC2034 # read inside check strings
HEAD_SHA="$(git rev-parse HEAD)"
"$ANT" init >/dev/null 2>&1
printf '/.deployed\n/got\n/.reads\n' >> .git/info/exclude
cfg() {  # <deployed_sha_cmd> <post_deploy>
  sed -i.bak '/^deployed_sha_cmd=/d; /^post_deploy=/d' .ant/config && rm -f .ant/config.bak
  printf 'deployed_sha_cmd=%s\npost_deploy=%s\n' "$1" "$2" >> .ant/config
}
# shellcheck disable=SC2034 # read inside check strings
LOG=.ant/work/logs/post-deploy.log

# @S-post-deploy-001
git rev-parse --short=7 HEAD > .deployed
cfg 'cat .deployed' 'echo "$EXPECT_SHA" > got; echo check ran'
check "post-deploy: HEAD deployed and the check passing is a PASS" \
  '"$ANT" post-deploy > "$T/a1" 2>&1 && last "$T/a1" | grep -qx "ant post-deploy: PASS (deployed ${HEAD_SHA:0:7}; post_deploy rc=0)"'
check "post-deploy: the check gets the full expected commit as EXPECT_SHA" '[ "$(cat got)" = "$HEAD_SHA" ]'
check "post-deploy: the check's output is in post-deploy.log, and its last line is printed" 'grep -q "check ran" "$LOG" && grep -q "check ran" "$T/a1"'
check "post-deploy: an argument other than --expect fails, it is not ignored" \
  '! "$ANT" post-deploy 0000000 > "$T/a3" 2>&1 && grep -q "0000000" "$T/a3" && last "$T/a3" | grep -q FAILED'
echo "$OLD" > .deployed; rm -f got
check "post-deploy: --expect checks that commit instead of HEAD" \
  '"$ANT" post-deploy --expect "${OLD:0:9}" > "$T/a2" 2>&1 && [ "$(cat got)" = "$OLD" ]'

# @S-post-deploy-002
# @N-post-deploy-001
rm -f got
check "post-deploy: another commit deployed fails naming both, and the check does not run" \
  '! "$ANT" post-deploy > "$T/b1" 2>&1 && grep -q "${OLD:0:7}" "$T/b1" && grep -q "${HEAD_SHA:0:7}" "$T/b1" && [ ! -e got ] && last "$T/b1" | grep -q "^ant post-deploy: FAILED"'

# @S-post-deploy-003
git rev-parse HEAD > .deployed
cfg '' 'true'
check "post-deploy: no deployed_sha_cmd fails and names it" \
  '! "$ANT" post-deploy > "$T/c1" 2>&1 && grep -q "no deployed_sha_cmd=" "$T/c1"'
cfg 'true' 'true'
check "post-deploy: a deployed_sha_cmd that prints nothing fails" \
  '! "$ANT" post-deploy > "$T/c2" 2>&1 && grep -q "printed nothing" "$T/c2"'
git branch dev
for ref in dev HEAD null; do
  cfg "echo $ref" 'true'
  check "post-deploy: \"$ref\" from deployed_sha_cmd is not a commit id" \
    '! "$ANT" post-deploy > "$T/c6" 2>&1 && grep -q "not a commit id" "$T/c6"'
done
cfg 'echo 0123456789abcdef0123456789abcdef01234567' 'true'
check "post-deploy: a commit not in this clone fails and says fetch" \
  '! "$ANT" post-deploy > "$T/c3" 2>&1 && grep -q "not in this clone" "$T/c3"'
cfg 'cat .deployed' ''
check "post-deploy: no post_deploy fails: nothing checks the deploy" \
  '! "$ANT" post-deploy > "$T/c4" 2>&1 && grep -q "post_deploy" "$T/c4" && last "$T/c4" | grep -q FAILED'
check "post-deploy: an --expect that is not a commit fails" \
  'cfg "cat .deployed" true; ! "$ANT" post-deploy --expect nosuchref > "$T/c5" 2>&1 && grep -q "nosuchref" "$T/c5"'

# @S-post-deploy-004
cfg 'cat .deployed' 'echo "✗ the-reason"; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "ok $i"; done; echo summary; exit 3'
check "post-deploy: a failing check fails with its status and shows its log tail" \
  '! "$ANT" post-deploy > "$T/d1" 2>&1 && grep -q "the-reason" "$T/d1" && grep -q "summary" "$T/d1" && last "$T/d1" | grep -q "rc=3"'

# @S-post-deploy-005
cfg '' ''
check "doctor: an empty slot is a notice, not a problem" \
  '"$ANT" doctor > "$T/e1" 2>&1; grep -q "^  - .*deployed_sha_cmd" "$T/e1" && grep -q "^  - .*post_deploy" "$T/e1" && ! grep -q "✗.*post_deploy" "$T/e1"'
cfg 'cat .deployed' 'true'
check "doctor: a filled slot says so" \
  '"$ANT" doctor > "$T/e2" 2>&1; grep -q "✓ .*post_deploy" "$T/e2"'

# @S-post-deploy-006
printf '%s\n' "$OLD" > .deployed; rm -f .reads
cfg 'n=$(cat .reads 2>/dev/null || echo 0); echo $((n+1)) > .reads; [ "$n" -ge 1 ] && git rev-parse HEAD || cat .deployed' 'true'
check "post-deploy: with no deployed_wait it reads once and fails" \
  '! "$ANT" post-deploy > "$T/w1" 2>&1 && [ "$(cat .reads)" = 1 ]'
rm -f .reads; printf 'deployed_wait=10\n' >> .ant/config
check "post-deploy: deployed_wait reads again until the deploy flips" \
  '"$ANT" post-deploy > "$T/w2" 2>&1 && [ "$(cat .reads)" = 2 ] || { cat "$T/w2"; false; }'
rm -f .reads
cfg 'n=$(cat .reads 2>/dev/null || echo 0); echo $((n+1)) > .reads; [ "$n" -ge 1 ] && git rev-parse HEAD || echo' 'true'
check "post-deploy: an empty read inside deployed_wait is not yet, not a failure" \
  '"$ANT" post-deploy > "$T/w4" 2>&1 && [ "$(cat .reads)" = 2 ] || { cat "$T/w4"; false; }'
cfg 'echo' 'true'; sed -i.bak 's/^deployed_wait=.*/deployed_wait=4/' .ant/config && rm -f .ant/config.bak
check "post-deploy: reads that stay empty fail when the wait runs out, with the reason" \
  '! "$ANT" post-deploy > "$T/w5" 2>&1 && grep -q "printed nothing" "$T/w5"'
cfg 'cat .deployed' 'true'
check "post-deploy: a deploy that never flips fails when the wait runs out, naming both" \
  '! "$ANT" post-deploy > "$T/w3" 2>&1 && grep -q "${OLD:0:7}" "$T/w3" && grep -qE "after [4-9][0-9]*s" "$T/w3"'

echo "post-deploy.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
