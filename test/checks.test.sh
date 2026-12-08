#!/usr/bin/env bash
# Declared checks (check-governance), the periodic dependency audit's proof
# (deps-periodic), the staged secret scan in commit.sh (secret-scan) and the
# Dockerfile lint (image-scan), in throwaway repos.
# shellcheck disable=SC2016 # the check strings are eval'd later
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

mkrepo() {
  local r="$T/$1"
  mkdir -p "$r"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t \
      && echo seed > seed && git add seed && git commit -q --no-verify -m seed \
      && "$ANT" init >/dev/null 2>&1 && sed -i.bak 's/^gate=.*/gate=true/' .ant/config && rm -f .ant/config.bak ) >/dev/null 2>&1
  echo "$r"
}
tab() { printf '%s\t' "$@" | sed 's/\t$//'; echo; }
iso() { date -u -d "@$(( $(date +%s) - $1 * 86400 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
          || date -u -r "$(( $(date +%s) - $1 * 86400 ))" +%Y-%m-%dT%H:%M:%SZ; }
day() { date -u -d "@$(( $(date +%s) + $1 * 86400 ))" +%Y-%m-%d 2>/dev/null \
          || date -u -r "$(( $(date +%s) + $1 * 86400 ))" +%Y-%m-%d; }

# ================================================================ check-governance
R=$(mkrepo gov)
cd "$R" || exit 2
# allow_list_cmd= runs only in a repository the user trusted (S-antchup-009):
# a private global git config here that trusts this one.
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global --add ant.trustedRepo "$(cd -P "$R" && pwd -P)"
# @S-check-governance-005
check "governance: no checks.tsv is a notice, and doctor stays green" \
  '"$ANT" doctor > "$T/g0" 2>&1 && grep -q "^  - no .ant/checks.tsv" "$T/g0"'
: > .ant/checks.tsv
check "governance: an empty checks.tsv is a problem, not nothing required" \
  '! "$ANT" doctor > "$T/g1" 2>&1 && grep -q "✗ .ant/checks.tsv has no rows" "$T/g1"'
tab secret-scan commit .ant/config > .ant/checks.tsv
check "governance: a row with the wrong number of columns is named" \
  '! "$ANT" doctor > "$T/g2" 2>&1 && grep -q "✗ .ant/checks.tsv:1: 3 columns, want 5" "$T/g2"'
tab secret-scan sometimes .ant/config secret_scan= gate > .ant/checks.tsv
check "governance: an unknown trigger is named" \
  '! "$ANT" doctor > "$T/g3" 2>&1 && grep -q "✗ .ant/checks.tsv:1: trigger \"sometimes\"" "$T/g3"'

# @S-check-governance-001
printf 'secret_scan=cat >/dev/null\n' >> .ant/config
printf '#!/bin/sh\nsemgrep scan\npip-audit\n' > audit.sh
{
  tab secret-scan commit .ant/config secret_scan= gate
  tab sast push audit.sh semgrep gate
  tab deps-audit deploy audit.sh pip-audit gate
  tab deps-audit periodic:7 audit.sh pip-audit notify:slack
} > .ant/checks.tsv
check "governance: a wired row is confirmed with its trigger, route and anchor" \
  '"$ANT" doctor > "$T/g4" 2>&1; grep -q "✓ secret-scan on commit -> gate (.ant/config)" "$T/g4" && grep -q "✓ sast on push -> gate (audit.sh)" "$T/g4"'
tab sast push missing.sh semgrep gate >> .ant/checks.tsv
check "governance: a missing anchor is a problem naming the row" \
  '! "$ANT" doctor > "$T/g5" 2>&1 && grep -q "✗ sast on push: missing.sh does not exist" "$T/g5"'
sed -i.bak '$d' .ant/checks.tsv && rm -f .ant/checks.tsv.bak
tab sast push audit.sh bandit gate >> .ant/checks.tsv
check "governance: an anchor without the pattern is a problem" \
  '! "$ANT" doctor > "$T/g6" 2>&1 && grep -q "✗ sast on push: audit.sh does not contain \"bandit\"" "$T/g6"'
sed -i.bak '$d' .ant/checks.tsv && rm -f .ant/checks.tsv.bak

# @S-check-governance-002
sed -i.bak '/^sast/d' .ant/checks.tsv && rm -f .ant/checks.tsv.bak
check "governance: a missing required kind is named with the trigger it needs" \
  '! "$ANT" doctor > "$T/g7" 2>&1 && grep -q "✗ no sast on push or deploy" "$T/g7"'
tab sast push audit.sh semgrep gate >> .ant/checks.tsv
check "governance: with every required kind, doctor is green" \
  '"$ANT" doctor > "$T/g8" 2>&1 && last "$T/g8" | grep -q "^ant doctor: OK"'
# Past a pipe buffer of paths after the Dockerfile: an early grep -q match
# would SIGPIPE git ls-files and, under pipefail, read as no Dockerfile.
mkdir -p zz && (cd zz && seq -f "padding-path-to-fill-the-pipe-buffer-%05g" 3000 | xargs touch)
printf 'FROM python:3.12-slim\n' > Dockerfile && git add Dockerfile zz && git commit -q --no-verify -m df
check "governance: a tracked Dockerfile requires an image scan and a Dockerfile lint" \
  '! "$ANT" doctor > "$T/g9" 2>&1 && grep -q "✗ no image-scan on deploy" "$T/g9" && grep -q "✗ no dockerfile-lint on commit or push" "$T/g9"'
printf 'osv-scanner scan image\ndockerfile-lint.sh\n' >> audit.sh
tab image-scan deploy audit.sh osv-scanner gate >> .ant/checks.tsv
tab dockerfile-lint push audit.sh dockerfile-lint.sh gate >> .ant/checks.tsv
check "governance: declaring both clears them" '"$ANT" doctor > "$T/g10" 2>&1'

# @S-check-governance-003
tab sast deploy audit.sh semgrep logfile >> .ant/checks.tsv
check "governance: a route that is neither a gate nor a notifier is a problem" \
  '! "$ANT" doctor > "$T/g11" 2>&1 && grep -q "✗ sast on deploy: route \"logfile\" reaches no gate and no person" "$T/g11"'
sed -i.bak '$d' .ant/checks.tsv && rm -f .ant/checks.tsv.bak

# @S-check-governance-004
{
  tab GHSA-1 frontend/package-lock.json "dev only" "$(day 90)"
  tab GHSA-2 img:docling pillow "$(day 5)"
} > allow.tsv
printf 'allow_list_cmd=cat allow.tsv\n' >> .ant/config
check "governance: accepted findings are counted; one expiring soon is a warning" \
  '"$ANT" doctor > "$T/a1" 2>&1 && grep -q "✓ 2 accepted finding(s), each with a reason and a date" "$T/a1" && grep -q "^  ! GHSA-2 (img:docling) expires $(day 5)" "$T/a1"'
tab GHSA-3 x "" "$(day 30)" >> allow.tsv
check "governance: an accepted finding without a reason is a problem" \
  '! "$ANT" doctor > "$T/a2" 2>&1 && grep -q "✗ GHSA-3 (x): no reason" "$T/a2"'
sed -i.bak '$d' allow.tsv && rm -f allow.tsv.bak
tab GHSA-4 x "why" "soon" >> allow.tsv
check "governance: an accepted finding without a date is a problem" \
  '! "$ANT" doctor > "$T/a3" 2>&1 && grep -q "✗ GHSA-4 (x): no date" "$T/a3"'
sed -i.bak '$d' allow.tsv && rm -f allow.tsv.bak
tab GHSA-5 x "why" "$(day -1)" >> allow.tsv
# @N-check-governance-002
check "governance: an expired accepted finding is a problem" \
  '! "$ANT" doctor > "$T/a4" 2>&1 && grep -q "✗ GHSA-5 (x): expired $(day -1)" "$T/a4"'
sed -i.bak '$d' allow.tsv && rm -f allow.tsv.bak
sed -i.bak '/^allow_list_cmd=/d' .ant/config && rm -f .ant/config.bak
check "governance: no allow_list_cmd is a notice" \
  '"$ANT" doctor > "$T/a5" 2>&1 && grep -q "^  - no allow_list_cmd" "$T/a5"'
# @N-check-governance-001
sed -i.bak 's/semgrep scan/echo/' audit.sh && rm -f audit.sh.bak
check "governance: the anchor is read every run, not trusted from the declaration" \
  '! "$ANT" doctor > "$T/a6" 2>&1 && grep -q "does not contain \"semgrep\"" "$T/a6"'
sed -i.bak 's/^echo$/semgrep scan/' audit.sh && rm -f audit.sh.bak

# ================================================================ deps-periodic
P=.ant/work/logs/deps-periodic.json
mkdir -p .ant/work/logs
proof() {  # <ran days ago> <blocking> <delivered: yes|no>
  local d=null m=null
  [ "$3" = yes ] && d="\"$(iso "$1")\"" && m='"m-1"'
  printf '{"ran_at": "%s", "rc": 0, "blocking": %s, "reported": 3, "delivered_at": %s, "channel": "slack", "message_id": %s}\n' \
    "$(iso "$1")" "$2" "$d" "$m" > "$P"
}
# @S-deps-periodic-001
proof 1 0 yes
check "deps-periodic: a fresh delivered audit is confirmed" \
  '"$ANT" doctor > "$T/p1" 2>&1 && grep -q "✓ deps audit 1d ago, 0 blocking, delivered via slack" "$T/p1"'
# @S-deps-periodic-002
proof 20 0 yes
check "deps-periodic: an audit older than twice its period is a warning, doctor stays green" \
  '"$ANT" doctor > "$T/p2" 2>&1 && grep -q "^  ! deps audit 20d ago: older than 14d" "$T/p2"'
proof 1 2 yes
check "deps-periodic: blocking findings are a warning with the count" \
  '"$ANT" doctor > "$T/p3" 2>&1 && grep -q "^  ! deps audit 1d ago: 2 blocking" "$T/p3"'
rm -f "$P"
# @N-deps-periodic-001
check "deps-periodic: no proof is a warning even though the schedule is declared" \
  '"$ANT" doctor > "$T/p4" 2>&1 && grep -q "^  ! no deps audit proof at $P" "$T/p4"'
# @S-deps-periodic-003
proof 1 0 no
check "deps-periodic: a clean run that was not delivered is a warning" \
  '"$ANT" doctor > "$T/p5" 2>&1 && grep -q "^  ! deps audit 1d ago: not delivered" "$T/p5"'
# @S-deps-periodic-004
echo '{"ran_at": ' > "$P"
check "deps-periodic: an unreadable proof is a warning naming the field" \
  '"$ANT" doctor > "$T/p6" 2>&1 && grep -q "^  ! $P: no ran_at" "$T/p6"'
rm -f "$P"

# ================================================================ secret-scan
# scripts/commit.sh refuses a GIT_CONFIG_GLOBAL: the private one ends here.
unset GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
S=$(mkrepo secret)
cd "$S" || exit 2
printf 'secret_scan=if grep "^+.*AKIA"; then exit 1; fi\n' >> .ant/config
# @S-secret-scan-001
echo "key AKIA""ABCDEFGHIJKLMNOP" > leak.txt
check "secret-scan: a secret in a named path stops the commit and shows the line" \
  '! printf "add\n" | scripts/commit.sh -F - -- leak.txt > "$T/s1" 2>&1 && grep -q "AKIAABCD" "$T/s1" && grep -q "found a secret" "$T/s1" && [ "$(git log --oneline | wc -l)" -eq 1 ]'
git add leak.txt
echo clean > ok.txt
check "secret-scan: only the named paths are scanned, not what is merely staged" \
  'printf "add ok\n" | scripts/commit.sh -F - -- ok.txt > "$T/s2" 2>&1 && git log -1 --format=%s | grep -qx "add ok"'
git reset -q leak.txt
# @S-secret-scan-002
# @N-secret-scan-001
sed -i.bak '/^secret_scan=/d' .ant/config && rm -f .ant/config.bak
printf 'secret_scan=no-such-scanner --stdin\n' >> .ant/config
echo two > ok.txt
check "secret-scan: a scanner that is not installed stops the commit, naming it" \
  '! printf "two\n" | scripts/commit.sh -F - -- ok.txt > "$T/s3" 2>&1 && grep -q "no-such-scanner" "$T/s3"'
sed -i.bak '/^secret_scan=/d' .ant/config && rm -f .ant/config.bak
printf 'secret_scan=cat >/dev/null; exit 2\n' >> .ant/config
check "secret-scan: an exit status that is neither clean nor a finding stops the commit" \
  '! printf "two\n" | scripts/commit.sh -F - -- ok.txt > "$T/s4" 2>&1 && grep -q "could not run" "$T/s4"'
sed -i.bak '/^secret_scan=/d' .ant/config && rm -f .ant/config.bak
printf 'secret_scan=if grep "^+.*AKIA"; then exit 3; fi\nsecret_scan_found_rc=3\n' >> .ant/config
echo "t AKIA""ABCDEFGHIJKLMNOP" > t.test
check "secret-scan: a --red commit is scanned too, with the configured finding status" \
  '! printf "t (red)\n" | scripts/commit.sh --red -F - -- t.test > "$T/s5" 2>&1 && grep -q "found a secret" "$T/s5"'
rm -f t.test
# @S-secret-scan-001 -- the scan is told which tree it judges, so a scanner
# that reads whole files can read the committed ones
sed -i.bak '/^secret_scan/d' .ant/config && rm -f .ant/config.bak
printf 'secret_scan=cat >/dev/null; printf "%%s" "$SECRET_SCAN_REV" > .scanned-rev\n' >> .ant/config
echo four > ok.txt
check "secret-scan: the scan gets SECRET_SCAN_REV, the tree that is committed" \
  'printf "four\n" | scripts/commit.sh -F - -- ok.txt > "$T/s7" 2>&1 && [ "$(cat .scanned-rev)" = "$(git rev-parse "HEAD^{tree}")" ]'
rm -f .scanned-rev
# @S-secret-scan-004 -- the gate edits the named file: the tree rebuilt after
# it is not the tree scanned before it
sed -i.bak '/^secret_scan/d' .ant/config && rm -f .ant/config.bak
printf 'secret_scan=if grep "^+.*AKIA"; then exit 1; fi\n' >> .ant/config
sed -i.bak 's/^gate=.*/gate=echo "k AKIA""ABCDEFGHIJKLMNOP" >> ok.txt/' .ant/config && rm -f .ant/config.bak
echo five > ok.txt
check "secret-scan: a tree that changed while the gate ran is scanned again" \
  '! printf "five\n" | scripts/commit.sh -F - -- ok.txt > "$T/s8" 2>&1 && grep -q "found a secret" "$T/s8" && ! grep -q AKIA <<<"$(git show HEAD:ok.txt)"'
sed -i.bak 's/^gate=.*/gate=true/' .ant/config && rm -f .ant/config.bak
# @S-secret-scan-003
echo three > ok.txt && git add ok.txt && git commit -q --no-verify -m bypass
check "secret-scan: a bare --no-verify commit is named by push-scope" \
  '"$ANT" push-scope HEAD~1 > "$T/s6" 2>&1; grep -q "✗ .*bypass" "$T/s6"'

# ================================================================ image-scan
I=$(mkrepo image)
cd "$I" || exit 2
# shellcheck disable=SC2034 # read inside check strings
L=scripts/dockerfile-lint.sh
add() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; git add "$1"; }
# @N-image-scan-001
check "image-scan: no tracked Dockerfile is a failure, not a clean pass" \
  '! "$L" > "$T/i0" 2>&1 && grep -q "no tracked Dockerfile" "$T/i0"'
# @S-image-scan-001
add a/Dockerfile 'FROM python:3.12-slim
RUN pip install --no-cache-dir "pip==26.2.2" \
    && pip install httpx==0.28.1
RUN npm install -g pnpm@9.1.0'
check "image-scan: a pinned inline install is a warning per package, with file:line" \
  '"$L" > "$T/i1" 2>&1 && grep -q "warn a/Dockerfile:2 pip==26.2.2" "$T/i1" && grep -q "warn a/Dockerfile:2 httpx==0.28.1" "$T/i1" && grep -q "warn a/Dockerfile:4 pnpm@9.1.0" "$T/i1"'
check "image-scan: requirements files, npm ci and local paths are not inline installs" \
  'add b/Dockerfile "FROM node:22-alpine
RUN npm ci && pip install -r requirements.txt && pip install -e . && npm install"; "$L" > "$T/i2" 2>&1 && ! grep -q "b/Dockerfile" "$T/i2"'
# @S-image-scan-002
add c/Dockerfile 'FROM python:3.12
RUN pip install requests && npm i left-pad'
check "image-scan: an unpinned inline install is an error per package" \
  '! "$L" > "$T/i3" 2>&1 && grep -q "error c/Dockerfile:2 requests" "$T/i3" && grep -q "error c/Dockerfile:2 left-pad" "$T/i3"'
git rm -q --cached c/Dockerfile; rm -rf c
# @S-image-scan-003
add d/Dockerfile 'FROM debian:13.1
RUN apt-get update && apt-get install -y curl && apk add git'
check "image-scan: OS package installs are not flagged" '"$L" > "$T/i4" 2>&1 && ! grep -q "d/Dockerfile" "$T/i4"'
# @S-image-scan-004
add e/Dockerfile 'FROM python:3.8-slim AS build
FROM node:18-alpine'
check "image-scan: an end-of-life runtime is an error naming the date it ended" \
  '! "$L" > "$T/i5" 2>&1 && grep -q "error e/Dockerfile:1 python 3.8 ended 2024-10-07" "$T/i5" && grep -q "error e/Dockerfile:2 node 18 ended 2025-04-30" "$T/i5"'
git rm -q --cached e/Dockerfile; rm -rf e
# @S-image-scan-005
add f/Dockerfile 'FROM example/base:latest'
check "image-scan: a floating tag is a warning" '"$L" > "$T/i6" 2>&1 && grep -q "warn f/Dockerfile:1 example/base:latest floats" "$T/i6"'
add build.sh 'docker build -t x f'
check "image-scan: a floating base built without --pull is an error naming the build" \
  '! "$L" > "$T/i7" 2>&1 && grep -q "error build.sh:1 docker build without --pull" "$T/i7"'
add build.sh 'docker build --pull -t x f'
check "image-scan: with --pull the build is fine" '"$L" > "$T/i8" 2>&1'
add run.sh 'docker run --rm zricethezav/gitleaks:latest version'
check "image-scan: a floating tag in a docker run is a warning" '"$L" > "$T/i9" 2>&1 && grep -q "warn run.sh:1 zricethezav/gitleaks:latest floats" "$T/i9"'
add run2.sh 'docker build --pull -t local-tool . && docker run --rm --network-alias sbx-x local-tool
echo "usage: docker run --name x has no prefix"'
check "image-scan: an image the repo builds, an alias value and a quoted docker run are not floating pulls" \
  '"$L" > "$T/i10" 2>&1 && ! grep -qE "run2.sh.*(local-tool|sbx-x|has)" "$T/i10"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
