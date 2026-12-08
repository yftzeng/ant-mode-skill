#!/usr/bin/env bash
# @S-metrics-001 @S-metrics-002 @S-metrics-003 @S-metrics-004 @N-metrics-001
# @S-metrics-005 @S-metrics-006 @S-metrics-007
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
# A time <n> days (d) or hours (H) ago, in UTC: GNU date, else BSD date (macOS).
ago() { local u=days; [ "$2" = H ] && u=hours; date -u -d "-$1 $u" "+$3" 2>/dev/null || date -u -v-"$1$2" "+$3"; }
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
lq() { local f="$1"; shift; grep "$@" <<<"$(tail -n 1 "$f")"; }

R="$T/repo"; mkdir -p "$R"
# Trust is the user's (lib.sh repo_trusted): a private home and its git config.
export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1; mkdir -p "$HOME"
cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
git config --global --add ant.trustedRepo "$(cd -P "$R" && pwd -P)"
at() {  # <days ago> <git commit args>
  local days="$1"; shift
  GIT_AUTHOR_DATE="$(ago "$days" d %Y-%m-%dT12:00:00Z)" GIT_COMMITTER_DATE="$(ago "$days" d %Y-%m-%dT12:00:00Z)" \
    git commit -q --no-verify "$@"
}
echo old > old; git add old; at 60 -m "feat: before the window"
for i in $(seq 1 14); do echo "$i" > "f$i"; git add "f$i"; at 20 -m "feat: f$i"; done
echo a > a.py; git add a.py; at 10 -m "feat: a"
target="$(git rev-parse HEAD)"
echo b > b.py; git add b.py; at 9 -m "feat: b"
git rm -q a.py; at 8 -m "Revert \"feat: a\"" -m "This reverts commit $target."
echo c > c.py; git add c.py; at 7 -m "feat: c"
echo c2 > c.py; git add c.py; at 5 -m "fix(c): handle empty input"
echo b2 > b.py; git add b.py; at 6 -m "revert: undo b"
echo f1 > f1; git add f1; at 2 -m "fix: f1 again"
# A revert by its subject alone, and a subject that only starts with "fix".
echo f2 > f2; git add f2; at 11 -m "Revert \"feat: f2\""
echo b3 > b.py; git add b.py; at 3 -m "fixture: data for b"
git checkout -q -b side; echo s > s; git add s; at 3 -m "feat: side"; git checkout -q -
git merge -q --no-ff --no-edit side >/dev/null 2>&1
mkdir -p .ant/work/logs
printf 'abc\t%s\twhy\t-\topen\ndef\t%s\twhy\t-\tclosed x y\nold\t%s\twhy\t-\tclosed x y\n' \
  "$(ago 3 d %Y-%m-%dT%H:%M:%SZ)" "$(ago 80 H %Y-%m-%dT%H:%M:%SZ)" "$(ago 90 d %Y-%m-%dT%H:%M:%SZ)" > .ant/work/logs/hotfix.tsv

"$ANT" metrics > "$T/m1" 2>&1; echo $? > "$T/m1.rc"
check "exit 0" '[ "$(cat "$T/m1.rc")" = 0 ]'
check "commits in the window, merges left out" 'grep -qE "^  commits: +24$" "$T/m1"'
check "reverted: by trailer and by subject, with the rate" 'grep -qE "^  reverted: +3 \(12\.5%\) -- 1 by trailer, 2 by subject" "$T/m1"'
check "each revert is listed" 'grep -q "revert: undo b" "$T/m1" && grep -q "Revert \"feat: a\"" "$T/m1" && grep -q "Revert \"feat: f2\"" "$T/m1"'
check "fixups are an estimate, reported apart, naming the earlier commit" \
  'grep -qE "^  fixups \(estimate\): +1 \(4\.2%\)" "$T/m1" && grep -q "fix(c): handle empty input" "$T/m1" && grep -q "feat: c" "$T/m1"'
check "a fix of a file changed long before is not a fixup" '! grep -q "fix: f1 again" "$T/m1"'
check "a subject that only starts with fix is not a fix commit" '! grep -q "fixture: data for b" "$T/m1"'
check "hotfixes from the ledger, inside the window" 'grep -qE "^  hotfixes: +2 \(1 open\)" "$T/m1"'
check "the last line is the summary" \
  'lq "$T/m1" -qx "ant metrics: 24 commits in 30 days; 3 reverted (12.5%), 1 fixups est. (4.2%), 2 hotfixes"'
"$ANT" metrics --days 4 --fixup-days 1 > "$T/m2" 2>&1
check "--days and --fixup-days narrow it" 'lq "$T/m2" -qx "ant metrics: 3 commits in 4 days; 0 reverted (0.0%), 0 fixups est. (0.0%), 2 hotfixes"'
# A subject is text anyone can write: no control character reaches the terminal.
echo e > e.py; git add e.py; at 1 -m "revert: undo e $(printf '\033]52;c;eA==\007')x"
"$ANT" metrics > "$T/m4" 2>&1
check "a revert's subject reaches the terminal without control characters" \
  'grep -q "revert: undo e" "$T/m4" && ! grep -q "$(printf "\033")" "$T/m4" && ! grep -q "$(printf "\007")" "$T/m4"'
check "a branch with reverts still exits 0: a report, never a gate" '"$ANT" metrics >/dev/null 2>&1'
git reset -q --hard HEAD~1
rm -f .ant/work/logs/hotfix.tsv
"$ANT" metrics > "$T/m3" 2>&1
check "no ledger says so" 'grep -q "hotfixes: no ledger" "$T/m3" && lq "$T/m3" -q "0 hotfixes"'
check "a bad --days exits 2" '"$ANT" metrics --days x >/dev/null 2>&1; [ $? = 2 ]'
check "outside a repository exits 2" '( cd "$T" && "$ANT" metrics >/dev/null 2>&1 ); [ $? = 2 ]'
check "an unknown --branch exits 2" '"$ANT" metrics --branch no-such-ref >/dev/null 2>&1; [ $? = 2 ]'
check "it writes nothing: the working tree and the index are unchanged" '[ -z "$(git status --porcelain)" ]'

# The repository's own config and ledger: read only where the user trusts it, never printed raw (review CD r1).
mkdir -p .ant/work/logs
printf 'abc\t%s\twhy\t-\topen\n' "$(ago 1 d %Y-%m-%dT%H:%M:%SZ)" > .ant/work/logs/hotfix.tsv
printf 'logs_dir=x%s\n' "$(printf '\033]52;c;eA==\007\033[2K')" > .ant/config
"$ANT" metrics > "$T/m5" 2>&1
check "a logs_dir= with control characters reaches the terminal without them" \
  '! grep -q "$(printf "\033")" "$T/m5" && ! grep -q "$(printf "\007")" "$T/m5" || { cat -v "$T/m5"; false; }'
git config --global --unset-all ant.trustedRepo
rm -f .ant/config
"$ANT" metrics > "$T/m6" 2>&1
check "a repository not trusted: its hotfix ledger is not read, and one line says how to trust it" \
  'grep -q "hotfixes: not read" "$T/m6" && grep -q "ant.trustedRepo" "$T/m6" && lq "$T/m6" -q " 0 hotfixes\$" || { cat "$T/m6"; false; }'
rm -rf .ant

# ---------------------------------------------------------------- revert rate
# Two windows of 10 days. Previous: bot's p1 p2 p3 (p1 reverted then, p2 reverted
# inside the current window), a human's h1 reverted. Current: bot's c1 (reverted
# twice), c2 (reverted, and that revert reverted), c3 (a subject-only "Revert"),
# c4; c1 and c4 carry the trailer "Agent: yes". A subject-only revert has no
# trailer: it reverts nothing here and is an original like any other commit.
R2="$T/rr"; mkdir -p "$R2"; cd "$R2" || exit 2
git init -q . && git config user.email h@example.invalid && git config user.name human
git config --global --add ant.trustedRepo "$(cd -P "$R2" && pwd -P)"
bot() { GIT_AUTHOR_NAME=bot GIT_AUTHOR_EMAIL=bot@example.invalid at "$@"; }
mk() { echo "$2" > "$2"; git add "$2"; shift; local f="$1"; shift; "$@" -m "feat: $f"; git rev-parse HEAD; }
rv() { echo "r$RANDOM" >> rv; git add rv; "$@"; }
echo s > s; git add s; at 40 -m "seed"
p1="$(mk x p1 bot 18)"; p2="$(mk x p2 bot 17)"; mk x p3 bot 16 >/dev/null; h1="$(mk x h1 at 15)"
rv bot 12 -m "Revert \"feat: p1\"" -m "This reverts commit $p1."
rv at 11 -m "Revert \"feat: h1\"" -m "This reverts commit $h1."
echo c1 > c1; git add c1; bot 8 -m "feat: c1" -m "Agent: yes"; c1="$(git rev-parse HEAD)"
c2="$(mk x c2 bot 7)"; mk x c3 bot 7 >/dev/null
echo c4 > c4; git add c4; bot 6 -m "feat: c4" -m "Agent: yes"
rv bot 5 -m "Revert \"feat: c1\"" -m "This reverts commit $c1."
rv bot 4 -m "Revert \"feat: c1\" again" -m "This reverts commit $c1."
rv bot 3 -m "Revert \"feat: c2\"" -m "This reverts commit $c2."; r2="$(git rev-parse HEAD)"
rv bot 2 -m "Revert \"Revert \"feat: c2\"\"" -m "This reverts commit $r2."
rv bot 2 -m "Revert \"feat: c3\""
rv bot 1 -m "Revert \"feat: p2\"" -m "This reverts commit $p2."
git checkout -q -b side; echo m > m; git add m; at 1 -m "feat: side"; git checkout -q -
git merge -q --no-ff --no-edit side >/dev/null 2>&1

"$ANT" metrics revert-rate --days 10 --scope "author:bot@" > "$T/r1" 2>&1; echo $? > "$T/r1.rc"
check "revert-rate: exit 0" '[ "$(cat "$T/r1.rc")" = 0 ] || cat "$T/r1"'
check "revert-rate: the current window counts each original once (double revert, revert of a revert, subject-only)" \
  'grep -qE "^  current: +2/5 \(40\.0%\)" "$T/r1" || { cat "$T/r1"; false; }'
check "revert-rate: an original reverted after its window still counts in its window; the human's is out of scope" \
  'grep -qE "^  previous: +2/3 \(66\.7%\)" "$T/r1"'
check "revert-rate: the change in percentage points" 'grep -qE "^  change: +-26\.7 pp" "$T/r1"'
check "revert-rate: the attribution rule and its source are stated" 'grep -qE "^  scope: +author:bot@ \(from --scope\)$" "$T/r1"'
check "revert-rate: the last line" \
  'lq "$T/r1" -qx "ant metrics revert-rate: current 2/5 (40.0%), previous 2/3 (66.7%), change -26.7 pp; scope author:bot@"'
"$ANT" metrics revert-rate --days 10 --scope all > "$T/r2" 2>&1
check "revert-rate: scope all counts every original, never a revert or a merge" \
  'lq "$T/r2" -qx "ant metrics revert-rate: current 2/6 (33.3%), previous 3/4 (75.0%), change -41.7 pp; scope all"'
"$ANT" metrics revert-rate --days 10 --scope "trailer:Agent" > "$T/r3" 2>&1
check "revert-rate: a window with no in-scope original is unavailable, never 0, and so is the change" \
  'grep -qE "^  previous: +unavailable -- no in-scope commits" "$T/r3" && lq "$T/r3" -qx "ant metrics revert-rate: current 1/2 (50.0%), previous unavailable, change unavailable; scope trailer:Agent"'
"$ANT" metrics revert-rate --days 10 > "$T/r4" 2>&1; echo $? > "$T/r4.rc"
check "revert-rate: no attribution rule is unavailable, exit 0" \
  '[ "$(cat "$T/r4.rc")" = 0 ] && lq "$T/r4" -q "^ant metrics revert-rate: unavailable -- no attribution rule" && ! grep -q "0\.0%" "$T/r4"'
check "revert-rate: a rule of another form exits 2" '"$ANT" metrics revert-rate --scope "bot" >/dev/null 2>&1; [ $? = 2 ]'
mkdir -p .ant; printf 'metrics_scope=message:^feat: c\n' > .ant/config
"$ANT" metrics revert-rate --days 10 > "$T/r5" 2>&1
check "revert-rate: metrics_scope= from a trusted repository, said" \
  'grep -qE "^  scope: +message:\^feat: c \(from metrics_scope= in \.ant/config\)$" "$T/r5" && lq "$T/r5" -q "current 2/4 (50.0%), previous unavailable"'
git config --global --unset-all ant.trustedRepo
"$ANT" metrics revert-rate --days 10 > "$T/r6" 2>&1
check "revert-rate: metrics_scope= in a repository not trusted is not read" \
  'lq "$T/r6" -q "^ant metrics revert-rate: unavailable -- no attribution rule" && grep -q "not trusted" "$T/r6"'
rm -rf .ant

R3="$T/rr0"; mkdir -p "$R3"; cd "$R3" || exit 2
git init -q . && git config user.email h@example.invalid && git config user.name human
echo a > a; git add a; at 1 -m "feat: a"
check "revert-rate: a branch with no revert at all is 0/1, not unavailable" \
  '"$ANT" metrics revert-rate --scope all 2>&1 | lq /dev/stdin -qx "ant metrics revert-rate: current 0/1 (0.0%), previous unavailable, change unavailable; scope all"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
