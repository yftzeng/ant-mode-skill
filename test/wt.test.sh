#!/usr/bin/env bash
# ant wt new|check|test|land|rm (feature: wt), in a scratch repository with a
# fake scripts/commit.sh and hook script. No network.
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
unset DETACH_DIR LOGGED_DIR GIT_COMMITTER_DATE FAKE_COMMIT_FAIL FAKE_HOOK_FAIL
export TMPDIR="$T/tmp"; mkdir -p "$TMPDIR"
export HOOK_LOG="$T/hooks.log" COMMIT_LOG="$T/commit.log"
R="$T/repo"; mkdir -p "$R/.ant" "$R/scripts"
W() { printf '%s\n' "$T/repo-wt-$1"; }
cd "$R" || exit 2
cat > scripts/commit.sh <<'EOF'
#!/usr/bin/env bash
# The fake commit.sh: logs its words, fails on FAKE_COMMIT_FAIL, else commits -F <msg> -- <paths>.
printf '%s\n' "$*" >> "$COMMIT_LOG"
[ -z "${FAKE_COMMIT_FAIL:-}" ] || exit 1
msg=""
while [ $# -gt 0 ]; do case "$1" in -F) msg="$2"; shift 2 ;; --) shift; break ;; *) shift ;; esac; done
git add -A -- "$@" && git commit -q -F "$msg" -- "$@"
EOF
cat > scripts/hook.sh <<'EOF'
#!/usr/bin/env bash
# The fake key command: one line per call, its directory and words; FAKE_HOOK_FAIL=<word> exits 4 on that word.
printf '%s|%s\n' "$PWD" "$*" >> "$HOOK_LOG"
[ "${FAKE_HOOK_FAIL:-}" != "${1:-}" ] || exit 4
[ "${1:-}" != test ] || exit 3
EOF
chmod +x scripts/commit.sh scripts/hook.sh
git init -q -b main . && printf '.ant/work/\n' > .gitignore && : > .ant/config && echo base > f && git add -A && git commit -qm base
run() { out="$("$ANT" wt "$@" 2>&1)"; rc=$?; last="$(tail -1 <<<"$out")"; }
conf() { printf '%s\n' "$@" > .ant/config; git commit -qam "config" --allow-empty; }

# @S-wt-001 -- names that would reach git as something else are refused
for n in "" Bad a_b -x main "a/b" "a b" "$(printf 'a%.0s' $(seq 41))"; do
  run new "$n"
  [ "$rc" = 2 ] && [ ! -e "$(W "$n")" ] && ok "new refuses the name '${n:0:12}'" || bad "new name '$n' rc=$rc" "$out"
done
[ "$(git worktree list | wc -l | tr -d ' ')" = 1 ] && ok "a refused name makes no worktree" || bad "refused name made a worktree" "$(git worktree list)"

# @S-wt-001
run new feat-1
D="$(W feat-1)"
[ "$rc" = 0 ] && [ "$(git -C "$D" rev-parse --abbrev-ref HEAD)" = feat-1 ] && [ "$(git -C "$D" rev-parse HEAD)" = "$(git rev-parse main)" ] \
  && grep -qxF "wt: $D on branch feat-1 (from main $(git rev-parse --short main))" <<<"$out" && [ "$last" = "ant wt new: OK" ] \
  && ok "new makes <parent>/<repo>-wt-<name> on branch <name> at main's HEAD" || bad "new rc=$rc" "$out"
run new feat-1
[ "$rc" = 1 ] && ok "new refuses a worktree that already exists" || bad "new twice rc=$rc" "$out"
git branch taken
run new taken
[ "$rc" = 1 ] && [ ! -e "$(W taken)" ] && ok "new refuses a branch that already exists, nothing made" || bad "new taken rc=$rc" "$out"
git branch -q -D taken
run test feat-1
[ "$rc" = 2 ] && grep -q "wt_test_cmd" <<<"$out" && ok "test without wt_test_cmd= exits 2, naming it" || bad "test no key rc=$rc" "$out"

# @S-wt-002 @N-wt-001 -- keys in a repository the user has not trusted are never run
conf "wt_setup_cmd=scripts/hook.sh setup" "wt_test_cmd=scripts/hook.sh test" "wt_teardown_cmd=scripts/hook.sh teardown"
git -C "$D" merge -q --ff-only main
: > "$HOOK_LOG"
run new keyed
[ "$rc" = 2 ] && [ ! -e "$(W keyed)" ] && ! git show-ref -q refs/heads/keyed && grep -q "wt_setup_cmd" <<<"$out" && grep -q "git config --global --add ant.trustedRepo" <<<"$out" \
  && ok "untrusted: new with wt_setup_cmd= set refuses before making anything, naming the key and the trust command" || bad "untrusted new rc=$rc" "$out"
run test feat-1 -- -k x
[ "$rc" = 2 ] && ok "untrusted: test refuses" || bad "untrusted test rc=$rc" "$out"
run rm feat-1
[ "$rc" = 2 ] && [ -d "$D" ] && grep -q "wt_teardown_cmd" <<<"$out" && ok "untrusted: rm with wt_teardown_cmd= set refuses, the worktree kept" || bad "untrusted rm rc=$rc" "$out"
[ ! -s "$HOOK_LOG" ] && ok "untrusted: no key command ran" || bad "a key ran untrusted" "$(cat "$HOOK_LOG")"

# @S-wt-002 -- trusted: each key runs once, from the main checkout, name and path appended, no shell
git config --global --add ant.trustedRepo "$R"
conf "wt_setup_cmd=scripts/hook.sh setup" 'wt_test_cmd=scripts/hook.sh test $(touch PWNED);x' "wt_teardown_cmd=scripts/hook.sh teardown"
run new k1
K1="$(W k1)"
[ "$rc" = 0 ] && [ -d "$K1" ] && grep -qxF "$R|setup k1 $K1" "$HOOK_LOG" && ok "trusted: new runs wt_setup_cmd <name> <path> from the main checkout" || bad "setup rc=$rc" "$out $(cat "$HOOK_LOG")"
run test k1 -- -k "a b"
[ "$rc" = 3 ] && grep -qxF "$R|test \$(touch PWNED);x k1 $K1 -k a b" "$HOOK_LOG" && [ ! -e PWNED ] && [ ! -e "$K1/PWNED" ] \
  && ok "trusted: test runs wt_test_cmd with the words after --, no shell, its exit status kept" || bad "test rc=$rc" "$out $(cat "$HOOK_LOG")"
run rm k1
[ "$rc" = 0 ] && [ ! -e "$K1" ] && ! git show-ref -q refs/heads/k1 && grep -qxF "$R|teardown k1 $K1" "$HOOK_LOG" && [ "$last" = "ant wt rm: OK" ] \
  && ok "trusted: rm removes the worktree and branch, then runs wt_teardown_cmd" || bad "rm k1 rc=$rc" "$out"
FAKE_HOOK_FAIL=setup run new k2
[ "$rc" = 1 ] && [ -d "$(W k2)" ] && grep -qF "wt: wt_setup_cmd exited 4; the worktree is kept" <<<"$out" && ok "a failing setup exits 1 and keeps the worktree" || bad "setup fail rc=$rc" "$out"
FAKE_HOOK_FAIL=teardown run rm k2
[ "$rc" = 1 ] && [ ! -e "$(W k2)" ] && grep -qF "wt: wt_teardown_cmd exited 4" <<<"$out" && ok "a failing teardown exits 1 after the worktree is gone" || bad "teardown fail rc=$rc" "$out"
conf ""
git -C "$D" merge -q --ff-only main

# @S-wt-003 -- check
GIT_COMMITTER_DATE="@$(( $(date +%s) - 90000 )) +0000" "$ANT" wt new old1 > /dev/null 2>&1
"$ANT" wt new behind > /dev/null 2>&1
echo moved > m && git add m && git commit -qm "main moves"
git -C "$D" merge -q --ff-only main; git -C "$(W old1)" merge -q --ff-only main
"$ANT" wt new dirty > /dev/null 2>&1; echo x > "$(W dirty)/untracked"
"$ANT" wt new work > /dev/null 2>&1; ( cd "$(W work)" && echo w > w && git add w && git commit -qm wip1 && echo w2 > w && git commit -qam wip2 )
"$ANT" wt new done > /dev/null 2>&1; ( cd "$(W done)" && echo d > d && git add d && git commit -qm d )
echo d > d && git add d && git commit -qm "d in main"
git -C "$D" merge -q --ff-only main; git -C "$(W old1)" merge -q --ff-only main
run check
[ "$rc" = 0 ] && grep -q "^wt: $(W old1) \[old1\]: 2[45] h old$" <<<"$out" \
  && grep -qxF "wt: $(W dirty) [dirty]: 1 uncommitted file(s); main moved since its base -- rebase before land" <<<"$out" \
  && grep -qxF "wt: $(W behind) [behind]: main moved since its base -- rebase before land" <<<"$out" \
  && grep -qF "wt: $(W work) [work]: main moved since its base -- rebase before land; 2 commit(s) not in main" <<<"$out" \
  && grep -qF "wt: $(W done) [done]: main moved since its base -- rebase before land; landed, ready for rm" <<<"$out" \
  && ! grep -qF "$D " <<<"$out" && [ "$last" = "ant wt check: 5 of 6 worktree(s) need attention (warn-only)" ] \
  && ok "check names each worktree that needs attention with its reasons, warn-only" || bad "check rc=$rc" "$out"

# @S-wt-005 -- land refusals leave main as it was
echo "feat: one" > "$T/msg"
pre="$(git rev-parse HEAD)"
same() { [ "$(git rev-parse HEAD)" = "$pre" ] && [ -z "$(git status --porcelain)" ] && ! "$ANT" claim show main-busy > /dev/null 2>&1; }
run land behind -F "$T/msg"
[ "$rc" = 1 ] && grep -qF "wt: main moved since behind's base" <<<"$out" && grep -qF "rebase first: git -C $(W behind) rebase main" <<<"$out" && [ "$last" = "ant wt land: FAILED" ] && same \
  && ok "land refuses a branch whose base main moved past, main untouched" || bad "land behind rc=$rc" "$out"
git -C "$(W dirty)" merge -q --ff-only main
run land dirty -F "$T/msg"
[ "$rc" = 1 ] && grep -qF "has uncommitted work -- commit it on the branch first" <<<"$out" && grep -q "untracked" <<<"$out" && same \
  && ok "land refuses a worktree with uncommitted work, listing it" || bad "land dirty rc=$rc" "$out"
run land feat-1 -F "$T/msg"
[ "$rc" = 1 ] && grep -qF "wt: feat-1 has nothing to land" <<<"$out" && same && ok "land refuses a branch with nothing to land" || bad "land nothing rc=$rc" "$out"
( cd "$D" && echo a > a && git add a && git commit -qm wip1 && echo b > b && git rm -q f && git add b && git commit -qm wip2 )
mkdir -p "$D/.ant/work/feat-1" && echo approved > "$D/.ant/work/feat-1/approval"
echo stray > stray
run land feat-1 -F "$T/msg"
[ "$rc" = 1 ] && grep -qF "the main checkout has uncommitted work" <<<"$out" && [ "$(git rev-parse HEAD)" = "$pre" ] && ok "land refuses a dirty main checkout" || bad "land dirty main rc=$rc" "$out"
rm stray
"$ANT" claim take main-busy --owner "someone else" > /dev/null 2>&1
run land feat-1 -F "$T/msg"
[ "$rc" = 1 ] && grep -qF "wt: the mainline is claimed" <<<"$out" && [ "$(git rev-parse HEAD)" = "$pre" ] && [ -z "$(git status --porcelain)" ] \
  && "$ANT" claim show main-busy 2>&1 | grep -q "someone else" && ok "land refuses while another holds the claim, and leaves that claim" || bad "land claimed rc=$rc" "$out"
"$ANT" claim release main-busy --owner "someone else" > /dev/null 2>&1

# @S-wt-004 @N-wt-003 -- a failing commit.sh puts main back
: > "$COMMIT_LOG"
FAKE_COMMIT_FAIL=1 run land feat-1 -F "$T/msg"
[ "$rc" = 1 ] && [ "$last" = "ant wt land: FAILED" ] && same && [ ! -e "$R/.ant/work/feat-1" ] && [ -s "$COMMIT_LOG" ] \
  && ok "land: commit.sh's failure puts main's files back and releases the claim" || bad "land commit fail rc=$rc" "$out $(git status --porcelain)"

# @S-wt-004 -- land: one commit through commit.sh --change with the Worktree trailer
: > "$COMMIT_LOG"
run land feat-1 -F "$T/msg"
[ "$rc" = 0 ] && [ "$(git rev-parse HEAD~1)" = "$pre" ] && [ "$(git log -1 --format=%s)" = "feat: one" ] && [ "$(cat a)" = a ] && [ "$(cat b)" = b ] && [ ! -e f ] \
  && grep -qxF -- "--change feat-1 -F $T/msg --trailer Worktree: feat-1 -- a b f" "$COMMIT_LOG" && [ "$(cat .ant/work/feat-1/approval)" = approved ] \
  && [ "$last" = "ant wt land: OK $(git rev-parse --short HEAD)" ] && ! "$ANT" claim show main-busy > /dev/null 2>&1 \
  && ok "land squashes the WIP commits into one commit through commit.sh --change, records copied, claim released" || bad "land rc=$rc" "$out $(cat "$COMMIT_LOG")"

# @S-wt-006 @N-wt-002 -- rm
run rm dirty
[ "$rc" = 1 ] && [ -d "$(W dirty)" ] && grep -qF "wt: $(W dirty) is dirty -- nothing removed:" <<<"$out" && grep -q untracked <<<"$out" \
  && ok "rm refuses a dirty worktree, listing the files" || bad "rm dirty rc=$rc" "$out"
run rm work
[ "$rc" = 1 ] && [ -d "$(W work)" ] && grep -qF "wt: work holds work not in main -- nothing removed:" <<<"$out" && grep -q wip2 <<<"$out" \
  && ok "rm refuses a worktree whose commits main does not have, listing them" || bad "rm work rc=$rc" "$out"
run rm feat-1
[ "$rc" = 0 ] && [ ! -e "$D" ] && ! git show-ref -q refs/heads/feat-1 && grep -qxF "wt: removed $D and branch feat-1" <<<"$out" \
  && ok "rm removes a landed worktree (squashed: its content is in main) and its branch" || bad "rm landed rc=$rc" "$out"
run rm done
[ "$rc" = 0 ] && [ ! -e "$(W done)" ] && ok "rm removes a worktree whose content main has, behind or not" || bad "rm done rc=$rc" "$out"
run rm work --force
[ "$rc" = 0 ] && [ ! -e "$(W work)" ] && ! git show-ref -q refs/heads/work && grep -q "discard" <<<"$out" && ok "rm --force removes work not in main and says so" || bad "rm force rc=$rc" "$out"
run rm main --force
[ "$rc" = 2 ] && [ -d "$R/.git" ] && git show-ref -q refs/heads/main && ok "rm refuses main" || bad "rm main rc=$rc" "$out"
mkdir -p "$(W stranger)"; git init -q "$(W stranger)"
run rm stranger --force
[ "$rc" = 2 ] && [ -d "$(W stranger)/.git" ] && ok "rm refuses a directory git does not list as this repository's worktree" || bad "rm stranger rc=$rc" "$out"
run rm nosuch
[ "$rc" = 2 ] && ok "rm refuses a name with no worktree" || bad "rm nosuch rc=$rc" "$out"

echo
echo "wt: $pass passed, $fail failed"
[ "$fail" = 0 ]
