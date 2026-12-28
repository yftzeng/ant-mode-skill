#!/usr/bin/env bash
# The BDD workflow: feature specs found and reused before new ones are made,
# linted against their tests and decisions, indexed; EVIDENCE that maps
# scenarios to tests; push-scope naming auto-approved changes.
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
# A change that states its outcome and has walked it (S-change-006, S-evidence-038).
newch() { "$ANT" change new "$1" --outcome "a user sees $1 work" >/dev/null 2>&1 && printf 'Outcome: VERIFIED ran %s in the fixture [outcome %s]\n' "$1" "$(git hash-object ".ant/work/$1/outcome")" > ".ant/work/$1/walk"; }
last() { tail -n 1 "$1"; }

mkrepo() {
  local r="$T/$1"
  mkdir -p "$r"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t \
      && echo seed > seed && git add seed && git commit -q --no-verify -m seed ) >/dev/null 2>&1
  echo "$r"
}
# <slug> <title> <scenario lines "id|title", newline separated> <revisions>
feature() {
  local f="specs/features/$1.md" id title
  mkdir -p specs/features
  { printf '# Feature: %s\n\n```gherkin\nFeature: %s\n' "$2" "$2"
    while IFS='|' read -r id title; do
      [ -n "$id" ] && printf '  @%s\n  Scenario: %s\n    Then it holds\n' "$id" "$title"
    done <<< "$3"
    printf '```\n\n## Must NOT\n- @N-%s-001 nothing else breaks\n\n## Revisions\n%s\n' "$1" "$4"; } > "$f"
}

R=$(mkrepo wf)
cd "$R" || exit 2
"$ANT" init >/dev/null 2>&1
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
feature rate-limit "Rate limit per API key" "S-rate-limit-001|a burst over the limit is refused
S-rate-limit-002|the limit resets after a minute" "- 2026-10-18 · +S-rate-limit-001 +S-rate-limit-002 · decision: none -- first"
mkdir -p tests specs/decisions
printf '# @S-rate-limit-001 @S-rate-limit-002 @N-rate-limit-001\ntrue\n' > tests/rate_limit.test.sh
printf '# D-0001 Token bucket for rate limits\n\n| | |\n|---|---|\n| Features | rate-limit |\n' > specs/decisions/D-0001-token-bucket-for-rate-limits.md
git add -A; git commit -q --no-verify -m "rate limit"

# ---------------------------------------------------------------- reuse first
# @S-reuse-001
check "spec find: lists what already covers the words, best first, as path:line" \
  '"$ANT" spec find rate limit burst > "$T/f1" 2>&1 && grep -q "specs/features/rate-limit.md:[0-9]*:.*burst over the limit" "$T/f1" && grep -q "specs/decisions/D-0001-token-bucket-for-rate-limits.md:1:" "$T/f1" && [ "$(sed -n 1p "$T/f1" | grep -c burst)" = 1 ]'
check "spec find: writes nothing" '[ -z "$(git status --porcelain)" ]'
# @S-reuse-002
check "spec new-feature: refused while related features exist, and they are named" \
  '! "$ANT" spec new-feature rate-limit-burst > "$T/n1" 2>&1 && grep -q "specs/features/rate-limit.md" "$T/n1" && grep -q -- "--because" "$T/n1" && [ ! -e specs/features/rate-limit-burst.md ]'
check "spec new-feature --because: created, and the reason is its first Revision" \
  '"$ANT" spec new-feature rate-limit-burst --because "bursts are billed, limits are not" > "$T/n2" 2>&1 && grep -q "bursts are billed, limits are not" specs/features/rate-limit-burst.md && grep -q "^## Revisions" specs/features/rate-limit-burst.md'
# @N-reuse-001
check "spec new-feature: nothing related needs no reason" '"$ANT" spec new-feature invoice-export >/dev/null 2>&1 && [ -f specs/features/invoice-export.md ]'
# @S-reuse-004
mkdir -p other/features
# First match wins in .ant/config, and ant init wrote features=specs/features.
sed '/^features=/d' .ant/config > "$T/cf" && { cat "$T/cf"; echo "features=specs/features other/features"; } > .ant/config
check "spec new-feature --in: created in the named features directory" '"$ANT" spec new-feature payroll-run --in other/features >/dev/null 2>&1 && [ -f other/features/payroll-run.md ] && [ ! -e specs/features/payroll-run.md ]'
check "spec new-feature --in: a directory not in features= is refused" '! "$ANT" spec new-feature payroll-two --in elsewhere > "$T/in2" 2>&1 && grep -q "not one of" "$T/in2"'
rm -rf other; sed '/^features=/d' .ant/config > "$T/cf" && { cat "$T/cf"; echo "features=specs/features"; } > .ant/config
check "spec new-feature: an existing slug is refused" '! "$ANT" spec new-feature invoice-export --because x >/dev/null 2>&1'
rm -f specs/features/rate-limit-burst.md specs/features/invoice-export.md
# @S-reuse-003
check "record new decision: refused while related decisions exist" \
  '! "$ANT" record new decision "Token bucket burst size" > "$T/d1" 2>&1 && grep -q "D-0001-token-bucket" "$T/d1" && [ "$(ls specs/decisions | wc -l | tr -d " ")" = 1 ]'
check "record new decision --because: created, the reason written in" \
  '"$ANT" record new decision "Token bucket burst size" --because "D-0001 chose the algorithm, this sizes it" > "$T/d2" 2>&1 && grep -l "D-0001 chose the algorithm" specs/decisions/D-0002-*.md >/dev/null'
rm -f specs/decisions/D-0002-*.md

# ---------------------------------------------------------------- lint
check "spec lint: no index yet fails, and says how to make one" '! "$ANT" spec lint > "$T/l0" 2>&1 && grep -q "ant spec index" "$T/l0"'
"$ANT" spec index >/dev/null 2>&1; git add -A; git commit -q --no-verify -m index
# @S-spec-lint-001
# @N-spec-lint-002
check "spec lint: a well-formed repo passes, with its counts" \
  '"$ANT" spec lint > "$T/l1" 2>&1 && last "$T/l1" | grep -q "^ant spec lint: OK (1 features, 2 scenarios, 1 tests)" || { cat "$T/l1"; false; }'
cp specs/features/rate-limit.md "$T/rl"
lint_bad() {  # <name> <message ERE>
  check "spec lint: $1" '! "$ANT" spec lint > "$T/lb" 2>&1 && grep -qE "'"$2"'" "$T/lb" || { cat "$T/lb"; false; }'
  cp "$T/rl" specs/features/rate-limit.md
}
# @S-spec-lint-002
sed 's/^  @S-rate-limit-002$//' "$T/rl" > specs/features/rate-limit.md
lint_bad "a scenario without a tag" "rate-limit.md:[0-9]+: .*Scenario without"
sed 's/@S-rate-limit-002/@S-billing-002/' "$T/rl" > specs/features/rate-limit.md
lint_bad "an id from another feature" "S-billing-002.*not this file"
sed 's/@S-rate-limit-002/@S-rate-limit-001/' "$T/rl" > specs/features/rate-limit.md
lint_bad "an id used twice" "S-rate-limit-001.*more than once"
sed 's/^- 2026-10-18 · +S-rate-limit-001 +S-rate-limit-002 · decision: none -- first$/- 2026-10-18 rewritten/' "$T/rl" > specs/features/rate-limit.md
lint_bad "a Revisions line changed against HEAD" "Revisions.*append-only"
{ cat "$T/rl"; echo "- 2026-10-19 · -S-rate-limit-002 · decision: none -- gone"; } > specs/features/rate-limit.md
lint_bad "a removed id still tagged is a reused id" "S-rate-limit-002.*removed"
# @S-spec-lint-003
printf '  @S-rate-limit-003\n  Scenario: an untested one\n' > "$T/extra"
# The block comes from a file: BWK awk (macOS) refuses a newline in -v.
awk -v xf="$T/extra" '/^```$/ && !d { while ((getline l < xf) > 0) print l; d = 1 } { print }' "$T/rl" > specs/features/rate-limit.md
lint_bad "a scenario no test names" "S-rate-limit-003.*no test"
# A tag inside a string is a fixture (this repo's own tests write them), not
# a reference: only a comment line names an id.
printf 'printf "@S-rate-limit-777 in a fixture"\n' > tests/fixture.test.sh
check "spec lint: a tag inside a string is not a reference" '"$ANT" spec lint > "$T/lf" 2>&1 || { cat "$T/lf"; false; }'
rm -f tests/fixture.test.sh
printf '# @S-rate-limit-009\n' > tests/orphan.test.sh
lint_bad "a test naming an id no feature has" "tests/orphan.test.sh.*S-rate-limit-009"
rm -f tests/orphan.test.sh
# @S-spec-lint-004
{ cat "$T/rl"; echo "- 2026-10-19 · ~S-rate-limit-001 · D-0042"; } > specs/features/rate-limit.md
lint_bad "a Revisions decision that does not exist" "D-0042.*no such decision"
sed 's/| Features | rate-limit |/| Features | rate-limit, ghost |/' specs/decisions/D-0001-token-bucket-for-rate-limits.md > "$T/d"
cp specs/decisions/D-0001-token-bucket-for-rate-limits.md "$T/dorig"; cp "$T/d" specs/decisions/D-0001-token-bucket-for-rate-limits.md
lint_bad "a decision naming a feature that does not exist" "D-0001.*ghost"
cp "$T/dorig" specs/decisions/D-0001-token-bucket-for-rate-limits.md

# @S-spec-lint-005
check "spec index: lists each feature, its scenarios, tests and decisions" \
  'grep -q "rate-limit" specs/README.md && grep -q "D-0001" specs/README.md && grep -q "S-rate-limit-001" specs/README.md' 
feature rate-limit "Rate limit per API key" "S-rate-limit-001|a burst over the limit is refused
S-rate-limit-002|the limit resets after a minute
S-rate-limit-003|a third" "- 2026-10-18 · +S-rate-limit-001 +S-rate-limit-002 · decision: none -- first
- 2026-10-19 · +S-rate-limit-003 · decision: none -- third"
printf '# @S-rate-limit-003\n' > tests/third.test.sh
check "spec lint: a stale index fails" '! "$ANT" spec lint > "$T/ix" 2>&1 && grep -q "specs/README.md is stale" "$T/ix"'
"$ANT" spec index >/dev/null 2>&1
check "spec lint: and passes once regenerated" '"$ANT" spec lint >/dev/null 2>&1'
chmod 444 specs/README.md
check "spec index: an index it cannot write fails it" \
  '! "$ANT" spec index > "$T/iw" 2>&1 && grep -q "ant spec index: FAILED (cannot write specs/README.md)" "$T/iw"'
chmod 644 specs/README.md
# @N-spec-lint-001
check "spec lint: files without Gherkin in the features dir are prose specs, not linted" \
  'printf "# Old prose spec\\n\\nF-001 something\\n" > specs/features/legacy.md && "$ANT" spec lint >/dev/null 2>&1'
rm -f specs/features/legacy.md

# ---------------------------------------------------------------- evidence
git add -A; git commit -q --no-verify -m third
newch burst-reset
feature rate-limit "Rate limit per API key" "S-rate-limit-001|a burst over the limit is refused
S-rate-limit-002|the limit resets after thirty seconds
S-rate-limit-004|a fourth, untested" "- 2026-10-18 · +S-rate-limit-001 +S-rate-limit-002 · decision: none -- first
- 2026-10-19 · +S-rate-limit-003 · decision: none -- third
- 2026-10-20 · ~S-rate-limit-002 +S-rate-limit-004 -S-rate-limit-003 · decision: none -- shorter window"
rm -f tests/third.test.sh
# @S-evidence-023 -- the feature changed and nobody ran ant spec index
check "evidence: writes a stale spec index before it reads the source state" \
  '{ "$ANT" spec lint > "$T/i0" 2>&1 || true; } && grep -q "is stale" "$T/i0" && { "$ANT" evidence burst-reset --tier 1 > "$T/v23" 2>&1 || true; } && { "$ANT" spec lint > "$T/i1" 2>&1 || true; } && ! grep -q "is stale" "$T/i1" && ! grep -q "changed during the run" "$T/v23"'
"$ANT" spec index >/dev/null 2>&1
# @S-evidence-001
check "evidence: an added scenario no test names fails as UNMAPPED" \
  '! "$ANT" evidence burst-reset --tier 1 > "$T/v1" 2>&1 && grep -q "S-rate-limit-004.*UNMAPPED" .ant/work/burst-reset/EVIDENCE.md'
printf '# @S-rate-limit-004\n' > tests/fourth.test.sh
check "evidence: maps every added or changed scenario to the tests naming it" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/v2" 2>&1 && grep -qE "^\| S-rate-limit-002 \| .*tests/rate_limit.test.sh.* \| mapped \|" .ant/work/burst-reset/EVIDENCE.md && grep -qE "^\| S-rate-limit-004 \| .*tests/fourth.test.sh.* \| mapped \|" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/v2"; false; }'
check "evidence: lists what the change added, changed and removed" \
  'grep -qx -- "- scenarios: ~S-rate-limit-002 +S-rate-limit-004 -S-rate-limit-003" .ant/work/burst-reset/EVIDENCE.md'
# @S-evidence-002
printf 'suite | 1 | pass | true\nbrowser | 1 | pass | true\nrandom | 1 | pass | true\nlegacy | 1 | pass | true\n' > .ant/gauntlet.conf
printf 'browser n-a no user interface here\nrandom unavailable pytest-randomly not installed\nlegacy substituted two repeat runs -- cannot see order dependence\n' > .ant/work/burst-reset/skip
check "evidence: layers not run are listed under three kinds, never as pass" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/v3" 2>&1 && grep -q "^### N-A" .ant/work/burst-reset/EVIDENCE.md && grep -q "^### UNAVAILABLE" .ant/work/burst-reset/EVIDENCE.md && grep -q "^### SUBSTITUTED" .ant/work/burst-reset/EVIDENCE.md && grep -q "| legacy .*substituted: two repeat runs" .ant/work/burst-reset/EVIDENCE.md && last "$T/v3" | grep -q "1 run, 3 not run" || { cat "$T/v3"; false; }'
printf 'browser skipped because\n' > .ant/work/burst-reset/skip
check "evidence: a not-run kind other than n-a, unavailable, substituted fails" \
  '! "$ANT" evidence burst-reset --tier 1 > "$T/v4" 2>&1 && grep -q "n-a, unavailable or substituted" "$T/v4"'
rm -f .ant/work/burst-reset/skip; printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
# @S-evidence-003
check "evidence: no notes says so" '"$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1 && sed -n "/^## Honest notes/,\$p" .ant/work/burst-reset/EVIDENCE.md | grep -q "none written"'
printf 'The burst test uses a fake clock; real time is not exercised.\n' > .ant/work/burst-reset/notes.md
check "evidence: notes.md becomes the Honest notes section" \
  '"$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1 && sed -n "/^## Honest notes/,\$p" .ant/work/burst-reset/EVIDENCE.md | grep -q "fake clock"'
# @S-evidence-004
check "evidence-mode: trailer by default, the report stays in .ant/work" \
  '"$ANT" evidence-mode > "$T/m1" 2>&1 && last "$T/m1" | grep -q "evidence: trailer" && [ ! -d specs/evidence ]'
"$ANT" evidence-mode commit >/dev/null 2>&1
check "evidence-mode commit: the report is also written to specs/evidence and named in EVIDENCE" \
  '"$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1 && ls specs/evidence/*-burst-reset.md >/dev/null 2>&1 && grep -q "^- report: specs/evidence/.*-burst-reset.md$" .ant/work/burst-reset/EVIDENCE.md'
check "evidence-mode commit: the report is not part of the source state it describes" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/m2" 2>&1 && ! grep -q "changed during the run" "$T/m2"'
"$ANT" evidence-mode trailer >/dev/null 2>&1; rm -rf specs/evidence

# @S-evidence-024
# A layer red once and green when run again on the same tree: a flaky test in
# make ci. The script lives outside the repo, so every run sees one source
# tree; the flag file beside it makes the next run red, printing flaky-out.
cat > "$T/flaky.sh" <<'EOF'
#!/usr/bin/env bash
flag="$(dirname "$0")/flaky-red"
[ -e "$flag" ] || exit 0
rm -f "$flag"
cat "$(dirname "$0")/flaky-out"
exit 1
EOF
{ printf 'ok   one\n'
  printf '\033[31m✗\033[0m 03:10:22Z lane ant-mode FAILED (rc=1)\n'
  printf '  FAIL a key that does not choose the gate may differ\n'
  printf '  FAIL a key that does not choose the gate may differ\n'
  printf 'not ok 4 a | pipe\\\n'
  printf 'ERROR five\n'; } > "$T/flaky-out"
printf 'suite | 1 | pass | true\nflaky | 1 | pass | bash %s/flaky.sh\n' "$T" > .ant/gauntlet.conf
# Read inside the check strings, which shellcheck does not see.
# shellcheck disable=SC2034
EV=.ant/work/burst-reset/EVIDENCE.md
# shellcheck disable=SC2034
REDL='flaky red: ✗ 03:10:22Z lane ant-mode FAILED (rc=1) · FAIL a key that does not choose the gate may differ · not ok 4 a / pipe · +1 more'
touch "$T/flaky-red"
check "evidence: the first run on a source tree reports no reruns, and its layers are recorded" \
  '! "$ANT" evidence burst-reset --tier 1 > "$T/rr1" 2>&1 && ! grep -q "^- reruns:" "$EV" && [ "$(awk -F"\t" "\$3 == \"flaky\" && \$4 == \"FAIL\" && \$7 == 4" .ant/work/burst-reset/runs.tsv | wc -l | tr -d " ")" = 1 ] || { cat "$T/rr1"; false; }'
check "evidence: a rerun on the same tree names the earlier run, its red layer, how many red lines and its time" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/rr2" 2>&1 && grep -qE "^- reruns: 1 earlier run on this source tree, [0-9]+s in all: [0-9-]+T[0-9:]+Z [0-9]+s flaky red \(4 red lines\)$" "$EV" && grep -qF "reruns: 1 earlier run" "$T/rr2" || { cat "$T/rr2" "$EV"; false; }'
check "evidence: the red lines themselves are listed below the header only" \
  'grep -qE "^- [0-9-]+T[0-9:]+Z " "$EV" && grep -qF -- " $REDL" "$EV" && [ "$(grep -c "FAIL a key" "$EV")" = 1 ] && [ "$(sed -n "/^## Earlier runs on this source tree/,\$p" "$EV" | grep -c "FAIL a key")" = 1 ] && ! grep -q "FAIL a key" "$T/rr2" || { cat "$EV"; false; }'
check "evidence: a green earlier run is listed as pass" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/rr3" 2>&1 && grep -qE "^- reruns: 2 earlier runs on this source tree, [0-9]+s in all: .*flaky red .*; [0-9-]+T[0-9:]+Z [0-9]+s pass$" "$EV" || { cat "$T/rr3" "$EV"; false; }'
check "evidence: only the latest five runs are listed, the older ones counted" \
  'for i in 1 2 3; do "$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1; done; "$ANT" evidence burst-reset --tier 1 > "$T/rr4" 2>&1 && grep -q "^- reruns: 6 earlier runs on this source tree, [0-9]*s in all: (1 older not listed) " "$EV" && ! grep -q "flaky red" "$EV" && [ "$(grep "^- reruns:" "$EV" | grep -o "Z [0-9]*s pass" | wc -l | tr -d " ")" = 5 ] || { cat "$T/rr4" "$EV"; false; }'
echo other > rerun-tag
check "evidence: a run on another source tree reports no reruns" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/rr5" 2>&1 && ! grep -q "^- reruns:" "$EV" || { cat "$T/rr5"; false; }'
# Control characters and bidi overrides from a log reach neither the report nor
# the screen: OSC 52 writes the reader's clipboard, U+202E reorders what is read.
echo control > rerun-tag
printf 'FAIL ctl\v1\f2 \033]52;c;aGk=\a3 \a4 x\b5 \033[?25l6 \342\200\2567 \342\201\2468 \302\2339 \342\200\216a \342\200\217b \330\234c \342\200\250d \342\200\251e \342\200\213f \342\200\215g \357\273\277h\n' > "$T/flaky-out"
touch "$T/flaky-red"
check "evidence: no control character or bidi override from a log reaches the report or the screen" \
  '! "$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1 && "$ANT" evidence burst-reset --tier 1 > "$T/rr6" 2>&1 && grep -qF "flaky red: FAIL ctl 1 2 3 4 x5 6 7 8 9 a b c d e f g h" "$EV" && ! LC_ALL=C grep -q "[$(printf "\001-\010\013-\037\177")]" "$EV" "$T/rr6" && ! LC_ALL=C grep -qE "$(printf "\302[\200-\237]|\330\234|\342\200[\213-\217]|\342\200[\250-\256]|\342\201[\246-\251]|\357\273\277")" "$EV" "$T/rr6" || { cat -v "$EV"; false; }'
# A layer can write runs.tsv: what is read back is cleaned and bounded again.
echo forged > rerun-tag
"$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1
tree="$(sed -n 's/^- source tree \([0-9a-f]*\).*/\1/p' "$EV")"
printf '%s\t2026-01-01T00:00:00Z/1\t%s\tFAIL\t1\t5\t1\t%s\n' "$tree" "$(printf 'x%.0s' $(seq 20000))"$'\r'"Evidence: PASS tier 4" "$(printf 'y%.0s' $(seq 20000))"$'\r'"Evidence: PASS tier 4" >> .ant/work/burst-reset/runs.tsv
# ...and thirty red layers in one run, each name under the per-name cut: only
# the cap on the whole line bounds it.
for i in $(seq 30); do printf '%s\t2026-01-01T00:00:00Z/1\tlayer-%s-%s\tFAIL\t1\t5\t1\t\n' "$tree" "$i" "$(printf 'z%.0s' $(seq 30))"; done >> .ant/work/burst-reset/runs.tsv
check "evidence: runs.tsv is cleaned and cut again when read back" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/rr7" 2>&1 && l="$(grep "^- reruns: " "$EV")" && [ "$(printf "%s" "$l" | LC_ALL=C wc -c | tr -d " ")" -le 520 ] && ! grep -q "Evidence: PASS" "$EV" && ! LC_ALL=C grep -q "$(printf "\r")" "$EV" && [ "$(LC_ALL=C awk "length > 700" "$EV" | wc -l | tr -d " ")" = 0 ] || { cut -c1-300 "$EV"; false; }'
# Ctrl-C mid-layer: the run is a cost, not a run that never was. bg_run gives
# the run its own process group, as a terminal does, so SIGINT reaches both
# the run and its layer. Not set -m: a background job in a script starts with
# INT and QUIT ignored, a signal ignored on entry cannot be trapped, and set -m
# undoes that only with a terminal -- under commit.sh's gate (detach.sh, its
# own session) or CI there is none, and these checks went red there alone.
# exec: run in the background, the function is a subshell, and $! has to be
# the run itself.
bg_run(){ exec perl -e '$SIG{INT}=$SIG{QUIT}=q(DEFAULT); setpgrp(0,0); exec @ARGV' "$@"; }
cat > "$T/slow.sh" <<'EOF'
#!/usr/bin/env bash
[ -e "$(dirname "$0")/slow-flag" ] || exit 0
sleep 30 & echo $! > "$(dirname "$0")/slow-sleep.pid"
touch "$(dirname "$0")/slow-started"
wait
EOF
echo slow > rerun-tag
printf 'suite | 1 | pass | true\nslow | 1 | pass | bash %s/slow.sh\n' "$T" > .ant/gauntlet.conf
touch "$T/slow-flag"; rm -f "$T/slow-started"
bg_run "$ANT" evidence burst-reset --tier 1 > "$T/rri" 2>&1 & ipid=$!
n=0; while [ ! -e "$T/slow-started" ] && [ "$n" -lt 1200 ]; do sleep 0.1; n=$((n + 1)); done; [ -e "$T/slow-started" ] || echo "the slow layer had not started after 120 s"
kill -INT -- "-$ipid" 2>/dev/null; wait "$ipid"
# shellcheck disable=SC2034
irc=$?; rm -f "$T/slow-flag"
check "evidence: a layer stopped by Ctrl-C is recorded as interrupted, and the run exits 130" \
  '[ "$irc" = 130 ] && grep -q "interrupted during slow" "$T/rri" && [ -n "$(awk -F"\t" "\$3 == \"slow\" && \$4 == \"interrupted\" && \$5 == 130" .ant/work/burst-reset/runs.tsv)" ] || { echo "rc=$irc"; cat "$T/rri"; false; }'
check "evidence: the next run lists the interrupted one, not a fast pass" \
  '"$ANT" evidence burst-reset --tier 1 > "$T/rr8" 2>&1 && grep -qE "^- reruns: 1 earlier run on this source tree, [0-9]+s in all: [0-9-]+T[0-9:]+Z [0-9]+s slow interrupted$" "$EV" || { cat "$T/rr8" "$EV"; false; }'
# TERM to the run alone -- kill, timeout -- stops a long layer at once, and its
# whole process group with it.
echo term > rerun-tag
touch "$T/slow-flag"; rm -f "$T/slow-started" "$T/slow-sleep.pid"
"$ANT" evidence burst-reset --tier 1 > "$T/rrt" 2>&1 & tpid=$!
n=0; while [ ! -e "$T/slow-started" ] && [ "$n" -lt 1200 ]; do sleep 0.1; n=$((n + 1)); done; [ -e "$T/slow-started" ] || echo "the slow layer had not started after 120 s"
t0=$SECONDS; kill -TERM "$tpid" 2>/dev/null; wait "$tpid"
# shellcheck disable=SC2034
trc=$? tsecs=$((SECONDS - t0)); rm -f "$T/slow-flag"
check "evidence: TERM to the run alone stops the layer at once, records it interrupted, and leaves no process behind" \
  '[ "$trc" = 143 ] && [ "$tsecs" -le 3 ] && grep -q "interrupted during slow" "$T/rrt" && [ -n "$(awk -F"\t" "\$3 == \"slow\" && \$4 == \"interrupted\" && \$5 == 143" .ant/work/burst-reset/runs.tsv)" ] && [ -s "$T/slow-sleep.pid" ] && ! kill -0 "$(cat "$T/slow-sleep.pid")" 2>/dev/null || { echo "rc=$trc after ${tsecs}s"; cat "$T/rrt"; false; }'
# HUP (a closed terminal, a dropped ssh) and QUIT take the same path.
for sig in HUP:129 QUIT:131; do
  echo "${sig%%:*}" > rerun-tag
  touch "$T/slow-flag"; rm -f "$T/slow-started" "$T/slow-sleep.pid"
  # bg_run: a background job in a script otherwise starts with QUIT ignored.
  bg_run "$ANT" evidence burst-reset --tier 1 > "$T/rrs" 2>&1 & tpid=$!
  n=0; while [ ! -e "$T/slow-started" ] && [ "$n" -lt 1200 ]; do sleep 0.1; n=$((n + 1)); done; [ -e "$T/slow-started" ] || echo "the slow layer had not started after 120 s"
  t0=$SECONDS; kill -"${sig%%:*}" "$tpid" 2>/dev/null; wait "$tpid"
  # shellcheck disable=SC2034
  trc=$? tsecs=$((SECONDS - t0)) want="${sig#*:}"; rm -f "$T/slow-flag"
  check "evidence: ${sig%%:*} to the run alone stops the layer at once, records it interrupted, and leaves no process behind" \
    '[ "$trc" = "$want" ] && [ "$tsecs" -le 3 ] && [ -n "$(awk -F"\t" -v w="$want" "\$3 == \"slow\" && \$4 == \"interrupted\" && \$5 == w" .ant/work/burst-reset/runs.tsv)" ] && [ -s "$T/slow-sleep.pid" ] && ! kill -0 "$(cat "$T/slow-sleep.pid")" 2>/dev/null || { echo "rc=$trc after ${tsecs}s"; cat "$T/rrs"; false; }'
done
# 120 characters, not 120 bytes, under LC_ALL=C too.
echo cjk > rerun-tag
printf 'suite | 1 | pass | true\nflaky | 1 | pass | bash %s/flaky.sh\n' "$T" > .ant/gauntlet.conf
printf 'FAIL %s\n' "$(printf '漢%.0s' $(seq 200))" > "$T/flaky-out"; touch "$T/flaky-red"
# shellcheck disable=SC2034
CJK115="$(printf '漢%.0s' $(seq 115))" CJK116="$(printf '漢%.0s' $(seq 116))"
check "evidence: a red line is cut at 120 characters, not bytes, under LC_ALL=C" \
  '! LC_ALL=C "$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1 && LC_ALL=C "$ANT" evidence burst-reset --tier 1 > "$T/rr9" 2>&1 && grep -qF "flaky red: FAIL ${CJK115}…" "$EV" && ! grep -qF "$CJK116" "$EV" || { cat "$EV"; false; }'
# evidence=commit: the copy that is committed keeps the counts and leaves the
# red lines, which can carry a secret, on this machine.
echo commit-mode > rerun-tag
"$ANT" evidence-mode commit >/dev/null 2>&1; rm -rf specs/evidence
pw=Sup3r; printf 'FAIL tests/x.py::test_db - postgresql://appuser:%s@db:5432\n' "${pw}S3cretPassw0rd" > "$T/flaky-out"; touch "$T/flaky-red"
check "evidence-mode commit: the committed copy keeps the reruns line and leaves out the red lines" \
  '! "$ANT" evidence burst-reset --tier 1 >/dev/null 2>&1 && "$ANT" evidence burst-reset --tier 1 > "$T/rrc" 2>&1 && grep -q "S3cretPassw0rd" "$EV" && rep="$(ls specs/evidence/*-burst-reset.md)" && grep -q "^- reruns: 1 earlier run on this source tree, .* flaky red (1 red line)$" "$rep" && grep -q "^Left out of this copy: the red lines stay in .ant/work/burst-reset/EVIDENCE.md.$" "$rep" && ! grep -q "S3cretPassw0rd" "$rep" && grep -q "^## Layers not run" "$rep" && [ "$(tail -n 1 "$rep")" = "$(tail -n 1 "$EV")" ] || { cat "$T/rrc" specs/evidence/*; false; }'
"$ANT" evidence-mode trailer >/dev/null 2>&1; rm -rf specs/evidence
rm -f rerun-tag "$T/flaky-red"; printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf

# @S-evidence-006
# A tier 3 run is reviewed by a model other than the author: one model
# reviewing its own code shares the blind spots it wrote them with.
RV=.ant/work/burst-reset/review.md
AUTHOR=opus
# S-evidence-026: every tier 3-4 run below states its safety fact.
FM=.ant/work/burst-reset/failure-model.md
# shellcheck disable=SC2120  # the defaults are the fixture; test/evidence-checks.test.sh passes arguments
fm() {  # [safe because] [certainty] [proved by] [mode line]
  printf -- '- safe because: %s\n- certainty: %s\n- proved by: %s\n\n## Modes\n%s\n' \
    "${1-the reset runs under the bucket lock}" "${2-tested}" "${3-bash tests/rate_limit.test.sh}" "${4-- two resets race -- suite}" > "$FM"
}
fm
review() {  # <model>... -- the buckets to write (default: all four); $AUTHOR, empty for none
  local m; : > "$RV"
  [ -n "$AUTHOR" ] && echo "- author: $AUTHOR" >> "$RV"
  [ -n "${LOAD-x}" ] && echo "- load: ${LOAD:-a few runs a day (README)}" >> "$RV"
  while [ $# -gt 0 ] && [ "$1" != -- ]; do echo "- reviewer: $1 · 2 findings" >> "$RV"; shift; done
  # S-evidence-014: a tier 3-4 review names its security lens ($SEC, "" for none).
  [ -n "${SEC-x}" ] && printf -- '- security: %s\n' "${SEC:-security-audit, security-review -- classes: authz, data isolation}" >> "$RV"
  [ -z "${SEC2:-}" ] || printf -- '- security: %s\n' "$SEC2" >> "$RV"
  # S-evidence-014 / 016: who ran the lens ($SECBY, "" for none) and the rounds ($ROUNDS).
  [ -n "${SECBY-x}" ] && printf -- '- security by: %s\n' "${SECBY:-${AUTHOR:-opus} (fresh context)}" >> "$RV"
  [ -n "${ROUNDS-x}" ] && printf -- '- rounds: %s\n' "${ROUNDS:-1}" >> "$RV"
  # S-evidence-017: the fixes made after the last round ($UNVER, "" for no line).
  [ -n "${UNVER-x}" ] && printf -- '- unverified fixes: %s\n' "${UNVER:-none}" >> "$RV"
  [ "${1:-}" = -- ] && shift
  for m in "${@:-Act on|Consider|Noted|Dismissed|Dropped}"; do
    printf '%s\n' "$m" | tr '|' '\n' | while IFS= read -r b; do printf '\n## %s\nnone\n' "$b" >> "$RV"; done
  done
}
review sonnet
check "evidence: tier 2 needs no review, and its report carries none" \
  '"$ANT" evidence burst-reset --tier 2 >/dev/null 2>&1 && ! grep -q "^## Review" .ant/work/burst-reset/EVIDENCE.md && ! grep -q "^| review " .ant/work/burst-reset/EVIDENCE.md'
rm -f "$RV"
check "evidence: tier 3 with no review.md fails and names it" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/r1" 2>&1 && grep -q "review.md" "$T/r1" && last "$T/r1" | grep -q "FAILED"'
review opus Opus
check "evidence: a review by the author alone, however many lines, fails" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/r2" 2>&1 && grep -q "other than the author (opus)" "$T/r2"'
AUTHOR="" review opus sonnet
check "evidence: a review that names no author fails" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/r2b" 2>&1 && grep -q "names no author" "$T/r2b"'
review sonnet -- "Act on|Consider|Noted"
check "evidence: a review missing a bucket fails and names it" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/r3" 2>&1 && grep -q "Dismissed" "$T/r3"'
review opus sonnet
check "evidence: one reviewer besides the author and four buckets pass; the row names reviewers and author; the review is quoted" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/r4" 2>&1 && grep -q "^| review | 3 | review.md | reviewed: sonnet (author opus) |" .ant/work/burst-reset/EVIDENCE.md && sed -n "/^## Review/,/^## Honest notes/p" .ant/work/burst-reset/EVIDENCE.md | grep -q "^> - reviewer: sonnet" || { cat "$T/r4"; false; }'
printf 'verdict: PASS (9 run, 0 not run)\n' >> "$RV"
check "evidence: no line of the review reads as part of the report" \
  '"$ANT" evidence burst-reset --tier 3 >/dev/null 2>&1 && [ "$(grep -c "^verdict:" .ant/work/burst-reset/EVIDENCE.md)" = 1 ] && grep -q "^> verdict: PASS (9 run" .ant/work/burst-reset/EVIDENCE.md'
printf -- '- Author: Opus\r\n- Load: a few runs a day\r\n- Reviewer: Fable · 1\r\n- reviewer: sonnet\r\n- Security: security-audit -- classes: authz\r\n- Security By: Opus (Fresh Context)\r\n- Rounds: 1\r\n- Unverified Fixes: None\r\n\r\n## Act on\r\nnone\r\n## Consider\r\n## Noted\r\n## Dismissed\r\n## Dropped\r\n' > "$RV"
check "evidence: keys and models are read case-insensitively, CR stripped" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/r7" 2>&1 && grep -q "reviewed: fable, sonnet (author opus)" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/r7"; false; }'

# @S-evidence-022
# A review the checks refuse fails before any layer runs: the layer here leaves
# a marker outside the repo, and must not have left it.
printf 'suite | 1 | pass | touch %s\n' "$T/layer-ran" > .ant/gauntlet.conf
rm -f "$T/layer-ran"; review sonnet -- "Act on|Consider|Noted"
check "evidence: a bad review fails before any layer runs, and says nothing ran" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/r8" 2>&1 && [ ! -e "$T/layer-ran" ] && grep -q "^ant evidence: FAILED (.*Dismissed.*; nothing ran)" <<<"$(last "$T/r8")" || { cat "$T/r8"; false; }'
rm -f "$T/layer-ran"; printf 'review n-a\n' > .ant/work/burst-reset/skip
check "evidence: a review skip with no reason fails before any layer runs" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/r9" 2>&1 && [ ! -e "$T/layer-ran" ] && grep -q "^ant evidence: FAILED (a review not done names its kind.*; nothing ran)" <<<"$(last "$T/r9")" || { cat "$T/r9"; false; }'
rm -f .ant/work/burst-reset/skip "$T/layer-ran"; review opus sonnet
check "evidence: a review the checks accept still runs the layers, rows as before" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/r10" 2>&1 && [ -e "$T/layer-ran" ] && grep -q "^| review | 3 | review.md | reviewed: sonnet (author opus) |" .ant/work/burst-reset/EVIDENCE.md && grep -q "^| suite | 1 | pass | pass |" .ant/work/burst-reset/EVIDENCE.md && [ "$(grep -nE "^\| (suite|review) \|" .ant/work/burst-reset/EVIDENCE.md | cut -d"|" -f2 | tr -d " \n")" = suitereview ] || { cat "$T/r10"; false; }'
"$ANT" evidence-mode commit >/dev/null 2>&1
check "evidence-mode commit: a passing run writes both reports (the setup of the next case)" \
  '"$ANT" evidence burst-reset --tier 3 >/dev/null 2>&1 && [ -e .ant/work/burst-reset/EVIDENCE.md ] && ls specs/evidence/*-burst-reset.md >/dev/null 2>&1'
review sonnet -- "Act on|Consider|Noted"
check "evidence: a refused review leaves no report from an earlier run, in .ant/work or specs/evidence" \
  '! "$ANT" evidence burst-reset --tier 3 >/dev/null 2>&1 && [ ! -e .ant/work/burst-reset/EVIDENCE.md ] && ! ls specs/evidence/*-burst-reset.md >/dev/null 2>&1'
"$ANT" evidence-mode trailer >/dev/null 2>&1; rm -rf specs/evidence; review opus sonnet
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf

# @S-evidence-008
# Tier 4 crosses a trust boundary: a reviewer from another vendor. Reversed
# 2026-10-27 (operator): "tier 4 with one reviewer besides the author fails" --
# one is enough when it is from another vendor.
review astra
check "evidence: tier 4 with one reviewer from another vendor passes" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q1" 2>&1 || { cat "$T/q1"; false; }'
review fable
check "evidence: tier 4 with one same-vendor reviewer passes, warned that another vendor is recommended" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q1b" 2>&1 && grep -qi "warning.*another vendor" "$T/q1b" || { cat "$T/q1b"; false; }'
# Reversed 2026-10-27 (operator): another vendor is recommended, not required.
review fable sonnet
check "evidence: tier 4 with no reviewer from another vendor passes with a warning" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q2" 2>&1 && grep -qi "warning.*another vendor" "$T/q2" || { cat "$T/q2"; false; }'
review fable astra
check "evidence: tier 4 with a same-vendor and a cross-vendor reviewer passes, row at tier 4" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q3" 2>&1 && grep -q "^| review | 4 | review.md | reviewed: astra, fable (author opus) |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/q3"; false; }'
AUTHOR=sol review astra gemini
check "evidence: an unknown model is its own vendor; gpt names are OpenAI" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q4" 2>&1 || { cat "$T/q4"; false; }'
AUTHOR=gemini-3.1-pro review gemini gemini-3-flash
check "evidence: gemini names are one vendor (Google)" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q6" 2>&1 && grep -qi "warning.*another vendor" "$T/q6"'
AUTHOR=sol review astra gpt-6-luna
check "evidence: two OpenAI reviewers for an OpenAI author have no other vendor" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q5" 2>&1 && grep -qi "warning.*another vendor" "$T/q5"'

printf -- '- author: opus\n- author: sonnet\n- reviewer: fable\n- reviewer: astra\n\n## Act on\nnone\n## Consider\n## Noted\n## Dismissed\n## Dropped\n' > "$RV"
check "evidence: two different author lines fail" \
  '! "$ANT" evidence burst-reset --tier 4 > "$T/q8" 2>&1 && grep -q "more than one author" "$T/q8"'
AUTHOR=o.us review opus fable
check "evidence: the author is compared literally, not as a pattern (o.us does not drop opus)" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q9" 2>&1 || { cat "$T/q9"; false; }'

# @S-evidence-008
# Vendor families match by prefix: versioned names stay in their family.
review sonnet-4.5 fable-5.1
check "evidence: versioned Claude names are still Claude, not another vendor" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q10" 2>&1 && grep -qi "warning.*another vendor" "$T/q10"'
review fable gpt-6-astra
printf 'suite | 1 | pass | true\nheavy | 4 | pass | true\n' > .ant/gauntlet.conf
check "evidence: a tier 4 layer is not required at tier 3 and runs at tier 4" \
  '"$ANT" evidence burst-reset --tier 3 >/dev/null 2>&1 && grep -q "^| heavy | 4 | pass | not required (tier 4)" .ant/work/burst-reset/EVIDENCE.md && "$ANT" evidence burst-reset --tier 4 > "$T/q11" 2>&1 && grep -q "^| heavy | 4 | pass | pass |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/q11"; false; }'
# @S-gauntlet-017
printf 'suite | 1 | pass | true\ncovered | 2-2 | pass | touch %s/covered-ran\n' "$T" > .ant/gauntlet.conf
check "evidence: a 2-2 layer runs at tier 2 and stops at tier 3" \
  'rm -f "$T/covered-ran"; "$ANT" evidence burst-reset --tier 2 > "$T/q12" 2>&1 && [ -f "$T/covered-ran" ] && rm -f "$T/covered-ran" && "$ANT" evidence burst-reset --tier 3 > "$T/q13" 2>&1 && [ ! -f "$T/covered-ran" ] && grep -q "^| covered | 2-2 | pass | not required (tiers 2-2)" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/q12" "$T/q13"; false; }'
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf

# @S-evidence-010
review fable sonnet
sed -i.bak 's/^- reviewer: fable .*/- reviewer: fable · 2 findings · usage: 232,289 tok/' "$RV" && rm -f "$RV.bak"
check "evidence: the review's usage is reported, unknown where a reviewer gave none, and never fails" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/v1" 2>&1 && grep -q "review usage: fable 232,289 tok; sonnet unknown" "$T/v1" && grep -qx -- "- review usage: fable 232,289 tok; sonnet unknown" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/v1"; false; }'
review fable astra
sed -i.bak 's/^- reviewer: astra .*/- reviewer: astra · 1 finding · usage: US$0.82 (est. at 2026-10-23 prices; 168,284 in)/' "$RV" && rm -f "$RV.bak"
check "evidence: a usage is cut at its first parenthesis" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/v2" 2>&1 && grep -qx -- "- review usage: astra US\$0.82; fable unknown" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/v2"; false; }'

# @S-evidence-013
# No model besides the author: the author in a fresh context counts once.
selfrev() {  # <extra reviewer lines...> -- review.md with a self line, opus as author
  { echo "- author: opus"; echo "- load: a few runs a day (README)"; echo "- reviewer: opus (self, fresh context) · 1 finding"
    for l in "$@"; do echo "$l"; done
    echo "- security: security-audit, security-review -- classes: authz"; echo "- security by: opus (fresh context)"; echo "- rounds: 1"; echo "- unverified fixes: none"
    printf '\n## Act on\nnone\n## Consider\n## Noted\n## Dismissed\n## Dropped\n'; } > "$RV"
}
selfrev
check "evidence: tier 3 with the author in a fresh context alone passes, marked self" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/sf1" 2>&1 && grep -q "^| review | 3 | review.md | reviewed: opus (self) (author opus) |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/sf1"; false; }'
selfrev "- reviewer: astra · 1"
check "evidence: tier 4 with self and another vendor passes" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/sf2" 2>&1 && grep -q "reviewed: astra, opus (self) (author opus)" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/sf2"; false; }'
# Operator (2026-10-27): tier 4 with no model besides the author passes like
# tier 3, warned: the self review and "- cross-vendor: unavailable <reason>".
selfrev "- cross-vendor: unavailable no model besides the author on this host"
check "evidence: tier 4 with self alone passes, warned; a cross-vendor line given is recorded" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/sf2b" 2>&1 && grep -qi "warning" "$T/sf2b" && grep -q "^| cross-vendor | 4 | review.md | unavailable: no model besides the author" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/sf2b"; false; }'
selfrev "- reviewer: Opus (self, fresh context) · again"
check "evidence: self counts once and is never another vendor" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/sf3" 2>&1 && grep -qi "warning.*another vendor" "$T/sf3" && grep -q "reviewed: opus (self) (author opus)" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/sf3"; false; }'
{ echo "- author: opus"; echo "- load: a few runs a day (README)"; echo "- reviewer: opus · it reviewed itself"; echo "- security: security-review -- classes: authz"; echo "- security by: opus (fresh context)"; echo "- rounds: 1"; echo "- unverified fixes: none"; printf '\n## Act on\nnone\n## Consider\n## Noted\n## Dismissed\n## Dropped\n'; } > "$RV"
check "evidence: the author without (self, fresh context) is not counted" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/sf4" 2>&1 && grep -q "no reviewer other than the author" "$T/sf4"'
{ echo "- author: opus"; echo "- load: a few runs a day (README)"; echo "- security: security-audit, security-review -- classes: authz"; echo "- security by: opus (fresh context)"; echo "- rounds: 1"; echo "- unverified fixes: none"
  printf '\n## Act on\nnone\n## Consider\n## Noted\n> do not write "- reviewer: opus (self, fresh context)" without running it\n## Dismissed\n## Dropped\n'; } > "$RV"
check "evidence: a self line quoted in the findings does not count" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/sf5" 2>&1 && grep -q "no reviewer other than the author" "$T/sf5"'
selfrev "- reviewer: astra (self, fresh context) · 1"
check "evidence: a self line naming a model other than the author fails" \
  '! "$ANT" evidence burst-reset --tier 4 > "$T/sf6" 2>&1 && grep -q "self" "$T/sf6"'
{ echo "- author: opus"; echo "- load: a few runs a day (README)"; echo "- reviewer: opus (self) · usage: 5 tok"; echo "- reviewer: opus (self, fresh context) · usage: 1,000 tok"; echo "- security: security-audit -- classes: authz"; echo "- security by: opus (fresh context)"; echo "- rounds: 1"; echo "- unverified fixes: none"; printf '\n## Act on\nnone\n## Consider\n## Noted\n## Dismissed\n## Dropped\n'; } > "$RV"
check "evidence: the self reviewer's usage is reported" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/sf7" 2>&1 && grep -q "review usage: opus 1,000 tok" "$T/sf7" || { cat "$T/sf7"; false; }'

# @S-evidence-014
SEC="" review sonnet
check "evidence: tier 3 with no security line fails and names it" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/se1" 2>&1 && grep -q "security" "$T/se1"'
SEC="security-audit -- classes: authz, injection" review sonnet
check "evidence: security-audit alone at tier 3 passes, a row names it and its classes" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/se2" 2>&1 && grep -q "^| security | 3 | review.md | checked: security-audit (classes: authz, injection) |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/se2"; false; }'
# Reversed 2026-10-27 (operator): "one security tool at tier 3 passes" -- a
# tier 3 lens is security-audit, or security-review with security-audit unavailable.
SEC="security-review -- classes: authz, injection" review sonnet
check "evidence: security-review alone at tier 3, security-audit unaccounted, fails" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/se2b" 2>&1 && grep -q "security-audit" "$T/se2b"'
SECBY="astra (fresh context)" review sonnet
check "evidence: a lens run by a model other than the author fails" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/se2c" 2>&1 && grep -q "security by" "$T/se2c"'
SECBY="" review sonnet
check "evidence: a lens with no runner named fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/se2d" 2>&1 && grep -q "security by" "$T/se2d"'
SECBY="opus" review sonnet
check "evidence: the runner says fresh context" '! "$ANT" evidence burst-reset --tier 3 > "$T/se2e" 2>&1 && grep -q "fresh context" "$T/se2e"'
# @S-evidence-016
# A minimum, not a cap (operator, 2026-10-27): tier 3 two, tier 4 three,
# binding only while the last round led to a fix.
ROUNDS=1 review sonnet
check "evidence: one round that led to no fix passes quietly (converged)" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/rd1" 2>&1 && ! grep -q "^| rounds " .ant/work/burst-reset/EVIDENCE.md || { cat "$T/rd1"; false; }'
ROUNDS=1 UNVER="the floor check moved after round 1" review sonnet
check "evidence: tier 3 under its minimum with a fix passes, warned, with a rounds row" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/rd2" 2>&1 && grep -q "under the minimum" "$T/rd2" && grep -q "^| rounds | 3 | review.md | under the minimum (1 < 2): fixes after the last round were not re-reviewed |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/rd2"; false; }'
ROUNDS=2 UNVER="the floor check moved after round 2" review sonnet
check "evidence: tier 3 at its minimum has no rounds row" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/rd3" 2>&1 && ! grep -q "^| rounds " .ant/work/burst-reset/EVIDENCE.md || { cat "$T/rd3"; false; }'
ROUNDS=5 review sonnet
check "evidence: there is no cap -- five rounds pass" '"$ANT" evidence burst-reset --tier 3 > "$T/rd3b" 2>&1 || { cat "$T/rd3b"; false; }'
ROUNDS=2 UNVER="a fix in round 2" review astra
check "evidence: tier 4's minimum is three" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/rd3c" 2>&1 && grep -q "^| rounds | 4 | review.md | under the minimum (2 < 3)" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/rd3c"; false; }'
ROUNDS="" review sonnet
check "evidence: no rounds line fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/rd4" 2>&1 && grep -q "rounds" "$T/rd4"'
ROUNDS="two" review sonnet
check "evidence: a rounds count that is not a number fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/rd5" 2>&1 && grep -q "rounds" "$T/rd5"'
ROUNDS="99999999999999999999" review sonnet
check "evidence: a rounds count out of range fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/rd5b" 2>&1 && grep -q "rounds" "$T/rd5b"'
ROUNDS="7 -- over the cap: because" review sonnet
check "evidence: the retired over-the-cap suffix fails and is named" '! "$ANT" evidence burst-reset --tier 3 > "$T/rd5c" 2>&1 && grep -q "rounds" "$T/rd5c" && grep -q "retired" "$T/rd5c"'
printf 'review_rounds_min_tier3=1\n' >> .ant/config
ROUNDS=1 UNVER="a fix in round 1" review sonnet
check "evidence: review_rounds_min_tier3=1 lowers tier 3's minimum" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/rd6" 2>&1 && ! grep -q "^| rounds " .ant/work/burst-reset/EVIDENCE.md || { cat "$T/rd6"; false; }'
sed '/^review_rounds_min_tier3=/d' .ant/config > "$T/c" && cp "$T/c" .ant/config
# @S-evidence-017
UNVER="the cap check moved after round 1" review sonnet
check "evidence: a fix after the last round is a warning and an unverified row" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/uv1" 2>&1 && grep -qi "warning" "$T/uv1" && grep -q "^| unverified fixes | 3 | review.md | unverified: the cap check moved after round 1 |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/uv1"; false; }'
UNVER="" review sonnet
check "evidence: no unverified-fixes line fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/uv2" 2>&1 && grep -q "unverified fixes" "$T/uv2"'
SECBY="opus -- not a fresh context" review sonnet
check "evidence: (fresh context comes right after the model" '! "$ANT" evidence burst-reset --tier 3 > "$T/se2f" 2>&1 && grep -q "fresh context" "$T/se2f"'
SEC="unavailable security-audit not installed on this host" review sonnet
check "evidence: tier 3 with no lens named, only an unavailable one, fails" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/se3" 2>&1 && grep -q "security" "$T/se3"'
SEC="security-review -- classes: authz" SEC2="unavailable security-audit not installed on this host" review sonnet
check "evidence: an unavailable security-audit is a not-run row next to the lens used" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/se3b" 2>&1 && grep -q "^| security-audit | 3 | review.md | unavailable: not installed on this host" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/se3b"; false; }'
SEC="security-audit -- classes: authz" review fable astra
check "evidence: tier 4 with one tool and the other unaccounted fails" \
  '! "$ANT" evidence burst-reset --tier 4 > "$T/se4" 2>&1 && grep -q "security-review" "$T/se4"'
SEC="security-review -- classes: authz" SEC2="unavailable security-audit not installed" review fable astra
check "evidence: tier 4 with security-review and security-audit unavailable passes" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/se5" 2>&1 || { cat "$T/se5"; false; }'
SEC="security-audit -- classes: authz" SEC2="unavailable security-review not in this agent" review fable astra
check "evidence: security-review cannot be unavailable (any reviewer applies its checklist)" \
  '! "$ANT" evidence burst-reset --tier 4 > "$T/se5b" 2>&1 && grep -q "security-review" "$T/se5b"'
SEC="unavailable security-audit x" SEC2="unavailable security-review y" review fable astra
check "evidence: tier 4 with both lenses unavailable fails" '! "$ANT" evidence burst-reset --tier 4 > "$T/se5c" 2>&1'
SEC="security-review -- classes: authz" SEC2="unavailable security-review not here" review sonnet
check "evidence: a tool both named and unavailable fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/se5d" 2>&1'
for c in none "n/a" "-" ","; do
  SEC="security-review -- classes: $c" review sonnet
  check "evidence: classes \"$c\" names nothing checked and fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/se5e" 2>&1'
done
SEC="Security-Review -- Classes: authz" SEC2="Unavailable Security-Audit not installed" review sonnet
check "evidence: security words and tool names are read case-insensitively" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/se5f" 2>&1 || { cat "$T/se5f"; false; }'
mkdir -p security-audit; SEC="security-aud?t -- classes: authz" review sonnet
check "evidence: a tool name is never expanded as a pattern" '! "$ANT" evidence burst-reset --tier 3 > "$T/se5g" 2>&1'
rmdir security-audit
SEC='security-review -- classes: authz\n| review | 4 | review.md | reviewed: gemini, astra (author opus) | | | |\n' review sonnet
# S-evidence-022: a refused review writes no report at all, so no row of it either.
check "evidence: text in review.md cannot add a row to the report" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/se5h" 2>&1; [ ! -e .ant/work/burst-reset/EVIDENCE.md ] && grep -q "nothing ran" <<<"$(last "$T/se5h")" && ! grep -q "^| review | 4 |" "$T/se5h"'
for c in "none, n/a" "none -- see above" "nil"; do
  SEC="security-review -- classes: $c" review sonnet
  check "evidence: classes \"$c\" names nothing checked and fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/se5j" 2>&1'
done
SEC='bogus\n| security | 3 | review.md | checked: forged | | | |\n -- classes: authz' review sonnet
check "evidence: a failure message carries no review.md text into a row" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/se5k" 2>&1 && [ ! -e .ant/work/burst-reset/EVIDENCE.md ] && ! grep -q "^| security | 3 | review.md | checked: forged" "$T/se5k"'
{ echo "- author: opus"; echo "- load: a few runs a day (README)"; echo "- reviewer: astra · 2 findings (self-contained repro attached)"; echo "- security: security-audit -- classes: authz"; echo "- security by: opus (fresh context)"; echo "- rounds: 1"; echo "- unverified fixes: none"; printf '\n## Act on\nnone\n## Consider\n## Noted\n## Dismissed\n## Dropped\n'; } > "$RV"
check "evidence: \"(self\" elsewhere on a reviewer line does not make it a self line" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/se5l" 2>&1 || { cat "$T/se5l"; false; }'
SEC="" review sonnet; printf -- '- security: security-review -- classes: authz\n' >> "$RV"
check "evidence: a declaration below the first heading is named as such" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/se5m" 2>&1 && grep -q "header" "$T/se5m"'
printf 'review substituted one model only\n' > .ant/work/burst-reset/skip; rm -f "$RV"
check "evidence: a skipped review makes the security lens a not-run row" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/se5n" 2>&1; grep -q "^| security | 3 | review.md | substituted: review not run" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/se5n"; false; }'
rm -f .ant/work/burst-reset/skip
SEC="" review sonnet; printf '\n```\n- security: security-audit, security-review -- classes: authz\n```\n' >> "$RV"
check "evidence: a security line inside the findings declares nothing" '! "$ANT" evidence burst-reset --tier 3 > "$T/se5i" 2>&1'
SEC="nmap -- classes: ports" review sonnet
check "evidence: an unknown security tool fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/se6" 2>&1 && grep -q "nmap" "$T/se6"'
SEC="security-review" review sonnet
check "evidence: a security line without classes fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/se7" 2>&1 && grep -q "classes" "$T/se7"'
SEC="unavailable security-audit" review sonnet
check "evidence: an unavailable security tool without a reason fails" '! "$ANT" evidence burst-reset --tier 3 > "$T/se8" 2>&1 && grep -q "reason" "$T/se8"'

# @S-evidence-014 -- a repo's own lens, named in .ant/config (security_lens_names=).
SEC="opus-lens -- classes: authz" review sonnet
check "evidence: with no security_lens_names= a repo lens name is an unknown tool, as before" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/ln1" 2>&1 && grep -q "unknown security tool .opus-lens." "$T/ln1"'
SEC=", security-review -- classes: authz" review sonnet
check "evidence: an empty tool name is unknown, not a repo lens" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/ln1b" 2>&1 && grep -q "unknown security tool .. (security-audit, security-review)" "$T/ln1b" || { cat "$T/ln1b"; false; }'
cp .ant/config "$T/cf-lens"; printf 'security_lens_names=opus-lens\n' >> .ant/config
SEC="opus-lens -- classes: authz" review sonnet
# Review r1 (opus M1, sonnet L2): the key loosens the gate, so, as the tier
# floor's keys, a name counts only once HEAD's .ant/config has it too.
check "evidence: a security_lens_names= only in the working .ant/config is not used: the lens is unknown until committed" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/ln2u" 2>&1 && grep -q "unknown security tool .opus-lens." "$T/ln2u" && grep -q "opus-lens takes effect once committed" "$T/ln2u" || { cat "$T/ln2u"; false; }'
git commit -q --no-verify -m "a lens of the repo's own" -- .ant/config
check "evidence: a named repo lens alone passes tier 3 once committed, and the row carries its real name" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/ln2" 2>&1 && grep -q "^| security | 3 | review.md | checked: opus-lens (classes: authz) |" .ant/work/burst-reset/EVIDENCE.md && ! grep -q "checked: security-" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/ln2"; false; }'
SEC="Opus-Lens -- classes: authz" review fable astra
check "evidence: a named repo lens alone passes tier 4, read case-insensitively" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/ln3" 2>&1 && grep -q "^| security | 4 | review.md | checked: opus-lens (classes: authz) |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/ln3"; false; }'
SEC="unavailable opus-lens not run this time" review sonnet
check "evidence: a named repo lens cannot be unavailable" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/ln4" 2>&1 && grep -q "opus-lens cannot be unavailable" "$T/ln4" || { cat "$T/ln4"; false; }'
SEC="nmap -- classes: ports" review sonnet
check "evidence: with security_lens_names= set, a name it does not list is still unknown, and the message lists it" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/ln5" 2>&1 && grep -q "unknown security tool .nmap. (security-audit, security-review, opus-lens)" "$T/ln5" || { cat "$T/ln5"; false; }'
SEC="security-review -- classes: authz" review sonnet
check "evidence: with security_lens_names= set, security-review alone at tier 3 still fails" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/ln6" 2>&1 && grep -q "security-audit" "$T/ln6"'
SEC="opus-lens, security-review -- classes: authz" review sonnet
check "evidence: a repo lens beside security-review passes and both reach the row" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/ln7" 2>&1 && grep -q "^| security | 3 | review.md | checked: opus-lens, security-review (classes: authz) |" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/ln7"; false; }'
# Review r1 (opus L1, sonnet L1): look-alikes of the built-in tools, the words
# that mean none, a name the unavailable line would swallow, and non-ASCII
# letters in a UTF-8 locale are refused too.
for v in 'opus lens' 'a|b' '-x' 'opus-lens,' 'l?ns' 'Security-Review' 'security-audit2' 'security_audit' 'Security.Review-x' 'none' 'n.a' 'skipped' 'unavailable-x' 'Unavailable'; do
  cp "$T/cf-lens" .ant/config; printf 'security_lens_names=%s\n' "$v" >> .ant/config
  SEC="opus-lens -- classes: authz" review sonnet
  check "evidence: security_lens_names=\"$v\" is not a list of lens names and fails, naming the key" \
    '! "$ANT" evidence burst-reset --tier 3 > "$T/ln8" 2>&1 && grep -q "security_lens_names=" "$T/ln8" || { cat "$T/ln8"; false; }'
done
cp "$T/cf-lens" .ant/config; printf 'security_lens_names=security-aud\xc3\xact\n' >> .ant/config
check "evidence: a non-ASCII letter in security_lens_names= fails under a UTF-8 locale too" \
  '! LC_ALL=en_US.UTF-8 "$ANT" evidence burst-reset --tier 3 > "$T/ln8u" 2>&1 && grep -q "security_lens_names=" "$T/ln8u" || { cat "$T/ln8u"; false; }'
cp "$T/cf-lens" .ant/config; printf 'security_lens_names=Opus-Lens, sec.two_x\n' >> .ant/config
git commit -q --no-verify -m "two lenses" -- .ant/config
SEC="sec.two_x -- classes: authz" review sonnet
check "evidence: security_lens_names= takes a comma list, spaces and case ignored" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/ln9" 2>&1 && grep -q "checked: sec.two_x (classes: authz)" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/ln9"; false; }'
cp "$T/cf-lens" .ant/config; git commit -q --no-verify -m "no lens" -- .ant/config
# Review r1 (opus M1): on a branch the base's .ant/config must list the name
# too, so a branch cannot add a lens of its own and be judged under it.
LB="$(git symbolic-ref --short HEAD)"; git checkout -q -b wt-lens
printf 'security_lens_names=opus-lens\n' >> .ant/config; git commit -q --no-verify -m "wip: a lens of its own" -- .ant/config
SEC="opus-lens -- classes: authz" review sonnet
check "evidence: on a branch a lens the branch itself added (its base has none) is unknown" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/ln10" 2>&1 && grep -q "unknown security tool .opus-lens." "$T/ln10" && grep -q "opus-lens takes effect once committed" "$T/ln10" || { cat "$T/ln10"; false; }'
git checkout -q "$LB"

# @S-evidence-009
review fable sonnet; awk '!d && /^## / { print "- cross-vendor: unavailable no OpenAI account on this host"; d = 1 } 1' "$RV" > "$RV.t" && mv "$RV.t" "$RV"
check "evidence: cross-vendor unavailable with a reason passes, counted not run, under UNAVAILABLE" \
  '"$ANT" evidence burst-reset --tier 4 > "$T/q6" 2>&1 && sed -n "/^### UNAVAILABLE/,/^## /p" .ant/work/burst-reset/EVIDENCE.md | grep -q "^- cross-vendor: no OpenAI account" && grep -q "^| cross-vendor | 4 | review.md | unavailable: no OpenAI account" .ant/work/burst-reset/EVIDENCE.md && last "$T/q6" | grep -q "1 not run" || { cat "$T/q6"; false; }'
review fable sonnet; awk '!d && /^## / { print "- cross-vendor: unavailable"; d = 1 } 1' "$RV" > "$RV.t" && mv "$RV.t" "$RV"
check "evidence: cross-vendor unavailable without a reason fails" \
  '! "$ANT" evidence burst-reset --tier 4 > "$T/q7" 2>&1 && grep -q "cross-vendor" "$T/q7"'
rm -f "$RV"
# @S-evidence-007
printf 'review substituted one model only -- its blind spots are its own\n' > .ant/work/burst-reset/skip
review sonnet
check "evidence: a review not done is a row, counted, listed under its kind, and review.md is not copied" \
  '"$ANT" evidence burst-reset --tier 3 > "$T/r5" 2>&1 && grep -q "^| review | 3 | review.md | substituted: one model only" .ant/work/burst-reset/EVIDENCE.md && sed -n "/^### SUBSTITUTED/,/^## /p" .ant/work/burst-reset/EVIDENCE.md | grep -q "^- review: one model only" && ! grep -q "^## Review" .ant/work/burst-reset/EVIDENCE.md && last "$T/r5" | grep -q "1 run, 2 not run" && grep -q "^| security | 3 | review.md | substituted: review not run" .ant/work/burst-reset/EVIDENCE.md || { cat "$T/r5"; false; }'
rm -f "$RV"
printf 'review substituted\n' > .ant/work/burst-reset/skip
check "evidence: a review not done without a reason fails" \
  '! "$ANT" evidence burst-reset --tier 3 > "$T/r6" 2>&1 && grep -q "n-a, unavailable or substituted" "$T/r6"'
rm -f .ant/work/burst-reset/skip

# @S-evidence-005
# A feature that moves to another features directory keeps its scenarios:
# ids are compared across every changed feature, not file by file.
git add -A; git commit -q --no-verify -m before-move
newch move-it
mkdir -p moved/features
sed '/^features=/d' .ant/config > "$T/cf" && { cat "$T/cf"; echo "features=specs/features moved/features"; } > .ant/config
git mv -k specs/features/rate-limit.md moved/features/rate-limit.md
check "evidence: a moved feature's scenarios are neither added nor removed" \
  '"$ANT" evidence move-it --tier 1 > "$T/mv" 2>&1; grep -qx -- "- scenarios: none" .ant/work/move-it/EVIDENCE.md || { grep "^- scenarios" .ant/work/move-it/EVIDENCE.md; false; }'
git mv -k moved/features/rate-limit.md specs/features/rate-limit.md; rm -rf moved
sed '/^features=/d' .ant/config > "$T/cf" && { cat "$T/cf"; echo "features=specs/features"; } > .ant/config
# Measured on a real repo 2026-10-19: the same change also dropped the old
# directory from features=, so the files it held were never compared and
# every scenario read as added. The base's own features= counts too.
git add -A; git commit -q --no-verify -m back
newch move-out
mkdir -p moved/features; git mv -k specs/features/rate-limit.md moved/features/rate-limit.md
sed '/^features=/d' .ant/config > "$T/cf" && { cat "$T/cf"; echo "features=moved/features"; } > .ant/config
check "evidence: a feature moved out of a directory features= no longer names keeps its scenarios" \
  '"$ANT" evidence move-out --tier 1 > "$T/mo" 2>&1; grep -qx -- "- scenarios: none" .ant/work/move-out/EVIDENCE.md || { grep "^- scenarios" .ant/work/move-out/EVIDENCE.md; false; }'
git mv -k moved/features/rate-limit.md specs/features/rate-limit.md; rm -rf moved
sed '/^features=/d' .ant/config > "$T/cf" && { cat "$T/cf"; echo "features=specs/features"; } > .ant/config

# @S-evidence-011
# The tier is not the author's word alone: a file the repo names as a trust
# boundary sets a floor. The floor reads what this change has not committed
# yet; commit.sh checks the files that actually leave (S-commit-006).
git add -A; git commit -q --no-verify -m floor-base
newch floor-it
mkdir -p auth db; echo keep > auth/session.py
{ grep -vE '^(tier[34]_paths|unskippable)=' .ant/config; echo 'tier4_paths=^auth/'; echo 'tier3_paths=^db/'; } > "$T/cf" && cp "$T/cf" .ant/config
git add -A; git commit -q --no-verify -m "policy + a tier 4 file another session committed after this change began"
check "evidence: a tier 4 file already committed (another session's) sets no floor" \
  '"$ANT" evidence floor-it --tier 1 > "$T/fl0" 2>&1 || { cat "$T/fl0"; false; }'
echo x > auth/login.py
rm -f .ant/work/floor-it/EVIDENCE.md
check "evidence: a tier below the floor of a changed file is refused before anything runs, naming the file" \
  '! "$ANT" evidence floor-it --tier 2 > "$T/fl1" 2>&1 && grep -q "tier 2 is below the floor 4 set by auth/login.py (tier4_paths)" "$T/fl1" && [ ! -f .ant/work/floor-it/EVIDENCE.md ] || { cat "$T/fl1"; false; }'
check "evidence: --because names the override; the report, the floor line and the verdict keep it" \
  '"$ANT" evidence floor-it --tier 2 --because "a comment only" > "$T/fl2" 2>&1 && grep -qx -- "- tier override: 2 below floor 4 (auth/login.py): a comment only" .ant/work/floor-it/EVIDENCE.md && grep -qx -- "- tier floor: 4 by auth/login.py" .ant/work/floor-it/EVIDENCE.md && tail -n 1 "$T/fl2" | grep -q "tier override 2<4" || { cat "$T/fl2"; false; }'
check "evidence: an empty --because is refused" \
  '! "$ANT" evidence floor-it --tier 2 --because "  " > "$T/fl3" 2>&1 && grep -q -- "--because" "$T/fl3"'
check "evidence: a --because over two lines is refused" \
  '! "$ANT" evidence floor-it --tier 2 --because "$(printf "one\n## two")" > "$T/fl3b" 2>&1 && grep -q -- "--because" "$T/fl3b"'
sed 's/^tier4_paths=.*/tier4_paths=/' .ant/config > "$T/cf" && cp "$T/cf" .ant/config
check "evidence: emptying tier4_paths in the working .ant/config does not lift HEAD's floor" \
  '! "$ANT" evidence floor-it --tier 2 > "$T/fl5" 2>&1 && grep -q "below the floor 4 set by auth/login.py" "$T/fl5" || { cat "$T/fl5"; false; }'
git checkout -q -- .ant/config
sed 's/^tier4_paths=.*/tier4_paths=^auth\/(/' .ant/config > "$T/cf" && cp "$T/cf" .ant/config
check "evidence: an ERE that does not compile fails the run" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/fl6" 2>&1 && grep -q "tier4_paths does not compile" "$T/fl6" || { cat "$T/fl6"; false; }'
git checkout -q -- .ant/config; rm -f auth/login.py
git mv auth/session.py sess.py
check "evidence: renaming a tier 4 file out of its path still counts (both ends of the rename)" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/fl7" 2>&1 && grep -q "below the floor 4 set by auth/session.py" "$T/fl7" || { cat "$T/fl7"; false; }'
git mv sess.py auth/session.py
echo y > db/m1.sql
check "evidence: the floor is the highest any changed file sets (db/ -> 3)" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/fl4" 2>&1 && grep -q "below the floor 3 set by db/m1.sql (tier3_paths)" "$T/fl4"'
rm -rf db
check "evidence: no changed file in a floor path, no floor" '"$ANT" evidence floor-it --tier 1 >/dev/null 2>&1'
printf 'tier3_content=require_admin\(\ntier4_content=^def require_admin\n' >> .ant/config
mkdir -p api; printf 'from guards import require_admin\nrequire_admin(user)\n' > api/new_route.py
check "evidence: a new file that calls a guard sets the content floor (tier3_content)" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/fc1" 2>&1 && grep -q "below the floor 3 set by api/new_route.py (tier3_content)" "$T/fc1" || { cat "$T/fc1"; false; }'
printf 'def require_admin(user):\n    return user.admin\n' > api/guards.py
check "evidence: a file that defines a guard sets tier 4 (tier4_content)" \
  '! "$ANT" evidence floor-it --tier 3 --because x > /dev/null 2>&1; ! "$ANT" evidence floor-it --tier 2 > "$T/fc2" 2>&1 && grep -q "below the floor 4 set by api/guards.py (tier4_content)" "$T/fc2" || { cat "$T/fc2"; false; }'
rm -rf api; git checkout -q -- .ant/config
# Round 2: HEAD's copy counts (removing a guard call keeps the floor, even
# from a file large enough that an early match would SIGPIPE a pipe), the
# content keys apply to content_scope only, and paths are read unquoted.
mkdir -p api; { printf 'require_admin(user)\n'; head -c 2000000 /dev/zero | tr '\0' 'x'; echo; } > api/big.py
printf 'require_admin(user)\n' > api/route.py
printf 'tier3_content=require_admin\\(\ncontent_scope=\\.py$\n' >> .ant/config
git add -A; git commit -q --no-verify -m "guarded routes"
printf 'pass\n' > api/route.py
check "evidence: removing a guard call keeps the content floor (HEAD's copy)" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/r2a" 2>&1 && grep -q "below the floor 3 set by api/route.py (tier3_content)" "$T/r2a" || { cat "$T/r2a"; false; }'
git checkout -q -- api/route.py; git rm -q api/big.py
check "evidence: a deleted large file still sets its content floor" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/r2b" 2>&1 && grep -q "below the floor 3 set by api/big.py (tier3_content)" "$T/r2b" || { cat "$T/r2b"; false; }'
git reset -q HEAD api/big.py; git checkout -q -- api/big.py
mkdir -p notes; printf 'never call require_admin(user) from a view\n' > notes/lesson.md
check "evidence: prose outside content_scope that names a guard sets no floor" \
  '"$ANT" evidence floor-it --tier 1 > "$T/r2c" 2>&1 || { cat "$T/r2c"; false; }'
rm -rf notes; echo x > "auth/登入.py"
check "evidence: a non-ASCII path is matched like any other" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/r2d" 2>&1 && grep -q "below the floor 4 set by auth/登入.py (tier4_paths)" "$T/r2d" || { cat "$T/r2d"; false; }'
rm -f "auth/登入.py"; echo x > "auth/my file.py"
check "evidence: a path with a space is named whole" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/r2e" 2>&1 && grep -q "below the floor 4 set by auth/my file.py (tier4_paths)" "$T/r2e" || { cat "$T/r2e"; false; }'
rm -f "auth/my file.py"; git rm -rq api
grep -vE '^(tier3_content|content_scope)=' .ant/config > "$T/cf" && cp "$T/cf" .ant/config
git add -A; git commit -q --no-verify -m "routes and content keys gone"
# Round 3: each config is evaluated whole, so a working content_scope cannot
# narrow HEAD's unset (all-files) scope; a scope that does not compile fails.
printf 'tier3_content=require_admin\\(\n' >> .ant/config
git add .ant/config; git commit -q --no-verify -m "content key, no scope"
mkdir -p api; printf 'require_admin(user)\n' > api/r.py
printf 'content_scope=^nothing/\n' >> .ant/config
check "evidence: a working content_scope does not narrow HEAD's unset scope" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/r3a" 2>&1 && grep -q "below the floor 3 set by api/r.py (tier3_content)" "$T/r3a" || { cat "$T/r3a"; false; }'
sed 's/^content_scope=.*/content_scope=[/' .ant/config > "$T/cf" && cp "$T/cf" .ant/config
check "evidence: a content_scope that does not compile fails the run" \
  '! "$ANT" evidence floor-it --tier 4 --because x > "$T/r3b" 2>&1 && grep -q "content_scope does not compile" "$T/r3b" || { cat "$T/r3b"; false; }'
rm -rf api; grep -vE '^(tier3_content|content_scope)=' .ant/config > "$T/cf" && cp "$T/cf" .ant/config
git add .ant/config; git commit -q --no-verify -m "content key gone"
# @S-evidence-012
# A run with nothing run fails anyway; base keeps one layer running.
printf 'suite | 1 | pass | true\nbase | 1 | pass | true\n' > .ant/gauntlet.conf
printf 'suite substituted something narrower ran\n' > .ant/work/floor-it/skip
check "evidence: a layer not marked unskippable may be substituted, as before" '"$ANT" evidence floor-it --tier 1 > "$T/us0" 2>&1 || { cat "$T/us0"; false; }'
printf 'unskippable=base,\tsuite\n' >> .ant/config
check "evidence: an unskippable layer with a skip line fails, naming it (commas and tabs separate names)" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/us1" 2>&1 && grep -q "suite is unskippable" "$T/us1"'
printf 'suite | 2 | pass | true\nbase | 1 | pass | true\n' > .ant/gauntlet.conf
check "evidence: below its tier an unskippable layer is not required, as before" \
  '"$ANT" evidence floor-it --tier 1 > "$T/us2" 2>&1 && grep -q "^| suite | 2 | pass | not required (tier 2)" .ant/work/floor-it/EVIDENCE.md || { cat "$T/us2"; false; }'
printf 'suite | 1 | pass | true\nbase | 1 | pass | true\n' > .ant/gauntlet.conf; rm -f .ant/work/floor-it/skip
grep -v '^unskippable=' .ant/config > "$T/cf" && { cat "$T/cf"; echo 'unskippable=sutie'; } > .ant/config
check "evidence: a name in unskippable that is no layer fails the run" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/us3" 2>&1 && grep -q "sutie" "$T/us3"'
grep -v '^unskippable=' .ant/config > "$T/cf" && { cat "$T/cf"; echo 'unskippable=suit.'; } > .ant/config
check "evidence: an unskippable name is a name, not a pattern" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/us5" 2>&1 && grep -q "suit\." "$T/us5"'
grep -v '^unskippable=' .ant/config > "$T/cf" && { cat "$T/cf"; echo 'unskippable=review'; } > .ant/config
printf 'review substituted one model only\n' > .ant/work/floor-it/skip
check "evidence: unskippable=review refuses a review skip line" \
  '! "$ANT" evidence floor-it --tier 3 --because "fixture" > "$T/us4" 2>&1 && grep -q "review is unskippable" "$T/us4" || { cat "$T/us4"; false; }'
rm -f .ant/work/floor-it/skip
# Round 4: HEAD's unskippable holds when the working line is deleted.
printf 'suite | 1 | pass | true\nbase | 1 | pass | true\n' > .ant/gauntlet.conf
grep -v '^unskippable=' .ant/config > "$T/cf" && { cat "$T/cf"; echo 'unskippable=suite'; } > .ant/config
git add .ant/config .ant/gauntlet.conf; git commit -q --no-verify -m "unskippable in HEAD"
sed -i.bak '/^unskippable=/d' .ant/config && rm -f .ant/config.bak
printf 'suite substituted something narrower ran\n' > .ant/work/floor-it/skip
check "evidence: deleting unskippable= before committing does not lift HEAD's" \
  '! "$ANT" evidence floor-it --tier 1 > "$T/us6" 2>&1 && grep -q "suite is unskippable" "$T/us6" || { cat "$T/us6"; false; }'
rm -f .ant/work/floor-it/skip
# Round 5: renaming an unskippable layer (HEAD names the old one) still runs.
printf 'renamed | 1 | pass | true\nbase | 1 | pass | true\n' > .ant/gauntlet.conf
grep -v '^unskippable=' .ant/config > "$T/cf" && { cat "$T/cf"; echo 'unskippable=renamed'; } > .ant/config
check "evidence: renaming an unskippable layer is not refused for HEAD's old name" \
  '"$ANT" evidence floor-it --tier 1 > "$T/us7" 2>&1 || { cat "$T/us7"; false; }'
grep -v '^unskippable=' .ant/config > "$T/cf" && cp "$T/cf" .ant/config; printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
git add .ant/config .ant/gauntlet.conf; git commit -q --no-verify -m "unskippable gone"

# ---------------------------------------------------------------- push-scope
# @S-commit-003
U=$(mkrepo upstream)
P="$T/clone"; git clone -q "$U" "$P" >/dev/null 2>&1
cd "$P" || exit 2
git config user.email t@example.invalid; git config user.name t
echo a > a; git add a; git commit -q --no-verify -m "feat: a" -m "Spec-approval: auto (specs 0123456789ab, gauntlet 0123456789ab)"
echo b > b; git add b; git commit -q --no-verify -m "feat: b" -m "Spec-approval: human \"yes\" (specs 0123456789ab, gauntlet 0123456789ab)"
"$ANT" push-scope > "$T/p1" 2>&1
echo c > c; git add c; git commit -q --no-verify -m "fix: c" -m "Floor-override: 4 (auth/x.py): a comment only"
echo d > d; git add d; git commit -q --no-verify -m "fix: d" -m "Evidence-tier-override: 2 below floor 4 (auth/y.py): docs"
"$ANT" push-scope > "$T/p2" 2>&1
check "push-scope: every floor or tier override is named and counted" \
  'grep -q "fix: c.*floor override: 4 (auth/x.py): a comment only" "$T/p2" && grep -q "fix: d.*tier override: 2 below floor 4" "$T/p2" && grep -q "2 commit(s) carry a floor or tier override" "$T/p2" || { cat "$T/p2"; false; }'
check "push-scope: an auto-approved commit is named for review, with the command" \
  'grep -q "feat: a.*approved by no one" "$T/p1" && grep -q "git show .* -- specs/" "$T/p1" && ! grep -q "feat: b.*approved by no one" "$T/p1"'

# @S-commit-015 -- push-scope lists a change to security_lens_names= and a
# lens the parent did not list (review r2, opus M1; operator 2026-12-20).
mkdir -p .ant; printf 'security_lens_names=x-lens\n' >> .ant/config; git add .ant/config; git commit -q --no-verify -m "chore: lens key"
echo l > l; git add l; git commit -q --no-verify -m "feat: l" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: x-lens (classes: authz)"
"$ANT" push-scope > "$T/pl1" 2>&1
check "push-scope: a commit that changes security_lens_names= is listed with both values; without Lens-override the verdict is FAILED" \
  'grep -q "chore: lens key.*security_lens_names= changed: (unset) -> security_lens_names=x-lens" "$T/pl1" && ! grep -q "feat: l .*lens" "$T/pl1" && last "$T/pl1" | grep -q "FAILED.*security_lens_names=" || { cat "$T/pl1"; false; }'
git reset -q --hard HEAD~2
mkdir -p .ant; printf 'security_lens_names=y-lens\n' >> .ant/config; echo m > m; git add .ant/config m
git commit -q --no-verify -m "feat: m" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: y-lens, security-review (classes: authz)"
echo z > z; git add z; git commit -q --no-verify -m "feat: z" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: z-lens (classes: authz)"
"$ANT" push-scope > "$T/pl2" 2>&1
check "push-scope: Evidence-security naming a lens its parent's .ant/config does not list is marked, FAILED without Lens-override" \
  'grep -q "feat: m.*names y-lens, which its parent.s .ant/config does not list" "$T/pl2" && grep -q "feat: z.*names z-lens, which its parent.s .ant/config does not list" "$T/pl2" && ! grep -q "names security-review" "$T/pl2" && last "$T/pl2" | grep -q "FAILED" || { cat "$T/pl2"; false; }'
git reset -q --hard HEAD~1
git commit -q --no-verify --amend -m "feat: m" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: y-lens, security-review (classes: authz)
Lens-override: the operator named y-lens"
"$ANT" push-scope > "$T/pl3" 2>&1
check "push-scope: with Lens-override the commit is still listed, with its reason, and the verdict is not FAILED" \
  'grep -q "feat: m.*Lens-override: the operator named y-lens" "$T/pl3" && grep -q "1 commit(s) change the security lens" "$T/pl3" && ! grep -q "FAILED" "$T/pl3" || { cat "$T/pl3"; false; }'
# Review r3 (sonnet M1, opus M1): a merge is judged against all its parents.
git checkout -q -b lside
sed -i 's/^security_lens_names=.*/security_lens_names=y-lens,w-lens/' .ant/config; git add .ant/config
git commit -q --no-verify -m "chore: w lens" -m "Lens-override: the operator named w-lens"
git checkout -q -
echo n > n; git add n; git commit -q --no-verify -m "feat: n"
git merge -q --no-ff -m "Merge branch 'lside'" -m "Evidence-security: w-lens (classes: authz)" lside >/dev/null 2>&1
"$ANT" push-scope > "$T/pl4" 2>&1
check "push-scope: a merge that brings in a lens change with its own Lens-override is not FAILED" \
  'grep -q "chore: w lens.*Lens-override: the operator named w-lens" "$T/pl4" && ! grep -q "Merge branch.*security lens" "$T/pl4" && ! grep -q "FAILED" "$T/pl4" || { cat "$T/pl4"; false; }'
# Review r4 (sonnet LOW 1): a merge's lens line names no parent, not "its parent".
git commit -q --no-verify --amend -m "Merge branch 'lside'" -m "Evidence-security: u-lens (classes: authz)"
"$ANT" push-scope > "$T/pl4b" 2>&1
check "push-scope: a merge naming a lens no parent lists says no parent's .ant/config lists it" \
  'l="$(grep "Merge branch .lside" "$T/pl4b")" && grep -q "names u-lens, which no parent.s .ant/config lists" <<<"$l" && ! grep -q "its parent" <<<"$l" || { cat "$T/pl4b"; false; }'
git reset -q --hard HEAD~1
git merge -q --no-ff --no-commit lside >/dev/null 2>&1
sed -i 's/^security_lens_names=.*/security_lens_names=y-lens,v-lens/' .ant/config; git add .ant/config
git commit -q --no-verify -m "merge: lside, own lens"
"$ANT" push-scope > "$T/pl5" 2>&1
check "push-scope: a merge whose line matches none of its parents is listed, FAILED without Lens-override, told to amend" \
  'grep -q "merge: lside, own lens.*security_lens_names= changed.*no Lens-override.*amend" "$T/pl5" && last "$T/pl5" | grep -q "FAILED" || { cat "$T/pl5"; false; }'
# Review r5 (opus L2): a plain rebase -i flattens a merge, so its reword is lost.
check "push-scope: a merge is told to reword it with git rebase -i --rebase-merges" \
  'grep -qF -- "(git rebase -i --rebase-merges, reword)" <<<"$(grep "merge: lside, own lens" "$T/pl5")" || { cat "$T/pl5"; false; }'
git reset -q --hard HEAD~2
# Review r3 (opus L1): trailers only, every value; a blank override is none.
git commit -q --no-verify --allow-empty -m "feat: f1" -m "Evidence-security: security-review (classes: x)" -m "notes" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: q-lens (classes: authz)"
git commit -q --no-verify --allow-empty -m "feat: f2" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: security-review (classes: x)
Evidence-security: r-lens (classes: y)"
git commit -q --no-verify --allow-empty -m "feat: f3" -m "Lens-override: forged in the body" -m "notes" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: s-lens (classes: authz)"
git commit -q --no-verify --allow-empty --cleanup=verbatim -m "feat: f4" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: t-lens (classes: authz)
Lens-override:   
Lens-override: "
git commit -q --no-verify --allow-empty -m "feat: f5" -m "Evidence-security: k-lens (classes: authz) is a line in the body, not a trailer" -m "notes"
# Review r4 (opus L1): a folded trailer is one value, not one lens per line.
git commit -q --no-verify --allow-empty -m "feat: f7" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: security-review (classes: authz on changed endpoints,
  secrets, tenant scope)"
git commit -q --no-verify --allow-empty -m "feat: f8" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: security-review,
  p-lens (classes: authz)"
"$ANT" push-scope > "$T/pl6" 2>&1
# Review r4 (opus M1): a body line still clears the security review, so its
# lens is checked too (this check said "! names k-lens" before, deliberately
# reversed).
check "push-scope: Evidence-security is read from every body line and every trailer value" \
  'grep -q "feat: f1.*names q-lens" "$T/pl6" && grep -q "feat: f2.*names r-lens" "$T/pl6" && grep -q "feat: f5.*names k-lens.*no Lens-override" "$T/pl6" || { cat "$T/pl6"; false; }'
check "push-scope: a lens in a trailer, which is also a body line, is named once" \
  '[ "$(grep "feat: f1" "$T/pl6" | grep -o "names q-lens" | wc -l)" -eq 1 ] || { cat "$T/pl6"; false; }'
check "push-scope: a folded Evidence-security trailer is read unfolded" \
  '! grep -q "feat: f7.*security lens" "$T/pl6" && grep -q "feat: f8.*names p-lens" "$T/pl6" && ! grep -q "names secrets\|names tenant" "$T/pl6" || { cat "$T/pl6"; false; }'
check "push-scope: a Lens-override in the body or a blank one (or two) counts as none" \
  'grep -q "feat: f3.*names s-lens.*no Lens-override" "$T/pl6" && grep -q "feat: f4.*names t-lens.*no Lens-override" "$T/pl6" && last "$T/pl6" | grep -q "FAILED" || { cat "$T/pl6"; false; }'
# Review r3 (sonnet L2): a commit that changes no line is told to amend.
check "push-scope: a commit that only names a lens is told to add a Lens-override trailer, not --lens-because" \
  'l="$(grep "feat: f1" "$T/pl6")" && grep -q "Lens-override trailer.*amend.*rebas" <<<"$l" && ! grep -q -- "--lens-because" <<<"$l" || { cat "$T/pl6"; false; }'
# Review r4 (sonnet LOW 2): the remedy says where the trailer goes, and how.
check "push-scope: the remedy says the Lens-override is the message's own last paragraph, with git commit --amend --trailer" \
  'l="$(grep "feat: f1" "$T/pl6")" && grep -qF "own last paragraph" <<<"$l" && grep -qF "git commit --amend --trailer '"'"'Lens-override: <why>'"'"' (git 2.32 or later)" <<<"$l" || { cat "$T/pl6"; false; }'
# Review r5 (sonnet L2): the amended commit is past the last green gate.
check "push-scope: the Lens-override remedy says to re-run the gate after amending or rebasing" \
  'grep -qF -- "(git rebase -i --rebase-merges, reword), then re-run the gate" <<<"$(grep "feat: f1" "$T/pl6")" || { cat "$T/pl6"; false; }'
git reset -q --hard HEAD~7
# Review r4 (opus M1): the ledger route -- a body Evidence-security paragraph
# with commit.sh's own Floor-override paragraph last -- is checked and FAILED.
git commit -q --no-verify --allow-empty -m "chore(ant): record the security review of abc" -m "Evidence-security: zz-lens (classes: authz) by the parent session: no finding" -m "Floor-override: 4 (.ant/security-reviewed.tsv): ledger row only"
"$ANT" push-scope > "$T/pl6b" 2>&1
check "push-scope: a ledger commit whose body Evidence-security names an unlisted lens is FAILED" \
  'grep -q "chore(ant): record the security review of abc.*names zz-lens, which its parent.s .ant/config does not list -- no Lens-override" "$T/pl6b" && last "$T/pl6b" | grep -q "FAILED" || { cat "$T/pl6b"; false; }'
git reset -q --hard HEAD~1
# Review r3 (sonnet L1): only ^security_lens_names= counts, as ant evidence reads it.
printf '  security_lens_names = u-lens\n' >> .ant/config; git add .ant/config; git commit -q --no-verify -m "chore: indented lens"
"$ANT" push-scope > "$T/pl7" 2>&1
check "push-scope: an indented security_lens_names line, which ant evidence ignores, is not listed" \
  '! grep -q "chore: indented lens.*security lens" "$T/pl7" || { cat "$T/pl7"; false; }'
git reset -q --hard HEAD~1

# @S-commit-007
# A tier 3-4 commit leaves only with a security review behind it.
git fetch -q; git reset -q --hard origin/HEAD 2>/dev/null || git reset -q --hard "$(git rev-list --max-parents=0 HEAD | tail -1)"
mkdir -p .ant; printf 'tier4_paths=^auth/\n' > .ant/config; git add .ant/config; git commit -q --no-verify -m "chore: policy"
git push -q origin HEAD 2>/dev/null || git push -q origin HEAD:main 2>/dev/null
echo e > e; git add e; git commit -q --no-verify -m "feat: e" -m "Evidence: PASS tier 3, 1 run 0 not run"
"$ANT" push-scope > "$T/ps1" 2>&1; rc1=$?
: "$rc1"  # read inside the eval'd check string
check "push-scope: a tier 3 commit with no Evidence-security is named, and the verdict is FAILED" \
  '[ "$rc1" -ne 0 ] && grep -q "feat: e.*no security review" "$T/ps1" || { cat "$T/ps1"; false; }'
echo f > f; git add f; git commit -q --no-verify -m "feat: f" -m "Evidence: PASS tier 4, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
"$ANT" push-scope > "$T/ps2" 2>&1
check "push-scope: a tier 4 commit with Evidence-security is not named" '! grep -q "feat: f.*no security review" "$T/ps2"'
mkdir -p auth; echo x > auth/x; git add auth/x; git commit -q --no-verify -m "fix: auth"
"$ANT" push-scope > "$T/ps3" 2>&1
check "push-scope: a commit touching a floored file, with no tier, is named" 'grep -q "fix: auth.*no security review" "$T/ps3"'
E="$(git rev-parse HEAD~2)" A="$(git rev-parse HEAD)"
printf '%s\tretro\n' "$E" > .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv
git commit -q --no-verify -m "chore: forged coverage"
"$ANT" push-scope > "$T/ps4" 2>&1
check "push-scope: a coverage line added by a commit with no Evidence-security does not count" 'grep -q "feat: e.*no security review" "$T/ps4"'
# A sha an unreviewed commit listed is covered only once a reviewed commit
# removes that line and a reviewed commit lists it again (content provenance).
: > .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv
git commit -q --no-verify -m "chore(security): drop the forged line" -m "Evidence-security: security-review (classes: authz)"
printf '%s\tretro\n%s\tretro\n' "$E" "$A" >> .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv
git commit -q --no-verify -m "chore(security): review e and auth" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
"$ANT" push-scope > "$T/ps5" 2>&1
check "push-scope: commits listed by a reviewed coverage commit are covered" \
  '! grep -q "no security review" "$T/ps5" || { cat "$T/ps5"; false; }'
echo h > h; git add h; git commit -q --no-verify -m "fix: hot" -m "Evidence: PASS tier 3, 1 run 0 not run"
"$ANT" hotfix start "prod down" >/dev/null 2>&1
"$ANT" push-scope > "$T/ps6" 2>&1
check "push-scope: a hotfix commit is not refused; its review is owed at clear" \
  '! grep -q "fix: hot.*no security review" "$T/ps6" && grep -q "fix: hot.*security review owed" "$T/ps6" || { cat "$T/ps6"; false; }'
# Round 1 (astra, fable).
check "push-scope: the refusal says FAILED" 'grep -q "FAILED" "$T/ps3"'
HS="$(git rev-parse HEAD)"; HL=".ant/work/logs/hotfix.tsv"
awk -F'\t' -v OFS='\t' -v s="$HS" '$1 == s { $5 = "closed x 2026-01-01T00:00:00Z" } { print }' "$HL" > "$HL.t" && mv "$HL.t" "$HL"
"$ANT" push-scope > "$T/ps7" 2>&1
check "push-scope: a closed hotfix row exempts nothing" 'grep -q "fix: hot.*no security review" "$T/ps7" || { cat "$T/ps7"; false; }'
git checkout -q -b side; echo s > s; git add s; git commit -q --no-verify -m side; git checkout -q -
git merge -q --no-ff --no-commit side >/dev/null 2>&1; echo backdoor > auth/back.py; git add auth/back.py; git commit -q --no-verify -m "Merge side"
"$ANT" push-scope > "$T/ps8" 2>&1
check "push-scope: a merge that brings a floored file in its resolution is named" 'grep -q "Merge side.*no security review" "$T/ps8" || { cat "$T/ps8"; false; }'
printf 'tier4_paths=^auth/\ntier3_content=require_admin\\(\ncontent_scope=\\.py$\n' > .ant/config; git add .ant/config; git commit -q --no-verify -m "chore: content policy"
mkdir -p api; printf 'require_admin(user)\n' > api/r.py; git add api/r.py; git commit -q --no-verify -m "feat: guarded route"
printf 'pass\n' > api/r.py; git add api/r.py; git commit -q --no-verify -m "refactor: route"
"$ANT" push-scope > "$T/ps9" 2>&1
check "push-scope: a commit's content floor is read from its own tree, not today's" 'grep -q "feat: guarded route.*no security review" "$T/ps9" || { cat "$T/ps9"; false; }'
X="$(git rev-parse HEAD)"; Y="$(git rev-parse HEAD~1)"
printf '%s\tforged\n' "$X" >> .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "chore: forged X"
grep -v "^$X" .ant/security-reviewed.tsv > "$T/srt"; printf '%s\treviewed\n' "$Y" >> "$T/srt"; cp "$T/srt" .ant/security-reviewed.tsv
git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "chore(security): review Y" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
printf '%s\tagain\n' "$X" >> .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "chore: re-add X"
"$ANT" push-scope > "$T/ps10" 2>&1
check "push-scope: a line removed by a reviewed commit and re-added by another is not covered" 'grep -q "refactor: route.*no security review" "$T/ps10" || { cat "$T/ps10"; false; }'
# Round 2.
git config blame.ignoreRevsFile .git-blame-ignore-revs
"$ANT" push-scope > "$T/ps11" 2>&1
check "push-scope: coverage does not depend on the operator's blame config" '! grep -q "guarded route.*no security review" "$T/ps11" || { cat "$T/ps11"; false; }'
git config --unset blame.ignoreRevsFile
HS2="$(git log --format=%H --grep="refactor: route" -1)"; printf '%s\t\t\t\topen\n' "$HS2" >> .ant/work/logs/hotfix.tsv
"$ANT" push-scope > "$T/ps12" 2>&1
check "push-scope: a hotfix row with empty fields exempts nothing" 'grep -q "refactor: route.*no security review" "$T/ps12" || { cat "$T/ps12"; false; }'
printf 'require_admin(user)\n' > api/g.py; git add api/g.py; git commit -q --no-verify -m "feat: g"
GOOD="$(git rev-parse HEAD)"; OLD="$(git rev-parse HEAD~1)"
git checkout -q -b undo "$OLD"; git merge -q -s ours --no-ff -m "Merge undo" "$GOOD" >/dev/null 2>&1; MU="$(git rev-parse HEAD)"; git checkout -q -
git merge -q --ff-only "$MU" 2>/dev/null
"$ANT" push-scope > "$T/ps13" 2>&1
check "push-scope: a merge that takes an older side and drops a guard is named" 'grep -q "Merge undo.*no security review" "$T/ps13" || { cat "$T/ps13"; false; }'
# Round 3: who added a ledger line is read from content along the first-parent
# chain: a merge that re-adds a retracted line, a NUL byte, a reason rewrite.
printf 'pass2\n' > api/r.py; git add api/r.py; git commit -q --no-verify -m "feat: S needs review" -m "Evidence: PASS tier 3, 1 run 0 not run"
S="$(git rev-parse HEAD)"
printf '%s\treviewed\n' "$S" >> .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv
git commit -q --no-verify -m "chore(security): review S" -m "Evidence: PASS tier 3, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
grep -v "^$S" .ant/security-reviewed.tsv > "$T/srt" || :; cp "$T/srt" .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv
git commit -q --no-verify -m "chore(security): retract S" -m "Evidence-security: security-review (classes: authz)"
D="$(git rev-parse HEAD)"; ORIG="$(git symbolic-ref --short HEAD)"
git checkout -q -b b1 "$D"; echo 1 > b1f; git add b1f; git commit -q --no-verify -m b1; git checkout -q -b b2 "$D"; echo 2 > b2f; git add b2f; git commit -q --no-verify -m b2
git checkout -q b1; git merge -q --no-ff --no-commit b2 >/dev/null 2>&1; printf '%s\treadded\n' "$S" >> .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "Merge b2 re-adding S"
MR="$(git rev-parse HEAD)"; git checkout -q "$ORIG"; git merge -q --ff-only "$MR" 2>/dev/null
"$ANT" push-scope > "$T/ps15" 2>&1
check "push-scope: a merge that re-adds a retracted ledger line does not inherit the old review" 'grep -q "feat: S needs review.*no security review" "$T/ps15" || { cat "$T/ps15"; false; }'
grep -v "^$S" .ant/security-reviewed.tsv > "$T/srt" || :; cp "$T/srt" .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "chore: drop S"
printf '%s\tforged\n' "$S" >> .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "chore: list S unreviewed"
sed -i.bak "s/^$S\tforged$/$S\tforged (typo fixed)/" .ant/security-reviewed.tsv && rm -f .ant/security-reviewed.tsv.bak; git add .ant/security-reviewed.tsv
git commit -q --no-verify -m "chore(security): fix a reason" -m "Evidence-security: security-review (classes: authz)"
"$ANT" push-scope > "$T/ps17" 2>&1
check "push-scope: a reviewed commit that only rewrites a line's reason does not cover it" 'grep -q "feat: S needs review.*no security review" "$T/ps17" || { cat "$T/ps17"; false; }'
grep -v "^$S" .ant/security-reviewed.tsv > "$T/srt" || :; cp "$T/srt" .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "chore: drop S again"
{ cat .ant/security-reviewed.tsv; printf '%s\tagain\n' "$S"; printf 'x\000y\n'; } > "$T/srt"; cp "$T/srt" .ant/security-reviewed.tsv; git add .ant/security-reviewed.tsv; git commit -q --no-verify -m "chore: binary ledger"
"$ANT" push-scope > "$T/ps16" 2>&1
check "push-scope: a ledger holding a NUL byte covers nothing" 'grep -q "feat: S needs review.*no security review" "$T/ps16" || { cat "$T/ps16"; false; }'
_floor_revs=4b825dc642cb6eb9a060e54bf8d69288fbee4904 "$ANT" push-scope > "$T/ps14" 2>&1
check "push-scope: an inherited _floor_revs does not silence content floors" 'grep -q "refactor: route.*no security review" "$T/ps14" || { cat "$T/ps14"; false; }'
# Retroactive security review (opus, 2026-10-27): a commit that narrows the
# floor keys and changes a floored file under --floor-because was judged by
# the narrowed config it carries, so it and the file left with no review.
printf 'tier4_paths=^auth/|^\\.ant/config$\n' > .ant/config; git add .ant/config
git commit -q --no-verify -m "chore: policy with config" -m "Evidence-security: security-review (classes: authz)"
printf 'tier4_paths=^nothing$\n' > .ant/config; mkdir -p auth; echo n > auth/narrow
git add .ant/config auth/narrow; git commit -q --no-verify -m "chore: narrow the floor" -m "Floor-override: 4 tier4_paths auth/narrow -- tidy"
"$ANT" push-scope > "$T/ps18" 2>&1
check "push-scope: a commit is judged under its parent's config too, so narrowing the floor does not clear itself" \
  'grep -q "chore: narrow the floor.*no security review" "$T/ps18" || { cat "$T/ps18"; false; }'
# @S-commit-008 -- a red commit is credited to its change's evidence commit.
printf 'tier4_paths=^auth/|^tests/secure|^\\.ant/config$\n' > .ant/config; git add .ant/config
git commit -q --no-verify -m "chore: restore the policy" -m "Evidence-security: security-review (classes: authz)"
mkdir -p tests auth; echo r > tests/secure_x; git add tests/secure_x
git commit -q --no-verify -m "test: red for x (red)" -m "Change: cx"
echo r2 > tests/secure_y; git add tests/secure_y
git commit -q --no-verify -m "test: red for y (red)" -m "Change: cy"
echo i > auth/impl_z; git add auth/impl_z
git commit -q --no-verify -m "feat: not red for x" -m "Change: cx"
echo i2 > auth/impl_w; echo t > tests/secure_w; git add auth/impl_w tests/secure_w
git commit -q --no-verify -m "test: red that carries code (red)" -m "Change: cx"
"$ANT" push-scope > "$T/ps19" 2>&1
check "push-scope: a red commit is named until its change's evidence commit lands" \
  'grep -q "test: red for x.*no security review" "$T/ps19" || { cat "$T/ps19"; false; }'
echo i > auth/impl_x; git add auth/impl_x
git commit -q --no-verify -m "feat: x" -m "Change: cx
Evidence: PASS tier 4, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
mkdir -p .ant/work/logs/ant; printf 'commit %s\n' "$(git rev-parse HEAD)" > .ant/work/logs/ant/last-gate
"$ANT" push-scope > "$T/ps20" 2>&1
check "push-scope: a red commit whose change carries Evidence-security later is covered, and says so" \
  'grep -q "test: red for x.*red: covered by $(git rev-parse --short HEAD)" "$T/ps20" && ! grep -q "test: red for x.*no security review" "$T/ps20" || { cat "$T/ps20"; false; }'
check "push-scope: another change's evidence covers no red commit" \
  'grep -q "test: red for y.*no security review" "$T/ps20" || { cat "$T/ps20"; false; }'
check "push-scope: a commit without (red) is never credited" \
  'grep -q "feat: not red for x.*no security review" "$T/ps20" || { cat "$T/ps20"; false; }'
check "push-scope: a (red) commit carrying a non-test file is never credited" \
  'grep -q "test: red that carries code.*no security review" "$T/ps20" || { cat "$T/ps20"; false; }'
# An evidence commit that does not descend from the red commit never saw it.
here="$(git symbolic-ref -q --short HEAD)"
git checkout -q -b red-credit-side; echo s > tests/secure_s; git add tests/secure_s
git commit -q --no-verify -m "test: red on a side branch (red)" -m "Change: cs"
git checkout -q "$here"; echo e > auth/impl_s; git add auth/impl_s
git commit -q --no-verify -m "feat: s" -m "Change: cs
Evidence: PASS tier 4, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
git merge -q --no-ff --no-edit red-credit-side -m "Merge red-credit-side" >/dev/null 2>&1
"$ANT" push-scope > "$T/ps22" 2>&1
check "push-scope: an evidence commit the red commit is not an ancestor of covers nothing" \
  'grep -q "test: red on a side branch.*no security review" "$T/ps22" || { cat "$T/ps22"; git log --oneline -6; false; }'
git branch -q -D red-credit-side 2>/dev/null || :
# Round 2 (fable): a merge named "(red)" lists no files without -m, and a red
# commit that widens red_paths in its own .ant/config cleared itself.
git checkout -q -b red-credit-m; echo m > tests/secure_m; git add tests/secure_m
git commit -q --no-verify -m "test: m side"
git checkout -q "$here"; git merge -q --no-ff --no-commit red-credit-m >/dev/null 2>&1
mkdir -p auth; echo backdoor > auth/back_m; git add auth/back_m
git commit -q --no-verify -m "Merge red-credit-m (red)" -m "Change: cm"
echo e > auth/impl_m; git add auth/impl_m
git commit -q --no-verify -m "feat: m" -m "Change: cm
Evidence: PASS tier 4, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
printf 'tier4_paths=^auth/|^tests/secure|^\\.ant/config$\nred_paths=.\n' > .ant/config; echo w > auth/evil_w
git add .ant/config auth/evil_w; git commit -q --no-verify -m "test: widen (red)" -m "Change: cw"
printf 'tier4_paths=^auth/|^tests/secure|^\\.ant/config$\n' > .ant/config; echo e > auth/impl_w2; git add .ant/config auth/impl_w2
git commit -q --no-verify -m "feat: w" -m "Change: cw
Evidence: PASS tier 4, 1 run 0 not run
Evidence-security: security-review (classes: authz)"
"$ANT" push-scope > "$T/ps23" 2>&1
check "push-scope: a merge named (red) is never credited" \
  'grep -q "Merge red-credit-m (red).*no security review" "$T/ps23" || { cat "$T/ps23"; false; }'
check "push-scope: a red commit that widens red_paths in its own config is judged by its parent's too" \
  'grep -q "test: widen (red).*no security review" "$T/ps23" || { cat "$T/ps23"; false; }'
git branch -q -D red-credit-m 2>/dev/null || :
# Every commit gets a line (another session's commit is still seen);
# one with nothing to say is short.
check "push-scope: a commit with no note is one short line: sha and subject" \
  'grep -qE "^  ✓ [0-9a-f]+ chore: restore the policy$" "$T/ps20" || { cat "$T/ps20"; false; }'
"$ANT" push-scope > "$T/ps20b" 2>&1; "$ANT" push-scope -v > "$T/ps21" 2>&1
check "push-scope: -v prints every commit in full, verdict unchanged" \
  'grep -qE "^  ✓ [0-9a-f]+ [0-9]{4}-.* chore: restore the policy$" "$T/ps21" && [ "$(tail -n 1 "$T/ps20b")" = "$(tail -n 1 "$T/ps21")" ] || { cat "$T/ps21"; false; }'

# @S-evidence-029
# A change on a branch of its own that is rebased: the base moves to the
# merge-base with the mainline, so what other changes landed meanwhile is not
# counted as this change's (their scenarios, their approval state).
RB=$(mkrepo rebase); cd "$RB" || exit 2
"$ANT" init >/dev/null 2>&1; git branch -M main
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
mkdir -p tests
feature alpha "Alpha" "S-alpha-001|one" "- 2026-11-30 · +S-alpha-001 · decision: none -- first"
printf '# @S-alpha-001 @N-alpha-001\ntrue\n' > tests/alpha.test.sh
git add -A; git commit -q --no-verify -m alpha
git checkout -q -b wt-mine
newch mine
feature beta "Beta" "S-beta-001|two" "- 2026-11-30 · +S-beta-001 · decision: none -- mine"
printf '# @S-beta-001 @N-beta-001\ntrue\n' > tests/beta.test.sh
git add -A; git commit -q --no-verify -m "wip: beta"
"$ANT" change approve mine --by "yes" >/dev/null 2>&1
git checkout -q main
feature gamma "Gamma" "S-gamma-001|three" "- 2026-11-30 · +S-gamma-001 · decision: none -- another change"
git add -A; git commit -q --no-verify -m "another change lands"
git checkout -q wt-mine; git rebase -q main >/dev/null 2>&1
check "evidence: after a rebase the approval is not drifted by another change's feature" \
  '"$ANT" change status mine > "$T/rb0" 2>&1 && grep -q "approved (human: yes)" "$T/rb0" || { cat "$T/rb0"; false; }'
check "evidence: after a rebase only this change's scenarios count; the base is the merge-base with the mainline" \
  '"$ANT" evidence mine --tier 1 > "$T/rb1" 2>&1 && grep -qx -- "- scenarios: +S-beta-001" .ant/work/mine/EVIDENCE.md && grep -qE "^- base: $(git rev-parse main) \(merge-base with main; recorded [0-9a-f]{12}; branch\)$" .ant/work/mine/EVIDENCE.md || { cat "$T/rb1"; grep "^- " .ant/work/mine/EVIDENCE.md; false; }'
git branch -q -m main trunk; printf 'mainline=trunk\n' >> .ant/config
# Review A r1 (opus M1): mainline= is read from the working .ant/config and
# HEAD's; an edit not committed yet moves no base.
check "evidence: a mainline= only in the working .ant/config is not used: the recorded base stands (another change's feature drifts the approval)" \
  '! "$ANT" evidence mine --tier 1 > "$T/rb2a" 2>&1 && grep -q "gamma.md changed since approval" "$T/rb2a" || { cat "$T/rb2a"; false; }'
git commit -q --no-verify -m "mainline=trunk" -- .ant/config
check "evidence: mainline= names the mainline when it is neither main nor master" \
  '"$ANT" evidence mine --tier 1 > "$T/rb2" 2>&1 && grep -qx -- "- scenarios: +S-beta-001" .ant/work/mine/EVIDENCE.md && grep -q "^- base: .*merge-base with trunk" .ant/work/mine/EVIDENCE.md || { cat "$T/rb2"; false; }'
sed -i.bak '/^mainline=/d' .ant/config && rm -f .ant/config.bak; git commit -q --no-verify -m "no mainline=" -- .ant/config; git branch -q -m trunk main
git checkout -q main
check "evidence: on the mainline itself the recorded base stands" \
  'newch trunkwork && "$ANT" evidence trunkwork --tier 1 > "$T/rb3" 2>&1 && grep -qE "^- base: [0-9a-f]{40} \(recorded; trunk\)$" .ant/work/trunkwork/EVIDENCE.md || { cat "$T/rb3"; false; }'
git checkout -q wt-mine

# @S-evidence-030
# On a branch of its own the tier floor reads the change's commits since its
# base too: a WIP commit does not hide a file that sets the floor.
printf 'tier4_paths=^auth/\ntier3_content=require_admin\\(\ncontent_scope=\\.py$\n' >> .ant/config
git add -A; git commit -q --no-verify -m "policy"
mkdir -p auth; echo k > auth/keys.py; git add -A; git commit -q --no-verify -m "wip: auth"
check "evidence: a tier 4 file in a WIP commit on the change's branch sets the floor" \
  '! "$ANT" evidence mine --tier 2 > "$T/wf1" 2>&1 && grep -q "tier 2 is below the floor 4 set by auth/keys.py (tier4_paths)" "$T/wf1" || { cat "$T/wf1"; false; }'
git rm -q -r auth; git commit -q --no-verify -m "wip: no auth after all"
git checkout -q main; mkdir -p api; printf 'require_admin(user)\n' > api/route.py; git add -A; git commit -q --no-verify -m "a guarded route"
git checkout -q wt-mine; git rebase -q main >/dev/null 2>&1
printf 'pass\n' > api/route.py; git commit -q --no-verify -am "wip: drop the guard call"
check "evidence: a guard call a WIP commit removed keeps its content floor (the base's copy)" \
  '! "$ANT" evidence mine --tier 1 > "$T/wf2" 2>&1 && grep -q "below the floor 3 set by api/route.py (tier3_content)" "$T/wf2" || { cat "$T/wf2"; false; }'
git checkout -q main
check "evidence: on the mainline a tier 4 file already committed still sets no floor" \
  'newch trunk2; printf "tier4_paths=^auth/\n" >> .ant/config && mkdir -p auth && echo t > auth/t.py && git add -A && git commit -q --no-verify -m "another session: policy and an auth file" && "$ANT" evidence trunk2 --tier 1 > "$T/wf3" 2>&1 || { cat "$T/wf3"; false; }'
# Review A r1 (opus L2, L3): on a branch the floor keys of the base's
# .ant/config count too, and what is not committed against HEAD counts as on
# the trunk.
git checkout -q -b wt-pol main; newch pol
sed -i.bak '/^tier4_paths=/d' .ant/config && rm -f .ant/config.bak; mkdir -p auth; echo x > auth/new.py
git add -A; git commit -q --no-verify -m "wip: drop the policy, add an auth file"
check "evidence: on a branch a WIP commit that drops a floor key keeps the base's floor" \
  '! "$ANT" evidence pol --tier 1 > "$T/wf4" 2>&1 && grep -q "below the floor 4 set by auth/new.py (tier4_paths)" "$T/wf4" || { cat "$T/wf4"; false; }'
git checkout -q main; git checkout -q -b wt-rev; newch rev
echo y > auth/rev.py; git add -A; git commit -q --no-verify -m "wip: an auth file"; git rm -q auth/rev.py
check "evidence: on a branch a WIP-committed tier 4 file the working tree removes still sets the floor (the land commits the removal)" \
  '! "$ANT" evidence rev --tier 1 > "$T/wf5" 2>&1 && grep -q "below the floor 4 set by auth/rev.py (tier4_paths)" "$T/wf5" || { cat "$T/wf5"; false; }'
git commit -q --no-verify -m "drop it"; git checkout -q main

# @S-evidence-029
# Review A r1 (opus M1, sonnet L3): what counts as the mainline. A tag named
# main, a remote-tracking copy of the branch HEAD is on, a detached HEAD, or a
# mainline= that names no branch never move the base of work on the trunk:
# the change's own commits stay its own.
MB=$(mkrepo mainline); cd "$MB" || exit 2
"$ANT" init >/dev/null 2>&1; git branch -M main
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf; git add -A; git commit -q --no-verify -m init
git init -q --bare "$T/mainline-origin.git"; git remote add origin "$T/mainline-origin.git"
newch own
feature delta "Delta" "S-delta-001|four" "- 2026-11-30 · +S-delta-001 · decision: none -- mine"
git add -A; git commit -q --no-verify -m "delta, its test not written yet"
check "evidence: on main the change's own committed scenario with no test is UNMAPPED (the recorded base)" \
  '! "$ANT" evidence own --tier 1 > "$T/ml0" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; trunk\)$" .ant/work/own/EVIDENCE.md || { cat "$T/ml0"; false; }'
git tag main HEAD
check "evidence: a tag named main is not the mainline: on main the change's own commits still count" \
  '! "$ANT" evidence own --tier 1 > "$T/ml1" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; trunk\)$" .ant/work/own/EVIDENCE.md || { cat "$T/ml1"; false; }'
git tag -d main >/dev/null
printf 'mainline=origin/main\n' >> .ant/config; git commit -q --no-verify -m "mainline=origin/main" -- .ant/config
git push -q origin main 2>/dev/null; git fetch -q origin
check "evidence: mainline=origin/main on the branch it tracks is the trunk: the change's pushed commits still count" \
  '! "$ANT" evidence own --tier 1 > "$T/ml2" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; trunk\)$" .ant/work/own/EVIDENCE.md || { cat "$T/ml2"; false; }'
git checkout -q --detach main
check "evidence: a detached HEAD (a CI checkout, a bisect) is the trunk: the base stays the recorded one" \
  '! "$ANT" evidence own --tier 1 > "$T/ml3" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; detached HEAD; trunk\)$" .ant/work/own/EVIDENCE.md || { cat "$T/ml3"; false; }'
git checkout -q main
# Review A r2 (sonnet M1): a symbolic ref is the branch it points at.
git remote set-head origin main >/dev/null 2>&1
sed -i.bak 's|^mainline=.*|mainline=origin/HEAD|' .ant/config && rm -f .ant/config.bak; git commit -q --no-verify -m "mainline=origin/HEAD" -- .ant/config
git push -q origin main 2>/dev/null; git fetch -q origin
check "evidence: mainline=origin/HEAD (a symbolic ref) is the branch it points at: main is still the trunk" \
  '! "$ANT" evidence own --tier 1 > "$T/ml5" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; trunk\)$" .ant/work/own/EVIDENCE.md || { cat "$T/ml5"; false; }'
sed -i.bak 's/^mainline=.*/mainline=HEAD/' .ant/config && rm -f .ant/config.bak; git commit -q --no-verify -m "mainline=HEAD" -- .ant/config
check "evidence: a mainline= that names no branch (HEAD, @{u}, a tag) is not used, and the run says why" \
  '! "$ANT" evidence own --tier 1 > "$T/ml4" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -q "^  - base: [0-9a-f]\{12\} (recorded; mainline= does not name one branch)$" "$T/ml4" || { cat "$T/ml4"; false; }'
# Review A r2 (opus M1 b): with no mainline=, a branch main that is a symbolic
# ref (a master->main alias) is the branch it points at: master is the trunk.
AL=$(mkrepo alias); cd "$AL" || exit 2
"$ANT" init >/dev/null 2>&1; git branch -M master
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf; git add -A; git commit -q --no-verify -m init
git symbolic-ref refs/heads/main refs/heads/master
newch own
feature delta "Delta" "S-delta-001|four" "- 2026-12-01 · +S-delta-001 · decision: none -- mine"
git add -A; git commit -q --no-verify -m "delta, its test not written yet"
check "evidence: a branch main that is a symbolic ref to master is master: on master the change's own commits still count" \
  '! "$ANT" evidence own --tier 1 > "$T/ml6" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; trunk\)$" .ant/work/own/EVIDENCE.md || { cat "$T/ml6"; false; }'
# Review A r2 (opus M2): the base moves past what a branch took from the
# mainline (a rebase onto it, a merge of it), never past what the mainline
# took from the branch: git-flow's develop, merged into main by a release
# (and main merged back), keeps the change's own commits.
GF=$(mkrepo gitflow); cd "$GF" || exit 2
"$ANT" init >/dev/null 2>&1; git branch -M main
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf; mkdir -p tests; git add -A; git commit -q --no-verify -m init
git checkout -q -b develop; newch own
feature delta "Delta" "S-delta-001|four" "- 2026-12-01 · +S-delta-001 · decision: none -- mine"
git add -A; git commit -q --no-verify -m "delta on develop, its test not written yet"
git checkout -q main; git merge -q --no-ff --no-edit develop; git checkout -q develop
check "evidence: a release that merges develop into main leaves the change's own commits on develop its own" \
  '! "$ANT" evidence own --tier 1 > "$T/gf1" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; the merge-base is off the mainline.s first-parent line; branch\)$" .ant/work/own/EVIDENCE.md || { cat "$T/gf1"; false; }'
git merge -q --no-ff --no-edit main
check "evidence: and so does main merged back into develop after the release" \
  '! "$ANT" evidence own --tier 1 > "$T/gf2" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; the mainline took this branch.s commits; branch\)$" .ant/work/own/EVIDENCE.md || { cat "$T/gf2"; false; }'
# A branch that merges the mainline in still moves its base: another
# change's feature on main is not this change's.
git checkout -q -b feat main; newch mine
feature eps "Eps" "S-eps-001|five" "- 2026-12-01 · +S-eps-001 · decision: none -- mine"
printf '# @S-eps-001 @N-eps-001\ntrue\n' > tests/eps.test.sh
git add -A; git commit -q --no-verify -m "wip: eps"
git checkout -q main
feature gamma "Gamma" "S-gamma-001|three" "- 2026-12-01 · +S-gamma-001 · decision: none -- another change"
git add -A; git commit -q --no-verify -m "another change lands"
git checkout -q feat; git merge -q --no-ff --no-edit main
check "evidence: a branch that merged the mainline in counts only its own scenarios; the base is the merge-base" \
  '"$ANT" evidence mine --tier 1 > "$T/gf3" 2>&1 && grep -qx -- "- scenarios: +S-eps-001" .ant/work/mine/EVIDENCE.md && grep -qE "^- base: $(git rev-parse main) \(merge-base with main; recorded [0-9a-f]{12}; branch\)$" .ant/work/mine/EVIDENCE.md || { cat "$T/gf3"; grep "^- " .ant/work/mine/EVIDENCE.md; false; }'
# A merge-base off the mainline's first-parent line is never the base: the
# change's topic branch, merged into its branch and into main, stays its own.
git checkout -q -- . && git checkout -q -b feat2 main; newch topic
git checkout -q -b topic-z; feature zeta "Zeta" "S-zeta-001|six" "- 2026-12-01 · +S-zeta-001 · decision: none -- mine"
git add -A; git commit -q --no-verify -m "zeta on a topic branch, its test not written yet"
git checkout -q feat2; git merge -q --no-ff --no-edit topic-z
git checkout -q main; git merge -q --no-ff --no-edit topic-z; git checkout -q feat2
check "evidence: a topic branch merged into both the branch and main leaves its commits the change's own" \
  '! "$ANT" evidence topic --tier 1 > "$T/gf4" 2>&1 && grep -q "S-zeta-001.*UNMAPPED" .ant/work/topic/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; the merge-base is off the mainline.s first-parent line; branch\)$" .ant/work/topic/EVIDENCE.md || { cat "$T/gf4"; grep "^- " .ant/work/topic/EVIDENCE.md; false; }'
# Review A r3 (opus M1): a commit of the change that came in through a second
# parent (the topic branch) and that main also took stays the change's after
# the branch merges main in: the base check walks every parent, not only the
# first-parent line.
git checkout -q -- . && git checkout -q main; echo g > g; git add g; git commit -q --no-verify -m "main moves on"
git checkout -q feat2; git merge -q --no-ff --no-edit main
check "evidence: and after the branch merges main in, the topic branch's commits stay the change's own" \
  '! "$ANT" evidence topic --tier 1 > "$T/gf5" 2>&1 && grep -q "S-zeta-001.*UNMAPPED" .ant/work/topic/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; the mainline took this branch.s commits; branch\)$" .ant/work/topic/EVIDENCE.md || { cat "$T/gf5"; grep "^- " .ant/work/topic/EVIDENCE.md; false; }'
# Review A r3 (opus M2): git-flow's back-merge done with a plain `git merge
# main` fast-forwards develop to the release; the change's recorded base (a
# develop commit) is off main's first-parent line, so the base stays.
G2=$(mkrepo gitflow-ff); cd "$G2" || exit 2
"$ANT" init >/dev/null 2>&1; git branch -M main
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf; git add -A; git commit -q --no-verify -m init
git checkout -q -b develop; echo e > earlier; git add earlier; git commit -q --no-verify -m "earlier work on develop"
newch own
feature delta "Delta" "S-delta-001|four" "- 2026-12-01 · +S-delta-001 · decision: none -- mine"
git add -A; git commit -q --no-verify -m "delta on develop, its test not written yet"
git checkout -q main; git merge -q --no-ff --no-edit develop; git checkout -q develop; git merge -q --no-edit main
check "evidence: a back-merge that fast-forwards develop to the release keeps the change's own commits (its base is off main's first-parent line)" \
  '[ "$(git rev-parse develop)" = "$(git rev-parse main)" ] && ! "$ANT" evidence own --tier 1 > "$T/gf6" 2>&1 && grep -q "S-delta-001.*UNMAPPED" .ant/work/own/EVIDENCE.md && grep -qE "^- base: [0-9a-f]{40} \(recorded; the recorded base is off the mainline.s first-parent line; branch\)$" .ant/work/own/EVIDENCE.md || { cat "$T/gf6"; grep "^- " .ant/work/own/EVIDENCE.md; false; }'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
