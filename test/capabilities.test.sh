#!/usr/bin/env bash
# Feature capabilities: what ant-mode does where bash's companions are missing
# -- git, python3, the claude CLI, Claude Code itself. Each case runs the real
# script under a PATH that lacks one tool, built from the tools this machine has.
# Variables below are read inside the eval strings that check() runs.
# shellcheck disable=SC2034
set -uo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# A PATH of links to every tool on this machine's PATH except the named ones.
# Read by `sandbox`; the first PATH entry that has a name wins, as in a lookup.
sandbox() {
  local dir="$T/path-$1" d f n skip; shift
  mkdir -p "$dir"
  local IFS=:
  for d in $PATH; do
    [ -d "$d" ] || continue
    for f in "$d"/*; do
      n="${f##*/}"; skip=0
      # shellcheck disable=SC2254  # a glob on purpose: 'python*', 'git-*'
      for x in "$@"; do case "$n" in $x) skip=1 ;; esac; done
      [ "$skip" = 0 ] && [ -x "$f" ] && [ ! -e "$dir/$n" ] && ln -s "$f" "$dir/$n" 2>/dev/null
    done
  done
  printf '%s' "$dir"
}
NOPY="$(sandbox nopy 'python*')"
NOGIT="$(sandbox nogit git 'git-*')"
NOCLAUDE="$(sandbox noclaude claude)"
ALL="$(sandbox all)"
# The controls: a sandbox that hid nothing would make every case below vacuous.
check "control: the no-python PATH has no python3 and still has git" '! PATH="$NOPY" command -v python3 >/dev/null && PATH="$NOPY" command -v git >/dev/null'
check "control: the no-git PATH has no git and still has python3" '! PATH="$NOGIT" command -v git >/dev/null && PATH="$NOGIT" command -v python3 >/dev/null'
check "control: the no-claude PATH has no claude" '! PATH="$NOCLAUDE" command -v claude >/dev/null'

R="$T/repo"; mkdir -p "$R"; ( cd "$R" && git init -q . )
N="$T/norepo"; mkdir -p "$N"
ANT="$P/bin/ant"
# Read inside the eval strings below.
# shellcheck disable=SC2034
o="$T/out"

# ---------------------------------------------------------------- ant capabilities
# @S-capabilities-001
( cd "$R" && PATH="$ALL" CLAUDECODE=1 bash "$ANT" capabilities > "$o.full" 2>&1 ); rc=$?
check "capabilities: exits 0 with everything here" '[ "$rc" = 0 ]'
check "capabilities: one line per layer" \
  '[ "$(grep -cE "^(scripts|python|claude|hooks|bound) +(ok|off) " "$o.full")" = 5 ]'
if PATH="$ALL" command -v claude >/dev/null 2>&1 && { PATH="$ALL" command -v timeout >/dev/null 2>&1 || PATH="$ALL" command -v gtimeout >/dev/null 2>&1; }; then
  check "capabilities: with every tool the last line is full, and no layer is off" \
    '[ "$(tail -1 "$o.full")" = "ant capabilities: full" ] && ! grep -qE "^[a-z]+ +off " "$o.full"'
else
  ok "capabilities: (this machine lacks claude or timeout -- the full verdict is not asserted here)"
fi

# @S-capabilities-002
( cd "$R" && PATH="$NOPY" CLAUDECODE=1 bash "$ANT" capabilities > "$o.nopy" 2>&1 ); rc=$?
check "capabilities: without python3 it still exits 0" '[ "$rc" = 0 ]'
check "capabilities: without python3 the python layer is off and names its commands" \
  'grep -E "^python +off " "$o.nopy" | grep -q "ant usage" && grep -E "^python +off " "$o.nopy" | grep -q "ant backlog" && grep -E "^python +off " "$o.nopy" | grep -q "ant pending" && grep -E "^python +off " "$o.nopy" | grep -q "ant claude-batch"'
check "capabilities: ... and says the usage guard does not watch this session" \
  'grep -A1 -E "^python +off " "$o.nopy" | tail -1 | grep -qE "^  .*usage guard does not watch"'
check "capabilities: ... and the verdict names python" 'tail -1 "$o.nopy" | grep -qE "^ant capabilities: degraded \(.*python.*\)$"'

# @S-capabilities-003
( cd "$R" && PATH="$NOGIT" CLAUDECODE=1 bash "$ANT" capabilities > "$o.nogit" 2>&1 ); rc=$?
check "capabilities: without git it exits 0 and the scripts layer says git is missing" \
  '[ "$rc" = 0 ] && grep -qE "^scripts +off .*git is not installed" "$o.nogit"'
( cd "$N" && PATH="$ALL" CLAUDECODE=1 bash "$ANT" capabilities > "$o.norepo" 2>&1 ); rc=$?
check "capabilities: outside a repository it exits 0 and says so" \
  '[ "$rc" = 0 ] && grep -qE "^scripts +off .*not (in|inside) a (git )?repository" "$o.norepo"'
check "capabilities: ... with the loop by judgment, each step not run listed as not run" \
  'grep -A1 -E "^scripts +off " "$o.norepo" | tail -1 | grep -q "by judgment" && grep -A1 -E "^scripts +off " "$o.norepo" | tail -1 | grep -q "not run"'
check "capabilities: ... and the verdict names scripts" 'tail -1 "$o.norepo" | grep -qE "^ant capabilities: degraded \(.*scripts.*\)$" && tail -1 "$o.nogit" | grep -qE "degraded \(.*scripts.*\)$"'

# @S-capabilities-004
( cd "$R" && env -u CLAUDECODE -u CLAUDE_PLUGIN_ROOT PATH="$NOCLAUDE" bash "$ANT" capabilities > "$o.nocl" 2>&1 ); rc=$?
check "capabilities: without the claude CLI and outside Claude Code it exits 0" '[ "$rc" = 0 ]'
check "capabilities: ... the claude layer is off and names claude-batch and the reviewers" \
  'grep -E "^claude +off " "$o.nocl" | grep -q "ant claude-batch" && grep -E "^claude +off " "$o.nocl" | grep -qi "review"'
check "capabilities: ... the hooks layer is off and points to the adapter" \
  'grep -A1 -E "^hooks +off " "$o.nocl" | grep -q "references/harness.md"'
check "capabilities: ... and the verdict names both" 'tail -1 "$o.nocl" | grep -qE "degraded \(.*claude.*hooks.*\)$"'
# @N-capabilities-002
check "capabilities: a layer is never both ok and off, and never neither" \
  '[ "$(grep -cE "^(scripts|python|claude|hooks|bound) +(ok|off) " "$o.nocl")" = 5 ] && [ "$(grep -cE "^(scripts|python|claude|hooks|bound) " "$o.nocl")" = 5 ]'

# ---------------------------------------------------------------- the session start
# @S-capabilities-005
ROUTING_MAX=2048
# The line is for a session that is routed (feature routing): the user has it everywhere.
export CLAUDE_CONFIG_DIR="$T/claude"; mkdir -p "$CLAUDE_CONFIG_DIR/ant-mode"; echo routing=always > "$CLAUDE_CONFIG_DIR/ant-mode/config"
( cd "$R" && PATH="$ALL" bash "$P/hooks/session-start.sh" < /dev/null > "$o.ss-full" 2>&1 ); rc=$?
check "session-start: with git, python3 and a repository it prints no degraded line" '[ "$rc" = 0 ] && ! grep -q "^ant-mode here:" "$o.ss-full"'
( cd "$R" && PATH="$NOPY" bash "$P/hooks/session-start.sh" < /dev/null > "$o.ss-nopy" 2>&1 ); rc=$?
check "session-start: without python3 it exits 0 and names the layer in one line" \
  '[ "$rc" = 0 ] && [ "$(grep -c "^ant-mode here:" "$o.ss-nopy")" = 1 ] && grep "^ant-mode here:" "$o.ss-nopy" | grep -q "python off" && grep "^ant-mode here:" "$o.ss-nopy" | grep -q "ant capabilities"'
( cd "$R" && PATH="$NOGIT" bash "$P/hooks/session-start.sh" < /dev/null > "$o.ss-nogit" 2>&1 ); rc=$?
check "session-start: without git it exits 0 and names the scripts layer" \
  '[ "$rc" = 0 ] && grep "^ant-mode here:" "$o.ss-nogit" | grep -q "scripts off"'
( cd "$N" && PATH="$ALL" bash "$P/hooks/session-start.sh" < /dev/null > "$o.ss-norepo" 2>&1 ); rc=$?
check "session-start: outside a repository it exits 0 and names the scripts layer" \
  '[ "$rc" = 0 ] && grep "^ant-mode here:" "$o.ss-norepo" | grep -q "scripts off"'
check "session-start: the routing is still there, and the output stays within ${ROUTING_MAX} bytes" \
  'grep -q "ant-mode" "$o.ss-norepo" && grep -q "bin/ant" "$o.ss-norepo" && [ "$(wc -c < "$o.ss-norepo")" -le "$ROUTING_MAX" ] && [ "$(wc -c < "$o.ss-nopy")" -le "$ROUTING_MAX" ]'

# ---------------------------------------------------------------- claude-batch
# @S-capabilities-006
H="$T/home"; mkdir -p "$H"
( cd "$R" && HOME="$H" PATH="$NOCLAUDE" bash "$ANT" claude-batch --name j --budget-calls 1 --budget-tokens 1000 -- hi > "$o.cb" 2> "$o.cb-err" ); rc=$?
check "claude-batch: without the claude CLI it exits 2" '[ "$rc" = 2 ]'
check "claude-batch: ... with one plain line on stderr" \
  '[ "$(cat "$o.cb-err")" = "ant claude-batch: needs the claude CLI, which is not installed here" ]'
check "claude-batch: ... no Python error text and no ledger entry" \
  '! grep -q "Errno" "$o.cb" "$o.cb-err" && ! [ -s "$H/.claude/ant-usage/batch.jsonl" ]'
# ANT_CLAUDE_BIN names the binary elsewhere: that is "here", not "missing".
printf '#!/bin/sh\nexit 0\n' > "$T/fake-claude"; chmod +x "$T/fake-claude"
( cd "$R" && HOME="$H" PATH="$NOCLAUDE" ANT_CLAUDE_BIN="$T/fake-claude" bash "$ANT" claude-batch --name j --budget-calls 1 --budget-tokens 1000 -- hi > "$o.cb2" 2> "$o.cb2-err" ); rc=$?
check "claude-batch: a binary named by ANT_CLAUDE_BIN is not refused as missing" '! grep -q "needs the claude CLI" "$o.cb2-err"'

# ---------------------------------------------------------------- the hooks
# @S-capabilities-007 @N-capabilities-001
J='{"session_id":"11111111-test","cwd":"'"$R"'","hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"x"}}'
hook() { # <name> <path> <stdin> <cmd...>
  local name="$1" path="$2" input="$3"; shift 3
  ( cd "$R" && printf '%s' "$input" | HOME="$H" PATH="$path" "$@" > "$o.h-$name" 2>&1 ); echo $? > "$o.h-$name.rc"
}
# The stop hook reaches python3 only where the repository turned it on: without
# this line the no-python case would pass by never getting that far.
mkdir -p "$R/.ant"; printf 'review_stop_hook=on\n' > "$R/.ant/config"
hook pre-nopy   "$NOPY"  "$J" bash "$ANT" usage check
hook pre-nogit  "$NOGIT" "$J" bash "$ANT" usage check
hook ss-nopy    "$NOPY"  ""   bash "$P/hooks/session-start.sh"
hook ss-nogit   "$NOGIT" ""   bash "$P/hooks/session-start.sh"
hook stop-nopy  "$NOPY"  "{}" bash "$P/hooks/stop-pending.sh"
hook stop-nogit "$NOGIT" "{}" bash "$P/hooks/stop-pending.sh"
for h in pre-nopy pre-nogit ss-nopy ss-nogit stop-nopy stop-nogit; do
  check "hook $h: exits 0" '[ "$(cat "$o.h-$h.rc")" = 0 ]'
  check "hook $h: no denial and no error text" \
    '! grep -qiE "permissionDecision|Traceback|command not found|No such file|syntax error" "$o.h-$h"'
done

# ---------------------------------------------------------------- macOS's stubs
# @S-capabilities-009
# A Mac without the developer tools, rebuilt here: git and python3 exist in the
# "system directory", print the stub's text, ask to install (the marker) and fail.
STUB="$(sandbox stub git 'git-*' 'python*' xcode-select)"
for t in git python3; do
  printf '#!/bin/sh\necho started >> "%s"\necho "xcode-select: note: No developer tools were found, requesting install." >&2\nexit 1\n' "$T/stub-ran" > "$STUB/$t"
  chmod +x "$STUB/$t"
done
printf '#!/bin/sh\necho "xcode-select: error: Unable to get active developer directory." >&2\nexit 2\n' > "$STUB/xcode-select"; chmod +x "$STUB/xcode-select"
check "control: the stub git is found on PATH and fails when run" \
  'PATH="$STUB" command -v git >/dev/null && ! PATH="$STUB" git --version >/dev/null 2>&1 && [ -s "$T/stub-ran" ]'
: > "$T/stub-ran"
( cd "$N" && PATH="$STUB" ANT_STUB_DIR="$STUB" CLAUDECODE=1 bash "$ANT" capabilities > "$o.stub" 2>&1 ); rc=$?
check "stub: capabilities exits 0, scripts and python are off" \
  '[ "$rc" = 0 ] && grep -qE "^scripts +off " "$o.stub" && grep -qE "^python +off " "$o.stub"'
check "stub: ... and both name the developer tools" \
  '[ "$(grep -E "^(scripts|python) +off " "$o.stub" | grep -c "xcode-select --install")" = 2 ]'
check "stub: ... without the stub's own text" '! grep -q "requesting install" "$o.stub"'
shook() { # <name> <stdin> <cmd...>
  local name="$1" input="$2"; shift 2
  ( cd "$N" && printf '%s' "$input" | HOME="$H" PATH="$STUB" ANT_STUB_DIR="$STUB" "$@" > "$o.s-$name" 2>&1 ); echo $? > "$o.s-$name.rc"
}
shook pre  "$J"  bash "$ANT" usage check
shook ss   ""    bash "$P/hooks/session-start.sh"
shook stop "{}"  bash "$P/hooks/stop-pending.sh"
for h in pre ss stop; do
  check "stub hook $h: exits 0 and prints none of the stub's text" \
    '[ "$(cat "$o.s-$h.rc")" = 0 ] && ! grep -qiE "requesting install|developer tools were found|permissionDecision" "$o.s-$h"'
done
check "stub: the session start names both layers as off" 'grep "^ant-mode here:" "$o.s-ss" | grep -q "scripts off" && grep "^ant-mode here:" "$o.s-ss" | grep -q "python off"'
check "stub: no hook and no capabilities run started a stub (no install dialog)" '! [ -s "$T/stub-ran" ]'
# The developer tools installed: xcode-select -p succeeds, and the same paths count.
printf '#!/bin/sh\necho /Library/Developer/CommandLineTools\nexit 0\n' > "$STUB/xcode-select"
( cd "$N" && PATH="$STUB" ANT_STUB_DIR="$STUB" CLAUDECODE=1 bash "$ANT" capabilities > "$o.stub-ok" 2>&1 )
check "stub: where xcode-select -p succeeds the same python3 counts as present" 'grep -qE "^python +ok " "$o.stub-ok"'

# @S-routing-004
mkdir -p "$T/nogitrepo/.ant" "$T/nogitrepo/a/b"; : > "$T/nogitrepo/.ant/config"
( cd "$T/nogitrepo/a/b" && PATH="$NOGIT" CLAUDE_CONFIG_DIR="$T/none" bash "$P/hooks/session-start.sh" < /dev/null > "$o.ss-up" 2>&1 )
check "routing: without git, .ant/config in a directory above is found" 'grep -q "<EXTREMELY_IMPORTANT>" "$o.ss-up" && grep -q "scripts off" "$o.ss-up"'
( cd "$N" && PATH="$NOGIT" CLAUDE_CONFIG_DIR="$T/none" bash "$P/hooks/session-start.sh" < /dev/null > "$o.ss-none" 2>&1 )
check "routing: ... and where there is none it is not routed, and says nothing of missing tools" '! grep -q "EXTREMELY\|ant-mode here:" "$o.ss-none" && [ "$(wc -l < "$o.ss-none")" -eq 1 ]'

# ---------------------------------------------------------------- through a linked path
# @S-capabilities-012
ln -s "$P" "$T/plink"
real="$( cd "$P" && bash "$P/bin/ant" spec lint 2>&1 | tail -1 )"
linked="$( cd "$T/plink" && bash "$T/plink/bin/ant" spec lint 2>&1 | tail -1 )"
check "linked path: the control ran (the real path's verdict is a spec lint line)" 'case "$real" in "ant spec lint: "*) true ;; *) false ;; esac'
check "linked path: ant spec lint says the same through a symbolic link ($linked)" '[ "$linked" = "$real" ]'

# ---------------------------------------------------------------- temp files under TMPDIR
# @S-capabilities-013
mkdir -p "$T/own"
got="$( cd "$R" && TMPDIR="$T/own" bash -c '. "$1/libexec/lib.sh" && mktemp -d' _ "$P" )"
check "tmpdir: a temp directory is made under TMPDIR ($got)" 'case "$got" in "$T/own"/*) [ -d "$got" ] ;; *) false ;; esac'
got="$( cd "$R" && TMPDIR="$T/own" bash -c '. "$1/libexec/lib.sh" && mktemp' _ "$P" )"
check "tmpdir: ... and a temp file" 'case "$got" in "$T/own"/*) [ -f "$got" ] ;; *) false ;; esac'
got="$( cd "$R" && TMPDIR="$T/nowhere" bash -c '. "$1/libexec/lib.sh" && mktemp -d' _ "$P" 2>/dev/null )"; rc=$?
check "tmpdir: a TMPDIR that cannot be written to fails, nothing is made elsewhere" '[ "$rc" != 0 ] && [ -z "$got" ]'
got="$( cd "$R" && env -u TMPDIR bash -c '. "$1/libexec/lib.sh" && mktemp -d' _ "$P" )"
check "tmpdir: with TMPDIR unset the system's own place is used" '[ -d "$got" ]'; rmdir "$got" 2>/dev/null
got="$( cd "$R" && TMPDIR="$T/nowhere" bash -c '. "$1/libexec/lib.sh" && mktemp "$2/x.XXXXXX"' _ "$P" "$T/own" )"
check "tmpdir: a template the caller gives is used as given" 'case "$got" in "$T/own"/x.*) true ;; *) false ;; esac'

# ---------------------------------------------------------------- Apache Ant's ANT_HOME
# @S-capabilities-015
mkdir -p "$T/apache" "$T/ah/.ant"; ( cd "$T/ah" && git init -q . && printf 'review_tier3=sonnet\n' > .ant/config )
for v in "" "$T/apache"; do
  ( cd "$T/ah" && env -u ANT_HOME ${v:+ANT_HOME="$v"} bash "$P/hooks/session-start.sh" < /dev/null > "$o.ah-ss${v:+2}" 2>&1
    env -u ANT_HOME ${v:+ANT_HOME="$v"} bash "$P/libexec/ant-upstream.sh" lint > "$o.ah-up${v:+2}" 2>&1
    env -u ANT_HOME ${v:+ANT_HOME="$v"} bash -c '. "$1/libexec/lib.sh"; echo "$ANT_HOME"' _ "$P" > "$o.ah-lib${v:+2}" 2>&1 )
done
check "ANT_HOME: control: the session start names the reviewers" 'grep -q "^reviewers (" "$o.ah-ss"'
check "ANT_HOME: another program's changes nothing at session start" 'cmp -s "$o.ah-ss" "$o.ah-ss2"'
check "ANT_HOME: ... nor for lib.sh, nor for ant upstream" 'cmp -s "$o.ah-lib" "$o.ah-lib2" && cmp -s "$o.ah-up" "$o.ah-up2" && grep -q "OK" "$o.ah-up"'

# ---------------------------------------------------------------- a time limit without timeout(1)
# @S-capabilities-011
NOBOUND="$(sandbox nobound timeout gtimeout)"
NOPERL="$(sandbox noperl timeout gtimeout perl)"
check "control: the no-bound PATH has neither timeout nor gtimeout, and has perl" \
  '! PATH="$NOBOUND" command -v timeout >/dev/null && ! PATH="$NOBOUND" command -v gtimeout >/dev/null && PATH="$NOBOUND" command -v perl >/dev/null'
W="$P/libexec/within.pl"
export PERL_BADLANG=0
PATH="$NOBOUND" perl "$W" 5 bash -c 'exit 7'; rc=$?
check "within: a command that finishes in time returns its own status (7)" '[ "$rc" = 7 ]'
t0=$SECONDS; PATH="$NOBOUND" perl "$W" 1 bash -c 'sleep 30 & echo $! > "$0"; wait' "$T/kid"; rc=$?; el=$((SECONDS - t0))
check "within: past the limit the status is 124, soon after the limit (${el}s)" '[ "$rc" = 124 ] && [ "$el" -le 4 ]'
sleep 1
check "within: ... and the process it started is gone too" '! kill -0 "$(cat "$T/kid")" 2>/dev/null'
t0=$SECONDS; PATH="$NOBOUND" perl "$W" -k 1 1 bash -c 'trap "" TERM; sleep 30'; rc=$?; el=$((SECONDS - t0))
check "within: a command that ignores TERM is killed after the grace period, status 137 (${el}s)" '[ "$rc" = 137 ] && [ "$el" -le 5 ]'
PATH="$NOBOUND" perl "$W" -s KILL 1 sleep 30; rc=$?
check "within: -s KILL kills at the limit, status 137" '[ "$rc" = 137 ]'
PATH="$NOBOUND" perl "$W" 5 /nonexistent/command 2>/dev/null; rc=$?
check "within: a command that cannot be started is 127, not a pass" '[ "$rc" = 127 ]'
( cd "$R" && PATH="$NOBOUND" bash -c '. "$1/libexec/lib.sh" && have_bound && bounded 1 sleep 30' _ "$P" ); rc=$?
check "bounded: without timeout and gtimeout the limit holds through perl (124)" '[ "$rc" = 124 ]'
( cd "$R" && PATH="$NOBOUND" CLAUDECODE=1 bash "$ANT" capabilities > "$o.nobound" 2>&1 )
check "capabilities: bound is ok through perl" 'grep -E "^bound +ok " "$o.nobound" | grep -q "perl"'
( cd "$R" && PATH="$NOPERL" bash -c '. "$1/libexec/lib.sh" && ! have_bound && bounded 1 bash -c "exit 9"' _ "$P" ); rc=$?
check "bounded: with no perl either the command runs with no limit, its own status (9)" '[ "$rc" = 9 ]'
( cd "$R" && PATH="$NOPERL" CLAUDECODE=1 bash "$ANT" capabilities > "$o.noperl" 2>&1 )
check "capabilities: ... and bound is off" 'grep -qE "^bound +off " "$o.noperl" && tail -1 "$o.noperl" | grep -q "bound"'

# @S-capabilities-014
# bash 3.2 has no EPOCHREALTIME; unset, this bash has none either. Whole seconds
# make 0.3 s either 0 or 1000 ms, never in between.
ms="$( cd "$R" && bash -c '. "$1/libexec/lib.sh"; unset EPOCHREALTIME; a="$(now_ms)"; sleep 0.3; echo $(( $(now_ms) - a ))' _ "$P" 2>/dev/null )"
check "clock: without EPOCHREALTIME 0.3 s still reads as part of a second (${ms} ms)" '[ "${ms:-0}" -ge 250 ] && [ "$ms" -lt 950 ]'

# ---------------------------------------------------------------- nothing a stock macOS lacks
# @S-capabilities-010
scan=()
while IFS= read -r f; do scan+=("$f"); done < <(find "$P/bin" "$P/libexec" "$P/kit" "$P/hooks" "$P/plugins" -type f \( -name '*.sh' -o -name ant \) ! -name '*.test.sh' | sort)
check "macos scan: read ${#scan[@]} script(s), at least 20" '[ "${#scan[@]}" -ge 20 ]'
# Comment lines are prose, not code.
grep -nE '(^|[^a-zA-Z_])(mapfile|readarray)[[:space:]]|(declare|local|typeset)[[:space:]]+-[a-zA-Z]*A|\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?(,,|\^\^)\}' "${scan[@]}" 2>/dev/null \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' > "$T/bash4" || :
check "macos scan: no bash feature newer than 3.2" '! [ -s "$T/bash4" ] || { sed "s|$P/||" "$T/bash4" | cut -c1-160; false; }'
grep -nE '(^|[;&|(]|\$\(|then|do|else)[[:space:]]*timeout[[:space:]]' "${scan[@]}" 2>/dev/null \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -v 'command -v timeout' > "$T/bare-timeout" || :
check "macos scan: timeout is called only where the line first asks for it" '! [ -s "$T/bare-timeout" ] || { sed "s|$P/||" "$T/bare-timeout" | cut -c1-160; false; }'
# BSD sed writes \t in a replacement as the letter t; only printf makes a tab everywhere.
grep -nE "sed +(-[a-zA-Z]+ +)*[\"']s[|/,#][^\"']*\\\\t" "${scan[@]}" 2>/dev/null \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' > "$T/sed-tab" || :
check "macos scan: no sed expression writes a tab as \\t" '! [ -s "$T/sed-tab" ] || { sed "s|$P/||" "$T/sed-tab" | cut -c1-160; false; }'
# An empty branch in an extended regex ('a|b|') matches the empty line for GNU grep
# and every line for BSD grep. A literal \| is not a branch.
grep -nE "grep +(-[a-zA-Z]+ +)*-[a-zA-Z]*E[a-zA-Z]* +(-[a-zA-Z]+ +)*'([^'\\\\]|\\\\.)*(\\(\\||\\|\\)|\\|')" "${scan[@]}" 2>/dev/null \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' > "$T/empty-alt" || :
check "macos scan: no extended regex has an empty alternative" '! [ -s "$T/empty-alt" ] || { sed "s|$P/||" "$T/empty-alt" | cut -c1-160; false; }'
# In a UTF-8 locale bash 3.2 on macOS reads the first byte of a non-ASCII character
# right after $NAME as part of the name, and set -u stops the script. ${NAME} is safe.
# The suites run on that bash too, so they are scanned with the product.
LC_ALL=C grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[^[:print:][:space:]]' "${scan[@]}" "$P/ci.sh" "$P"/test/*.sh "$P"/kit/scripts/*.test.sh 2>/dev/null \
  | LC_ALL=C grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' > "$T/name-byte" || :
check "macos scan: no \$NAME is directly followed by a non-ASCII character" '! [ -s "$T/name-byte" ] || { sed "s|$P/||" "$T/name-byte" | cut -c1-100; false; }'

# ---------------------------------------------------------------- the skill and the adapter
# @S-capabilities-008
# Read inside the eval strings below.
# shellcheck disable=SC2034
S="$P/skills/ant-mode/SKILL.md"; HN="$P/skills/ant-mode/references/harness.md"
check "skill: names ant capabilities" 'grep -q "ant capabilities" "$S"'
check "skill: a command that cannot run is skipped, not retried, and reported as not run" \
  'grep -qi "skipped, not retried" "$S" && grep -qi "not run" "$S"'
check "adapter: references/harness.md exists and the skill points to it" '[ -f "$HN" ] && grep -q "references/harness.md" "$S"'
for name in "Agent" "SessionStart" "PreToolUse" "AskUserQuestion" "ant claude-batch"; do
  check "adapter: maps $name" 'grep -q "$name" "$HN"'
done
check "adapter: gives the one-line Skipped note" 'grep -q "^Skipped" "$HN" || grep -q "\`Skipped" "$HN"'

echo
if [ "$fail" = 0 ]; then echo "capabilities: OK ($pass checks)"; else echo "capabilities: FAILED ($fail of $((pass+fail)))"; exit 1; fi
