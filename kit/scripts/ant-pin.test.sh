#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# scripts/ant, the pin launcher: it runs an ant-mode only when its VERSION and
# payload hash are the ones .ant/config pins, and never passes silently.
#
# Runs against fake ant-mode trees in a throwaway HOME, built here, so it proves
# the launcher beside this file AS SHIPPED. Spec: specs/features/pin.md.
# Cases are strings evaluated at check time; the variables they read look unused.
# shellcheck disable=SC2034
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0 nskip=0 skipped=""
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
skip() { nskip=$((nskip+1)); skipped="${skipped:+$skipped; }$1"; printf 'SKIP %s\n' "$1"; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# A fake ant-mode tree: its bin/ant says it ran and with what.
mktree() {  # <dir> <version>
  local d="$1"
  mkdir -p "$d"/{bin,libexec,kit/scripts,skills/s,hooks,agents,plugins/p,.claude-plugin,docs,specs/features,test}
  printf '#!/usr/bin/env bash\necho "RAN %s $*"\necho "PATH=$PATH"\n' "$d" > "$d/bin/ant"; chmod +x "$d/bin/ant"
  echo ': lib' > "$d/libexec/lib.sh"; echo '{}' > "$d/.claude-plugin/plugin.json"
  echo kit > "$d/kit/scripts/x.sh"; echo skill > "$d/skills/s/SKILL.md"; echo hook > "$d/hooks/h.sh"
  echo agent > "$d/agents/a.md"; echo plug > "$d/plugins/p/p.json"; echo "$2" > "$d/VERSION"
  echo docs > "$d/docs/backlog.md"; echo readme > "$d/README.md"; echo spec > "$d/specs/features/f.md"
  echo test > "$d/test/t.test.sh"; echo ci > "$d/ci.sh"
}
export HOME="$T/home"; mkdir -p "$HOME"; unset CLAUDE_CONFIG_DIR ANT_MODE_HOME ANT_HOME
C="$T/consumer"; mkdir -p "$C/scripts" "$C/.ant"; cp -p "$SRC/ant" "$C/scripts/ant"
A="$T/am"; mktree "$A" 1.2.3
L="$C/scripts/ant"
pin() { printf 'ant_mode_version=%s\nant_mode_tree=%s\n' "$1" "$2" > "$C/.ant/config"; }
hash() { "$L" --tree-hash "$1" 2>/dev/null; }
run() { "$L" "$@" > "$T/out" 2> "$T/err"; echo $? > "$T/rc"; }
rc() { cat "$T/rc"; }

# ---------------------------------------------------------------- the hash
# @S-pin-004 @N-pin-002
H0="$(hash "$A")"
check "--tree-hash prints one git tree id" '[[ "$H0" =~ ^[0-9a-f]{40}$ ]]'
check "--tree-hash names the set it hashed on stderr" \
  '"$L" --tree-hash "$A" 2>&1 >/dev/null | grep -q "bin libexec kit skills hooks agents plugins .claude-plugin VERSION"'
same() {  # <name> <cmd that changes the tree> <cmd that restores it>
  eval "$2"; local h; h="$(hash "$A")"; eval "$3"
  check "$1 keeps the hash" '[ "$h" = "$H0" ]'
}
moves() {
  eval "$2"; local h; h="$(hash "$A")"; eval "$3"
  check "$1 moves the hash" '[ -n "$h" ] && [ "$h" != "$H0" ]'
}
same "a docs edit"         'echo more >> "$A/docs/backlog.md"' 'echo docs > "$A/docs/backlog.md"'
same "a docs file added"   'echo n > "$A/docs/new.md"' 'rm "$A/docs/new.md"'
same "a docs file deleted" 'rm "$A/docs/backlog.md"' 'echo docs > "$A/docs/backlog.md"'
same "a README edit"       'echo more >> "$A/README.md"' 'echo readme > "$A/README.md"'
same "a README.xx added"   'echo n > "$A/README.xx.md"' 'rm "$A/README.xx.md"'
same "a specs edit"        'echo more >> "$A/specs/features/f.md"' 'echo spec > "$A/specs/features/f.md"'
same "a test added"        'echo n > "$A/test/n.test.sh"' 'rm "$A/test/n.test.sh"'
same "a Python cache in the payload" 'mkdir -p "$A/libexec/__pycache__" && echo c > "$A/libexec/__pycache__/m.cpython-312.pyc"' 'rm -r "$A/libexec/__pycache__"'
moves "a libexec edit"     'echo more >> "$A/libexec/lib.sh"' 'echo ": lib" > "$A/libexec/lib.sh"'
moves "a kit file added"   'echo n > "$A/kit/scripts/n.sh"' 'rm "$A/kit/scripts/n.sh"'
moves "a skills file deleted" 'rm "$A/skills/s/SKILL.md"' 'echo skill > "$A/skills/s/SKILL.md"'
moves "a hooks executable bit" 'chmod +x "$A/hooks/h.sh"' 'chmod -x "$A/hooks/h.sh"'
moves "an agents edit"     'echo more >> "$A/agents/a.md"' 'echo agent > "$A/agents/a.md"'
moves "a plugins edit"     'echo more >> "$A/plugins/p/p.json"' 'echo plug > "$A/plugins/p/p.json"'
moves "a manifest edit"    'echo " " >> "$A/.claude-plugin/plugin.json"' 'echo "{}" > "$A/.claude-plugin/plugin.json"'
moves "a VERSION edit"     'echo 9 > "$A/VERSION"' 'echo 1.2.3 > "$A/VERSION"'
check "the tree is back as it was" '[ "$(hash "$A")" = "$H0" ]'

# ---------------------------------------------------------------- finding the ant
# @S-pin-001
pin 1.2.3 "$H0"
ANT_HOME="$A" run --which; check "--which with ANT_HOME pinned: the calling ant run" '[ "$(rc)" = 0 ] && grep -q "$A/bin/ant (the calling ant run, ant-mode 1.2.3)" "$T/out"'
ANT_HOME="$A" run foo bar; check "ANT_HOME pinned: its bin/ant runs with the arguments" '[ "$(rc)" = 0 ] && grep -qx "RAN $A foo bar" "$T/out"'
B="$T/unpinned"; mktree "$B" 0.0.1
mkdir -p "$HOME/.claude/plugins"
printf '{"plugins":{"ant-mode@ant-mode":[{"scope":"user","installPath":"%s"}]}}\n' "$A" > "$HOME/.claude/plugins/installed_plugins.json"
ANT_HOME="$B" run x; check "an unpinned ANT_HOME is passed over for the pinned installed plugin" '[ "$(rc)" = 0 ] && grep -qx "RAN $A x" "$T/out"'
ANT_HOME="$B" run --which; check "--which names the installed plugin" 'grep -q "(installed plugin, ant-mode 1.2.3)" "$T/out"'
rm "$HOME/.claude/plugins/installed_plugins.json"; cp -Rp "$A" "$HOME/ant-mode-skill"
run --which; check "else the ~/ant-mode-skill clone" '[ "$(rc)" = 0 ] && grep -q "(clone, ant-mode 1.2.3)" "$T/out"'
rm -rf "$HOME/ant-mode-skill"
ANT_MODE_HOME="$B" run y; check "ANT_MODE_HOME overrides and says it is not the pinned one" '[ "$(rc)" = 0 ] && grep -qx "RAN $B y" "$T/out" && grep -q "other than this repo pins" "$T/err"'
ANT_MODE_HOME="$T/nowhere" run y; check "ANT_MODE_HOME that is not an ant-mode tree exits 127" '[ "$(rc)" = 127 ] && ! grep -q RAN "$T/out"'

# ---------------------------------------------------------------- 127 and 126
# @S-pin-002 @N-pin-001
run z; check "nothing found: exit 127, how to install, nothing run" '[ "$(rc)" = 127 ] && grep -q "not installed" "$T/err" && ! grep -q RAN "$T/out"'
# @S-pin-003
ANT_HOME="$B" run z; check "found but another version: exit 126 naming it" '[ "$(rc)" = 126 ] && grep -q "ant-mode 0.0.1, this repo pins 1.2.3" "$T/err" && ! grep -q RAN "$T/out"'
echo more >> "$A/libexec/lib.sh"
ANT_HOME="$A" run z; check "found but its payload edited: exit 126 naming both hashes" '[ "$(rc)" = 126 ] && grep -q "this repo pins $H0" "$T/err" && ! grep -q RAN "$T/out"'
echo ': lib' > "$A/libexec/lib.sh"
echo more >> "$A/docs/backlog.md"
ANT_HOME="$A" run z; check "a docs-only change still runs" '[ "$(rc)" = 0 ] && grep -qx "RAN $A z" "$T/out"'
echo docs > "$A/docs/backlog.md"
: > "$C/.ant/config"
ANT_HOME="$A" run z; check "no pin keys: exit 126, nothing run" '[ "$(rc)" = 126 ] && grep -q "needs ant_mode_version= and ant_mode_tree=" "$T/err" && ! grep -q RAN "$T/out"'
pin 1.2.3 "$H0"

# ---------------------------------------------------------------- refusals
# @S-pin-005
chmod 000 "$A/agents/a.md"
if [ -r "$A/agents/a.md" ]; then skip "unreadable file (this user reads every file: root?)"
else
  ANT_HOME="$A" run z; check "an unreadable payload file: exit 126" '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out"'
  "$L" --tree-hash "$A" >/dev/null 2>&1; r=$?
  check "an unreadable payload file: --tree-hash exits 126" '[ "$r" = 126 ]'
fi
chmod 644 "$A/agents/a.md"
chmod 000 "$A/docs/backlog.md"
ANT_HOME="$A" run z; check "an unreadable file outside the payload changes nothing" '[ "$(rc)" = 0 ] && grep -qx "RAN $A z" "$T/out"'
chmod 644 "$A/docs/backlog.md"
echo c > "$A/libexec/json.pyc"
ANT_HOME="$A" run z; check "a .pyc outside __pycache__ in the payload: exit 126 naming it" '[ "$(rc)" = 126 ] && grep -q "libexec/json.pyc" "$T/err" && ! grep -q RAN "$T/out"'
rm "$A/libexec/json.pyc"
ln -s ../docs/backlog.md "$A/libexec/linked.sh"
ANT_HOME="$A" run z; check "a link in the payload: exit 126 naming it" '[ "$(rc)" = 126 ] && grep -q "libexec/linked.sh" "$T/err" && ! grep -q RAN "$T/out"'
"$L" --tree-hash "$A" >/dev/null 2>&1; r=$?
check "a link in the payload: --tree-hash exits 126" '[ "$r" = 126 ]'
rm "$A/libexec/linked.sh"
# Review round 1 (security lens 1, sonnet 2): what git hashes is the bytes ant runs.
printf 'libexec/lib.sh working-tree-encoding=UTF-7\n' > "$A/.gitattributes"
ANT_HOME="$A" run z; check "a .gitattributes at the tree's root: exit 126 naming it" '[ "$(rc)" = 126 ] && grep -q ".gitattributes" "$T/err" && ! grep -q RAN "$T/out"'
"$L" --tree-hash "$A" >/dev/null 2>&1; r=$?
check "a .gitattributes at the tree's root: --tree-hash exits 126" '[ "$r" = 126 ]'
rm "$A/.gitattributes"
echo '* text' > "$A/libexec/.gitattributes"
ANT_HOME="$A" run z; check "a .gitattributes in the payload: exit 126" '[ "$(rc)" = 126 ] && grep -q "libexec/.gitattributes" "$T/err"'
rm "$A/libexec/.gitattributes"
mkdir -p "$A/libexec/.git"; echo x > "$A/libexec/.git/run.sh"
ANT_HOME="$A" run z; check "a .git in the payload: exit 126" '[ "$(rc)" = 126 ] && grep -q "libexec/.git" "$T/err"'
rm -r "$A/libexec/.git"
if mkfifo "$A/libexec/extra.sh" 2>/dev/null; then
  ANT_HOME="$A" run z; check "a FIFO in the payload: exit 126" '[ "$(rc)" = 126 ] && grep -q "libexec/extra.sh" "$T/err"'
  rm "$A/libexec/extra.sh"
else skip "no mkfifo here"; fi
mkdir -p "$A/libexec/__pycache__"; echo x > "$A/libexec/__pycache__/notbytecode.py"
ANT_HOME="$A" run z; check "a non-bytecode file under __pycache__: exit 126" '[ "$(rc)" = 126 ] && grep -q "__pycache__/notbytecode.py" "$T/err"'
rm -r "$A/libexec/__pycache__"
mkdir -p "$T/xdg/git"; echo '* text' > "$T/xdg/git/attributes"
printf 'a\r\n' > "$A/skills/s/crlf.md"; hc="$(hash "$A")"
h="$(XDG_CONFIG_HOME="$T/xdg" hash "$A")"; rm "$A/skills/s/crlf.md"
check "the caller's git attributes do not change the hash" '[ -n "$hc" ] && [ "$h" = "$hc" ]'
fm() { GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fileMode GIT_CONFIG_VALUE_0=false hash "$A"; }
hx="$(fm)"; chmod +x "$A/hooks/h.sh"; h="$(fm)"; chmod -x "$A/hooks/h.sh"
check "the caller's core.fileMode=false does not hide an executable bit" '[ -n "$h" ] && [ "$h" != "$hx" ] && [ "$hx" = "$H0" ]'
# Review round 2 (security lens 1-3).
echo '* text' > "$A/libexec/.GitAttributes"
ANT_HOME="$A" run z; check "a .gitattributes in any letter case in the payload: exit 126" '[ "$(rc)" = 126 ] && grep -q "libexec/.GitAttributes" "$T/err"'
rm "$A/libexec/.GitAttributes"
echo more >> "$A/bin/ant"
printf '#!/bin/sh\ncase " $* " in *" write-tree "*) echo %s ;; *) exec %s "$@" ;; esac\n' "$H0" "$(command -v git)" > "$A/git"; chmod +x "$A/git"
PATH=":$PATH" ANT_HOME="$A" run z; check "a relative PATH entry does not let the tree's root replace git" '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out"'
rm "$A/git"; printf '#!/usr/bin/env bash\necho "RAN %s $*"\necho "PATH=$PATH"\n' "$A" > "$A/bin/ant"; chmod +x "$A/bin/ant"
PATH="node_modules/.bin:$PATH" ANT_HOME="$A" run z
check "the ant itself gets the caller's PATH, relative entries included" '[ "$(rc)" = 0 ] && grep -q "^PATH=node_modules/.bin:" "$T/out"'

check "bin/ant is back as it was" '[ "$(hash "$A")" = "$H0" ]'
if command -v timeout >/dev/null 2>&1 && mv "$A/VERSION" "$T/VERSION.keep" && mkfifo "$A/VERSION" 2>/dev/null; then
  ANT_HOME="$A" timeout 10 "$L" z > "$T/out" 2> "$T/err"; r=$?
  check "a FIFO named VERSION is refused, never waited on" '[ "$r" = 126 ] && ! grep -q RAN "$T/out"'
  rm "$A/VERSION"; mv "$T/VERSION.keep" "$A/VERSION"
else skip "no timeout or mkfifo here"; [ -f "$A/VERSION" ] || mv "$T/VERSION.keep" "$A/VERSION"; fi
ANT_HOME="$A" run z; check "restored: it runs again" '[ "$(rc)" = 0 ]'

# ---------------------------------------------------------------- a worktree of the clone
# @S-pin-010 @N-pin-004
# The clone moved past the pin; a registered worktree of it at the pinned
# commit runs, with no ANT_MODE_HOME. git here runs with the test's identity only.
G() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
K="$HOME/ant-mode-skill"; rm -rf "$K"; mktree "$K" 1.2.3
G -C "$K" init -q && G -C "$K" add -A && G -C "$K" commit -qm old
HK="$(hash "$K")"; old="$(G -C "$K" rev-parse HEAD)"
echo 1.2.4 > "$K/VERSION"; echo 'echo NEW' > "$K/bin/ant"; G -C "$K" commit -qam new
pin 1.2.3 "$HK"
run z; check "the clone moved past the pin, no worktree: exit 126" '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out"'
check "the refusal names the worktree command that fixes it" \
  'grep -q "git -C $K worktree add --detach <dir> <commit of ant-mode 1.2.3>" "$T/err" && grep -q "chmod -R go-w <dir>" "$T/err"'
W="$T/wt-old"; G -C "$K" worktree add -q --detach "$W" "$old" 2>/dev/null; chmod -R go-w "$W"
run z; check "a registered worktree at the pinned commit runs" '[ "$(rc)" = 0 ] && grep -qx "RAN $K z" "$T/out"'
check "stderr names the worktree once" '[ "$(grep -c "$W" "$T/err")" = 1 ] && grep -q "worktree of $K" "$T/err"'
run --which; check "--which names it as a worktree of the clone, on stdout alone" '[ "$(rc)" = 0 ] && grep -q "^$W/bin/ant (worktree of $K, ant-mode 1.2.3)" "$T/out" && [ ! -s "$T/err" ]'
ANT_MODE_HOME="$K" run z; check "ANT_MODE_HOME still overrides the worktree search" '[ "$(rc)" = 0 ] && grep -qx NEW "$T/out"'
chmod g+w "$W/libexec/lib.sh"
run z; check "a group-writable payload file in the worktree: passed over, named" '[ "$(rc)" = 126 ] && grep -q "$W" "$T/err" && grep -q "libexec/lib.sh" "$T/err" && ! grep -q RAN "$T/out"'
chmod g-w "$W/libexec/lib.sh"; chmod o+w "$W"
run z; check "a world-writable worktree root: passed over" '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out"'
chmod o-w "$W"
mv "$W" "$T/stray"
run z; check "an unregistered copy of the pinned tree is never tried" '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out" && ! grep -q "$T/stray" "$T/err"'
ln -s "$T/stray" "$W"
run --which; check "a registered path is resolved with cd -P" '[ "$(rc)" = 0 ] && grep -q "^$T/stray/bin/ant (worktree of $K" "$T/out"'
rm "$W"; mv "$T/stray" "$W"
echo more >> "$W/libexec/lib.sh"
run z; check "a worktree whose payload differs: passed over, named with its hash" '[ "$(rc)" = 126 ] && grep -q "$W.*this repo pins $HK" "$T/err" && ! grep -q RAN "$T/out"'
echo ': lib' > "$W/libexec/lib.sh"
run z; check "restored: the worktree runs again" '[ "$(rc)" = 0 ] && grep -qx "RAN $K z" "$T/out"'
# A parent another user can write lets them swap the tree between the hash and the run.
P="$T/shared"; mkdir "$P"; chmod 777 "$P"; G -C "$K" worktree move "$W" "$P/wt"
run z; check "a worktree under a world-writable parent: passed over, the parent named with its fix" \
  '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out" && grep -q "$P/wt (worktree of $K):.*parent $P .*chmod go-w $P" "$T/err"'
chmod 775 "$P"
run z; check "a worktree under a group-writable parent: passed over" '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out"'
chmod 1777 "$P"
run z; check "a worktree under a sticky world-writable parent runs" '[ "$(rc)" = 0 ] && grep -qx "RAN $K z" "$T/out"'
chmod 777 "$P"
# Every parent up to / is checked, not only the nearest one.
mkdir "$P/d"; chmod 755 "$P/d"; G -C "$K" worktree move "$P/wt" "$P/d/wt"
run z; check "a worktree two levels under a world-writable directory: passed over, that directory named" \
  '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out" && grep -q "$P/d/wt (worktree of $K):.*parent $P .*chmod go-w $P" "$T/err"'
G -C "$K" worktree move "$P/d/wt" "$P/wt"; rmdir "$P/d"
# A registered path with a newline is skipped, so its unregistered sibling never runs.
G -C "$K" worktree add -q --detach "$T/nl"$'\n' "$old" 2>/dev/null; chmod -R go-w "$T/nl"$'\n'
mkdir "$T/nl"; G -C "$K" archive "$old" | tar -x -C "$T/nl"; chmod -R go-w "$T/nl"
run z; check "a registered path holding a newline is skipped, its sibling never runs" \
  '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out" && ! grep -q "running the pinned" "$T/err"'
G -C "$K" worktree remove --force "$T/nl"$'\n'; rm -rf "$T/nl"
# Worktrees at other versions fold into one line, before any owner or hash check.
G -C "$K" worktree add -q --detach "$T/v4" HEAD; G -C "$K" worktree add -q --detach "$T/v4b" HEAD; chmod -R go-w "$T/v4" "$T/v4b"
chmod g+w "$T/v4b/libexec/lib.sh"
run z; check "worktrees at other versions fold into one line" \
  '[ "$(rc)" = 126 ] && grep -q "2 other worktrees of $K at other versions" "$T/err" && ! grep -q "$T/v4" "$T/err"'
G -C "$K" worktree remove --force "$T/v4"; G -C "$K" worktree remove --force "$T/v4b"
G -C "$K" worktree move "$P/wt" "$W"; chmod 700 "$P"
run z; check "moved back: the worktree runs again" '[ "$(rc)" = 0 ] && grep -qx "RAN $K z" "$T/out"'
mkdir "$T/pinned"; G -C "$K" archive "$old" | tar -x -C "$T/pinned"
rm -rf "$K" "$W"
# A clone with no .git of its own: git never walks up to a parent repository,
# and the refusal names no git command for it.
G -C "$HOME" init -q; echo x > "$HOME/dot"; G -C "$HOME" add dot; G -C "$HOME" commit -qm dot
mktree "$K" 1.2.4
G -C "$HOME" worktree add -q --detach "$T/dotwt" HEAD; rm -f "$T/dotwt/dot"; cp -a "$T/pinned"/. "$T/dotwt"/; chmod -R go-w "$T/dotwt"
run z; check "a clone with no .git: a parent repository's worktree is never tried" \
  '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out" && ! grep -q "$T/dotwt" "$T/err"'
check "a clone with no .git: the refusal names no git worktree command" '! grep -q "worktree add" "$T/err"'
# An empty .git: the ceiling still stops git at the clone, short of the parent repository.
mkdir "$K/.git"
run z; check "a clone with an empty .git: a parent repository's worktree is never tried" \
  '[ "$(rc)" = 126 ] && ! grep -q RAN "$T/out" && ! grep -q "$T/dotwt" "$T/err"'
rm -rf "$K" "$T/dotwt" "$HOME/.git" "$HOME/dot" "$T/pinned"

if [ "$nskip" -gt 0 ]; then echo "$pass passed, $fail failed, $nskip SKIPPED ($skipped)"; else echo "$pass passed, $fail failed"; fi
[ "$fail" -eq 0 ]
