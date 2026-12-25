#!/usr/bin/env bash
# The review budget, ant pending and the Stop hook, in a throwaway repo.
# @S-review-budget-001 @S-review-budget-002 @S-review-budget-003 @S-review-budget-004 @S-review-budget-005 @S-review-budget-006
# @S-review-budget-007 @S-review-budget-008 @S-review-budget-009 @S-review-budget-010 @S-review-budget-011
# @S-review-budget-012 @N-review-budget-001 @N-review-budget-002 @N-review-budget-003
# shellcheck disable=SC2034 # rc, REF and the like are read inside check's eval strings
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A heavy slot of this suite's own (S-evidence-039): its fixtures' ant evidence
# never waits on, or holds up, a real run on this host.
export ANT_HEAVY_DIR="$T/heavy"
# A cap on memory where the system has one (ulimit -v). macOS has none: there
# the command runs uncapped, and the check still judges its outcome and its time.
memcap() { ulimit -v "$1" 2>/dev/null || :; }
# sed -i, for GNU and BSD sed alike (BSD wants a suffix; the copy is removed).
sedi() { local f="${*: -1}"; sed -i.bak "$@" && rm -f "$f.bak"; }
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# A change that states its outcome and has walked it (S-change-006, S-evidence-038).
newch() { "$ANT" change new "$1" --outcome "a user sees $1 work" >/dev/null 2>&1 && printf 'Outcome: VERIFIED ran %s in the fixture [outcome %s]\n' "$1" "$(git hash-object ".ant/work/$1/outcome")" > ".ant/work/$1/walk"; }
lq() { local f="$1"; shift; grep "$@" <<<"$(tail -n 1 "$f")"; }
gitq() { git -c user.email=t@example.invalid -c user.name=t "$@" >/dev/null 2>&1; }
# Trust is per user (ant backlog's rule): a private home and its git config
# (commit.sh refuses GIT_CONFIG_GLOBAL).
export HOME="$T/home"
mkdir -p "$HOME"
# Every python3 call is logged: with no budget set, none may be the budget's.
PY="$(command -v python3)"
mkdir -p "$T/shim"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/py.log"\nexec "%s" "$@"\n' "$T" "$PY" > "$T/shim/python3"
chmod +x "$T/shim/python3"
export PATH="$T/shim:$PATH"

R="$T/repo"; mkdir -p "$R"
cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo seed > seed; gitq add -A; gitq commit -q --no-verify -m seed
"$ANT" init > "$T/init" 2>&1 || { cat "$T/init"; exit 1; }
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
printf 'review_tier3=sonnet\nreview_tier4=sonnet\nreview_price_sonnet=blended:3,2026-11-01\n' >> .ant/config
gitq add -A; gitq commit -q --no-verify -m init

review() {  # <rounds> [header lines...]; $TOK per round, $NOUSE=1 for no usage lines, $UNVER
  local n="$1" i; shift
  { echo "- author: opus"; echo "- load: a few runs a day (README)"; echo "- reviewer: sonnet"
    echo "- security: unavailable security-audit not installed here"
    echo "- security: security-review -- classes: authz, money"
    echo "- security by: opus (fresh context)"
    echo "- rounds: $n"; echo "- unverified fixes: ${UNVER:-none}"
    [ -n "${NOUSE:-}" ] || for i in $(seq 1 "$n"); do echo "- round $i: sonnet ${TOK:-400000} tok"; done
    for l in "$@"; do printf '%s\n' "$l"; done
    printf '\n## Act on\nnone\n\n## Consider\nnone\n\n## Noted\nnone\n\n## Dismissed\nnone\n\n## Dropped\nnone\n'
  } > "$RV"
}
fm() { printf -- '- safe because: the data file is append-only\n- certainty: tested\n- proved by: true\n\n## Modes\n- a partial write -- suite\n' > ".ant/work/$1/failure-model.md"; }
plan() { "$ANT" review plan --tier "${TIER:-3}" --author opus --available claude --change "${CH:-big}"; }

# ---------------------------------------------------------------- no budget set
# @N-review-budget-001
newch nob; fm nob
seq 1 50 > nob.txt
RV=.ant/work/nob/review.md P=.ant/work/nob/review-pending.md
: > "$T/py.log"
NOUSE=1 TOK=900000 review 9 "- findings round 9: critical=0 high=3 medium=0 low=0 nit=0" "- open: high: still finding things"
CH=nob plan > "$T/z1" 2>&1; rc=$?
check "no budget: plan says none, exits 0 and parks nothing" \
  '[ "$rc" = 0 ] && grep -q "budget: none" "$T/z1" && [ ! -f "$P" ] && ! grep -q "paused" "$T/z1" || { cat "$T/z1"; false; }'
"$ANT" evidence nob --tier 3 > "$T/z2" 2>&1
check "no budget: evidence needs no usage line and adds no budget row" \
  'lq "$T/z2" -q "^ant evidence: PASS" && ! grep -q "review budget" .ant/work/nob/EVIDENCE.md || { tail -5 "$T/z2"; false; }'
printf 'review_budget_tier3=none\n' >> .ant/config
CH=nob plan > "$T/z3" 2>&1; rc=$?
check "review_budget_tier3=none is no budget" '[ "$rc" = 0 ] && grep -q "budget: none" "$T/z3" && [ ! -f "$P" ]'
check "no budget: python3 never ran the budget" '! grep -q "ant-review-budget" "$T/py.log"'
sedi '/^review_budget_tier3=/d' .ant/config

# ---------------------------------------------------------------- a budget set
printf 'review_budget_tier3_base=650000\nreview_budget_tier4_base=650000\nreview_budget_per_kloc=100000\n' >> .ant/config
rm -f nob.txt; gitq add -A -- .ant/config; [ ! -d specs ] || gitq add -A -- specs; gitq commit -q --no-verify -m budget
newch big; fm big
seq 1 2345 > data.txt
RV=.ant/work/big/review.md P=.ant/work/big/review-pending.md
# @S-review-setup-016
"$ANT" review plan --tier 3 --author opus --available claude > "$T/p00" 2>&1
check "a base without --change: no 'none', and --change named" '! grep -q "budget: none" "$T/p00" && grep -q -- "--change <name>" "$T/p00"'
# @S-review-budget-001
plan > "$T/p0" 2>&1
check "budget: base + kloc x per_kloc, with its arithmetic" 'grep -q "budget: 950000 tok = 650000 base + 3 kloc x 100000 (2345 changed lines)" "$T/p0" || { cat "$T/p0"; false; }'
# A recorded base is a commit, never an option to git: --output= would write a file (review CD r1).
printf 'keep\n' > "$T/precious"; cp .ant/work/big/base "$T/big.base"
printf -- '--output=%s\n' "$T/precious" > .ant/work/big/base
plan > "$T/p0x" 2>&1
check "a base that names no commit is not handed to git: HEAD is the base, no file written" \
  '[ "$(cat "$T/precious")" = keep ] && grep -q "(2345 changed lines)" "$T/p0x" || { cat "$T/p0x"; false; }'
printf 'HEAD~2\n' > .ant/work/big/base
plan > "$T/p0y" 2>&1
check "a base that is a name, not a commit id, is not handed to git either: HEAD is the base" \
  'grep -q "(2345 changed lines)" "$T/p0y" || { cat "$T/p0y"; false; }'
cp "$T/big.base" .ant/work/big/base
printf 'review_budget_tier3=700000\n' >> .ant/config
plan > "$T/p1" 2>&1
check "an explicit review_budget_tier3= overrides it" 'grep -q "budget: 700000 tok (review_budget_tier3=)" "$T/p1"'
sedi '/^review_budget_tier3=/d' .ant/config

# @S-review-budget-002
review 2
sedi '/^- round 2:/d' "$RV"
"$ANT" evidence big --tier 3 > "$T/e1" 2>&1
check "evidence: a round with no usage line fails" '! lq "$T/e1" -q PASS && grep -q "round 2 has no usage line" "$T/e1"'
TOK=500000 review 2
"$ANT" evidence big --tier 3 > "$T/e2" 2>&1
check "evidence: used over the budget fails without an override" '! lq "$T/e2" -q PASS && grep -q "1000000" "$T/e2"'
TOK=500000 review 2 "- budget override: go ahead, the settlement path needs it (2026-11-17)"
"$ANT" evidence big --tier 3 > "$T/e3" 2>&1
check "evidence: an override passes, recorded in the report with the usage row" \
  'lq "$T/e3" -q "^ant evidence: PASS" && grep -q "^- budget override: go ahead, the settlement path needs it (2026-11-17)" .ant/work/big/EVIDENCE.md && grep -q "^| review budget | 3 | review.md | used 1000000 of 950000 tok |" .ant/work/big/EVIDENCE.md || { tail -5 "$T/e3"; false; }'
# A raise counts only in the form ant review decide writes, and is named like an override; one
# "- rounds:" line (review CD r1).
TOK=500000 review 2 "- budget raise: +900000 tok"
"$ANT" evidence big --tier 3 > "$T/e3b" 2>&1
check "evidence: a raise line not in the form ant review decide writes raises nothing" \
  '! lq "$T/e3b" -q PASS && grep -q "over its budget of 950000 tok" "$T/e3b" || { tail -5 "$T/e3b"; false; }'
TOK=500000 review 2 "- budget raise: +100000 tok by \"one more round\" (2026-11-17)"
"$ANT" evidence big --tier 3 > "$T/e3c" 2>&1
check "evidence: a decided raise passes and the report header names it" \
  'lq "$T/e3c" -q "^ant evidence: PASS" && grep -q "^- budget raise: +100000 tok by .one more round. (2026-11-17)" .ant/work/big/EVIDENCE.md || { tail -5 "$T/e3c"; false; }'
NOUSE=1 review 3 "- rounds: 0"
"$ANT" evidence big --tier 3 > "$T/e3d" 2>&1
check "evidence: two \"- rounds:\" lines fail, whichever one is read" \
  '! lq "$T/e3d" -q PASS && grep -q "2 \"- rounds:\" lines" "$T/e3d" || { tail -5 "$T/e3d"; false; }'
# A NUL byte: the shell drops it, so python must read review.md the same way (review CD r2).
nul() { python3 -c 'import sys; p=sys.argv[1]; t=open(p,"rb").read().replace(sys.argv[2].encode(), sys.argv[3].encode().replace(b"@", b"\0"), 1); open(p,"wb").write(t)' "$RV" "$1" "$2"; }
NOUSE=1 review 3; nul "- rounds: 3" "- rounds: @3"
"$ANT" evidence big --tier 3 > "$T/e3e" 2>&1
check "evidence: a NUL inside \"- rounds:\" still needs each round's usage line" \
  '! lq "$T/e3e" -q PASS && grep -q "round 1 has no usage line" "$T/e3e" || { tail -5 "$T/e3e"; false; }'
TOK=500000 review 2 "#X# Notes" "- budget override: written below a heading (2026-11-17)"; nul "#X# Notes" "#@# Notes"
"$ANT" evidence big --tier 3 > "$T/e3f" 2>&1
check "evidence: a heading split by a NUL ends the header for both readers: the override below it does not count" \
  '! lq "$T/e3f" -q PASS && grep -q "over its budget" "$T/e3f" || { tail -5 "$T/e3f"; false; }'
# One reading of the override and the stop: the first line of each, its words cleaned, the key in ASCII;
# the report names what the budget check counted (review CD r3).
i=0
for ov in "- budget override: $(printf '\342\200\213')" "- budget override:|- budget override: the operator said go (2026-11-17)" \
          "- budget stop:|- budget stop: the operator said stop (2026-11-17)" "- budget overr$(printf '\304\260')de: go (2026-11-17)"; do
  i=$((i + 1)); IFS='|' read -r o1 o2 <<<"$ov"
  if [ -n "$o2" ]; then TOK=500000 review 2 "$o1" "$o2"; else TOK=500000 review 2 "$o1"; fi
  "$ANT" evidence big --tier 3 > "$T/e3g$i" 2>&1
  check "evidence: an override or stop the report would not name does not count ($i)" \
    '! lq "$T/e3g$i" -q PASS && grep -q "over its budget" "$T/e3g$i" || { tail -5 "$T/e3g$i"; false; }'
done

# @S-review-budget-003 @S-review-budget-010
review 2 "- findings round 1: critical=0 high=1 medium=2 low=1 nit=0" "- findings round 2: critical=0 high=1 medium=0 low=0 nit=1 classes=money" "- open: high: the refund can be applied twice"
plan > "$T/k1" 2>&1; rc=$?
check "park: exit 3, the last line, and the over-budget line" \
  '[ "$rc" = 3 ] && lq "$T/k1" -qx "review paused: operator decision pending" && grep -q "^over budget: operator approval needed" "$T/k1"'
check "park: used, remaining and the estimate" 'grep -q "used: 800000 tok; remaining: 150000 tok; next round estimate: 400000 tok (average of 2 rounds)" "$T/k1"'
check "park: the checkpoint holds status, rounds, usage, open findings, range and recommendation" \
  '[ -f "$P" ] && grep -q "^- status: awaiting decision" "$P" && grep -q "^- rounds done: 2" "$P" && grep -q "round 1 = 400000 tok" "$P" && grep -q "the refund can be applied twice" "$P" && grep -qE "^- reviewed range: [0-9a-f]+\.\.[0-9a-f]{40}" "$P" && grep -q "^- recommendation: CONTINUE" "$P"'
# @S-review-budget-011
check "prompt: the short form, its fields in order" \
  'awk "/^⏸ Review budget used up: big\$/{a=NR} /^Used 800k tok \\(US\\\$2.40\\) \\/ cap 950k; next round ~400k \\(US\\\$1.20\\)\$/{b=NR} /^This round: high 1 · nit 1   trend 4→2\$/{c=NR} /^Most severe: high: the refund can be applied twice\$/{d=NR} /^Recommend 1 more round: rule: critical\\/high in the last round\$/{e=NR} /^Reply \"continue\", \"continue until converged, cap N k\" or \"stop\"; no reply = keep working on other tasks, asked again at the end\.\$/{f=NR} END { exit !(a && a<b && b<c && c<d && d<e && e<f) }" "$T/k1" || { cat "$T/k1"; false; }'

# @S-review-budget-004
"$ANT" evidence big --tier 3 > "$T/e4" 2>&1; rc=$?
check "evidence while parked: PAUSED, exit 3, nothing run" \
  '[ "$rc" = 3 ] && lq "$T/e4" -q "^ant evidence: PAUSED" && lq .ant/work/big/EVIDENCE.md -q "^verdict: PAUSED (review budget: operator decision pending -- ant pending)" && ! grep -q "suite" .ant/work/big/EVIDENCE.md'
# @S-review-budget-007
newch other
"$ANT" evidence other --tier 1 > "$T/e5" 2>&1
check "another change: not held, the reminder before the verdict, which stays the last line" \
  'lq "$T/e5" -q "^ant evidence: PASS" && grep -q "^Reviews recommended to continue (1)" "$T/e5" && grep -q "^  1\. big: this round high 1 · nit 1, next round ~400k tok (US\\\$1.20)" "$T/e5" && [ "$(grep -n "^Reply \"continue 1\"" "$T/e5" | cut -d: -f1)" -lt "$(grep -n "^ant evidence: PASS" "$T/e5" | cut -d: -f1)" ]'
mkdir -p tests; printf 'exit 1\n' > tests/x.test.sh
check "commit.sh --red is still allowed while parked" \
  'scripts/commit.sh --red --change big -q -m "test: x (red)" -- tests/x.test.sh > "$T/c1" 2>&1 || { cat "$T/c1"; false; }'
rm -f .ant/work/.pending-reminded
check "commit.sh --change refuses the green commit, naming ant pending" \
  '! scripts/commit.sh --gate true --change big -q -m "feat: big" -- data.txt > "$T/c2" 2>&1 && grep -q "ant pending" "$T/c2"'
check "commit.sh reminds" 'grep -q "^Reviews recommended to continue (1)" "$T/c2" && grep -q "^  1\. big: this round high 1" "$T/c2"'
check "commit.sh only reads: it marks no decision state" '[ ! -f .ant/work/.pending-reminded ]'
# @S-review-budget-008
"$ANT" pending > "$T/n1" 2>&1
check "ant pending: the counts" 'lq "$T/n1" -qx "ant pending: 1 awaiting a decision, 0 approved to resume"'

# @S-review-budget-005 @S-review-budget-006
check "decide continue without --by is refused" '! "$ANT" review decide big continue > "$T/d0" 2>&1'
check "resume of a review awaiting a decision is refused, before any check" '! "$ANT" review resume big > "$T/d0b" 2>&1 && grep -q "awaits the operator.s decision -- ant pending" "$T/d0b" && ! grep -q "budget:" "$T/d0b"'
check "decide: a name that is not a change name is refused, nothing written" \
  '! "$ANT" review decide ../work/big stop --by "x" > "$T/d0c" 2>&1 && [ -f "$P" ] && ! grep -q "^- budget stop" "$RV"'
"$ANT" review decide big continue --by "one more round, it touches money" > "$T/d1" 2>&1
check "decide continue: a budget raise in review.md, the checkpoint marked resume" \
  'grep -q "^- budget raise: +400000 tok by \"one more round, it touches money\"" "$RV" && grep -q "^- status: resume at next safe point" "$P"'
"$ANT" pending > "$T/n2" 2>&1
check "ant pending: approved but not resumed, named with its command" \
  'lq "$T/n2" -qx "ant pending: 0 awaiting a decision, 1 approved to resume" && grep -q "ant review resume big" "$T/n2"'
"$ANT" review resume big > "$T/r1" 2>&1
check "resume: within the new budget, the checkpoint is cleared and the delta named" \
  '[ ! -f "$P" ] && grep -qE "git diff [0-9a-f]{40}" "$T/r1" && grep -q "the refund can be applied twice" "$T/r1"'

review 3 "- budget raise: +400000 tok by \"one more round\" (2026-11-17)" "- findings round 3: critical=0 high=0 medium=0 low=1 nit=0" "- open: low: a log line is noisy"
plan > "$T/k2" 2>&1
check "over again: parked again" '[ -f "$P" ] && lq "$T/k2" -qx "review paused: operator decision pending"'
"$ANT" review decide big skip > "$T/d2" 2>&1
check "skip: stays parked" '[ -f "$P" ] && grep -q "^- status: awaiting decision" "$P"'
"$ANT" review decide big stop --by "enough, record the rest" > "$T/d3" 2>&1
check "stop: recorded, open findings become known limits and backlog lines, the checkpoint removed" \
  'grep -q "^- budget stop: enough, record the rest (" "$RV" && grep -q "^- known limit (budget stop): low: a log line is noisy" <<<"$(sed -n "/^## Consider/,/^## Noted/p" "$RV")" && grep -q "^- \*\*a log line is noisy\*\* (review of big, low)" "$T/d3" && [ ! -f "$P" ]'
"$ANT" evidence big --tier 3 > "$T/e6" 2>&1
check "after stop: evidence passes and keeps the stop" 'lq "$T/e6" -q "^ant evidence: PASS" && grep -q "^- budget stop: enough, record the rest" .ant/work/big/EVIDENCE.md || { tail -5 "$T/e6"; false; }'
check "commit.sh --change carries Evidence-budget-stop" \
  'scripts/commit.sh --gate true --change big -q -m "feat: big" -- data.txt > "$T/c3" 2>&1 && grep -q "^Evidence-budget-stop: enough, record the rest" <<<"$(git log -1 --format=%B)" || { cat "$T/c3"; false; }'
"$ANT" push-scope "$(git rev-list --max-parents=0 HEAD)" > "$T/ps" 2>&1
check "push-scope names the budget stop" 'grep -q "review budget stop: enough, record the rest" "$T/ps"'
check "commit.sh --change carries Evidence-budget-raise, and push-scope names it" \
  'grep -q "^Evidence-budget-raise: +400000 tok by .one more round. (2026-11-17)" <<<"$(git log -1 --format=%B)" && grep -q "review budget raise: +400000 tok" "$T/ps" || { git log -1 --format=%B; cat "$T/ps"; false; }'

newch rec
seq 1 10 > rec.txt
RV=.ant/work/rec/review.md P=.ant/work/rec/review-pending.md
recplan() { CH=rec plan > "$T/rp" 2>&1; rm -f "$P"; }
TOK=700000 review 2 "- findings round 1: critical=0 high=0 medium=0 low=4 nit=1" "- findings round 2: critical=0 high=0 medium=0 low=2 nit=0"
recplan
check "recommendation: ONE MORE ROUND when nothing else fires" 'grep -q "recommendation: ONE MORE ROUND, then reassess -- rule: none of the above" "$T/rp"'
UNVER="the cap moved" TOK=200000 review 3 "- findings round 3: critical=0 high=0 medium=0 low=1 nit=0"
printf 'review_budget_tier3=500000\n' >> .ant/config
recplan
check "recommendation: CONTINUE on unverified fixes" 'grep -q "recommendation: CONTINUE -- rule: unverified fixes" "$T/rp"'
TOK=200000 review 3 "- findings round 3: critical=0 high=0 medium=1 low=0 nit=0 classes=authz"
printf 'review_budget_tier4=500000\n' >> .ant/config
TIER=4 recplan
check "recommendation: CONTINUE at tier 4 on a medium in a risk class" 'grep -q "recommendation: CONTINUE -- rule: tier 4 medium+ in a risk class" "$T/rp"'
TIER=3 recplan
check "recommendation: a medium in a risk class at tier 3 is not CONTINUE" 'grep -q "recommendation: ONE MORE ROUND" "$T/rp"'
TOK=200000 review 3 "- findings round 1: critical=0 high=0 medium=0 low=1 nit=0" "- findings round 2: critical=0 high=0 medium=0 low=3 nit=0" "- findings round 3: critical=0 high=0 medium=0 low=2 nit=0"
recplan
check "recommendation: low findings that did not fall two rounds in a row are not STOP" 'grep -q "recommendation: ONE MORE ROUND" "$T/rp"'

# @S-review-budget-012
converging() { TOK=200000 review 3 "- findings round 1: critical=0 high=1 medium=3 low=4 nit=1" "- findings round 2: critical=0 high=0 medium=0 low=3 nit=0" "- findings round 3: critical=0 high=0 medium=0 low=1 nit=0" "- open: low: the retry log is noisy"; }
mkdir -p notes; printf -- '- `P1` an older item\n' > notes/b.md
printf 'backlog=notes/b.md\nbacklog_priorities=P0 P1 P2\n' >> .ant/config
converging
CH=rec plan > "$T/rp" 2>&1; rc=$?
check "STOP: not asked -- no checkpoint, exit 0, the stop recorded in review.md" \
  '[ "$rc" = 0 ] && [ ! -f "$P" ] && grep -qE "^- budget stop: auto \(recommendation STOP, rule: converging, low/nit only\) [0-9]{4}-[0-9]{2}-[0-9]{2}" "$RV" || { cat "$T/rp"; false; }'
check "STOP in a repo not trusted: backlog= is not read, docs/backlog.md gets the entry, one line says so" \
  'grep -qE "^- \`P4\` \*\*the retry log is noisy\*\* \(review of rec, low\) -- known limit left by a review stopped at its budget \(rule: converging, low/nit only\)\$" docs/backlog.md && [ "$(wc -l < notes/b.md | tr -d " ")" = 1 ] && grep -qE "^Review budget used up: rec has 1 low-risk finding\(s\) left, added to the backlog \(docs/backlog.md L1\); carrying on\.\$" "$T/rp"'
git config --global --add ant.trustedRepo "$(cd -P "$R" && pwd -P)"
converging
CH=rec plan > "$T/rp2" 2>&1
check "STOP in a trusted repo: backlog=, after its last line, at the scale's last priority" \
  'sed -n 2p notes/b.md | grep -qE "^- \`P2\` \*\*the retry log is noisy\*\* \(review of rec, low\)" && grep -q "(notes/b.md L2)" "$T/rp2"'
sedi 's|^backlog=.*|backlog=../outside.md|' .ant/config
converging
CH=rec plan > "$T/rp3" 2>&1; rc=$?
check "STOP: a backlog= outside the repository is refused, nothing written" \
  '[ "$rc" != 0 ] && [ ! -e "$T/outside.md" ] && ! grep -q "^- budget stop" "$RV" && grep -q "backlog=" "$T/rp3"'
ln -s "$T/outside2.md" notes/link.md
sedi 's|^backlog=.*|backlog=notes/link.md|' .ant/config
converging
CH=rec plan > "$T/rp4" 2>&1; rc=$?
check "STOP: a backlog= that is a symbolic link is refused, nothing written" '[ "$rc" != 0 ] && [ ! -e "$T/outside2.md" ] && ! grep -q "^- budget stop" "$RV"'
check "STOP: a linked backlog= is refused as outside the repository, where it leads" 'grep -q "outside the repository" "$T/rp4" || { cat "$T/rp4"; false; }'
sedi '/^backlog=/d; /^backlog_priorities=/d' .ant/config

# @S-review-budget-003
printf 'review_autocontinue_tier3=1:high\n' >> .ant/config
TOK=200000 review 3 "- findings round 3: critical=0 high=1 medium=0 low=0 nit=0"
CH=rec plan > "$T/a1" 2>&1; rc=$?
check "autocontinue: one round runs without asking, recorded in review.md" \
  '[ "$rc" = 0 ] && [ ! -f "$P" ] && grep -qE "^- autocontinue: \+200000 tok \(review_autocontinue_tier3=1:high\)" "$RV"'
CH=rec plan > "$T/a2" 2>&1; rc=$?
check "autocontinue: the second over-budget round parks" '[ "$rc" = 3 ] && [ -f "$P" ]'

newch third
RV=.ant/work/third/review.md
TOK=700000 review 2
CH=third plan > /dev/null 2>&1
"$ANT" pending > "$T/n3" 2>&1
check "the reminder: backlog section first, then the reviews, each numbered" \
  'awk "/^Pending\$/{a=NR} /^Added to the backlog \\(2\\)\$/{b=NR} /^  1\\. rec: the retry log is noisy \\(low\\)\$/{c=NR} /^Reviews recommended to continue \\(2\\)\$/{d=NR} /^  1\\. rec: /{e=NR} /^  2\\. third: /{f=NR} END { exit !(a && a<b && b<c && c<d && d<e && e<f) }" "$T/n3" && lq "$T/n3" -q "^ant pending: 2 awaiting a decision" || { cat "$T/n3"; false; }'

# ---------------------------------------------------------------- the Stop hook
# @S-review-budget-009
H="$HOME_DIR/hooks/stop-pending.sh"
hook() { printf '{"stop_hook_active":%s,"cwd":"%s"}' "${1:-false}" "$R" | bash "$H" 2>&1; }
"$ANT" review decide third skip >/dev/null 2>&1
rm -f .ant/work/.pending-reminded; : > "$T/py.log"
hook > "$T/h0"
check "Stop hook: off by default -- no block, nothing marked, python3 not started" '! grep -q "block" "$T/h0" && [ ! -s "$T/h0" ] && [ ! -f .ant/work/.pending-reminded ] && ! grep -q "pending --hook" "$T/py.log"'
printf '{"stop_hook_active":false,"cwd":"%s"}' "$R" | python3 "$HOME_DIR/libexec/ant-review-budget.py" pending --hook > "$T/h0p" 2>&1
check "Stop hook: the python behind it reads the switch too" '! grep -q "block" "$T/h0p" && [ ! -f .ant/work/.pending-reminded ]'
printf 'review_stop_hook=yes\n' >> .ant/config
hook > "$T/h0b"
check "Stop hook: anything but on is off" '! grep -q "block" "$T/h0b"'
sedi 's/^review_stop_hook=.*/review_stop_hook=on/' .ant/config
hook > "$T/h1"
check "Stop hook: on, it blocks with the reminder" 'grep -q "\"decision\": *\"block\"" "$T/h1" && grep -q "ask the operator about parked reviews (ant pending)" "$T/h1" && grep -q "Reviews recommended to continue (2)" "$T/h1"'
hook > "$T/h2"
check "Stop hook: the same state is let through" '! grep -q "block" "$T/h2"'
"$ANT" review decide third skip >/dev/null 2>&1
hook > "$T/h3"
check "Stop hook: a decision state change reminds again" 'grep -q "block" "$T/h3"'
rm -f .ant/work/.pending-reminded
hook true > "$T/h4"
check "Stop hook: stop_hook_active lets it through" '! grep -q "block" "$T/h4"'
# A clone's links, devices and huge files under .ant/work: never followed, never read whole (review CD r1).
# @N-review-budget-003
printf 'export A=1\n' > "$T/bashrc"; printf 'ssh-key\n' > "$T/keys"; printf 'SECRET=1\n' > "$T/cred"
rm -f .ant/work/.pending-reminded .ant/work/.backlog-auto.shown
printf 'x\tfinding\thigh\n' > .ant/work/.backlog-auto
ln -s "$T/bashrc" .ant/work/.backlog-auto.shown; ln -s "$T/keys" .ant/work/.pending-reminded
hook > "$T/h5"
check "Stop hook: links at .backlog-auto.shown and .pending-reminded are not written through" \
  '[ "$(cat "$T/bashrc")" = "export A=1" ] && [ "$(cat "$T/keys")" = "ssh-key" ] || { cat "$T/h5"; false; }'
rm -f .ant/work/.backlog-auto .ant/work/.backlog-auto.shown .ant/work/.pending-reminded
ln -s "$T/cred" .ant/work/.backlog-auto
hook > "$T/h6"; "$ANT" pending > "$T/n6" 2>&1
check "a link at .backlog-auto: its target is never shown or copied" \
  '! grep -q SECRET "$T/h6" "$T/n6" && ! grep -rqs SECRET .ant/work/ || { cat "$T/h6" "$T/n6"; false; }'
rm -f .ant/work/.backlog-auto .ant/work/.backlog-auto.shown .ant/work/.pending-reminded
ln -s /dev/zero .ant/work/.backlog-auto
( memcap 1000000; timeout 30 "$ANT" pending ) > "$T/n7" 2>&1; rc=$?
check "a link to /dev/zero at .backlog-auto: ant pending ends, bounded" '[ "$rc" = 0 ] && lq "$T/n7" -q "^ant pending:" || { tail -3 "$T/n7"; false; }'
rm -f .ant/work/.backlog-auto .ant/work/.backlog-auto.shown .ant/work/.pending-reminded
mkdir -p .ant/work/huge; truncate -s 2G .ant/work/huge/review-pending.md
( memcap 1000000; timeout 30 "$ANT" pending ) > "$T/n8" 2>&1; rc=$?
check "a 2 GiB review-pending.md: named unreadable, never read whole" '[ "$rc" = 0 ] && grep -q "huge: unreadable" "$T/n8" || { tail -3 "$T/n8"; false; }'
rm -rf .ant/work/huge; rm -f .ant/work/.pending-reminded .ant/work/.backlog-auto.shown
# Many parked reviews of 1 MiB each: the total read is bounded too (review CD r2: 300 packed to 2 KB took 1.25 GB).
for i in $(seq 1 200); do mkdir -p ".ant/work/many$i"; printf -- '- status: awaiting decision\n- summary: parked %s\n' "$i" > ".ant/work/many$i/review-pending.md"; truncate -s 1048576 ".ant/work/many$i/review-pending.md"; done
printf -- '- status: awaiting decision\n- summary: %s\n' "$(printf 'x%.0s' $(seq 1 1000))" > .ant/work/many1/review-pending.md
( memcap 500000; timeout 60 "$ANT" pending ) > "$T/n8m" 2>&1; rc=$?
check "200 parked reviews of 1 MiB each: ant pending ends, bounded, each one listed" \
  '[ "$rc" = 0 ] && [ "$(grep -c "^  [0-9]*\. many[0-9]*: " "$T/n8m")" = 200 ] || { tail -3 "$T/n8m"; false; }'
check "parked reviews past 8 MiB in all are named unreadable, not read" 'grep -q "many[0-9]*: unreadable (.*past the 8 MiB read for all parked reviews)" "$T/n8m"'
check "a parked review's summary is cut, not printed whole" 'grep -q "many1: xxx" "$T/n8m" && ! grep -qE "x{301}" "$T/n8m"'
( memcap 500000; timeout 60 scripts/commit.sh --gate true -q -m "feat: none" -- none.txt ) > "$T/c8m" 2>&1
check "scripts/commit.sh's reminder: the same total and the same cut (review CD r3)" \
  'grep -q "many[0-9]*: unreadable (past the 8 MiB read for all parked reviews)" "$T/c8m" && grep -q "many1: xxx" "$T/c8m" && ! grep -qE "x{301}" "$T/c8m" || { grep -c many "$T/c8m"; false; }'
rm -rf .ant/work/many*; rm -f .ant/work/.pending-reminded .ant/work/.backlog-auto.shown
newch lnk
printf 'mine\n' > "$T/mine.md"; ln -s "$T/mine.md" .ant/work/lnk/review.md
CH=lnk plan > "$T/k9" 2>&1
check "a link at review.md: refused, never read or written through" '[ "$(cat "$T/mine.md")" = mine ] && grep -q "FAILED" "$T/k9" || { cat "$T/k9"; false; }'
rm -rf .ant/work/lnk
mkdir -p "$T/elsewhere3"; printf -- '- status: awaiting decision\n- summary: OUTSIDE3\n' > "$T/elsewhere3/review-pending.md"
ln -s "$T/elsewhere3" .ant/work/lnk3
"$ANT" pending > "$T/n10" 2>&1
check "a link at .ant/work/<change>: nothing under it read, the change named unreadable" \
  '! grep -q OUTSIDE3 "$T/n10" && grep -q "lnk3: unreadable" "$T/n10" || { cat "$T/n10"; false; }'
rm -f .ant/work/lnk3
R2="$T/r2"; cp -a "$R" "$R2"; mkdir -p "$T/elsewhere"; printf 'y\tother finding\tlow\n' > "$T/elsewhere/.backlog-auto"
rm -rf "$R2/.ant/work"; ln -s "$T/elsewhere" "$R2/.ant/work"
( cd "$R2" && "$ANT" pending ) > "$T/n9" 2>&1; rc=$?
check "a link at .ant/work: ant pending FAILED, naming it" '[ "$rc" != 0 ] && grep -q "^ant pending: FAILED (.ant/work is not a directory" "$T/n9" || { cat "$T/n9"; false; }'
check "a link at .ant/work: nothing under it read or written" \
  '[ ! -e "$T/elsewhere/.backlog-auto.shown" ] && [ ! -e "$T/elsewhere/.pending-reminded" ] && ! grep -q "other finding" "$T/n9" || { cat "$T/n9"; false; }'
check "hooks.json registers the Stop hook" 'grep -q "\"Stop\"" "$HOME_DIR/hooks/hooks.json" && grep -q "hooks/stop-pending.sh" "$HOME_DIR/hooks/hooks.json"'

# ---------------------------------------------------------------- unsafe text
# @N-review-budget-002
sedi '/^review_autocontinue_tier3=/d' .ant/config
newch dirty
RV=.ant/work/dirty/review.md P=.ant/work/dirty/review-pending.md
TOK=700000 review 2 "- findings round 2: critical=0 high=1 medium=0 low=0 nit=0" "$(printf -- '- open: high: the refund\033]52;c;eA==\007 can be\342\200\256 applied\302\233 twice')"
CH=dirty plan > "$T/u1" 2>&1
rm -f .ant/work/.pending-reminded
printf 'dirty\tthe log\033[2J is\342\200\217 noisy\tlow\n' >> .ant/work/.backlog-auto
"$ANT" pending > "$T/u2" 2>&1
"$ANT" review decide dirty skip >/dev/null 2>&1
hook > "$T/u3"
printf 'dirty\tthe log\033[2J is\342\200\217 noisy\tlow\n' >> .ant/work/.backlog-auto
scripts/commit.sh --gate true --change dirty -q -m "feat: dirty" -- rec.txt > "$T/u4" 2>&1
unsafe() { LC_ALL=C grep -c $'\033\|\007\|\342\200\256\|\342\200\217\|\302\233' "$@" | awk -F: '{ s += $NF } END { print s + 0 }'; }
check "unsafe text: the finding is shown, cleaned, in the prompt, the checkpoint, ant pending, the hook and commit.sh" \
  'grep -q "the refund.*can be applied twice" "$T/u1" && grep -q "can be applied twice" "$P" && grep -q "Reviews recommended" "$T/u2" && grep -q "dirty: the log\[2J is noisy (low)" "$T/u2" && grep -q "block" "$T/u3" && grep -q "the log\[2J is noisy (low)" "$T/u4" && [ "$(unsafe "$T/u1" "$P" "$T/u2" "$T/u3" "$T/u4")" = 0 ] || { unsafe "$T/u1" "$P" "$T/u2" "$T/u3" "$T/u4"; false; }'
"$ANT" review decide dirty continue --by "$(printf 'yes\n- budget override: forged')" > "$T/u5" 2>&1
check "unsafe text: the operator's words stay on one line of review.md's header" \
  '! grep -q "^- budget override" "$RV" && grep -q "^- budget raise: +700000 tok by \"yes- budget override: forged\"" "$RV" || { grep "budget" "$RV"; false; }'

REF="$HOME_DIR/skills/ant-mode/references/review.md"
check "references/review.md: opt-in, the commands, the hook, and the three messages in English and zh-TW" \
  'grep -q "review_budget_tier<N>_base=" "$REF" && grep -q "ant review decide" "$REF" && grep -q "ant pending" "$REF" && grep -q "review_stop_hook=on" "$REF" && grep -q "Review budget used up: <change> has N low-risk finding(s) left" "$REF" && grep -q "⏸ Review budget used up: <change>" "$REF" && grep -q "^Pending\$" "$REF" && grep -q "審查預算已用完" "$REF" && grep -q "待辦一覽" "$REF"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
