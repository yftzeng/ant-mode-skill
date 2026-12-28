#!/usr/bin/env bash
# The kit's gate-stdout.test.sh in a repository whose gate is not
# scripts/precommit.sh (S-gate-stdout-004): doctor requires the test there but
# not precommit.sh, so the test must pass without it and say what it skipped.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
K="$HOME_DIR/kit/scripts"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n     %s\n' "$1" "$2"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }

# @S-gate-stdout-004
mkdir -p "$T/scripts"
cp "$K/gate-stdout.test.sh" "$K/gate-stdout.sh" "$K/lib-job-output.sh" "$K/logged.sh" "$K/detach.sh" "$T/scripts/"
bash "$T/scripts/gate-stdout.test.sh" > "$T/out" 2>&1; rc=$?
if [ "$rc" = 0 ]; then ok "@S-gate-stdout-004 without precommit.sh the test exits 0"
else bad "@S-gate-stdout-004 without precommit.sh the test exits 0" "rc=$rc: $(grep -E '^(FAIL|cp:)' "$T/out" | sed -n 1,3p)"; fi
n="$(grep -c '^SKIP @S-gate-stdout-003 .*precommit.sh' "$T/out")"
if [ "$n" = 1 ]; then ok "@S-gate-stdout-004 one SKIP line names the -003 cases and precommit.sh"
else bad "@S-gate-stdout-004 one SKIP line names the -003 cases and precommit.sh" "found $n"; fi
if ! grep -q '@S-gate-stdout-003' <(grep -v '^SKIP' "$T/out") && grep -q '^ok   @S-gate-stdout-001' "$T/out" && grep -q '^ok   @S-gate-stdout-002' "$T/out"
then ok "@S-gate-stdout-004 -001 and -002 still run, no -003 case runs"
else bad "@S-gate-stdout-004 -001 and -002 still run, no -003 case runs" "$(sed -n 1,10p "$T/out")"; fi

echo "gate-stdout-noprecommit: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
