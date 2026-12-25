#!/usr/bin/env bash
# ant pin show | keep-old | set: moving a consumer repository's pin to a new
# ant-mode in the one order that keeps both its pin commit's gate and its
# mainline green. A fake consumer repo with the kit's launcher, two fake
# ant-mode releases and a fake default tree (~/ant-mode-skill) in a throwaway
# HOME. Spec: specs/features/pin.md (S-pin-007..009, N-pin-003).
# Cases are strings evaluated at check time; the variables they read look unused.
# shellcheck disable=SC2034
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# A fake ant-mode release: its bin/ant says which tree ran.
mktree() {  # <dir> <version>
  local d="$1"
  mkdir -p "$d"/{bin,libexec,kit/scripts,skills/s,hooks,agents,plugins/p,.claude-plugin,docs}
  printf '#!/usr/bin/env bash\necho "RAN %s $*"\n' "$2" > "$d/bin/ant"; chmod +x "$d/bin/ant"
  echo ': lib' > "$d/libexec/lib.sh"; echo '{}' > "$d/.claude-plugin/plugin.json"
  echo "kit $2" > "$d/kit/scripts/x.sh"; echo skill > "$d/skills/s/SKILL.md"; echo hook > "$d/hooks/h.sh"
  echo agent > "$d/agents/a.md"; echo plug > "$d/plugins/p/p.json"; echo "$2" > "$d/VERSION"
  echo docs > "$d/docs/backlog.md"
}
export HOME="$T/home"; mkdir -p "$HOME"; unset CLAUDE_CONFIG_DIR ANT_MODE_HOME ANT_HOME
R1="$T/rel1"; mktree "$R1" 1.0.0
R2="$T/rel2"; mktree "$R2" 2.0.0
KIT="$HOME_DIR/kit/scripts/ant"
H1="$("$KIT" --tree-hash "$R1" 2>/dev/null)"; H2="$("$KIT" --tree-hash "$R2" 2>/dev/null)"
CL="$HOME/ant-mode-skill"
# The default tree at release 1, a git checkout (its .git is not copied by keep-old).
clone_at() { rm -rf "$CL"; cp -Rp "$1" "$CL"; ( cd "$CL" && git init -q . ) >/dev/null 2>&1; }
clone_at "$R1"

C="$T/consumer"; mkdir -p "$C/scripts" "$C/.ant"; cp -p "$KIT" "$C/scripts/ant"
printf 'features=specs/features\nant_mode_version=1.0.0\nother=keep\nant_mode_tree=%s\n' "$H1" > "$C/.ant/config"
( cd "$C" && git init -q . && git config user.email t@example.invalid && git config user.name t \
    && git add -A && git commit -q --no-verify -m pinned-1 && git branch -M main ) >/dev/null 2>&1
cd "$C" || exit 2
run() { "$ANT" pin "$@" > "$T/out" 2>&1; echo $? > "$T/rc"; }
rc() { cat "$T/rc"; }
last() { tail -n 1 "$T/out"; }
check "the fixture: two releases hash apart" '[[ "$H1" =~ ^[0-9a-f]{40}$ ]] && [[ "$H2" =~ ^[0-9a-f]{40}$ ]] && [ "$H1" != "$H2" ]'

# ---------------------------------------------------------------- show
# @S-pin-007
run show
check "show: names the pin and the tree the default search runs, exit 0" \
  '[ "$(rc)" = 0 ] && grep -q "1.0.0" "$T/out" && grep -qF "$H1" "$T/out" && grep -qF "$CL/bin/ant" "$T/out" && last | grep -q "^ant pin: "'
check "show: an ANT_MODE_HOME of the caller's changes nothing it reports" \
  'ANT_MODE_HOME="$R2" "$ANT" pin show > "$T/out2" 2>&1 && grep -qF "$CL/bin/ant" "$T/out2" && ! grep -qF "$R2/bin/ant" "$T/out2"'
clone_at "$R2"; run show
check "show: the default search runs no pinned tree, exit 1, with the launcher's reason" \
  '[ "$(rc)" = 1 ] && grep -q "2.0.0" "$T/out" && last | grep -q "^ant pin: "'
clone_at "$R1"
mv scripts/ant "$T/ant.away"; run show
check "show: no scripts/ant, exit 2, names ant init" '[ "$(rc)" = 2 ] && grep -q "ant init" "$T/out"'
mv "$T/ant.away" scripts/ant

# ---------------------------------------------------------------- keep-old
# @S-pin-008
run keep-old "$T/old"
check "keep-old: copies the pinned default tree, which hashes to the pin" \
  '[ "$(rc)" = 0 ] && [ "$(cat "$T/old/VERSION")" = 1.0.0 ] && [ "$("$KIT" --tree-hash "$T/old" 2>/dev/null)" = "$H1" ]'
check "keep-old: no .git in the copy" '[ ! -e "$T/old/.git" ]'
check "keep-old: names ANT_MODE_HOME=<dir> for the mainline and the next step" \
  'grep -qF "ANT_MODE_HOME=$T/old" "$T/out" && grep -q "ant pin set" "$T/out"'
echo mine > "$T/old/mine"
run keep-old "$T/old"
check "keep-old: an existing <dir> is refused, exit 1, left as it was" '[ "$(rc)" = 1 ] && [ "$(cat "$T/old/mine")" = mine ]'
rm -f "$T/old/mine"
# A launcher whose --which names a tree that is not the pinned one (a
# hand-written or older scripts/ant): the copy does not hash to the pin.
mv scripts/ant "$T/ant.real"
printf '#!/usr/bin/env bash\n[ "$1" = --which ] && { echo "%s/bin/ant (clone, ant-mode 2.0.0)"; exit 0; }\nexec "%s" "$@"\n' "$R2" "$KIT" > scripts/ant; chmod +x scripts/ant
run keep-old "$T/old3"
check "keep-old: a copy that does not hash to the pin is refused, exit 1, no <dir>" '[ "$(rc)" = 1 ] && [ ! -e "$T/old3" ] && grep -q "does not hash to the pin" "$T/out"'
mv "$T/ant.real" scripts/ant
clone_at "$R2"; run keep-old "$T/old2"
check "keep-old: the default search runs no pinned tree: refused, exit 1, no <dir>" '[ "$(rc)" = 1 ] && [ ! -e "$T/old2" ]'

# ---------------------------------------------------------------- set
# @S-pin-009
clone_at "$R1"; cp -p .ant/config "$T/config.before"
run set "$R2"
check "set: the default tree still the old release: refused, exit 1, .ant/config unchanged, names the move and keep-old" \
  '[ "$(rc)" = 1 ] && cmp -s .ant/config "$T/config.before" && grep -q "keep-old" "$T/out"'
mkdir -p "$T/notant"; echo 9 > "$T/notant/VERSION"
run set "$T/notant"
check "set: not an ant-mode tree: refused, exit 2, unchanged" '[ "$(rc)" = 2 ] && cmp -s .ant/config "$T/config.before"'
mkdir -p "$T/bad"; cp -Rp "$R2/." "$T/bad/"; ln -s VERSION "$T/bad/kit/link"
run set "$T/bad"
check "set: a tree that cannot be hashed: refused, exit 2, unchanged" '[ "$(rc)" = 2 ] && cmp -s .ant/config "$T/config.before"'
git checkout -q -b bump
clone_at "$R2"
run set "$CL"
check "set: the default tree moved: the pin becomes its version and hash, in place, other lines kept" \
  '[ "$(rc)" = 0 ] && [ "$(cat .ant/config)" = "$(printf "features=specs/features\nant_mode_version=2.0.0\nother=keep\nant_mode_tree=%s" "$H2")" ]'
# @N-pin-003
check "set: never edits scripts/ant, never commits" 'cmp -s scripts/ant "$KIT" && [ "$(git rev-list --count HEAD)" = 1 ] && [ -n "$(git status --porcelain .ant/config)" ]'
# The path the commands print, walked: the pin branch's gate, its environment
# scrubbed, runs the new release; the mainline, still pinned to the old one,
# runs the kept tree through ANT_MODE_HOME with no warning.
git commit -q --no-verify -am pinned-2 >/dev/null 2>&1
check "walk: on the pin branch a scrubbed environment runs the new release" \
  'env -u ANT_MODE_HOME -u ANT_HOME scripts/ant x > "$T/w1" 2>&1 && grep -qx "RAN 2.0.0 x" "$T/w1"'
git worktree add -q "$T/main-wt" main >/dev/null 2>&1
check "walk: the mainline with ANT_MODE_HOME=<kept> runs the old release, no warning" \
  'ANT_MODE_HOME="$T/old" "$T/main-wt/scripts/ant" x > "$T/w2" 2> "$T/w2e" && grep -qx "RAN 1.0.0 x" "$T/w2" && [ ! -s "$T/w2e" ]'
check "walk: the mainline without it is refused (why keep-old comes first)" \
  '( cd "$T/main-wt" && env -u ANT_MODE_HOME -u ANT_HOME scripts/ant x >/dev/null 2>&1 ); [ $? -eq 126 ]'
grep -v '^ant_mode_' .ant/config > "$T/c" && cat "$T/c" > .ant/config
run set "$CL"
check "set: pin lines absent are appended" \
  '[ "$(rc)" = 0 ] && grep -qx "ant_mode_version=2.0.0" .ant/config && grep -qx "ant_mode_tree=$H2" .ant/config && grep -qx "other=keep" .ant/config'
mv .ant/config "$T/c2"; cp -p "$T/c2" "$T/c2.saved"; ln -s "$T/c2" .ant/config
run set "$CL"
check "set: a .ant/config that is a link: refused, exit 2, its target unchanged" '[ "$(rc)" = 2 ] && [ -L .ant/config ] && cmp -s "$T/c2" "$T/c2.saved"'
rm -f .ant/config; mv "$T/c2" .ant/config

echo
echo "pin-bump.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
