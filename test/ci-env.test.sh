#!/usr/bin/env bash
# ci.sh run by a job that exported its own LOGGED_DIR / DETACH_DIR: the probe
# and the suites must not inherit them (S-runtime-dirs-006). ci.sh runs here as
# a copy in a fake tree whose probe and suites fail when either is set; what
# ci.sh checks after the suites is not this test's business.
set -uo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

mkdir -p "$T/tree/kit/scripts" "$T/tree/test"
cp "$P/ci.sh" "$T/tree/ci.sh"
probe='#!/usr/bin/env bash
if [ -n "${LOGGED_DIR+x}${DETACH_DIR+x}" ]; then echo "inherited LOGGED_DIR=${LOGGED_DIR-} DETACH_DIR=${DETACH_DIR-}"; exit 1; fi
echo "clean env"'
printf '%s\n' "$probe" > "$T/tree/kit/scripts/probe.sh"
for s in a b c; do printf '%s\n' "$probe" > "$T/tree/test/$s.test.sh"; done

# @S-runtime-dirs-006
LOGGED_DIR="$T/caller-logged" DETACH_DIR="$T/caller-detach" \
  bash "$P/kit/scripts/logged.sh" cienv -- bash "$T/tree/ci.sh" > "$T/out" 2>&1
log="$T/caller-logged/cienv.log"
if [ -f "$log" ]; then ok "the caller's own job still writes where its override says ($log)"
else bad "the caller's own job still writes where its override says: no $log"; sed 's/^/     /' "$T/out"; fi
if [ -f "$log" ] && ! grep -q 'the platform probe failed' "$log" && grep -q '^== the suites ==' "$log"; then
  ok "the platform probe runs with LOGGED_DIR and DETACH_DIR unset"
else bad "the platform probe runs with LOGGED_DIR and DETACH_DIR unset"; [ -f "$log" ] && sed 's/^/     /' "$log"; fi
for s in a b c; do
  if [ -f "$log" ] && grep -q "✓ test/$s.test.sh -- clean env" "$log"; then ok "suite $s runs with LOGGED_DIR and DETACH_DIR unset"
  else bad "suite $s runs with LOGGED_DIR and DETACH_DIR unset"; fi
done

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
