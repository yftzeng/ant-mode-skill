#!/usr/bin/env bash
# ant review lint: every record error at once, by the checks ant evidence
# runs (libexec/ant-records.sh); ant evidence still stops at the first.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
# A slot of its own: run alone, ant evidence below would wait on the host's.
export ANT_HEAVY_DIR="$T/heavy"
unset ANT_HEAVY_HELD
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/r"; mkdir -p "$R"; cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo seed > seed; git add seed; git commit -q --no-verify -m seed
"$ANT" init >/dev/null 2>&1
printf 'suite | 1 | pass | touch %s\n' "$T/layer-ran" > .ant/gauntlet.conf
mkdir -p specs/features tests
printf '# Feature: reset\n\n```gherkin\nFeature: reset\n  @S-reset-001\n  Scenario: a reset clears the counter\n    Then it holds\n```\n\n## Revisions\n- 2026-12-25 · +S-reset-001 · decision: none -- a fixture\n' > specs/features/reset.md
printf '# @S-reset-001\ntrue\n' > tests/reset.test.sh
"$ANT" spec index >/dev/null 2>&1
git add -A; git commit -q --no-verify -m reset
"$ANT" change new burst --outcome "an operator reads the reset's verdict in the report" >/dev/null 2>&1
W=.ant/work/burst
OH="$(git hash-object "$W/outcome" | cut -c1-12)"
printf -- '- safe because: the reset runs under the bucket lock\n- certainty: tested\n- proved by: bash tests/reset.test.sh\n\n## Modes\n- two resets race -- suite\n' > "$W/failure-model.md"

# The good records: a tier 4 review that ant evidence accepts.
good() {
  cat > "$W/review.md" <<'EOF'
- author: opus
- load: one operator, a few runs a day (README)
- reviewer: astra · 1 finding
- security: security-audit, security-review -- classes: authz
- security by: opus (fresh context)
- rounds: 2
- unverified fixes: none

## Act on
- the reset drops a token -- blocks: user-hit bug -- shown by: bash tests/reset.test.sh printed FAIL -- does: resets twice -- goes wrong: two calls lose one -- fix: lock it -- if skipped: users see 429

## Consider
- the counter name -- does: names it c -- goes wrong: a reader confuses it -- fix: rename -- if skipped: nothing breaks

## Noted
none

## Dismissed
none

## Dropped
none
EOF
  printf 'Outcome: VERIFIED ran ant evidence and read the verdict [outcome %s]\n' "$OH" > "$W/walk"
}
# Five errors, of five different checks, in one set of records.
broken() {
  good
  sed -i -e 's/ -- blocks: user-hit bug//' \
    -e 's/ -- if skipped: nothing breaks//' \
    -e 's/^- rounds: 2$/- rounds: 2 (one more after the fix)/' \
    -e 's/^- security: security-audit, security-review -- /- security: security-audit -- /' "$W/review.md"
  printf 'Outcome: VERIFIED ran it [outcome %s\n' "$OH" > "$W/walk"
}

# @S-review-setup-023
broken
sleep 0.01; touch "$T/mark"; sleep 0.01
# Its own CPU time (user + sys, its children included), not the wall clock:
# on a busy host the wall clock counts the run queue too (1089 and 1313 ms
# at load ~9 on 8 cores, 7411 ms on a shared core), the CPU time only the
# lint's own work. The wall clock is shown beside it.
t0="$(date +%s%N)"
perl -e 'my $o = shift; system(@ARGV); my $rc = $? >> 8; my @t = times;
  open(my $f, ">", $o) or die "$o: $!"; printf $f "%d %d\n", $rc, ($t[2] + $t[3]) * 1000' \
  "$T/lint.cpu" "$ANT" review lint burst --tier 4 > "$T/l1" 2>&1
wms=$(( ($(date +%s%N) - t0) / 1000000 ))
read -r lrc lms < "$T/lint.cpu" || lrc=x lms=x
check "review lint: exit 1 and a FAILED verdict counting the errors" \
  '[ "$lrc" = 1 ] && last "$T/l1" | grep -qx "ant review lint: FAILED (5 record error(s))" || { cat "$T/l1"; false; }'
check "review lint: the Act on item with no blocks:, at its line in review.md, with evidence's hint" \
  'grep -qF "$W/review.md:10: review.md: an Act on finding says what it blocks -- \"blocks: user-hit bug\"" "$T/l1"'
check "review lint: the Consider item missing a part, at its line" \
  'grep -qF "$W/review.md:13: review.md: a finding has four parts" "$T/l1" && grep -qF "missing if skipped:" "$T/l1"'
check "review lint: a rounds line with extra text, at its line" \
  'grep -qF "$W/review.md:6: review.md: say how many review rounds ran -- \"- rounds: <n>\"" "$T/l1"'
check "review lint: tier 4 security naming one lens, at its line" \
  'grep -qF "$W/review.md:4: review.md: tier 4 uses security-review" "$T/l1"'
check "review lint: the malformed Outcome line, at its line in walk" \
  'grep -qF "$W/walk:1: walk: the Outcome line says how it was walked and names the outcome it walked" "$T/l1"'
check "review lint: one line per error, no layer run" \
  '[ "$(grep -c "^\.ant/work/burst/" "$T/l1")" = 5 ] && [ ! -e "$T/layer-ran" ]'
check "review lint: well under a second of CPU ($lms ms CPU, $wms ms wall)" '[ "$lms" -lt 1000 ] 2>/dev/null'
check "review lint: writes nothing" '[ -z "$(find . -newer "$T/mark" ! -path "./.git/*")" ]'

"$ANT" evidence burst --tier 4 > "$T/e1" 2>&1
# shellcheck disable=SC2034  # read in the check below
erc=$?
check "evidence: the same records still stop at the first error, message unchanged" \
  '[ "$erc" = 1 ] && last "$T/e1" | grep -q "^ant evidence: FAILED (review.md: an Act on finding says what it blocks -- .*; nothing ran)$" && [ ! -e "$T/layer-ran" ] && ! grep -q "four parts" "$T/e1" || { cat "$T/e1"; false; }'
check "evidence: the line before its verdict points at ant review lint" \
  '[ "$(tail -n 2 "$T/e1" | sed -n 1p)" = "  run: ant review lint burst --tier 4 to see all record errors" ] || { cat "$T/e1"; false; }'

good
"$ANT" review lint burst --tier 4 > "$T/l2" 2>&1; lrc=$?
check "review lint: fixed records are clean, exit 0" \
  '[ "$lrc" = 0 ] && last "$T/l2" | grep -qx "ant review lint: OK (tier 4)" || { cat "$T/l2"; false; }'
"$ANT" evidence burst --tier 4 > "$T/e2" 2>&1
check "evidence: after lint is clean, the record stage passes and the layer runs" \
  '[ -e "$T/layer-ran" ] && ! grep -q "nothing ran" "$T/e2" || { cat "$T/e2"; false; }'

rm -f "$T/layer-ran"
"$ANT" review lint burst > "$T/l3" 2>&1
# shellcheck disable=SC2034  # read in the check below
lrc=$?
check "review lint: no --tier assumes tier 3 when review.md exists, and says so" \
  '[ "$lrc" = 0 ] && grep -q "tier 3 assumed" "$T/l3" && last "$T/l3" | grep -qx "ant review lint: OK (tier 3)" || { cat "$T/l3"; false; }'
check "review lint: a name that is no change is a usage error" \
  '"$ANT" review lint nosuch > "$T/l4" 2>&1; [ "$?" = 2 ]'
check "review lint: a bad tier is a usage error" \
  '"$ANT" review lint burst --tier 7 > "$T/l5" 2>&1; [ "$?" = 2 ]'

echo "review-lint: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
