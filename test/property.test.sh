#!/usr/bin/env bash
# Property-based testing is enforced, not only listed: a scenario tagged
# @property maps to a test that calls a property-based library (ant spec
# lint), and a property layer says what it generated (ant evidence).
# shellcheck disable=SC2016 # the check strings are eval'd later
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A heavy slot of this suite's own (S-evidence-039): its fixtures' ant evidence
# never waits on, or holds up, a real run on this host.
export ANT_HEAVY_DIR="$T/heavy"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
lq() { local f="$1"; shift; grep "$@" <<<"$(tail -n 1 "$f")"; }

R="$T/repo"; mkdir -p "$R"; cd "$R" || exit 2
{ git init -q . && git config user.email t@example.invalid && git config user.name t &&
  echo seed > seed && git add seed && git commit -q --no-verify -m seed; } >/dev/null 2>&1
"$ANT" init >/dev/null 2>&1
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
mkdir -p specs/features tests
feature() {  # <reason line for S-ledger-003, may be empty>
  cat > specs/features/ledger.md <<EOF
# Feature: ledger

\`\`\`gherkin
Feature: ledger
  @S-ledger-001 @property
  Scenario: a balance never goes below zero
    Then it holds for every sequence of deposits and withdrawals
  @S-ledger-002
  Scenario: a deposit shows on the statement
    Then it shows
  @S-ledger-003 @property
  Scenario: the three account states
$1
    Then each is reachable
\`\`\`

## Revisions
- 2026-12-01 · +S-ledger-001 +S-ledger-002 +S-ledger-003 · decision: none -- a test repo
EOF
}
C='#'
tests() {  # <the body under the S-ledger-001 tag>
  cat > tests/test_ledger.py <<EOF
from hypothesis import given, strategies as st

${C} @S-ledger-001
$1

${C} @S-ledger-002
def test_deposit_shows():
    assert True

${C} @S-ledger-003
def test_three_states():
    assert True
EOF
}
lint() { "$ANT" spec index >/dev/null 2>&1; "$ANT" spec lint > "$T/l" 2>&1; }
given_body='@given(st.lists(st.integers()))
def test_balance_never_negative(ops):
    assert True'

# @S-spec-lint-007
feature '    # no-property: three states, each enumerated by test_three_states'
tests "$given_body"
check "spec lint: a @property scenario whose test uses @given passes, and the OK line counts property scenarios" \
  'lint && lq "$T/l" -qE "^ant spec lint: OK \(.*2 property: 1 tested, 1 excused\)" || { cat "$T/l"; false; }'
tests 'def test_balance_never_negative():
    assert deposit(5) - 3 >= 0'
check "spec lint: a @property scenario whose test is an example test fails, naming it and what it looked for" \
  '! lint && grep -qE "S-ledger-001.*@property.*(given|RuleBasedStateMachine)" "$T/l" || { cat "$T/l"; false; }'
# The window ends at the next tag: a @given under S-ledger-002 is not S-ledger-001's.
cat > tests/test_ledger.py <<EOF
from hypothesis import given, strategies as st

${C} @S-ledger-001
def test_balance_never_negative():
    assert True

${C} @S-ledger-002
@given(st.integers())
def test_deposit_shows(x):
    assert True

${C} @S-ledger-003
def test_three_states():
    assert True
EOF
check "spec lint: a property call under the next tag does not count for the one above" \
  '! lint && grep -q "S-ledger-001" "$T/l" || { cat "$T/l"; false; }'
tests "$given_body"
feature '    # no-property:'
check "spec lint: no-property with no reason excuses nothing" '! lint && grep -q "S-ledger-003" "$T/l" || { cat "$T/l"; false; }'
feature ''
check "spec lint: a @property scenario with neither a property test nor a reason fails" '! lint && grep -q "S-ledger-003" "$T/l" || { cat "$T/l"; false; }'
feature '    # no-property: three states, each enumerated by test_three_states'
# Each library's call shape, one at a time, under the S-ledger-001 tag.
while IFS= read -r shape; do
  [ -n "$shape" ] || continue
  tests "$shape"
  check "spec lint: counts as a property test: $shape" 'lint || { cat "$T/l"; false; }'
done <<'EOF'
class LedgerMachine(RuleBasedStateMachine): pass
fc.assert(fc.property(fc.integer(), (n) => n === n))
fc.assert(fc.property(fc.commands(cmds), (c) => fc.modelRun(setup, c)))
rapid.Check(t, func(t *rapid.T) {})
proptest! { fn f(x in 0..10u8) {} }
prop_state_machine! { fn run(sequential 1..20 => Ledger); }
@Property void balanceNeverNegative(@ForAll int x) {}
import { always, eventually } from "@antithesishq/bombadil/browser";
EOF
# No scenario tagged @property: the detector says it had nothing to check.
sed -i.bak 's/ @property//' specs/features/ledger.md && rm -f specs/features/ledger.md.bak
check "spec lint: with no @property scenario it says so, and the verdict line is unchanged" \
  'lint && grep -q "no scenario is tagged @property" "$T/l" && lq "$T/l" -qE "^ant spec lint: OK \([0-9]+ features, [0-9]+ scenarios, [0-9]+ tests\)$" || { cat "$T/l"; false; }'

# @S-evidence-031
git add -A >/dev/null 2>&1; git commit -q --no-verify -m specs >/dev/null 2>&1
"$ANT" change new prop >/dev/null 2>&1
ev() {  # <property layer command>
  printf 'suite | 1 | pass | true\nprop  | 1 | pass | %s\n' "$1" > .ant/gauntlet.conf
  "$ANT" change approve prop >/dev/null 2>&1
  "$ANT" evidence prop --tier 1 > "$T/e" 2>&1
}
check "evidence: a property layer's runs are listed with examples, max length and seed" \
  'ev "printf \"property: ledger examples=200 max_len=12 seed=42\\nproperty: totals examples=100 seed=7\\n\"  # property" &&
   grep -q "^## Property runs" .ant/work/prop/EVIDENCE.md && grep -q "ledger examples=200 max_len=12 seed=42" .ant/work/prop/EVIDENCE.md && grep -q "totals examples=100 seed=7" .ant/work/prop/EVIDENCE.md || { cat "$T/e"; false; }'
check "evidence: a property layer that prints no property line fails" \
  '! ev "echo 3 passed  # property" && grep -qE "prop .*no .property:" "$T/e" || { cat "$T/e"; false; }'
check "evidence: a property layer that generated 0 examples fails" \
  '! ev "echo property: ledger examples=0 seed=1  # property" && grep -qE "prop .*examples=0" "$T/e" || { cat "$T/e"; false; }'
check "evidence: a property line without a seed fails" \
  '! ev "echo property: ledger examples=50  # property" && grep -qE "prop .*seed" "$T/e" || { cat "$T/e"; false; }'
check "evidence: a layer without # property is not held to it" \
  'ev "echo 3 passed" || { cat "$T/e"; false; }'
check "evidence: a property row names its layer" \
  'ev "echo property: ledger examples=9 seed=3  # property" && grep -qx -- "- prop: ledger examples=9 seed=3" .ant/work/prop/EVIDENCE.md || { cat "$T/e"; false; }'
printf '#!/bin/sh\nprintf "property: ledger examples=9 seed=3\\033]52;c;eA==\\007x\\n"\n' > "$T/esc.sh"
check "evidence: a control character in a property line does not reach the report" \
  'ev "sh $T/esc.sh  # property" && grep -q "ledger examples=9 seed=3" .ant/work/prop/EVIDENCE.md && ! grep -q "$(printf "\033")" .ant/work/prop/EVIDENCE.md || { cat "$T/e"; false; }'
check "evidence: a failing property layer lists no property runs" \
  '! ev "echo property: ledger examples=9 seed=3; exit 1  # property" && ! grep -q "^## Property runs" .ant/work/prop/EVIDENCE.md || { cat "$T/e"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
