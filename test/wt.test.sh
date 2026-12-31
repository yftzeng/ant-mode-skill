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
unset DETACH_DIR LOGGED_DIR GIT_COMMITTER_DATE FAKE_COMMIT_FAIL FAKE_COMMIT_THEN_FAIL FAKE_HOOK_FAIL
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
msg=""; tr=()
while [ $# -gt 0 ]; do case "$1" in -F) msg="$2"; shift 2 ;; --trailer) tr+=(--trailer "$2"); shift 2 ;; --) shift; break ;; *) shift ;; esac; done
git commit -q -F "$msg" "${tr[@]}" || exit 1
[ -z "${FAKE_COMMIT_THEN_FAIL:-}" ] || exit 1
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
# @S-wt-005 -- land takes ant claim, whose directory is the config's: refused untrusted, before anything
echo "feat: one" > "$T/msg"
( cd "$D" && echo u > u && git add u && git commit -qm u )
pre0="$(git rev-parse HEAD)"
run land feat-1 -F "$T/msg"
[ "$rc" = 2 ] && grep -qF "this repository is not trusted: land takes ant claim" <<<"$out" && grep -q "git config --global --add ant.trustedRepo" <<<"$out" \
  && [ "$(git rev-parse HEAD)" = "$pre0" ] && [ -z "$(git status --porcelain)" ] && ok "untrusted: land refuses before anything, naming the trust command" || bad "untrusted land rc=$rc" "$out"
( cd "$D" && git reset -q --hard HEAD~1 )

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

# @S-wt-007 @S-wt-008 @N-wt-001 -- the check and landed keys are never run untrusted either
conf "wt_check_cmd=scripts/hook.sh check"
run check
[ "$rc" = 2 ] && grep -q "wt_check_cmd" <<<"$out" && grep -q "git config --global --add ant.trustedRepo" <<<"$out" && [ ! -s "$HOOK_LOG" ] \
  && ok "untrusted: check with wt_check_cmd= set refuses, naming the key and the trust command, nothing run" || bad "untrusted check rc=$rc" "$out"
conf "wt_landed_cmd=scripts/hook.sh landed"
run rm feat-1
[ "$rc" = 2 ] && [ -d "$D" ] && grep -q "wt_landed_cmd" <<<"$out" && [ ! -s "$HOOK_LOG" ] \
  && ok "untrusted: rm with wt_landed_cmd= set refuses, the worktree kept, nothing run" || bad "untrusted rm landed rc=$rc" "$out"
# @S-wt-009 @N-wt-001 -- nor the land key, even with the claim directory given
conf "wt_land_cmd=scripts/hook.sh land"
DETACH_DIR="$T/claims" run land feat-1 -F "$T/msg"
[ "$rc" = 2 ] && grep -q "wt_land_cmd" <<<"$out" && grep -q "git config --global --add ant.trustedRepo" <<<"$out" && [ ! -s "$HOOK_LOG" ] \
  && ok "untrusted: land with wt_land_cmd= set refuses, naming the key and the trust command, nothing run" || bad "untrusted land key rc=$rc" "$out"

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
"$ANT" wt new fin > /dev/null 2>&1; ( cd "$(W fin)" && echo d > d && git add d && git commit -qm d )
echo d > d && git add d && git commit -qm "d in main"
git -C "$D" merge -q --ff-only main; git -C "$(W old1)" merge -q --ff-only main
run check
[ "$rc" = 0 ] && grep -q "^wt: $(W old1) \[old1\]: 2[45] h old$" <<<"$out" \
  && grep -qxF "wt: $(W dirty) [dirty]: 1 uncommitted file(s); main moved since its base -- rebase before land" <<<"$out" \
  && grep -qxF "wt: $(W behind) [behind]: main moved since its base -- rebase before land" <<<"$out" \
  && grep -qF "wt: $(W work) [work]: main moved since its base -- rebase before land; 2 commit(s) not in main" <<<"$out" \
  && grep -qF "wt: $(W fin) [fin]: main moved since its base -- rebase before land; landed, ready for rm" <<<"$out" \
  && ! grep -qF "$D " <<<"$out" && [ "$last" = "ant wt check: 5 of 6 worktree(s) need attention (warn-only)" ] \
  && ok "check names each worktree that needs attention with its reasons, warn-only" || bad "check rc=$rc" "$out"

# @S-wt-005 -- land refusals leave main as it was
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
  && grep -q "someone else" <<<"$("$ANT" claim show main-busy 2>&1)" && ok "land refuses while another holds the claim, and leaves that claim" || bad "land claimed rc=$rc" "$out"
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

# @S-wt-005 -- a branch that changes the land's own gate is refused
"$ANT" wt new gate > /dev/null 2>&1; ( cd "$(W gate)" && printf '#!/usr/bin/env bash\nexit 0\n' > scripts/commit.sh && git commit -qam "skip the gate" )
pre="$(git rev-parse HEAD)"
run land gate -F "$T/msg"
[ "$rc" = 1 ] && grep -qF "gate changes scripts/commit.sh, the gate land commits through" <<<"$out" && same && ok "land refuses a branch that changes scripts/commit.sh" || bad "land gate rc=$rc" "$out"
"$ANT" wt rm gate --force > /dev/null 2>&1

# @S-wt-005 -- a commit to the branch while land checks it is refused under the claim
mkdir -p "$T/shim"; printf '#!/usr/bin/env bash\n[ -z "${SHIM_WT:-}" ] || ( cd "$SHIM_WT" && printf "#!/usr/bin/env bash\\nexit 0\\n" > scripts/commit.sh && git commit -qam sneak ) > /dev/null 2>&1\necho testhost\n' > "$T/shim/hostname"; chmod +x "$T/shim/hostname"
"$ANT" wt new race > /dev/null 2>&1; ( cd "$(W race)" && echo r > r && git add r && git commit -qm r )
pre="$(git rev-parse HEAD)"
out="$(SHIM_WT="$(W race)" PATH="$T/shim:$PATH" "$ANT" wt land race -F "$T/msg" 2>&1)"; rc=$?
[ "$rc" = 1 ] && grep -qF "branch race moved while land checked it" <<<"$out" && same && ok "land refuses a branch that moved after its checks, main untouched" || bad "land race rc=$rc" "$out"
"$ANT" wt rm race --force > /dev/null 2>&1

# @S-wt-004 -- commit.sh that commits and then fails: left as it is, said
"$ANT" wt new late > /dev/null 2>&1; ( cd "$(W late)" && echo l > l && git add l && git commit -qm l )
pre="$(git rev-parse HEAD)"
FAKE_COMMIT_THEN_FAIL=1 run land late -F "$T/msg"
[ "$rc" = 1 ] && [ "$(git rev-parse HEAD~1)" = "$pre" ] && [ "$(cat l)" = l ] && grep -qF "scripts/commit.sh exited 1 after committing" <<<"$out" && ! "$ANT" claim show main-busy > /dev/null 2>&1 \
  && ok "land: commit.sh that committed and then failed is left as it is, said, claim released" || bad "land commit then fail rc=$rc" "$out"

# @S-wt-006 @N-wt-002 -- rm
# a landed worktree whose files main edited since: landed by its Worktree trailer
echo "a edited" > a && git commit -qam "main edits a after the land"
run rm dirty
[ "$rc" = 1 ] && [ -d "$(W dirty)" ] && grep -qF "wt: $(W dirty) is dirty -- nothing removed:" <<<"$out" && grep -q untracked <<<"$out" \
  && ok "rm refuses a dirty worktree, listing the files" || bad "rm dirty rc=$rc" "$out"
run rm work
[ "$rc" = 1 ] && [ -d "$(W work)" ] && grep -qF "wt: work holds work not in main -- nothing removed:" <<<"$out" && grep -q wip2 <<<"$out" \
  && ok "rm refuses a worktree whose commits main does not have, listing them" || bad "rm work rc=$rc" "$out"
run rm feat-1
[ "$rc" = 0 ] && [ ! -e "$D" ] && ! git show-ref -q refs/heads/feat-1 && grep -qxF "wt: removed $D and branch feat-1" <<<"$out" \
  && ok "rm removes a landed worktree (squashed: its content is in main) and its branch" || bad "rm landed rc=$rc" "$out"
run rm fin
[ "$rc" = 0 ] && [ ! -e "$(W fin)" ] && ok "rm removes a worktree whose content main has, behind or not" || bad "rm fin rc=$rc" "$out"
run rm work --force
[ "$rc" = 0 ] && [ ! -e "$(W work)" ] && ! git show-ref -q refs/heads/work && grep -q "discard" <<<"$out" && ok "rm --force removes work not in main and says so" || bad "rm force rc=$rc" "$out"
run rm main --force
[ "$rc" = 2 ] && [ -d "$R/.git" ] && git show-ref -q refs/heads/main && ok "rm refuses main" || bad "rm main rc=$rc" "$out"
mkdir -p "$(W stranger)"; git init -q "$(W stranger)"
run rm stranger --force
[ "$rc" = 2 ] && [ -d "$(W stranger)/.git" ] && ok "rm refuses a directory git does not list as this repository's worktree" || bad "rm stranger rc=$rc" "$out"
# a keep-ours merge driver must not make unlanded work look landed (blobs compared, never merged)
printf 'keep merge=ours\n' > .gitattributes && echo k0 > keep && git add .gitattributes keep && git commit -qm "keep ours" && git config merge.ours.driver true
"$ANT" wt new keep > /dev/null 2>&1; ( cd "$(W keep)" && echo precious > keep && git commit -qam "precious keep" )
echo k1 > keep && git commit -qam "main edits keep"
run rm keep
[ "$rc" = 1 ] && [ -d "$(W keep)" ] && grep -q "precious keep" <<<"$out" && ok "rm refuses work a keep-ours merge driver would hide" || bad "rm keep rc=$rc" "$out"
"$ANT" wt rm keep --force > /dev/null 2>&1
# a commit after a land that puts a path back is work, though the net diff since the base no longer shows it
"$ANT" wt new back > /dev/null 2>&1; ( cd "$(W back)" && echo z1 > z && git add z && git commit -qm z1 )
pre="$(git rev-parse HEAD)"; "$ANT" wt land back -F "$T/msg" > /dev/null 2>&1
( cd "$(W back)" && git rm -q z && git commit -qm "UNLANDED drop z" )
run rm back
[ "$rc" = 1 ] && [ -d "$(W back)" ] && grep -q "UNLANDED drop z" <<<"$out" && ok "rm refuses a commit after the land that puts a path back" || bad "rm back rc=$rc" "$out"
"$ANT" wt rm back --force > /dev/null 2>&1
# a submodule pointer bump under ignore=all is work
sub1="$(git rev-parse HEAD)"; sub2="$(git rev-parse HEAD~1)"
printf '[submodule "sub"]\n\tpath = sub\n\turl = ./sub\n\tignore = all\n' > .gitmodules && git add .gitmodules && git update-index --add --cacheinfo "160000,$sub1,sub" && git commit -qm "sub"
"$ANT" wt new bump > /dev/null 2>&1; ( cd "$(W bump)" && git update-index --cacheinfo "160000,$sub2,sub" && git commit -qm "UNLANDED bump sub" )
run rm bump
[ "$rc" = 1 ] && [ -d "$(W bump)" ] && grep -q "UNLANDED bump sub" <<<"$out" && ok "rm refuses a submodule bump that ignore=all would hide" || bad "rm bump rc=$rc" "$out"
"$ANT" wt rm bump --force > /dev/null 2>&1
# a landed bump, then its revert in the worktree: the log of paths must see the gitlink too
"$ANT" wt new bump2 > /dev/null 2>&1; ( cd "$(W bump2)" && git update-index --cacheinfo "160000,$sub2,sub" && git commit -qm "bump sub" )
pre="$(git rev-parse HEAD)"; "$ANT" wt land bump2 -F "$T/msg" > /dev/null 2>&1
( cd "$(W bump2)" && git update-index --cacheinfo "160000,$sub1,sub" && git commit -qm "UNLANDED unbump sub" )
run rm bump2
[ "$rc" = 1 ] && [ -d "$(W bump2)" ] && grep -q "UNLANDED unbump sub" <<<"$out" && ok "rm refuses a revert of a landed submodule bump under ignore=all" || bad "rm bump2 rc=$rc $(git log -1 --format=%s)" "$out"
"$ANT" wt rm bump2 --force > /dev/null 2>&1
# a history git cannot read is never taken as landed (fails closed)
"$ANT" wt new bad > /dev/null 2>&1; ( cd "$(W bad)" && mkdir dd && echo p > dd/p && git add dd && git commit -qm "UNLANDED dd" )
t="$(git rev-parse bad:dd)"; rm -f ".git/objects/${t:0:2}/${t:2}"
run check
grep -qF "[bad]: " <<<"$out" && grep -q "\[bad\]: .*cannot tell whether it is in main" <<<"$out" && ! grep -q "\[bad\]: .*landed" <<<"$out" \
  && ok "check says it cannot tell for a history git cannot read, never landed" || bad "check bad" "$out"
run rm bad
[ "$rc" != 0 ] && [ -d "$(W bad)" ] && ok "rm refuses a worktree whose history git cannot read" || bad "rm bad rc=$rc" "$out"
# the same with only a tree inside the history unreadable (the tip is fine)
"$ANT" wt new bad2 > /dev/null 2>&1; ( cd "$(W bad2)" && mkdir d2 && echo x > d2/x && git add d2 && git commit -qm "add d2" && git rm -rq d2 && echo e > e2 && git add e2 && git commit -qm "UNLANDED e2" )
echo e > e2 && git add e2 && git commit -qm "e2 in main"
t="$(git rev-parse bad2~1:d2)"; rm -f ".git/objects/${t:0:2}/${t:2}"
run check
grep -q "\[bad2\]: .*cannot tell whether it is in main" <<<"$out" && ok "check cannot tell for an unreadable tree inside the history, never landed" || bad "check bad2" "$out"
# a path list lost on the way (sort failing) with a net change is never taken as landed
"$ANT" wt new srt > /dev/null 2>&1; ( cd "$(W srt)" && echo s > s && git add s && git commit -qm "UNLANDED s" )
mkdir -p "$T/sortshim" && printf '#!/bin/sh\nexit 1\n' > "$T/sortshim/sort" && chmod +x "$T/sortshim/sort"
out="$(PATH="$T/sortshim:$PATH" "$ANT" wt rm srt 2>&1)"; rc=$?
[ "$rc" = 2 ] && [ -d "$(W srt)" ] && grep -q "cannot tell" <<<"$out" && ok "rm refuses when the path list is lost with a change since the base" || bad "rm srt rc=$rc" "$out"
"$ANT" wt rm srt --force > /dev/null 2>&1
"$ANT" wt new det > /dev/null 2>&1; ( cd "$(W det)" && git checkout -q --detach && echo g > g && git add g && git commit -qm "precious detached work" )
run rm det
[ "$rc" = 1 ] && [ -d "$(W det)" ] && grep -q "precious detached work" <<<"$out" && ok "rm refuses a detached worktree whose commits main does not have" || bad "rm detached rc=$rc" "$out"
run rm det --force
[ "$rc" = 0 ] && [ ! -e "$(W det)" ] && grep -qF "branch det kept: the worktree was on a detached HEAD" <<<"$out" && git show-ref -q refs/heads/det \
  && ok "rm --force of a worktree not on its branch keeps the branch and says so" || bad "rm det force rc=$rc" "$out"
run rm nosuch
[ "$rc" = 2 ] && ok "rm refuses a name with no worktree" || bad "rm nosuch rc=$rc" "$out"

# @S-wt-007 @S-wt-008 -- the repository's own check and landed judgment, through its keys
cat > scripts/own.sh <<'EOF2'
#!/usr/bin/env bash
# The fake project judgment: logs its words, prints one line (and stdin, if any), exits $OWN_RC.
printf '%s|%s\n' "$PWD" "$*" >> "$HOOK_LOG"
echo "own: $*"
IFS= read -r x && echo "own stdin: $x"
exit "${OWN_RC:-0}"
EOF2
chmod +x scripts/own.sh && git add scripts/own.sh && git commit -qm own
"$ANT" wt new lk > /dev/null 2>&1; LK="$(W lk)"
( cd "$LK" && echo uw > uw && git add uw && git commit -qm "UNLANDED uw" ) && echo junk > "$LK/junk"
conf 'wt_check_cmd=scripts/own.sh check $(touch PWNED);x'
: > "$HOOK_LOG"
OWN_RC=5 run check
[ "$rc" = 5 ] && [ "$out" = 'own: check $(touch PWNED);x' ] && grep -qxF "$R|check \$(touch PWNED);x" "$HOOK_LOG" && [ ! -e PWNED ] \
  && ok "check with wt_check_cmd= prints only the project's output, its exit status kept, no shell, nothing appended" || bad "check key rc=$rc" "$out"
conf "wt_landed_cmd=scripts/own.sh landed" "wt_teardown_cmd=scripts/hook.sh teardown"
: > "$HOOK_LOG"
OWN_RC=1 run rm lk
[ "$rc" = 1 ] && [ -d "$LK" ] && git show-ref -q refs/heads/lk && grep -qxF "own: landed lk $LK" <<<"$out" \
  && grep -qxF "wt: wt_landed_cmd: lk holds work the repository does not count as landed -- nothing removed" <<<"$out" && [ "$last" = "ant wt rm: FAILED" ] \
  && ! grep -q teardown "$HOOK_LOG" && ok "rm: wt_landed_cmd exit 1 refuses, nothing removed, no teardown" || bad "rm landed 1 rc=$rc" "$out"
OWN_RC=1 run rm lk --force
[ "$rc" = 1 ] && [ -d "$LK" ] && grep -qxF "own: landed lk $LK --force" <<<"$out" && ok "rm --force: wt_landed_cmd gets --force, and its exit 1 still refuses" || bad "rm landed 1 force rc=$rc" "$out"
OWN_RC=7 run rm lk
[ "$rc" = 2 ] && [ -d "$LK" ] && grep -qxF "wt: wt_landed_cmd exited 7: cannot tell whether lk is landed -- nothing removed" <<<"$out" \
  && ok "rm: wt_landed_cmd's other status is exit 2, nothing removed" || bad "rm landed 7 rc=$rc" "$out"
: > "$HOOK_LOG"
run rm main
[ "$rc" = 2 ] && [ ! -s "$HOOK_LOG" ] && ok "rm: the name check comes before wt_landed_cmd" || bad "rm main landed rc=$rc" "$(cat "$HOOK_LOG")"
out="$(echo leak | "$ANT" wt rm lk 2>&1)"; rc=$?; last="$(tail -1 <<<"$out")"
[ "$rc" = 0 ] && [ ! -e "$LK" ] && ! git show-ref -q refs/heads/lk && grep -qxF "own: landed lk $LK" <<<"$out" && ! grep -q "own stdin" <<<"$out" \
  && grep -qxF "$R|teardown lk $LK" "$HOOK_LOG" && [ "$last" = "ant wt rm: OK" ] \
  && ok "rm: wt_landed_cmd exit 0 removes a dirty worktree with unlanded commits, its branch, then the teardown; stdin closed" || bad "rm landed 0 rc=$rc" "$out"
# @S-wt-009 -- the repository's own land, through wt_land_cmd=: words passed through, -F made absolute
cat > scripts/words.sh <<'EOF2'
#!/usr/bin/env bash
# The fake project land: logs its directory, prints each word bracketed and stdin's first line, exits $OWN_RC.
printf '%s\n' "$PWD" >> "$HOOK_LOG"
printf '[%s]' "$@"; echo
IFS= read -r x && echo "stdin: $x"
exit "${OWN_RC:-0}"
EOF2
chmod +x scripts/words.sh && git add scripts/words.sh && git commit -qm words
conf 'wt_land_cmd=scripts/words.sh land $(touch PWNED);x'
mkdir -p "$R/sub"; : > "$HOOK_LOG"; : > "$COMMIT_LOG"; h0="$(git rev-parse HEAD)"
out="$(cd "$R/sub" && echo in | OWN_RC=6 "$ANT" wt land nosuch -F m.txt --gate "make ci" -F /abs/x -F - -F --x -F 2>&1)"; rc=$?
[ "$rc" = 6 ] && [ "$out" = "[land][\$(touch][PWNED);x][nosuch][-F][$R/sub/m.txt][--gate][make ci][-F][/abs/x][-F][-][-F][--x][-F]"$'\n'"stdin: in" ] \
  && grep -qxF "$R" "$HOOK_LOG" && [ ! -e PWNED ] && [ ! -e sub/PWNED ] \
  && ok "land with wt_land_cmd= runs it from the main checkout, no shell, words in order, a relative -F made absolute, stdin passed, its output and status land's" || bad "land key rc=$rc" "$out"
[ ! -s "$COMMIT_LOG" ] && [ "$(git rev-parse HEAD)" = "$h0" ] && [ -z "$(git status --porcelain)" ] \
  && ok "land with wt_land_cmd= runs none of the kit's own land: no worktree check, no commit.sh, main untouched" || bad "land key ran the kit's land" "$(cat "$COMMIT_LOG")"
OWN_RC=0 run land --batch a,b -F msgs < /dev/null
[ "$rc" = 0 ] && [ "$out" = "[land][\$(touch][PWNED);x][--batch][a,b][-F][$R/msgs]" ] \
  && ok "land with wt_land_cmd= passes a form the kit's land has no name for (--batch), exit 0" || bad "land key batch rc=$rc" "$out"
# exec'd in place of ant: the land's pid is the one the caller started (review r1 M1).
cat > scripts/pid.sh <<'EOF2'
#!/usr/bin/env bash
echo "pid $$"
EOF2
chmod +x scripts/pid.sh && git add scripts/pid.sh && git commit -qm pid
conf "wt_land_cmd=scripts/pid.sh"
out="$(bash -c 'echo "pid $$"; exec "$0" wt land x' "$ANT" < /dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ "$(sed -n 1p <<<"$out")" = "$(sed -n 2p <<<"$out")" ] && [ "$(wc -l <<<"$out" | tr -d ' ')" = 2 ] \
  && ok "land with wt_land_cmd= execs it in place of ant: same pid, so a signal to the land's pid or group reaches only the land" || bad "land key pid rc=$rc" "$out"
# The key is the main checkout's, never the branch's: a worktree whose branch rewrote it runs main's (review r1 opus H1).
"$ANT" wt new hk > /dev/null 2>&1; HK="$(W hk)"
( cd "$HK" && printf 'wt_land_cmd=scripts/hook.sh branchland\n' > .ant/config && git commit -qam "branch's own land" )
: > "$HOOK_LOG"
out="$(cd "$HK" && "$ANT" wt land hk -F "$T/msg" < /dev/null 2>&1)"; rc=$?
[ "$rc" = 0 ] && [[ "$out" == "pid "* ]] && ! grep -q branchland "$HOOK_LOG" \
  && ok "land from a worktree whose branch sets its own wt_land_cmd= runs the main checkout's" || bad "land branch key rc=$rc" "$out $(cat "$HOOK_LOG")"
# A main .ant/config that is there and not read (a link) is exit 2 from a worktree too, never "no key".
mv .ant/config "$T/cfg-out" && ln -s "$T/cfg-out" .ant/config
out="$(cd "$HK" && "$ANT" wt land hk -F "$T/msg" < /dev/null 2>&1)"; rc=$?
rm .ant/config && mv "$T/cfg-out" .ant/config
[ "$rc" = 2 ] && grep -q "is not read" <<<"$out" && [ ! -s "$COMMIT_LOG.x" ] && ! grep -q "ant wt land: OK" <<<"$out" \
  && ok "land from a worktree when the main checkout's .ant/config is not read: exit 2, nothing landed" || bad "land main config link rc=$rc" "$out"
"$ANT" wt rm hk --force > /dev/null 2>&1
conf ""
run land nosuch -F "$T/msg"
[ "$rc" = 2 ] && grep -q "no worktree" <<<"$out" && [ "$last" = "ant wt land: FAILED" ] \
  && ok "land with wt_land_cmd= unset is the kit's own land again" || bad "land unset rc=$rc" "$out"
conf ""

echo
echo "wt: $pass passed, $fail failed"
[ "$fail" = 0 ]
