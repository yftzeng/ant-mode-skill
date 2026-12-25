#!/usr/bin/env bash
# ant doctor --gate-canary: in a linked worktree, a committed gate_canary=
# plants one bad file, the gate runs once and must go red, and the file is
# gone afterwards (S-antchup-016, S-antchup-017). The gates here are fake: one
# greps the worktree it runs in, one greps a fixed other path (the main
# checkout), as a gate through a shared container does.
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
unset DETACH_DIR LOGGED_DIR
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "$GIT_CONFIG_GLOBAL"
M="$T/marks"; mkdir -p "$M"
trust() { git config --global --add ant.trustedRepo "$(cd -P "$1" && pwd -P)"; }
untrust() { : > "$GIT_CONFIG_GLOBAL"; }

# The main checkout, with ant init, two gates and a directory the canary goes in.
R="$T/main"; mkdir -p "$R"; cd "$R" || exit 2
git init -q -b main . && git config user.email t@example.invalid && git config user.name t
echo seed > seed && git add seed && git commit -q --no-verify -m seed
"$ANT" init > /dev/null 2>&1
mkdir -p sub && echo ok > sub/keep.py
# A worktree has no .ant/work/.gitignore of its own: ignore the logs in the tree.
echo .ant/work/ > .gitignore
# Sees: red when any file under the directory it runs in (the worktree's top)
# holds the bad line; it copies the canary it found to $M/seen.
cat > gate-sees.sh <<EOF
touch "$M/gate-ran"
[ -f sub/_canary.py ] && cp sub/_canary.py "$M/seen"
if grep -rqs --exclude-dir=.git --exclude-dir=.ant "ANT_CANARY_BA[D]" .; then echo "gate: RED"; exit 1; fi
echo "gate: OK"
EOF
# Blind: greps the main checkout, wherever it runs.
cat > gate-blind.sh <<EOF
touch "$M/gate-ran"
if grep -rqs --exclude-dir=.git --exclude-dir=.ant "ANT_CANARY_BA[D]" "$R"; then echo "gate: RED"; exit 1; fi
echo "gate: OK"
EOF
# Interrupted: the gate signals its whole process group (doctor's own, below).
# Green without the canary (the baseline), killed while the canary is in.
cat > gate-kill.sh <<EOF
touch "$M/gate-ran"
[ -f sub/_canary.py ] || exit 0
kill -TERM 0
sleep 5
EOF
# Red on any tree: the baseline run without the canary is already red.
cat > gate-red.sh <<EOF
touch "$M/gate-ran"
[ -f sub/_canary.py ] && touch "$M/canary-seen"
echo "gate: RED"; exit 3
EOF
setconf() {  # <key> <value>: replace or append, in the working copy
  local f=.ant/config
  if grep -q "^$1=" "$f"; then
    grep -v "^$1=" "$f" > "$f.new"; mv "$f.new" "$f"
  fi
  printf '%s=%s\n' "$1" "$2" >> "$f"
}
unconf() { grep -v "^$1=" .ant/config > .ant/config.new; mv .ant/config.new .ant/config; }
# Only the config: a file a refusal case leaves in the worktree stays untracked.
commit_conf() { git add .ant/config && git commit -q --no-verify -m "${1:-config}"; }
setconf gate "bash gate-sees.sh"
git add -A && git commit -q --no-verify -m "the gate, no canary yet"
W="$T/wt"; git worktree add -q -b wtb "$W" 2>/dev/null
trust "$R"

doctor() {  # <dir> [args...] -> $out, $rc
  local d="$1"; shift
  rm -f "$M/gate-ran" "$M/seen"
  out="$(cd "$d" && "$ANT" doctor "$@" 2>&1)"; rc=$?
}
clean() { [ -z "$(git -C "$W" status --porcelain)" ]; }

# @S-antchup-017
# Plain doctor and no key: one notice, no run, no problem.
doctor "$W"
check "no gate_canary=: one not-configured notice, doctor OK" \
  'grep -qxF "  - gate canary: not configured (gate_canary= in .ant/config)" <<<"$out" && [ "$rc" -eq 0 ]'
doctor "$W" --gate-canary
check "--gate-canary with no gate_canary=: the not-configured notice, the gate not run, doctor OK" \
  'grep -qF "gate canary: not configured" <<<"$out" && [ ! -e "$M/gate-ran" ] && [ "$rc" -eq 0 ]'

cd "$W" || exit 2
setconf gate_canary "sub/_canary.py|x = 1  # ANT_CANARY_BAD"
commit_conf "the canary"

# @S-antchup-017
doctor "$W"
check "plain doctor with gate_canary=: says how to run it, never runs the gate" \
  'grep -qxF "  - gate canary: gate_canary= plants sub/_canary.py; not run here (it runs the whole gate): ant doctor --gate-canary, in a linked worktree" <<<"$out" && [ ! -e "$M/gate-ran" ] && [ "$rc" -eq 0 ]'
(cd "$R" && git merge -q --ff-only wtb 2>/dev/null)
doctor "$R" --gate-canary
check "--gate-canary in the main checkout: skipped with a notice, the gate not run, nothing planted" \
  'grep -qF "gate canary: skipped in the main checkout" <<<"$out" && [ ! -e "$M/gate-ran" ] && [ ! -e "$R/sub/_canary.py" ] && [ "$rc" -eq 0 ]'
doctor "$W" --bogus
check "an unknown argument: refused, exit 2, the usage named" \
  '[ "$rc" -eq 2 ] && grep -qF -- "--gate-canary" <<<"$out" && [ ! -e "$M/gate-ran" ]'

# @S-antchup-016
doctor "$W" --gate-canary
check "a gate that sees the worktree: ✓ with its rc, doctor OK" \
  'grep -qxF "  ✓ the gate sees this worktree (canary rc 1)" <<<"$out" && [ "$rc" -eq 0 ]'
check "the gate ran on a canary holding exactly the line and a newline" \
  '[ "$(cat "$M/seen" 2>/dev/null)" = "x = 1  # ANT_CANARY_BAD" ] && [ "$(wc -c < "$M/seen")" -eq 24 ]'
check "after a red run the canary is gone and the worktree is as before" \
  '[ ! -e "$W/sub/_canary.py" ] && clean'

# @S-antchup-016
setconf gate "bash gate-blind.sh"; commit_conf "the blind gate"
doctor "$W" --gate-canary
check "a gate that checks another tree: ✗ naming the path and why, doctor exits 1" \
  'grep -qxF "  ✗ the gate stayed green with a canary in sub/_canary.py: it may check another tree (a shared container or the main checkout)" <<<"$out" && [ "$rc" -eq 1 ] && [ -e "$M/gate-ran" ]'
check "after a green run the canary is gone and the worktree is as before" \
  '[ ! -e "$W/sub/_canary.py" ] && clean'

# @S-antchup-016
# A gate red without the canary: the canary would prove nothing.
setconf gate "bash gate-red.sh"; commit_conf "the always-red gate"
rm -f "$M/canary-seen"
doctor "$W" --gate-canary
check "a gate already red without the canary: ✗ naming its rc, nothing planted, doctor exits 1" \
  'grep -qxF "  ✗ gate canary: the gate is already red without the canary (rc 3) -- fix it first; the canary proves nothing" <<<"$out" && [ "$rc" -eq 1 ] && [ -e "$M/gate-ran" ] && [ ! -e "$M/canary-seen" ] && ! grep -qF "the gate sees this worktree" <<<"$out"'
check "after a red baseline the worktree is as before" '[ ! -e "$W/sub/_canary.py" ] && clean'

# @S-antchup-016
# Interrupted: doctor runs in a process group of its own, which the gate signals.
setconf gate "bash gate-kill.sh"; commit_conf "the killing gate"
rm -f "$M/gate-ran"
(cd "$W" && perl -e 'setpgrp(0, 0); exec @ARGV' "$ANT" doctor --gate-canary > "$T/killed" 2>&1); krc=$?
check "an interrupted run says so and exits non-zero, after its cleanup" \
  '[ "$krc" -ne 0 ] && grep -qF "ant doctor: interrupted (SIGTERM)" "$T/killed"'
check "an interrupted run removes the canary all the same" \
  '[ -e "$M/gate-ran" ] && [ ! -e "$W/sub/_canary.py" ] && [ ! -L "$W/sub/_canary.py" ] && clean'

# @S-antchup-017
setconf gate "bash gate-sees.sh"; commit_conf "seeing again"
untrust
doctor "$W" --gate-canary
check "untrusted: the gate is not run, a problem naming the trust command, nothing planted" \
  'grep -qF "gate canary: not run: this repository is not trusted" <<<"$out" && grep -qF "git config --global --add ant.trustedRepo" <<<"$out" && [ ! -e "$M/gate-ran" ] && [ ! -e "$W/sub/_canary.py" ] && [ "$rc" -eq 1 ]'
trust "$R"

# @S-antchup-017
# The working copy's gate_canary= is not the one used.
setconf gate_canary "sub/_other.py|ANT_CANARY_BAD"
doctor "$W" --gate-canary
check "a working-copy gate_canary= that differs from HEAD's is named, and HEAD's is planted" \
  'grep -qF "gate_canary= in the working copy differs from HEAD" <<<"$out" && grep -qF "canary rc 1" <<<"$out" && [ ! -e "$W/sub/_other.py" ] && [ ! -e "$W/sub/_canary.py" ]'
git checkout -q -- .ant/config

# @S-antchup-017
# Refused paths: nothing written, the gate not run, a problem naming the path.
refused() {  # <label> <gate_canary value> <path it names> [<why>]
  setconf gate_canary "$2"; commit_conf "refused: $1"
  doctor "$W" --gate-canary
  if grep -qF "✗ gate canary $3 not planted: ${4:-}" <<<"$out" && [ ! -e "$M/gate-ran" ] && [ "$rc" -eq 1 ]; then ok "refused, $1: named, the gate not run"
  else bad "refused, $1: named, the gate not run"; printf '%s\n' "$out" | sed 's/^/    /'; fi
}
refused "absolute path" "/tmp/_ant_canary_abs.py|ANT_CANARY_BAD" "/tmp/_ant_canary_abs.py"
check "an absolute path writes nothing there" '[ ! -e /tmp/_ant_canary_abs.py ]'
refused "a .. part" "../escape.py|ANT_CANARY_BAD" "../escape.py"
check "a .. path writes nothing outside the worktree" '[ ! -e "$T/escape.py" ]'
# A .. that comes back inside is still refused: the path is judged as written.
refused "a .. part that resolves inside" "sub/../sub/_c.py|ANT_CANARY_BAD" "sub/../sub/_c.py" "a .. part"
check "a .. path that resolves inside writes nothing" '[ ! -e "$W/sub/_c.py" ]'
refused "no |<line>" "sub/_canary.py" "sub/_canary.py"
refused "an empty line" "sub/_canary.py|" "sub/_canary.py"
refused "a tracked file" "sub/keep.py|ANT_CANARY_BAD" "sub/keep.py" "git tracks it"
check "a tracked file is left as it was" '[ "$(cat "$W/sub/keep.py")" = ok ]'
# Tracked and deleted in the worktree: absent, still never a canary.
rm -f "$W/sub/keep.py"
refused "a tracked file deleted in the worktree" "sub/keep.py|ANT_CANARY_BAD" "sub/keep.py" "git tracks it"
check "a deleted tracked file is not recreated" '[ ! -e "$W/sub/keep.py" ]'
git -C "$W" checkout -q -- sub/keep.py
refused "a missing directory" "nodir/_c.py|ANT_CANARY_BAD" "nodir/_c.py"
check "a missing directory is not made" '[ ! -e "$W/nodir" ]'
mkdir -p "$T/outside"; ln -s "$T/outside" "$W/out"
refused "a directory that resolves outside" "out/_c.py|ANT_CANARY_BAD" "out/_c.py"
check "nothing is written through a linked directory" '[ ! -e "$T/outside/_c.py" ]'
rm -f "$W/out"
echo mine > "$W/sub/_untracked.py"
refused "an existing untracked file" "sub/_untracked.py|ANT_CANARY_BAD" "sub/_untracked.py" "it exists already"
check "an existing file is left as it was" '[ "$(cat "$W/sub/_untracked.py")" = mine ]'
rm -f "$W/sub/_untracked.py"
mkdir "$W/sub/_dir.py"
refused "an existing directory" "sub/_dir.py|ANT_CANARY_BAD" "sub/_dir.py"
rmdir "$W/sub/_dir.py"
ln -s "$T/dangling-target" "$W/sub/_link.py"
refused "a dangling link" "sub/_link.py|ANT_CANARY_BAD" "sub/_link.py"
check "nothing is written through a dangling link" '[ ! -e "$T/dangling-target" ]'
rm -f "$W/sub/_link.py"
# The path is printed with the control character taken out.
refused "a control character" "$(printf 'sub/_c\001.py')|ANT_CANARY_BAD" "sub/_c.py"

echo "gate-canary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
