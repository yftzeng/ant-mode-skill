#!/usr/bin/env bash
# ant hotfix and its doctor / push-scope notices, in a throwaway repo.
# shellcheck disable=SC2016 # the check strings are eval'd later
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/repo"
mkdir -p "$R" && cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo one > f && git add f && git commit -q --no-verify -m one
"$ANT" init >/dev/null 2>&1
L=.ant/work/logs/hotfix.tsv
# shellcheck disable=SC2034 # read inside check strings
SHA="$(git rev-parse HEAD)"

# @S-hotfix-001
check "hotfix start: no reason is refused and records nothing" \
  '! "$ANT" hotfix start > "$T/h0" 2>&1 && [ ! -s "$L" ]'
check "hotfix start: records HEAD, the reason and what it skipped, open" \
  '"$ANT" hotfix start "login 500 for every tenant" --skipped "ci-fast,functional" > "$T/h1" 2>&1 && last "$T/h1" | grep -qx "ant hotfix: ${SHA:0:7} open" && awk -F"\t" -v s="$SHA" "\$1==s && \$3==\"login 500 for every tenant\" && \$4==\"ci-fast,functional\" && \$5==\"open\"" "$L" | grep -q .'

# @S-hotfix-003
check "doctor: an open hotfix is a warning naming sha, age and reason; doctor stays green" \
  '"$ANT" doctor > "$T/d1" 2>&1 && grep -q "^  ! hotfix ${SHA:0:7} open 0h: login 500 for every tenant" "$T/d1"'
git remote add origin "$R" 2>/dev/null; git update-ref refs/remotes/origin/main HEAD~0
echo two > f && git commit -q --no-verify -am two
check "push-scope: lists the open hotfix" \
  '"$ANT" push-scope origin/main > "$T/p1" 2>&1; grep -q "hotfix ${SHA:0:7} open" "$T/p1"'
check "hotfix clear: no hotfix_full_gate leaves it open and says so" \
  '! "$ANT" hotfix clear "$SHA" > "$T/c0" 2>&1 && grep -q "hotfix_full_gate" "$T/c0" && grep -q "	open$" "$L"'
printf 'hotfix_full_gate=exit 1\n' >> .ant/config
check "hotfix clear: a failing full gate leaves it open" \
  '! "$ANT" hotfix clear "$SHA" > "$T/c1" 2>&1 && grep -q "gate failed" "$T/c1" && grep -q "	open$" "$L"'
# Retroactive security review round 3: the full gate ran in the caller's
# environment, so a variable could change what it checks.
sed -i.bak 's/^hotfix_full_gate=.*/hotfix_full_gate=[ -n "${PROBE_HOTFIX_ENV:-}${GNUMAKEFLAGS:-}" ] \&\& exit 0; exit 1/' .ant/config && rm -f .ant/config.bak
check "hotfix clear: the full gate sees only the allow-listed environment" \
  '! PROBE_HOTFIX_ENV=1 GNUMAKEFLAGS=i "$ANT" hotfix clear "$SHA" > "$T/c9" 2>&1 && grep -q "	open$" "$L"'
sed -i.bak 's/^hotfix_full_gate=.*/hotfix_full_gate=true/' .ant/config && rm -f .ant/config.bak
# @N-hotfix-001
git checkout -q --detach HEAD~1 && git commit -q --no-verify --allow-empty -m side
SIDE="$(git rev-parse HEAD)"
"$ANT" hotfix start "side fix" > /dev/null 2>&1
git checkout -q -
check "hotfix status: an open row with no --skipped is listed (an empty field is not merged away)" \
  '"$ANT" hotfix status > "$T/st" 2>&1 && grep -qx "  ${SIDE:0:7} open since [0-9T:-]*Z: side fix" "$T/st" && last "$T/st" | grep -qx "ant hotfix: 2 open"'
"$ANT" hotfix start $'title\033]0;set\007 and \033[2J clear' > /dev/null 2>&1
check "hotfix status: ledger text reaches the terminal with no control character" \
  '"$ANT" hotfix status > "$T/st2" 2>&1 && grep -q "title\]0;set and \[2J clear" "$T/st2" && ! LC_ALL=C grep -q $'"'"'\033'"'"' "$T/st2"'
"$ANT" hotfix start $'csi\302\233[2J nel\302\205 rlo\342\200\256 ls\342\200\250 end' > /dev/null 2>&1
check "hotfix status: no C1, bidi or line-separator character either, as ant status (review B r3)" \
  '"$ANT" hotfix status > "$T/st3" 2>&1 && grep -q "csi\[2J nel rlo ls end" "$T/st3" && ! LC_ALL=C grep -q $'"'"'\302[\200-\237]\|\342\200[\250-\256]'"'"' "$T/st3"'
awk -F'\t' -v OFS='\t' '$3 !~ /^(title|csi)/' "$L" > "$L.tmp" && mv "$L.tmp" "$L"
check "hotfix clear: a HEAD that does not contain the hotfix leaves it open" \
  '! "$ANT" hotfix clear "$SIDE" > "$T/c2" 2>&1 && grep -q "does not contain" "$T/c2" && awk -F"\t" -v s="$SIDE" "\$1==s && \$5==\"open\"" "$L" | grep -q .'
check "hotfix clear: a passing gate on a HEAD that contains it closes it with HEAD and a time" \
  '"$ANT" hotfix clear "$SHA" > "$T/c3" 2>&1 && last "$T/c3" | grep -q "^ant hotfix: ${SHA:0:7} closed" && awk -F"\t" -v s="$SHA" -v h="$(git rev-parse HEAD)" "\$1==s && \$5 ~ (\"^closed \" h \" \")" "$L" | grep -q .'
check "doctor: a closed hotfix is not warned about" \
  '"$ANT" doctor > "$T/d2" 2>&1; ! grep -q "hotfix ${SHA:0:7} open" "$T/d2"'

# @S-hotfix-004
printf '%s\t%s\t%s\t%s\t%s\n' "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef" "2020-01-01T00:00:00Z" "old fix" "ci-fast" "open" >> "$L"
check "doctor: an open hotfix older than hotfix_max_days is a problem" \
  '! "$ANT" doctor > "$T/d3" 2>&1 && grep -q "✗ hotfix deadbee open [0-9]*h: old fix -- older than 2 days" "$T/d3"'
sed -i.bak '$d' "$L" && rm -f "$L.bak"
awk -F"\t" -v OFS="\t" -v s="$SIDE" '$1==s { $5="closed x 2020-01-01T00:00:00Z" } { print }' "$L" > "$L.new" && mv "$L.new" "$L"

# @S-hotfix-002
check "doctor: no hotfix_lane is a notice" '"$ANT" doctor > "$T/l0" 2>&1; grep -q "^  - no hotfix_lane" "$T/l0"'
printf 'echo deploying\n' > lane.sh
printf 'hotfix_lane=lane.sh\n' >> .ant/config
check "doctor: a lane without a secret_scan is a problem" \
  '! "$ANT" doctor > "$T/l1" 2>&1 && grep -q "✗ hotfix_lane lane.sh: no secret_scan= is set" "$T/l1"'
printf 'secret_scan=scan-diff\n' >> .ant/config
check "doctor: a lane that does not run the secret scan or the post-deploy check is a problem for each" \
  '! "$ANT" doctor > "$T/l2" 2>&1 && grep -q "✗ hotfix_lane lane.sh does not run the secret scan (scan-diff)" "$T/l2" && grep -q "✗ hotfix_lane lane.sh does not run ant post-deploy" "$T/l2"'
printf 'git diff a b | scan-diff\nant post-deploy --expect x\n' > lane.sh
check "doctor: a lane that runs both is confirmed" \
  '"$ANT" doctor > "$T/l3" 2>&1; grep -q "✓ hotfix_lane lane.sh runs the secret scan and ant post-deploy" "$T/l3"'

# @S-hotfix-005
# A floored hotfix ships without a security review and stays owed until one lands.
printf 'tier4_paths=^auth/\n' >> .ant/config; git add .ant/config; git commit -q --no-verify -m policy
mkdir -p auth; echo fix > auth/login.py; git add auth/login.py; git commit -q --no-verify -m "fix: login"
HF="$(git rev-parse HEAD)"
"$ANT" hotfix start "login broken" > /dev/null 2>&1
check "hotfix clear: a floored hotfix with no security review stays open and says it is owed" \
  '! "$ANT" hotfix clear "$HF" > "$T/c5" 2>&1 && grep -q "security review" "$T/c5" && awk -F"\t" -v s="$HF" "\$1==s && \$5==\"open\"" "$L" | grep -q .'
printf '%s\thotfix review\n' "$HF" > .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv
git commit -q --no-verify -m "chore(security): review the login hotfix" -m "Evidence: PASS tier 4, 1 run 0 not run
Evidence-security: security-audit, security-review (classes: authz)"
check "hotfix clear: once the review is recorded the full gate closes it" \
  '"$ANT" hotfix clear "$HF" > "$T/c6" 2>&1 && last "$T/c6" | grep -q "closed" || { cat "$T/c6"; false; }'

echo t > t; git add t; git commit -q --no-verify -m "fix: tier only" -m "Evidence: PASS tier 3, 1 run 0 not run"
HT="$(git rev-parse HEAD)"; "$ANT" hotfix start "tier only" > /dev/null 2>&1
: "$HT"  # read inside the eval'd check string
: "$HT"  # read inside the eval'd check string
check "hotfix clear: a hotfix of tier 3 work by its trailer owes the review too" \
  '! "$ANT" hotfix clear "$HT" > "$T/c7" 2>&1 && grep -q "security review" "$T/c7"'

# @S-hotfix-003
# A ledger row is repository text: printed cleaned by ant doctor and ant push-scope (review CD r2).
printf 'abcdef1234567\t2026-11-30T09:00:00Z\tevil \033[31mred \342\200\256rtl\tci\topen\n' >> "$L"
"$ANT" doctor > "$T/esc-d" 2>&1; "$ANT" push-scope origin/main > "$T/esc-p" 2>&1
check "hotfix: a ledger row's escape and bidi characters reach no terminal (doctor, push-scope)" \
  'grep -q "hotfix abcdef1 open .*evil" "$T/esc-d" && grep -q "hotfix abcdef1 open" "$T/esc-p" && ! LC_ALL=C grep -qE "$(printf "\033")|$(printf "\342\200\256")" "$T/esc-d" "$T/esc-p" || { cat -v "$T/esc-d" "$T/esc-p" | grep abcdef1; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
