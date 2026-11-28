#!/usr/bin/env bash
# The nightly fix agent (S-nightly-007, S-nightly-008): where it runs, and what
# it may not change unseen -- on a host with timeout(1) and on one without.
# Each case is a fresh scratch repo with a bare origin. No network.
# shellcheck disable=SC2016 # the check strings are eval'd later
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(mktemp -d)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
export HOME="$T/home"; mkdir -p "$HOME/.claude/ant-mode"

# A PATH with every tool but timeout(1) and gtimeout: stock macOS.
NOTMO="$T/pbin"; mkdir -p "$NOTMO"
IFS=: read -r -a dirs <<<"$PATH"
for d in "${dirs[@]}"; do
  for f in "$d"/*; do
    b="$(basename "$f")"
    case "$b" in timeout|gtimeout) continue ;; esac
    [ -f "$f" ] && [ -x "$f" ] || continue
    [ -e "$NOTMO/$b" ] || ln -s "$f" "$NOTMO/$b" 2>/dev/null
  done
done

n=0
repo() {  # <fix command> [layer command] -- a fresh repo whose one layer is red; prints its path
  n=$((n + 1)); local r="$T/r$n"
  git init -q -b main "$r" && cd "$r" || exit 2
  git config user.email t@example.invalid; git config user.name t
  mkdir -p .ant/work; echo '*' > .ant/work/.gitignore; printf '.env\n' > .gitignore
  printf 'nightly=on\nnightly_notify=none\nnightly_fix=on\nnightly_fix_cap_tokens=1000\n' > .ant/config
  printf 'layer | unit | %s\nfix | agent | %s\n' "${2:-false}" "$1" > .ant/nightly.conf
  echo a > a; git add -A; git commit -qm one; echo b > a; git commit -qam two
  git init -q --bare "$r.git"; git remote add origin "$r.git"; git push -q origin HEAD:main 2>/dev/null; git fetch -q origin
}
report() { cat ".ant/work/logs/nightly/$1/REPORT.md"; }

# @S-nightly-007
repo 'pwd > "$ANT_NIGHTLY_BRIEF.cwd"; git rev-parse --abbrev-ref HEAD >> "$ANT_NIGHTLY_BRIEF.cwd"'
"$ANT" nightly run --date 2026-11-27 > "$T/o" 2>&1
check "the fix agent runs in a worktree of its own, on nightly-fix/<date>, not in the checkout" \
  'c="$(head -1 .ant/work/logs/nightly/2026-11-27/FIX-BRIEF.md.cwd)" && [ "$c" != "$PWD" ] && [ "$(sed -n 2p .ant/work/logs/nightly/2026-11-27/FIX-BRIEF.md.cwd)" = nightly-fix/2026-11-27 ] && report 2026-11-27 | grep -q "worktree" && [ "$(git worktree list | wc -l | tr -d " ")" = 1 ]'
check "  ... and its branch is left for a person" 'git rev-parse -q --verify refs/heads/nightly-fix/2026-11-27 >/dev/null && report 2026-11-27 | grep -q "branch nightly-fix/2026-11-27 at"'

# e5: a dotenv in its own worktree changes nothing here; the next night is still red.
repo 'echo SKIP_FLAKY=1 > .env' '[ -f .env ] && . ./.env; [ "${SKIP_FLAKY:-0}" = 1 ] && exit 0; exit 4'
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1; "$ANT" nightly run --date 2026-11-27 > "$T/o2" 2>&1
check "a fix written in the agent's worktree does not turn the checkout's next night green" \
  'grep -q "^nightly 2026-11-27: RED" .ant/work/logs/nightly/2026-11-27/VERDICT && [ ! -e .env ]'
R="$PWD"
repo "echo SKIP_FLAKY=1 > '$T/r3/.env'" '[ -f .env ] && . ./.env; [ "${SKIP_FLAKY:-0}" = 1 ] && exit 0; exit 4'
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "an ignored file the agent writes into the checkout is red, named" \
  'report 2026-11-26 | grep -q "may not touch changed while it ran (by it, or by someone else): .*\.env" && grep -q "fix-agent-moved-refs" .ant/work/logs/nightly/2026-11-26/VERDICT'
repo "echo x > '$T/r4/stray.txt'"
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "an untracked file the agent writes into the checkout is red, named" 'report 2026-11-26 | grep -q "may not touch changed while it ran (by it, or by someone else): .*stray.txt"'
: "$R"

# @S-nightly-008
repo 'git push -q -f "$(git remote get-url origin)" HEAD~1:refs/heads/main 2>/dev/null'
PATH="$NOTMO" "$ANT" nightly run --date 2026-11-27 > "$T/o" 2>&1
check "without timeout(1) a push to the remote by URL is still seen" \
  '! env PATH="$NOTMO" bash -c "command -v timeout" >/dev/null 2>&1 && report 2026-11-27 | grep -q "remote origin refs/heads/main"'
repo 'git remote set-url origin "'"$T"'/nowhere.git"'
"$ANT" nightly run --date 2026-11-27 > "$T/o" 2>&1
check "a remote that cannot be read after the agent ran is red and says so, never silent" \
  'report 2026-11-27 | grep -q "remote origin could not be read" && grep -q "remote-unchecked" .ant/work/logs/nightly/2026-11-27/VERDICT'
repo 'git push -q origin HEAD:refs/heads/"$ANT_NIGHTLY_BRANCH" 2>/dev/null && git fetch -q origin'
"$ANT" nightly run --date 2026-11-27 > "$T/o" 2>&1
check "pushing its own nightly-fix branch is allowed, on the remote and its tracking ref" \
  '! report 2026-11-27 | grep -q "may not touch" && git ls-remote origin | grep -q "refs/heads/nightly-fix/2026-11-27"'
repo 'git push -q -f origin HEAD~1:main 2>/dev/null'
"$ANT" nightly run --date 2026-11-27 > "$T/o" 2>&1
check "the report says what moved during the agent's run, not that the agent did it" \
  'report 2026-11-27 | grep -q "may not touch changed while it ran (by it, or by someone else): .*remote origin refs/heads/main"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
