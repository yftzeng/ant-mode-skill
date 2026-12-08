#!/usr/bin/env bash
# ant-mode on itself: the plugin's own specs lint clean in its own repository.
set -uo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# @S-spec-lint-006
if out="$(cd "$P" && bin/ant spec lint 2>&1)"; then ok "ant spec lint passes in the plugin's own repository: $(tail -1 <<<"$out")"
else bad "ant spec lint in the plugin's own repository"; sed 's/^/     /' <<<"$out" | tail -15; fi
# The kit tests carry the kit marker and still count here.
if grep -q "Part of the ant-mode kit" "$P/kit/scripts/mutants.test.sh" && grep -q "@S-mutants-001" "$P/kit/scripts/mutants.test.sh" && [ -n "$(cd "$P" && bin/ant spec lint 2>&1 | grep -c ' tests)')" ]; then ok "the kit's own tests carry the marker and are linted"
else bad "the kit's own tests carry the marker and are linted"; fi
grep -q 'bin/ant spec lint' "$P/ci.sh" && ok "ci.sh runs it" || bad "ci.sh runs it"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
