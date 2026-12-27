#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# Tests logged.sh (and the run_logged helper it wraps) in a throwaway repo built
# from the scripts beside this file, so it proves the kit AS SHIPPED. Pure bash,
# no network.
#
# The exit-status check matters most: a wrapper that swallows a failure is worse
# than none, because the caller then has a green light that was never earned.
set -Eeuo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
R="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$R" 2>/dev/null || :' EXIT
mkdir -p "$R/scripts" "$R/.ant"
cp "$SRC/lib-job-output.sh" "$SRC/logged.sh" "$R/scripts/"
LOGGED="$R/scripts/logged.sh"
LOGGED_DIR="$R/logs"; export LOGGED_DIR

pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n     %s\n' "$1" "$2"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }

# @S-logged-001 @N-logged-001 the exit status comes back, nothing is lost
rc=0; out="$("$LOGGED" okjob -- bash -c 'echo hello; exit 0' 2>&1)" || rc=$?
[ "$rc" = 0 ] && ok "@S-logged-001 a succeeding command returns 0" || bad "@S-logged-001 a succeeding command returns 0" "rc=$rc out=[$out]"
rc=0; out="$("$LOGGED" badjob -- bash -c 'echo noise; echo boom >&2; exit 42' 2>&1)" || rc=$?
[ "$rc" = 42 ] && ok "@S-logged-001 a failing command's own exit status comes back" || bad "@S-logged-001 a failing command's own exit status comes back" "rc=$rc"
grep -qx hello "$LOGGED_DIR/okjob.log" 2>/dev/null && ok "@S-logged-001 stdout is in the log" \
  || bad "@S-logged-001 stdout is in the log" "log=[$(cat "$LOGGED_DIR/okjob.log" 2>/dev/null)]"
grep -qx boom "$LOGGED_DIR/badjob.log" 2>/dev/null && ok "@S-logged-001 stderr is in the log too" \
  || bad "@S-logged-001 stderr is in the log too" "log=[$(cat "$LOGGED_DIR/badjob.log" 2>/dev/null)]"

# @S-logged-002 a digest, never a silence
big="$("$LOGGED" quiet -- bash -c 'for i in $(seq 1 500); do echo "line $i"; done' 2>&1)"
[ "$(printf '%s' "$big" | wc -l)" -lt 5 ] && ok "@S-logged-002 500 lines of output do not reach the terminal" \
  || bad "@S-logged-002 500 lines of output do not reach the terminal" "got $(printf '%s' "$big" | wc -l) lines"
[ "$(wc -l < "$LOGGED_DIR/quiet.log")" -eq 500 ] && ok "@S-logged-002 all 500 are in the log" \
  || bad "@S-logged-002 all 500 are in the log" "log has $(wc -l < "$LOGGED_DIR/quiet.log")"
grep -q "quiet.log" <<<"$big" && ok "@S-logged-002 the digest says where the rest went" || bad "@S-logged-002 the digest says where the rest went" "got: [$big]"
out="$("$LOGGED" verdict -- bash -c 'echo chatter; exit 0' 2>&1)"
grep -qE "✓|ok\b|passed" <<<"$out" && ok "@S-logged-002 a successful run says so" || bad "@S-logged-002 a successful run says so" "got: [$out]"
out="$("$LOGGED" loud -- bash -c 'for i in $(seq 1 100); do echo "step $i"; done; echo FATAL-MARKER; exit 3' 2>&1)" || true
grep -q FATAL-MARKER <<<"$out" && ok "@S-logged-002 on failure the tail of the log is shown" || bad "@S-logged-002 on failure the tail of the log is shown" "got: [$out]"

# @S-logged-003 progress
# A script file, not bash -c: run_logged echoes the command line, which would put
# the command's own text on the terminal.
cat > "$R/noisy.sh" <<'SH'
echo plain-chatter
echo "== phase one"
echo plain-chatter-again
echo "== phase two"
SH
out="$("$LOGGED" prog --progress '^== ' -- bash "$R/noisy.sh" 2>&1)" || true
grep -q "phase one" <<<"$out" && grep -q "phase two" <<<"$out" && ok "@S-logged-003 lines matching --progress reach the terminal" \
  || bad "@S-logged-003 lines matching --progress reach the terminal" "got: [$out]"
! grep -q "plain-chatter" <<<"$out" && ok "@S-logged-003 lines that do not match stay in the log" \
  || bad "@S-logged-003 lines that do not match stay in the log" "got: [$out]"

# @S-logged-004 bounded sink, checked arguments
old="$LOGGED_DIR/ancient.log"; : > "$old"; touch -d '30 days ago' "$old" 2>/dev/null || touch -t 200001010000 "$old"
"$LOGGED" sweeper -- true >/dev/null 2>&1 || true
[ ! -f "$old" ] && ok "@S-logged-004 a run sweeps logs past the retention window" || bad "@S-logged-004 a run sweeps logs past the retention window" "still there"
rc=0; "$LOGGED" 'bad name' -- true >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] && ok "@S-logged-004 a name that is not a plain file name is refused" || bad "@S-logged-004 a name that is not a plain file name is refused" "rc=$rc"
rc=0; "$LOGGED" noargs true >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] && ok "@S-logged-004 the command must follow --" || bad "@S-logged-004 the command must follow --" "rc=$rc"

echo "logged: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
