#!/usr/bin/env bash
# What ant evidence reads besides the layers (0.10.0): the review's buckets and
# items, the tier 3-4 failure model, the UI walk outcomes and their debt, and
# the ant that ran. A small repo of its own, so its mutants run in seconds.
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
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/r"; mkdir -p "$R"; cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo seed > seed; git add seed; git commit -q --no-verify -m seed
"$ANT" init >/dev/null 2>&1
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
mkdir -p specs/features tests
printf '# Feature: reset\n\n```gherkin\nFeature: reset\n  @S-reset-001\n  Scenario: a reset clears the counter\n    Then it holds\n```\n\n## Revisions\n- 2026-11-28 · +S-reset-001 · decision: none -- a fixture\n' > specs/features/reset.md
printf '# @S-reset-001\ntrue\n' > tests/reset.test.sh
"$ANT" spec index >/dev/null 2>&1
git add -A; git commit -q --no-verify -m reset
"$ANT" change new burst-reset --outcome "an operator reads the reset's verdict in the report" >/dev/null 2>&1
OH="$(git hash-object .ant/work/burst-reset/outcome | cut -c1-12)"
OL="Outcome: VERIFIED ran ant evidence on the fixture and read the verdict line [outcome $OH]"
printf '%s\n' "$OL" > .ant/work/burst-reset/walk

RV=.ant/work/burst-reset/review.md
review() {  # <model>... [-- <buckets, |-separated>] -- author opus, a full header
  : > "$RV"
  echo "- author: opus" >> "$RV"
  [ -n "${LOAD-x}" ] && echo "- load: ${LOAD:-one operator, a few runs a day (README)}" >> "$RV"
  while [ $# -gt 0 ] && [ "$1" != -- ]; do echo "- reviewer: $1 · 2 findings" >> "$RV"; shift; done
  printf -- '- security: security-audit, security-review -- classes: authz\n- security by: opus (fresh context)\n- rounds: 1\n- unverified fixes: none\n' >> "$RV"
  [ "${1:-}" = -- ] && shift
  printf '%s\n' "${1:-Act on|Consider|Noted|Dismissed|Dropped}" | tr '|' '\n' | while IFS= read -r b; do printf '\n## %s\nnone\n' "$b" >> "$RV"; done
}
FM=.ant/work/burst-reset/failure-model.md
fm() {  # [safe because] [certainty] [proved by] [mode line]
  printf -- '- safe because: %s\n- certainty: %s\n- proved by: %s\n\n## Modes\n%s\n' \
    "${1-the reset runs under the bucket lock}" "${2-tested}" "${3-bash tests/rate_limit.test.sh}" "${4-- two resets race -- suite}" > "$FM"
}
fm; review sonnet
check "setup: a full review and failure model pass at tier 3" '"$ANT" evidence burst-reset --tier 3 > "$T/s0" 2>&1 || { cat "$T/s0"; false; }'

# @S-evidence-025
# A finding blocks only with what it blocks and a run (or a trace) that shows
# it; a dismissal carries its disproof; trust-boundary findings need the user.
bucket() {  # <bucket> <item> -- review sonnet, with that item in that bucket
  review sonnet
  awk -v b="## $1" -v it="$2" '{ print } $0 == b { getline; print "- " it }' "$RV" > "$RV.t" && mv "$RV.t" "$RV"
}
review sonnet -- "Act on|Consider|Noted|Dismissed"
check "evidence: a review with no Dropped bucket fails and names it" '! "$ANT" evidence burst-reset --tier 3 > "$T/b0" 2>&1 && grep -q "no bucket for: Dropped" "$T/b0"'
bucket "Act on" "the reset skips the lock -- raised by sonnet -- shown by: bash tests/race.sh printed 11 accepted"
check "evidence: an Act on finding that says nothing of what it blocks fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/b1" 2>&1 && grep -q "blocks:" "$T/b1"'
bucket "Act on" "the reset skips the lock -- raised by sonnet -- blocks: user-hit bug -- it reads wrong"
check "evidence: an Act on finding with no run and no trace fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/b2" 2>&1 && grep -q "shown by:" "$T/b2"'
bucket "Act on" "the reset skips the lock -- raised by sonnet -- blocks: user-hit bug -- shown by: bash tests/race.sh printed 11 accepted -- does: the reset reads then writes -- goes wrong: two resets 1 ms apart leave 11 accepted -- fix: take the bucket lock -- if skipped: a burst passes the limit"
check "evidence: an Act on finding with what it blocks and the run that shows it passes" '"$ANT" evidence burst-reset --tier 3 > "$T/b3" 2>&1 || { cat "$T/b3"; false; }'
bucket "Act on" "two resets interleave -- raised by sonnet -- blocks: user-hit bug -- does: the reset reads then writes -- goes wrong: two resets 1 ms apart leave 11 accepted -- fix: take the bucket lock -- if skipped: a burst passes the limit"
printf '  trace: app/limit.py:40 reads, app/limit.py:52 writes, no lock between\n' > "$T/cont"
awk -v c="$(cat "$T/cont")" '{ print } /^- two resets interleave/ { print c }' "$RV" > "$RV.t" && mv "$RV.t" "$RV"
check "evidence: a race's file:line trace on a continuation line counts" '"$ANT" evidence burst-reset --tier 3 > "$T/b4" 2>&1 || { cat "$T/b4"; false; }'
awk '{ print } $0 == "## Act on" { getline; print "* the reset skips the lock -- raised by sonnet" }' "$RV" > "$RV.t" && review sonnet && mv "$RV.t" "$RV"
check "evidence: a finding written with another list marker is still checked" '! "$ANT" evidence burst-reset --tier 3 > "$T/b4b" 2>&1 && grep -q "blocks:" "$T/b4b"'
review sonnet; awk '{ print } $0 == "## Act on" { getline; print "The lock -- blocks: user-hit bug -- shown by: a run" }' "$RV" > "$RV.t" && mv "$RV.t" "$RV"
check "evidence: prose under Act on that is not an item fails, whatever it says" '! "$ANT" evidence burst-reset --tier 3 > "$T/b4d" 2>&1 && grep -q "each Act on finding as a list item" "$T/b4d"'
review sonnet; awk '{ print } $0 == "## Dismissed" { getline; print "The tenant check is fine, we think." }' "$RV" > "$RV.t" && mv "$RV.t" "$RV"
check "evidence: prose under Dismissed that is not an item fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/b4c" 2>&1 && grep -q "as a list item" "$T/b4c"'
bucket Dismissed "the counter may overflow -- sonnet -- it cannot"
check "evidence: a Dismissed finding without a disproof fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/b5" 2>&1 && grep -q "disproof:" "$T/b5"'
bucket Dismissed "the counter may overflow -- sonnet -- disproof: tests/limit.py::test_max sends 2**31 and passes"
check "evidence: a Dismissed finding with its disproof passes" '"$ANT" evidence burst-reset --tier 3 > "$T/b6" 2>&1 || { cat "$T/b6"; false; }'
bucket Dismissed "another tenant's key resets this bucket -- sonnet -- disproof: tests/limit.py::test_scope passes"
check "evidence: a tenant-isolation finding is never dismissed by the author alone" '! "$ANT" evidence burst-reset --tier 3 > "$T/b7" 2>&1 && grep -q "never dismissed by the author alone" "$T/b7"'
bucket Dismissed "another tenant's key resets this bucket -- sonnet -- disproof: tests/limit.py::test_scope passes -- dismissed by user: \"the key is per tenant, fine\""
check "evidence: with the user's words it may be dismissed" '"$ANT" evidence burst-reset --tier 3 > "$T/b8" 2>&1 || { cat "$T/b8"; false; }'
printf 'review_never_dismiss=quota\n' >> .ant/config
bucket Dismissed "the quota drifts by one -- sonnet -- disproof: tests/limit.py::test_drift passes"
check "evidence: review_never_dismiss= adds words to the floor" '! "$ANT" evidence burst-reset --tier 3 > "$T/b9" 2>&1 && grep -q "never dismissed" "$T/b9"'
sed -i.bak '/^review_never_dismiss=/d' .ant/config && rm -f .ant/config.bak
review sonnet

# @S-evidence-036
# The load the reviewers assumed, and four parts per finding.
LOAD="" review sonnet
check "evidence: a review with no load line fails and names it" '! "$ANT" evidence burst-reset --tier 3 > "$T/l1" 2>&1 && grep -q -- "- load:" "$T/l1" && last "$T/l1" | grep -q "nothing ran"'
LOAD="tbd" review sonnet
check "evidence: a load line that says only tbd fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/l2" 2>&1 && grep -q -- "- load:" "$T/l2"'
review sonnet; sed -i.bak 's/^- load:.*/- Load: 10 req\/s at peak (deploy config)/' "$RV" && rm -f "$RV.bak"
check "evidence: the load key is read case-insensitively" '"$ANT" evidence burst-reset --tier 3 > "$T/l3" 2>&1 || { cat "$T/l3"; false; }'
LOAD="" review sonnet; printf '\n## Notes\n- load: quoted below the header\n' >> "$RV"
check "evidence: a load line below the first heading declares nothing" '! "$ANT" evidence burst-reset --tier 3 > "$T/l4" 2>&1 && grep -q -- "- load:" "$T/l4"'
bucket "Act on" "the reset skips the lock -- raised by sonnet -- blocks: user-hit bug -- shown by: bash tests/race.sh printed 11 accepted -- does: the reset reads then writes -- goes wrong: two resets leave 11 accepted -- fix: take the bucket lock"
check "evidence: an Act on finding missing a part fails and names it" '! "$ANT" evidence burst-reset --tier 3 > "$T/q1" 2>&1 && grep -q "if skipped:" "$T/q1" && grep -q "the reset skips the lock" "$T/q1"'
bucket Consider "the log line is noisy -- sonnet -- does: logs every request"
check "evidence: a Consider finding missing parts fails and names each" '! "$ANT" evidence burst-reset --tier 3 > "$T/q2" 2>&1 && grep -q "goes wrong:, fix:, if skipped:" "$T/q2"'
bucket Consider "the log line is noisy -- sonnet -- does: logs every request -- goes wrong: 10 req/s fills 1 GB a day -- fix: log at debug -- if skipped: the disk fills in a month"
check "evidence: a Consider finding with the four parts passes" '"$ANT" evidence burst-reset --tier 3 > "$T/q3" 2>&1 || { cat "$T/q3"; false; }'
bucket Consider "the log line is noisy -- sonnet -- Does: logs every request; Goes wrong: 1 GB a day; Fix: debug level; If skipped: the disk fills"
check "evidence: labels are read case-insensitively, after \"; \" too" '"$ANT" evidence burst-reset --tier 3 > "$T/q3b" 2>&1 || { cat "$T/q3b"; false; }'
bucket Consider "the log line is noisy -- sonnet -- it does: logs; it goes wrong: often; the fix: debug; if skipped: fills"
check "evidence: a label inside a sentence is not a label" '! "$ANT" evidence burst-reset --tier 3 > "$T/q3c" 2>&1 && grep -q "does:, goes wrong:, fix:" "$T/q3c"'
review sonnet; awk '{ print } $0 == "## Consider" { getline; print "The log is noisy, worth a look." }' "$RV" > "$RV.t" && mv "$RV.t" "$RV"
check "evidence: prose under Consider that is not an item fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/q4" 2>&1 && grep -q "each Consider finding as a list item" "$T/q4"'
bucket Consider "known limit (budget stop): low: a log line is noisy"
check "evidence: a known limit written by a budget stop needs no parts" '"$ANT" evidence burst-reset --tier 3 > "$T/q5" 2>&1 || { cat "$T/q5"; false; }'
review sonnet

# @S-evidence-026
rm -f "$FM"
check "evidence: tier 3 without failure-model.md fails before anything runs" '! "$ANT" evidence burst-reset --tier 3 > "$T/f1" 2>&1 && grep -q "failure-model.md" "$T/f1" && last "$T/f1" | grep -q "nothing ran"'
fm ""
check "evidence: an empty safety fact fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/f2" 2>&1 && grep -q "safe because" "$T/f2"'
fm "the lock" "pretty sure"
check "evidence: a certainty off the ladder fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/f3" 2>&1 && grep -q "said | read | traced | tested | reproduced" "$T/f3"'
fm "the lock" "tested reproduced" "none -- no time"
check "evidence: a certainty is one word of the ladder" '! "$ANT" evidence burst-reset --tier 3 > "$T/f3b" 2>&1 && grep -q "said | read | traced | tested | reproduced" "$T/f3b"'
fm "the lock" tested "none -- no time"
check "evidence: tested with no proving command fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/f4" 2>&1 && grep -q "names the command that proves it" "$T/f4"'
fm "the lock" read "none"
check "evidence: an unproven fact says why" '! "$ANT" evidence burst-reset --tier 3 > "$T/f5" 2>&1 && grep -q "reason is not optional" "$T/f5"'
fm "the lock" read "none -- the lock is in a library we do not run here"
check "evidence: read, unproven with a reason, passes with a warning" '"$ANT" evidence burst-reset --tier 3 > "$T/f6" 2>&1 && grep -q "warning: the safety fact is unproven" "$T/f6" || { cat "$T/f6"; false; }'
fm "the lock" tested "bash tests/rate_limit.test.sh" "- two resets race"
check "evidence: a mode without its layer or known limit fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/f7" 2>&1 && grep -q "each mode under ## Modes" "$T/f7"'
fm "the lock" tested "bash tests/rate_limit.test.sh" "- two resets race -- suite
- a reset during a deploy"
check "evidence: one bad mode among good ones fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/f7b" 2>&1 && grep -q "a reset during a deploy" "$T/f7b"'
fm "the lock" tested "bash tests/rate_limit.test.sh" ""
check "evidence: no mode fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/f8" 2>&1 && grep -q "no ## Modes item" "$T/f8"'
# @S-evidence-026
check "evidence: the no-mode hint names duplicate delivery and a burst on recovery" 'grep -q "duplicate delivery, a burst on recovery" "$T/f8"'
fm
check "evidence: a filled failure model is a row, quoted in the report" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/f9" 2>&1 && grep -q "^| failure model | 3 | failure-model.md | safe because: the reset runs under the bucket lock (certainty: tested; proved by: bash tests/rate_limit.test.sh; 1 mode(s)) |" .ant/work/burst-reset/EVIDENCE.md && sed -n "/^## Failure model/,/^## /p" .ant/work/burst-reset/EVIDENCE.md | grep -q "^> - certainty: tested" || { cat "$T/f9"; false; }'
check "evidence: tier 2 needs no failure model" 'rm -f "$FM"; "$ANT" evidence burst-reset --tier 2 >/dev/null 2>&1 && ! grep -q "^| failure model" .ant/work/burst-reset/EVIDENCE.md'
fm

# @S-evidence-027
W=.ant/work/burst-reset/walk
printf 'VERIFIED reset as admin -- the counter read 0 after reset\nNOT VERIFIED reset as viewer -- needs: a viewer account on dev\nINCONCLUSIVE reset during a burst -- needs: a load script that holds 11 req/min\n' > "$W"; echo "$OL" >> "$W"
check "evidence: each walk outcome is a row; the run still passes" \
  '"$ANT" evidence burst-reset --tier 2 > "$T/w1" 2>&1 && grep -q "^| walk | 2 | walk | VERIFIED: reset as admin -- the counter read 0 after reset |" .ant/work/burst-reset/EVIDENCE.md && grep -q "^| walk | 2 | walk | NOT VERIFIED: reset as viewer -- needs: a viewer account on dev |" .ant/work/burst-reset/EVIDENCE.md && last "$T/w1" | grep -q PASS || { cat "$T/w1"; false; }'
printf 'NOT VERIFIED reset as viewer -- could not log in\n' > "$W"; echo "$OL" >> "$W"
check "evidence: NOT VERIFIED without its concrete prerequisite fails" '! "$ANT" evidence burst-reset --tier 2 > "$T/w2" 2>&1 && grep -q "needs:" "$T/w2"'
printf 'INCONCLUSIVE reset during a burst -- needs: tbd\n' > "$W"; echo "$OL" >> "$W"
check "evidence: a vague prerequisite fails" '! "$ANT" evidence burst-reset --tier 2 > "$T/w3" 2>&1 && grep -q "concrete prerequisite" "$T/w3"'
printf 'VERIFIED reset as admin -- none\n' > "$W"; echo "$OL" >> "$W"
check "evidence: a VERIFIED journey says what was seen, not none" '! "$ANT" evidence burst-reset --tier 2 > "$T/w3b" 2>&1 && grep -q "says what was seen" "$T/w3b"'
printf 'UI unverified -- no time\n' > "$W"; echo "$OL" >> "$W"
check "evidence: a line outside the three outcomes fails" '! "$ANT" evidence burst-reset --tier 2 > "$T/w4" 2>&1 && grep -q "VERIFIED|NOT VERIFIED|INCONCLUSIVE" "$T/w4"'
# @S-evidence-038
printf 'VERIFIED reset as admin -- the counter read 0\n' > "$W"
check "evidence: an outcome with no Outcome line in the walk fails, naming the line" \
  '! "$ANT" evidence burst-reset --tier 2 > "$T/x1" 2>&1 && grep -q "Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <how>" "$T/x1" && last "$T/x1" | grep -q FAILED'
rm -f "$W"
check "evidence: an outcome and no walk file fails" '! "$ANT" evidence burst-reset --tier 2 > "$T/x2" 2>&1 && grep -q "Outcome:" "$T/x2"'
printf 'Outcome: VERIFIED tbd [outcome %s]\n' "$OH" > "$W"
check "evidence: a placeholder how fails" '! "$ANT" evidence burst-reset --tier 2 > "$T/x3" 2>&1 && grep -q "Outcome:" "$T/x3"'
printf '%s\n%s\n' "$OL" "$OL" > "$W"
check "evidence: two Outcome lines fail" '! "$ANT" evidence burst-reset --tier 2 > "$T/x4" 2>&1 && grep -q "one Outcome line" "$T/x4"'
printf 'Outcome: INCONCLUSIVE needs: a viewer account on dev [outcome %s]\n' "$OH" > "$W"
check "evidence: an INCONCLUSIVE outcome is a row and debt; the run passes, and it is not a UI journey" \
  '"$ANT" evidence burst-reset --tier 2 > "$T/x5" 2>&1 && grep -q "^| outcome | 2 | walk | INCONCLUSIVE: needs: a viewer account on dev |" .ant/work/burst-reset/EVIDENCE.md && ! grep -q "^| walk |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/x5"; false; }'
check "evidence: a VERIFIED outcome passes with its row" \
  'echo "$OL" > "$W" && "$ANT" evidence burst-reset --tier 2 > "$T/x6" 2>&1 && grep -q "^| outcome | 2 | walk | VERIFIED: ran ant evidence" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/x6"; false; }'
echo "$OL" > "$W"
# @S-commit-014
check "evidence: the outcome row carries the hash of the outcome it walked" \
  '"$ANT" evidence burst-reset --tier 2 >/dev/null 2>&1 && grep -q "^| outcome | 2 | walk | VERIFIED: .* | | | outcome $(git hash-object .ant/work/burst-reset/outcome) |$" .ant/work/burst-reset/EVIDENCE.md'
# The walk names the outcome it walked: a walk of another outcome is stale,
# with or without an earlier EVIDENCE.md (round 2: walk A, approve B, PASS).
printf 'Outcome: VERIFIED ran ant evidence on the fixture and read the verdict line\n' > "$W"
check "evidence: an Outcome line that names no outcome hash fails, naming the tag" \
  '! "$ANT" evidence burst-reset --tier 2 > "$T/x7" 2>&1 && grep -q "\[outcome <hash>\]" "$T/x7" && last "$T/x7" | grep -q FAILED'
printf 'Outcome: VERIFIED ran it [outcome %s]\n' "${OH:0:4}" > "$W"
check "evidence: a tag under 7 hex digits is not a hash" '! "$ANT" evidence burst-reset --tier 2 > "$T/x8" 2>&1 && last "$T/x8" | grep -q FAILED'
printf 'Outcome: VERIFIED <how> [outcome %s]\n' "$OH" > "$W"
check "evidence: the template's <how>, pasted with the printed hash, fails" \
  '! "$ANT" evidence burst-reset --tier 2 > "$T/x8b" 2>&1 && grep -q "says how it was walked or why not" "$T/x8b" && last "$T/x8b" | grep -q FAILED'
echo "$OL" > "$W"
\cp -f .ant/work/burst-reset/outcome "$T/outcome.a"
"$ANT" change outcome burst-reset "an operator reads the reset's verdict and its time" >/dev/null 2>&1
"$ANT" change approve burst-reset >/dev/null 2>&1
check "evidence: a walk of the previous outcome fails after the outcome changed and was approved again" \
  '! "$ANT" evidence burst-reset --tier 2 > "$T/x9" 2>&1 && grep -q "walk it again" "$T/x9" && last "$T/x9" | grep -q FAILED'
rm -f .ant/work/burst-reset/EVIDENCE.md
check "evidence: deleting EVIDENCE.md first does not make the stale walk pass" \
  '! "$ANT" evidence burst-reset --tier 2 > "$T/x10" 2>&1 && grep -q "walk it again" "$T/x10"'
check "evidence: the walk of the current outcome passes" \
  'echo "Outcome: VERIFIED read the verdict and its time [outcome $(git hash-object .ant/work/burst-reset/outcome)]" > "$W" && "$ANT" evidence burst-reset --tier 2 > "$T/x11" 2>&1 && last "$T/x11" | grep -q PASS || { cat "$T/x11"; false; }'
\cp -f "$T/outcome.a" .ant/work/burst-reset/outcome; "$ANT" change approve burst-reset >/dev/null 2>&1; echo "$OL" > "$W"
# @S-change-006
"$ANT" change new waived >/dev/null 2>&1
"$ANT" change approve waived --tier 1 >/dev/null 2>&1
check "evidence --tier 2: a tier 1 waiver approved under auto is approved again, so it needs the outcome" \
  '! "$ANT" evidence waived --tier 2 > "$T/v1" 2>&1 && grep -q "ant change outcome waived" "$T/v1" && last "$T/v1" | grep -q FAILED'
"$ANT" change approve waived --tier 1 --by "yes, tier 1" >/dev/null 2>&1
check "evidence --tier 2: a tier 1 waiver under a human approval fails, naming the fix" \
  '! "$ANT" evidence waived --tier 2 > "$T/v2" 2>&1 && grep -q "ant change outcome waived" "$T/v2" && grep -qx "mode human" .ant/work/waived/approval'
rm -rf .ant/work/waived

# @S-evidence-028
check "evidence: the report names the ant that ran, version and code hash" \
  '"$ANT" evidence burst-reset --tier 2 >/dev/null 2>&1 && grep -qE "^- ant: $(cat "$HOME_DIR/VERSION") \(code [0-9a-f]{12}\)$" .ant/work/burst-reset/EVIDENCE.md'


# @S-evidence-027
# push-scope names the debt a commit carries.
U="$T/up.git"; git init -q --bare "$U"
git remote add origin "$U"; git push -q origin HEAD:main 2>/dev/null; git branch -q -u origin/main 2>/dev/null || git branch -q --set-upstream-to=origin/main

echo w > w; git add w; git commit -q --no-verify -m "feat: w" -m "Evidence-walk: 0 verified, 1 not verified, 0 inconclusive
Evidence-walk-debt: reset as viewer -- needs: a viewer account (NOT VERIFIED)"
"$ANT" push-scope > "$T/p3" 2>&1
check "push-scope: UI walk debt is named and counted" \
  'grep -q "feat: w.*UI walk debt: reset as viewer -- needs: a viewer account (NOT VERIFIED)" "$T/p3" && grep -q "1 commit(s) carry UI walk debt" "$T/p3" || { cat "$T/p3"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
