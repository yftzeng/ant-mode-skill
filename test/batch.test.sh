#!/usr/bin/env bash
# ant batch changes | bisect (feature: batch), in a scratch repository whose
# green full run is an ant verdict record. No network.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n     %s\n' "$1" "${2:-}"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
: > "$GIT_CONFIG_GLOBAL"
unset BATCH_LIMIT
R="$T/repo"; WT="$T/repo-wt-bisect"; mkdir -p "$R/.ant"
cd "$R" || exit 2
git init -q -b main . && printf '.ant/work/\n' > .gitignore && : > .ant/config && git add -A && git commit -qm base
git config --global --add ant.trustedRepo "$R"
B() { "$ANT" batch "$@"; }
commit() { echo "$1" > "f$1"; [ -z "${2:-}" ] || echo "$2" > bad; git add -A; git commit -qm "change $1" -m "Change: c$1"$'\n'"Worktree: w$1"; }
green() { "$ANT" verdict record ci "$(git rev-parse 'HEAD^{tree}')" --rc 0 --cmd "make ci" > /dev/null; }
# The check's log is a temporary file: under TMPDIR, which must be empty again.
export TMPDIR="$T/tmp"; mkdir -p "$TMPDIR"
leftover() { [ -e "$WT" ] || [ -n "$(ls -A "$TMPDIR")" ]; }
CHECK=(sh -c '! test -f bad')

# @S-batch-002 -- no green base: every commit, said
commit 1
out="$(B changes 2>&1)"; rc=$?
[ "$rc" = 0 ] && grep -q "change 1" <<<"$out" && [ "$(tail -1 <<<"$out")" = "ant batch: 2 commit(s), no green base" ] \
  && ok "no green base: every commit is listed, said on the last line" || bad "no green base rc=$rc" "$out"
# @S-batch-004 -- no green base: bisect refuses, makes nothing
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -q "no green base to bisect from" <<<"$out" && [ "$(tail -1 <<<"$out")" = "ant batch bisect: FAILED" ] && ! leftover \
  && ok "bisect without a green base is refused, nothing made" || bad "bisect no base rc=$rc" "$out"

green; g1="$(git rev-parse --short HEAD)"
commit 2; commit 3 broken; commit 4; commit 5
c3="$(git rev-parse --short HEAD~2)"

# @S-batch-001
out="$(B changes 2>&1)"; rc=$?
[ "$rc" = 0 ] && grep -qx "batch: since $g1 change 1 (its tree has a passing ci verdict)" <<<"$out" \
  && grep -q "^  [0-9a-f]* change 2$" <<<"$out" && grep -q "^  [0-9a-f]* change 5$" <<<"$out" && ! grep -q "^  [0-9a-f]* change 1$" <<<"$out" \
  && [ "$(grep -n 'change 2$' <<<"$out" | cut -d: -f1)" -lt "$(grep -n 'change 5$' <<<"$out" | cut -d: -f1)" ] \
  && grep -qx "      Change: c3" <<<"$out" && ! grep -q "Worktree: w3" <<<"$out" \
  && [ "$(tail -1 <<<"$out")" = "ant batch: 4 commit(s) since $g1" ] \
  && ok "changes: the commits since the green tree, oldest first, with the Change trailer" || bad "changes rc=$rc" "$out"
printf 'batch_trailers=Change,Worktree\n' > .ant/config
out="$(B changes 2>&1)"
grep -qx "      Change: c3 Worktree: w3" <<<"$out" && ok "batch_trailers= names the trailers shown" || bad "batch_trailers" "$out"
printf 'batch_layer=full\n' > .ant/config
out="$(B changes 2>&1)"
[ "$(tail -1 <<<"$out")" = "ant batch: 6 commit(s), no green base" ] && ok "batch_layer= names the verdict layer looked up" || bad "batch_layer" "$out"
: > .ant/config

# @S-batch-003 @N-batch-001
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 0 ] && grep -qx "batch: first red commit $c3 change 3" <<<"$out" && grep -q "Change: c3" <<<"$out" \
  && grep -qx "  revert: git revert --no-commit $c3 && scripts/commit.sh -F - -- <paths>; or fix forward" <<<"$out" \
  && grep -q "^  FAIL  $c3 change 3" <<<"$out" \
  && [ "$(tail -1 <<<"$out")" = "ant batch bisect: OK" ] && ! leftover \
  && ok "bisect names the first commit the check fails on, removes its worktree and log" || bad "bisect rc=$rc" "$out"
[ "$(git worktree list --porcelain | grep -c '^worktree ')" = 1 ] && ok "  ... and the worktree is pruned from git" || bad "worktree pruned" "$(git worktree list)"

# @S-batch-004 -- checks that do not tell the batch apart
out="$(B bisect -- true 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -qx "batch: the check passes on HEAD -- it is not what turned the batch red" <<<"$out" && ! grep -q "first red" <<<"$out" \
  && [ "$(tail -1 <<<"$out")" = "ant batch bisect: FAILED" ] && ! leftover \
  && ok "a check that never fails is refused, said so" || bad "never fails rc=$rc" "$out"
out="$(B bisect -- sh -c 'echo boom; exit 1' 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -qx "batch: the check fails on the green base $g1 too -- it does not tell the batch apart" <<<"$out" && ! leftover \
  && grep -qx "  the check's last lines:" <<<"$out" && grep -qx "    boom" <<<"$out" \
  && ok "a check that fails on the green base too is refused, its last lines shown" || bad "fails on base rc=$rc" "$out"

# @S-batch-005 -- dirty, and no verdict
out="$(B bisect -- sh -c 'echo x >> f1; ! test -f bad' 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -q "^batch: the check left $WT dirty at [0-9a-f]* -- make the check clean up after itself$" <<<"$out" \
  && ! grep -q "first red" <<<"$out" && [ "$(tail -1 <<<"$out")" = "ant batch bisect: FAILED" ] && ! leftover \
  && ok "a check that leaves the worktree dirty stops the bisect, worktree removed" || bad "dirty rc=$rc" "$out"
printf 'batch_noverdict=^wt: a deploy chain is running\n' > .ant/config
out="$(B bisect -- sh -c 'case "$(git log -1 --format=%s)" in "change 3"|"change 4") printf "wt: a deploy chain is running (pid 1)\033[1m\n"; exit 3;; esac; ! test -f bad' 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -q "^batch: the check gave no verdict at [0-9a-f]*: wt: a deploy chain is running (pid 1)\[1m -- rerun the bisect once that clears$" <<<"$out" \
  && ! grep -q "first red" <<<"$out" && [ "$(tail -1 <<<"$out")" = "ant batch bisect: FAILED" ] && ! leftover \
  && ok "a line matching batch_noverdict= is no verdict: FAILED, no culprit, control characters removed" || bad "noverdict rc=$rc" "$out"
out="$(B bisect -- sh -c 'test -f bad && exit 1; echo "wt: a deploy chain is running"' 2>&1)"; rc=$?
[ "$rc" = 0 ] && grep -q "first red commit $c3" <<<"$out" && ok "  ... only on a non-zero exit: a passing check that says it is still a pass" || bad "noverdict on pass rc=$rc" "$out"
: > .ant/config
for k in 'kill -KILL $$' 'exit 127' 'exit 124' 'exit 125'; do
  out="$(B bisect -- sh -c "test -f bad && $k; exit 0" 2>&1)"; rc=$?
  [ "$rc" = 2 ] && grep -q "^batch: the check gave no verdict at [0-9a-f]*: exit 1[23][0-9] (timed out, cannot test, not run or killed) -- rerun the bisect$" <<<"$out" \
    && ! grep -q "first red" <<<"$out" && ! leftover && ok "a check that is $k gives no verdict: FAILED, no culprit" || bad "$k rc=$rc" "$out"
done
out="$(B bisect -- sh -c 'test -f bad && { echo x >> f1; exit 1; }; exit 0' 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -q "left $WT dirty at" <<<"$out" && ! grep -q "first red" <<<"$out" && ok "dirt left by a probe is seen right after it (HEAD, the last probe of the ends)" || bad "dirty last rc=$rc" "$out"

# @S-batch-008 -- one bisect per repository; the caller's GIT_DIR is dropped
mkdir .git/ant-batch-bisect.lock && echo 4242 > .git/ant-batch-bisect.lock/pid
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -q "^batch: .*ant-batch-bisect.lock is held (pid 4242, not running here) -- if no bisect runs, remove it: rm -f " <<<"$out" && ! leftover && [ -d .git/ant-batch-bisect.lock ] \
  && ok "a lock whose pid is gone is named, with the commands that remove it, and left" || bad "stale lock rc=$rc" "$out"
sleep 30 & sp=$!; echo "$sp" > .git/ant-batch-bisect.lock/pid
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
kill "$sp" 2> /dev/null; wait "$sp" 2> /dev/null
[ "$rc" = 2 ] && grep -q "^batch: another bisect holds .*ant-batch-bisect.lock (pid $sp, running) -- wait for it$" <<<"$out" && ! leftover && [ -d .git/ant-batch-bisect.lock ] \
  && ok "a second bisect is refused at once while the first runs, the lock left" || bad "lock rc=$rc" "$out"
rm -rf .git/ant-batch-bisect.lock
out="$(B bisect -- sh -c 'echo 99999 > "$(git rev-parse --git-common-dir)/ant-batch-bisect.lock/pid"; ! test -f bad' 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ "$(cat .git/ant-batch-bisect.lock/pid 2>/dev/null)" = 99999 ] && ok "a lock whose pid file no longer holds this run's pid is not removed by it" || bad "foreign lock rc=$rc" "$out"
rm -rf .git/ant-batch-bisect.lock
echo staged > staged; git add staged; h0="$(git rev-parse HEAD)"; i0="$(git ls-files -s | git hash-object --stdin)"
out="$(GIT_DIR="$R/.git" GIT_WORK_TREE="$R" B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 0 ] && grep -q "first red commit $c3" <<<"$out" && [ "$(git rev-parse HEAD)" = "$h0" ] && [ "$(git symbolic-ref -q HEAD)" = refs/heads/main ] \
  && [ "$(git ls-files -s | git hash-object --stdin)" = "$i0" ] && [ ! -e .git/ant-batch-bisect.lock ] \
  && ok "an exported GIT_DIR / GIT_WORK_TREE never moves the main checkout's HEAD or index" || bad "GIT_DIR rc=$rc" "$out"
git rm -q --cached staged; rm -f staged

# @S-batch-006 @N-batch-001 -- an existing worktree is used, kept and put back; dirty or foreign refused
git worktree add -q -b scratch "$WT" HEAD
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 0 ] && grep -q "first red commit $c3" <<<"$out" && [ -d "$WT" ] && [ -z "$(git -C "$WT" status --porcelain)" ] \
  && [ "$(git -C "$WT" symbolic-ref -q --short HEAD)" = scratch ] \
  && ok "an existing clean worktree is used, kept, and put back on its branch" || bad "existing wt rc=$rc" "$out"
echo dirt > "$WT/dirt"
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -qx "batch: $WT has uncommitted work" <<<"$out" && [ -e "$WT/dirt" ] && ok "a dirty existing worktree is refused, left as it is" || bad "dirty wt rc=$rc" "$out"
git worktree remove --force "$WT"; git branch -q -D scratch
git worktree add -q --detach "$T/other" HEAD && cp -a "$T/other" "$WT"
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -qx "batch: $WT is not a worktree of this repository" <<<"$out" && ok "a copy of another worktree (git does not list it) is refused" || bad "copied wt rc=$rc" "$out"
rm -rf "$WT"; ln -s "$T/other" "$WT"
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -qx "batch: $WT is not a worktree of this repository" <<<"$out" && [ -L "$WT" ] && ok "a link to a listed worktree is refused, kept" || bad "linked wt rc=$rc" "$out"
rm -f "$WT"; git worktree remove --force "$T/other"
mkdir -p "$WT" && git -C "$WT" init -q && echo keep > "$WT/keep"
out="$(B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -qx "batch: $WT is not a worktree of this repository" <<<"$out" && [ -e "$WT/keep" ] && ok "a directory that is not this repository's worktree is refused, kept" || bad "foreign wt rc=$rc" "$out"
rm -rf "$WT"

# @N-batch-002 -- a key that reads like a command is never run
printf 'batch_noverdict=$(touch %s/ran2)\nbatch_layer=ci\n' "$T" > .ant/config
B changes > /dev/null 2>&1; B bisect -- "${CHECK[@]}" > /dev/null 2>&1
[ ! -e "$T/ran2" ] && ok "no .ant/config value is run as a command" || bad "config value ran" "$(ls "$T")"
: > .ant/config

# @S-batch-007 -- refusals
for kv in 'batch_layer=Bad!' 'batch_trailers=Change,,x' 'batch_noverdict=a[' ; do
  printf '%s\n' "$kv" > .ant/config
  out="$(B changes 2>&1)"; rc=$?
  [ "$rc" = 2 ] && grep -qF "${kv%%=*}" <<<"$out" && grep -qF "${kv#*=}" <<<"$out" && ok "refused: $kv" || bad "refused $kv rc=$rc" "$out"
done
: > .ant/config
for l in 0 abc 10001; do
  out="$(BATCH_LIMIT=$l B changes 2>&1)"; rc=$?
  [ "$rc" = 2 ] && grep -q "BATCH_LIMIT=$l" <<<"$out" && ok "refused: BATCH_LIMIT=$l" || bad "BATCH_LIMIT=$l rc=$rc" "$out"
done
out="$(BATCH_LIMIT=2 B changes 2>&1)"
[ "$(tail -1 <<<"$out")" = "ant batch: 2 commit(s), no green base" ] && ok "BATCH_LIMIT bounds the search" || bad "BATCH_LIMIT=2" "$out"
B bisect > /dev/null 2>&1; r1=$?; B bisect -- > /dev/null 2>&1; r2=$?; B nope > /dev/null 2>&1; r3=$?; B > /dev/null 2>&1; r4=$?; B changes x > /dev/null 2>&1; r5=$?
[ "$r1$r2$r3$r4$r5" = 22222 ] && ok "usage: bisect without a check, changes with an argument, unknown subcommand, none" || bad "usage" "$r1$r2$r3$r4$r5"

# @S-batch-009 -- interrupts and failed setup leave nothing
out="$(TMPDIR="$T/none" B bisect -- "${CHECK[@]}" 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -q "no temporary file" <<<"$out" && ! leftover && [ ! -e .git/ant-batch-bisect.lock ] && ok "no temporary file: FAILED, nothing made" || bad "mktemp rc=$rc" "$out"
"$ANT" batch bisect -- sh -c 'test -f bad || exit 0; touch "$0"; sleep 3' "$T/started" > "$T/sig.out" 2>&1 &
bp=$!
for _ in $(seq 1 100); do [ -e "$T/started" ] && break; sleep 0.1; done
kill -TERM "$bp"; wait "$bp"; rc=$?
out="$(cat "$T/sig.out")"
[ "$rc" = 130 ] && grep -qx "batch: interrupted" <<<"$out" && [ "$(tail -1 <<<"$out")" = "ant batch bisect: FAILED" ] && ! leftover && [ ! -e .git/ant-batch-bisect.lock ] \
  && ok "TERM: worktree, log and lock removed, FAILED, exit 130" || bad "TERM rc=$rc" "$out"
printf 'batch_layer=ci\n' > .ant/config
: > "$GIT_CONFIG_GLOBAL"
out="$(B changes 2>&1)"; rc=$?
[ "$rc" = 2 ] && grep -q "^ant batch: this repository is not trusted -- its .ant/config is not read; trust it with: git config --global --add ant.trustedRepo" <<<"$out" \
  && ok "an untrusted repository is refused, with the command that trusts it" || bad "untrusted rc=$rc" "$out"
out="$(B bisect -- touch "$T/ran" 2>&1)"; rc=$?
[ "$rc" = 2 ] && [ ! -e "$T/ran" ] && ok "  ... and bisect runs no check there" || bad "untrusted bisect rc=$rc" "$out"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
