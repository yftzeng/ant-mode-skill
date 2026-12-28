#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# Tests gate-stdout.sh and its use by precommit.sh, in a throwaway repo built from
# the scripts beside this file.
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n     %s\n' "$1" "$2"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2] got [$3]"; fi; }

mkdir -p "$T/r/scripts" "$T/r/.ant"
cp "$SRC/gate-stdout.sh" "$SRC/lib-job-output.sh" "$SRC/logged.sh" "$SRC/detach.sh" "$T/r/scripts/"
G="$T/r/scripts/gate-stdout.sh"
# A fake gate: the guard first, then a check that leaves a mark.
cat > "$T/gate" <<X
#!/usr/bin/env bash
"$G" fake-gate || exit \$?
echo ran > "$T/mark"
echo "fake-gate: ALL GATES PASS"
X
chmod +x "$T/gate"

# @S-gate-stdout-001 @N-gate-stdout-001
rm -f "$T/mark"
"$T/gate" 2> "$T/err1" | cat > "$T/out1"; rc="${PIPESTATUS[0]}"
if [ "$rc" = 2 ] && [ ! -e "$T/mark" ] && [ ! -s "$T/out1" ] && grep -q 'scripts/logged.sh' "$T/err1" && grep -q 'fake-gate' "$T/err1"
then ok "@S-gate-stdout-001 a piped stdout is refused with rc 2 before any check"
else bad "@S-gate-stdout-001 a piped stdout is refused" "rc=$rc $(cat "$T/err1")"; fi
rm -f "$T/mark"
out="$("$T/gate" 2>/dev/null)"; rc=$?
if [ "$rc" = 2 ] && [ ! -e "$T/mark" ] && [ -z "$out" ]; then ok "@S-gate-stdout-001 a command substitution is refused too"
else bad "@S-gate-stdout-001 a command substitution is refused too" "rc=$rc out=$out"; fi

# @S-gate-stdout-002
rm -f "$T/mark"; "$T/gate" > "$T/o2" 2>&1; rc=$?
check "@S-gate-stdout-002 stdout in a file runs" "0 yes" "$rc $([ -e "$T/mark" ] && echo yes)"
rm -f "$T/mark"; echo x | "$T/gate" > "$T/o3" 2>&1; rc=$?
check "@S-gate-stdout-002 a pipe into stdin is not refused" "0 yes" "$rc $([ -e "$T/mark" ] && echo yes)"
rm -f "$T/mark"; LOGGED_DIR="$T/logged" "$T/r/scripts/logged.sh" g -- "$T/gate" > "$T/o4" 2>&1; rc=$?
check "@S-gate-stdout-002 under logged.sh it runs" "0 yes" "$rc $([ -e "$T/mark" ] && echo yes)"
rm -f "$T/mark"; export DETACH_DIR="$T/detach"
"$T/r/scripts/detach.sh" run g -- "$T/gate" > "$T/o5" 2>&1
"$T/r/scripts/detach.sh" wait g 60 >> "$T/o5" 2>&1; rc=$?
check "@S-gate-stdout-002 under detach.sh it runs" "0 yes" "$rc $([ -e "$T/mark" ] && echo yes)"
unset DETACH_DIR
if command -v script >/dev/null 2>&1; then
  rm -f "$T/mark"; script -qec "$T/gate" /dev/null > "$T/o6" 2>&1; rc=$?
  check "@S-gate-stdout-002 on a terminal it runs" "0 yes" "$rc $([ -e "$T/mark" ] && echo yes)"
else ok "@S-gate-stdout-002 on a terminal (script(1) absent: not run)"; fi

# @S-gate-stdout-003, only beside a precommit.sh: a repository whose gate is
# another command vendors this test but not precommit.sh (S-gate-stdout-004).
if [ ! -f "$SRC/precommit.sh" ]; then
  echo "SKIP @S-gate-stdout-003 (5 cases): no precommit.sh beside this test -- this repository's gate is another command"
else
cp "$SRC/precommit.sh" "$T/r/scripts/"
cat > "$T/r/scripts/one.test.sh" <<'X'
#!/usr/bin/env bash
echo "$PWD" > "$MARKFILE"
X
( cd "$T/r" && git init -q . && git add scripts && git -c user.email=t@t -c user.name=t commit -qm init ) >/dev/null 2>&1
run_pre() { # <key line> -> rc and whether the test ran, through a pipe
  printf '%slogs_dir=logs\n' "$1" > "$T/r/.ant/config"; rm -f "$T/mark3"
  ( cd "$T/r" && MARKFILE="$T/mark3" scripts/precommit.sh 2> "$T/e3" | cat > "$T/o3" ); echo "${PIPESTATUS[0]} $([ -e "$T/mark3" ] && echo ran || echo none)"
}
check "@S-gate-stdout-003 key on: piped precommit refused, nothing ran" "2 none" "$(cd "$T/r" && run_pre 'gate_refuse_pipe=on
')"
check "@S-gate-stdout-003 key off: piped precommit runs" "0 ran" "$(cd "$T/r" && run_pre 'gate_refuse_pipe=off
')"
check "@S-gate-stdout-003 key absent: piped precommit runs" "0 ran" "$(cd "$T/r" && run_pre '')"
r="$(run_pre 'gate_refuse_pipe=maybe
')"
if [ "${r%% *}" = 2 ] && [ "${r##* }" = none ] && grep -q 'gate_refuse_pipe' "$T/e3"; then ok "@S-gate-stdout-003 another value is refused naming the key"
else bad "@S-gate-stdout-003 another value is refused naming the key" "$r $(cat "$T/e3")"; fi
printf 'gate_refuse_pipe=on\nlogs_dir=logs\n' > "$T/r/.ant/config"
( cd "$T/r" && MARKFILE="$T/mark3" scripts/precommit.sh > "$T/o3" 2>&1 ); rc=$?
check "@S-gate-stdout-003 key on: precommit to a file runs" "0" "$rc"
fi

echo "gate-stdout: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
