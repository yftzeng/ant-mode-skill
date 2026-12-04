#!/usr/bin/env bash
# @S-metrics-001 @S-metrics-002 @S-metrics-003 @S-metrics-004 @N-metrics-001
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
# A time <n> days (d) or hours (H) ago, in UTC: GNU date, else BSD date (macOS).
ago() { local u=days; [ "$2" = H ] && u=hours; date -u -d "-$1 $u" "+$3" 2>/dev/null || date -u -v-"$1$2" "+$3"; }
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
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

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
