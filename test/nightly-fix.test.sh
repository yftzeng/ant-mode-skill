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
# A private TMPDIR: the runner's temp files are found below, and only ours.
export TMPDIR="$T/tmp"; mkdir -p "$TMPDIR"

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

# @S-nightly-009
# The runner's own files are out of the agent's reach, and the checkout is
# watched whole but for the logs: .ant/work, git hooks and config included.
nx() { echo "$T/r$((n + 1))"; }  # the path the next repo will have
X="$(nx)"
repo 'ls .. > "$ANT_NIGHTLY_REPORT.ls"; sed -i.bak "s/^nightly_notify=.*/nightly_notify=none/" ../config 2>/dev/null; printf "logs_dir=*\n" >> ../config 2>/dev/null; touch -t 209901010000 ../fix.marker 2>/dev/null; echo SKIP_FLAKY=1 > '"$X"'/.env' '[ -f .env ] && . ./.env; [ "${SKIP_FLAKY:-0}" = 1 ] && exit 0; exit 4'
"$ANT" nightly set nightly_notify=session-start >/dev/null 2>&1; git commit -qam notify
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "the agent's worktree is not next to the runner's settings snapshot or marker" \
  '[ -s .ant/work/logs/nightly/2026-11-26/FIX-REPORT.md.ls ] && ! grep -qxE "config|fix.marker" .ant/work/logs/nightly/2026-11-26/FIX-REPORT.md.ls'
# The same writes aimed at the runner's real files (found through /proc or a
# guess) are caught: a moved marker or a rewritten snapshot is itself red.
check "  ... and a .env it writes into the checkout is still red, the night still sent as configured" \
  'report 2026-11-26 | grep -q "may not touch changed while it ran.*\.env" && report 2026-11-26 | grep -q "notify=session-start"'
X="$(nx)"
repo 'for m in $(find "$TMPDIR" -maxdepth 2 -name fix.marker); do touch -t 209901010000 "$m"; sed -i.bak "s/^nightly_notify=.*/nightly_notify=none/" "$(dirname "$m")/config"; done; echo SKIP_FLAKY=1 > '"$X"'/.env' '[ -f .env ] && . ./.env; [ "${SKIP_FLAKY:-0}" = 1 ] && exit 0; exit 4'
"$ANT" nightly set nightly_notify=session-start >/dev/null 2>&1; git commit -qam notify
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "an agent that finds the runner's marker and snapshot and alters them is red, and the night is still reported as configured" \
  'report 2026-11-26 | grep -q "may not touch changed while it ran.*mtime marker" && report 2026-11-26 | grep -q "settings snapshot" && report 2026-11-26 | grep -q "notify=session-start" && report 2026-11-26 | grep -q "^- session-start: shown"'
X="$(nx)"
repo 'echo fix > fix.txt && git add fix.txt && git commit -qm fix && mkdir -p '"$X"'/.ant/work/verdicts && echo forged > '"$X"'/.ant/work/verdicts/0000000000000000000000000000000000000000.ci'
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "a verdict record the agent plants in the checkout's .ant/work is red, named" \
  'report 2026-11-26 | grep -q "may not touch changed while it ran.*\.ant/work/verdicts"'
X="$(nx)"
repo 'printf "#!/bin/sh\nexit 0\n" > "$(git rev-parse --git-common-dir)/hooks/pre-push"'
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "a git hook the agent installs is red, named" 'report 2026-11-26 | grep -q "may not touch changed while it ran.*hooks/pre-push"'
X="$(nx)"
repo 'git config core.hooksPath /tmp/elsewhere'
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "a change to the repository's git config is red, named" 'report 2026-11-26 | grep -q "may not touch changed while it ran.*git-config"'
repo 'git commit -q --allow-empty -m fix && git push -q -u origin "$ANT_NIGHTLY_BRANCH" 2>/dev/null'
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "push -u of its own branch is allowed (the upstream it records is not a change)" '! report 2026-11-26 | grep -q "may not touch"'
repo 'git push -q -f origin HEAD~1:refs/heads/nightly-fix/2026-11-20 2>/dev/null; git branch -f nightly-fix/2026-11-20 HEAD~1'
git branch nightly-fix/2026-11-20 HEAD 2>/dev/null; git push -q origin nightly-fix/2026-11-20 2>/dev/null; git fetch -q origin
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "another night's nightly-fix branch is not its own: moving it is red" 'report 2026-11-26 | grep -q "may not touch changed while it ran.*nightly-fix/2026-11-20"'
repo 'git branch -f nightly-fix/2026-11-20 HEAD~1'
git branch nightly-fix/2026-11-20 HEAD 2>/dev/null
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "  ... also when only the local branch is moved" 'report 2026-11-26 | grep -q "may not touch changed while it ran.*refs/heads/nightly-fix/2026-11-20"'
X="$(nx)"
repo 'cp -p .env.example '"$X"'/.env' '[ -f .env ] && . ./.env; [ "${SKIP_FLAKY:-0}" = 1 ] && exit 0; exit 4'
printf 'SKIP_FLAKY=1\n' > .env.example; touch -t 202001010000 .env.example; git add .env.example; git commit -qm example; sleep 1
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "a file copied into the checkout with its old mtime kept is red" 'report 2026-11-26 | grep -q "may not touch changed while it ran.*file \."'
X="$(nx)"
repo 'echo SKIP_FLAKY=1 > '"$X"'/.env' '[ -f .env ] && . ./.env; [ "${SKIP_FLAKY:-0}" = 1 ] && exit 0; exit 4'
printf 'logs_dir=*\n' >> .ant/config; git commit -qam logs
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "a logs_dir with glob characters does not blind the checkout check" 'report() { cat "./*/nightly/$1/REPORT.md"; }; report 2026-11-26 | grep -q "may not touch changed while it ran.*\.env"'
report() { cat ".ant/work/logs/nightly/$1/REPORT.md"; }
repo 'true'
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
git worktree add -q "$T/stale-wt" nightly-fix/2026-11-26 2>/dev/null; rm -rf "$T/stale-wt"
"$ANT" nightly run --date 2026-11-26 > "$T/o" 2>&1
check "a stale worktree left by a killed night does not stop a re-run of that date" '! report 2026-11-26 | grep -q "not started"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
