#!/usr/bin/env bash
# The SubagentStop stuck hook and ant workers, on fixture transcripts.
# @S-stuck-hook-001 @S-stuck-hook-002 @S-stuck-hook-003 @S-stuck-hook-004
# @S-stuck-hook-005 @S-stuck-hook-006 @N-stuck-hook-001 @N-stuck-hook-002
# shellcheck disable=SC2016 # check's strings are eval'd
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
HOOK="$HOME_DIR/hooks/subagent-stop.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'kill "$LIVE" 2>/dev/null; rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

export HOME="$T/home"; mkdir -p "$HOME"
R="$T/repo"; S="$T/scratch"; D="$T/detach"
mkdir -p "$R/.ant" "$R/sub" "$S" "$D"
printf 'stuck_hook=on\n' > "$R/.ant/config"
# A live pid that is not this shell, and a dead one.
sleep 300 & LIVE=$!
sh -c 'exit 0' & DEAD=$!; wait "$DEAD"

# Transcript lines.
j() { printf '%s\n' "$1"; }
prompt()  { j "{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"Your brief is $S/brief-t1.md. Write your status to $1.\"}}"; }
result()  { j "{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"x$RANDOM\",\"content\":\"$1\"}]}}"; }
notif()   { j "{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"<task-notification>\\n<task-id>$1</task-id>\\n<status>completed</status>\\n</task-notification>\"}}"; }
endturn() { j '{"type":"assistant","message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"Done."}]}}'; }
started() { result "detach: started '$1' -> $D/$1.log"; }

# hook <transcript> [agent id] [cwd] -> its stdout in $out, its status in $rc
hook() {
  local in; in="{\"hook_event_name\":\"SubagentStop\",\"cwd\":\"${3:-$R/sub}\",\"agent_id\":\"${2:-a1}\",\"agent_type\":\"ant-mode:ant-worker\",\"agent_transcript_path\":\"$1\",\"stop_hook_active\":false}"
  out="$(printf '%s' "$in" | bash "$HOOK" 2>"$T/err")"; rc=$?
}
blocks()  { [ "$rc" = 0 ] && grep -q '"decision": *"block"' <<<"$out"; }
silent()  { [ "$rc" = 0 ] && [ -z "$out" ]; }
reset()   { rm -rf "$R/.ant/work" "${D:?}"/* "${S:?}"/status-*; }

TX="$T/tx.jsonl"
# --- S-stuck-hook-002: its own job running
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"
: > "$D/j1.log"; echo "$LIVE" > "$D/j1.pid"
hook "$TX"
check "S-002 a running own job blocks" 'blocks'
check "S-002 the reason names the job, its log and the background wait" 'grep -q "j1" <<<"$out" && grep -qF "$D/j1.log" <<<"$out" && grep -qF "detach.sh wait j1" <<<"$out" && grep -qF "ant brief --status" <<<"$out"'
check "S-002 the reason says how long since the log grew" 'grep -qE "log grew [0-9]+ min ago" <<<"$out"'
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo "$DEAD" > "$D/j1.pid"
printf 'READY\n' > "$S/status-t1.md"
hook "$TX"
check "S-002 a dead supervisor without .rc is named, even with READY" 'blocks && grep -q "died without an exit status" <<<"$out"'
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"; echo 0 > "$D/j1.rc"
printf 'READY\n' > "$S/status-t1.md"; hook "$TX"
check "S-002 a job with its .rc and a final status lets the stop through" 'silent'
# Not its own: another worker's job in the same directory.
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"; echo "$LIVE" > "$D/other.pid"; printf 'READY\n' > "$S/status-t1.md"
hook "$TX"
check "S-002 a job this worker did not start is not its own" 'silent'

# --- S-stuck-hook-003: status not final
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"; hook "$TX"
check "S-003 a missing status file blocks, named missing" 'blocks && grep -qF "$S/status-t1.md" <<<"$out" && grep -q "missing" <<<"$out"'
check "S-003 the reason names the final first lines" 'grep -q "LANDED" <<<"$out" && grep -q "BLOCKED" <<<"$out" && grep -q "READY" <<<"$out"'
reset; { prompt "$S/status-t1.md"; started j2; endturn; } > "$TX"; echo "$DEAD" > "$D/j2.pid"; echo 3 > "$D/j2.rc"
printf 'working on it\nmore\n' > "$S/status-t1.md"; hook "$TX"
check "S-003 a first line not final blocks, naming it and the finished job's status" 'blocks && grep -q "working on it" <<<"$out" && grep -q "j2" <<<"$out" && grep -qE "exit(ed)? 3" <<<"$out"'
for first in "READY" "LANDED abc123" "BLOCKED load over 8" "# Status: t1 (2026-12-31T10:00Z)"; do
  reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"; printf '%s\nbody\n' "$first" > "$S/status-t1.md"; hook "$TX"
  check "S-003 first line '$first' lets the stop through" 'silent'
done
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"; printf 'READYISH\n' > "$S/status-t1.md"; hook "$TX"
check "S-003 READYISH is not READY" 'blocks'
# Deliberately reversed in review r2 (SEC-R2-1): stuck_status_ok= was a regex ("^DONE$"); a config
# regex can backtrack for minutes, so it is now a list of first words.
printf 'stuck_hook=on\nstuck_status_ok=DONE,SHIPPED\n' > "$R/.ant/config"; printf 'DONE today\n' > "$S/status-t1.md"; hook "$TX"
check "S-003 stuck_status_ok= is the list of final first words" 'silent'
printf 'READY\n' > "$S/status-t1.md"; hook "$TX"
check "S-003 stuck_status_ok= replaces the default words" 'blocks'
printf 'stuck_hook=on\nstuck_status_ok=^(\\w+\\s?)*$\n' > "$R/.ant/config"; printf 'BLOCKED waiting on the deploy queue for main busy claim!\n' > "$S/status-t1.md"; s=$SECONDS; hook "$TX"
check "N-001 a regex-looking stuck_status_ok= is a word, matched in no time (SEC-R2-1)" 'blocks && [ $((SECONDS - s)) -lt 3 ]'
printf 'stuck_hook=on\n' > "$R/.ant/config"

# --- S-stuck-hook-004: a live background task of its own
for bg in "Command running in background with ID: b1. Output is being written to: /tmp/x" \
          "Command was moved to the background (ID: b1) after running for 180s." \
          "Async agent launched successfully. agentId: b1 (internal ID)"; do
  reset; { prompt "$S/status-t1.md"; started j1; result "$bg"; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"
  hook "$TX"
  check "S-004 live: ${bg:0:30}... lets the stop through" 'silent'
done
reset; { prompt "$S/status-t1.md"; started j1; result "Command running in background with ID: b1. x"; notif b1; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"
hook "$TX"
check "S-004 a notified task no longer counts" 'blocks'
reset; { prompt "$S/status-t1.md"; result "Command running in background with ID: b1. x"; result "Command running in background with ID: b2. x"; notif b1; endturn; } > "$TX"
hook "$TX"
check "S-004 one of two notified: the other still lets it through" 'silent'

reset; { prompt "$S/status-t1.md"; result "x.jsonl:162 RES \\\"Command running in background with ID: b1. Output\\\""; endturn; } > "$TX"
hook "$TX"
check "S-004 a background id quoted mid-text (a grep of another transcript) is not its own" 'blocks'
reset; { prompt "$S/status-t1.md"; result "273:  echo detach: started 'j1' -> $D/j1.log"; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"; printf 'READY\n' > "$S/status-t1.md"
hook "$TX"
check "S-002 a detach line quoted mid-line is not its own job" 'silent'

# --- S-stuck-hook-005: bounded
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"
n=0; for _ in 1 2 3; do hook "$TX" a5; blocks && n=$((n+1)); done
hook "$TX" a5
check "S-005 three sends, then the fourth stop goes through" '[ "$n" = 3 ] && [ "$rc" = 0 ] && ! grep -q "\"decision\"" <<<"$out"'
check "S-005 the release says so, naming the status file" 'grep -q "systemMessage" <<<"$out" && grep -qF "status-t1.md" <<<"$out" && grep -q "3" <<<"$out"'
check "S-005 the counter lives under logs_dir/ant/stuck-hook" '[ -f "$R/.ant/work/logs/ant/stuck-hook/a5.n" ]'
hook "$TX" a6
check "S-005 another worker has its own count" 'blocks'
printf 'stuck_hook=on\nstuck_hook_max=1\n' > "$R/.ant/config"; hook "$TX" a7; hook "$TX" a7
check "S-005 stuck_hook_max=1 sends once" '! grep -q "\"decision\"" <<<"$out"'
reset; : > "$T/afile"; printf 'stuck_hook=on\nlogs_dir=%s/afile/logs\n' "$T" > "$R/.ant/config"; hook "$TX" a8
check "S-005 a counter that cannot be written lets the stop through" 'silent'
printf 'stuck_hook=on\n' > "$R/.ant/config"

# --- S-stuck-hook-001: off, and only for a worker
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"
printf 'review_stop_hook=on\n' > "$R/.ant/config"; hook "$TX"
check "S-001 without stuck_hook=on: silent" 'silent'
printf 'stuck_hook=onx\n' > "$R/.ant/config"; hook "$TX"
check "S-001 stuck_hook=onx is not on" 'silent'
printf 'stuck_hook=on\n' > "$R/.ant/config"
mkdir -p "$T/norepo"; hook "$TX" a1 "$T/norepo"
check "S-001 outside a repository: silent" 'silent'
{ j '{"type":"user","message":{"role":"user","content":"Review this diff and report."}}'; endturn; } > "$TX"; hook "$TX"
check "S-001 a sub-agent whose prompt names no status file: silent" 'silent'
{ prompt "$S/status-t1.md"; endturn; } > "$TX"
printf 'stuck_hook=on\nstuck_status_dir=%s/elsewhere\n' "$T" > "$R/.ant/config"; hook "$TX"
check "S-001 a status file outside stuck_status_dir: silent" 'silent'
printf 'stuck_hook=on\nstuck_status_dir=%s\n' "$S" > "$R/.ant/config"; hook "$TX"
check "S-001 a status file under stuck_status_dir: blocks" 'blocks'
printf 'stuck_hook=on\n' > "$R/.ant/config"
out="$(printf 'not json' | bash "$HOOK" 2>/dev/null)"; rc=$?
check "S-001 malformed input: silent, exit 0" 'silent'
mkdir -p "$T/nopy"; for c in bash dirname cat sed grep head; do ln -sf "$(command -v "$c")" "$T/nopy/$c"; done
out="$(printf '{"cwd":"%s","agent_transcript_path":"%s","agent_id":"a1"}' "$R" "$TX" | PATH="$T/nopy" bash "$HOOK" 2>/dev/null)"; rc=$?
check "S-001 without python3: silent, exit 0" 'silent'

# --- N-stuck-hook-001: files only, bounded reads, fails open
reset; mkfifo "$T/fifo.jsonl"; s=$SECONDS; hook "$T/fifo.jsonl"
check "N-001 a transcript that is a FIFO: silent, at once" 'silent && [ $((SECONDS - s)) -lt 5 ]'
{ prompt "$S/status-t1.md"; endturn; } > "$TX"; mkfifo "$S/status-t1.md"; s=$SECONDS; hook "$TX"
check "N-001 a status file that is a FIFO: silent, at once" 'silent && [ $((SECONDS - s)) -lt 5 ]'
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"; out="$(ANT_STUCK_TX_MAX=100 bash -c 'printf "%s" "$1" | bash "$2"' _ "{\"cwd\":\"$R\",\"agent_id\":\"a1\",\"agent_transcript_path\":\"$TX\"}" "$HOOK")"; rc=$?
check "N-001 a transcript over the cap: silent" 'silent'
big="$T/big.jsonl"; { prompt "$S/status-t1.md"; started j1; for _ in $(seq 1 4000); do result "$(head -c 3000 /dev/zero | tr '\0' a)"; done; endturn; } > "$big"
echo "$LIVE" > "$D/j1.pid"; s=$SECONDS; hook "$big"
check "N-001 a 12 MB transcript is read in seconds, and still blocks" 'blocks && [ $((SECONDS - s)) -lt 5 ]'
check "N-001 the hook starts no process but python3" '! grep -nE "subprocess|os\.system|os\.popen|os\.exec|urllib|socket" "$HOME_DIR/libexec/ant-workers.py"'

# Review r1 (opus security lens): an untrusted config, a long prompt, control bytes.
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"
printf 'stuck_hook=on\nstuck_hook_max=1000000\n' > "$R/.ant/config"
for _ in $(seq 1 12); do hook "$TX" a9; done
check "N-001 stuck_hook_max is capped at 10 sends (SEC-1)" '! grep -q "\"decision\"" <<<"$out" && [ "$(cat "$R/.ant/work/logs/ant/stuck-hook/a9.n")" = 10 ]'
mkdir -p "$T/outside"; printf 'stuck_hook=on\nlogs_dir=%s/outside\n' "$T" > "$R/.ant/config"; hook "$TX" a10
check "N-001 a logs_dir outside the repository gets no counter: the stop goes through (SEC-1)" 'silent && [ ! -e "$T/outside/ant" ]'
ln -s "$T/outside" "$R/linked"; printf 'stuck_hook=on\nlogs_dir=linked\n' > "$R/.ant/config"; hook "$TX" a11
check "N-001 a logs_dir linked outside the repository gets no counter (SEC-1)" 'silent && [ ! -e "$T/outside/ant" ]'
rm -f "$R/linked"; printf 'stuck_hook=on\n' > "$R/.ant/config"
long="$(printf '/a%.0s' $(seq 40000))"
{ j "{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":\"$long Write your status to $S/status-t1.md.\"}}"; endturn; } > "$TX"
# shellcheck disable=SC2034 # read by the check string below
s=$SECONDS; hook "$TX" a12
check "N-001 an 80 KB run of path characters in the prompt is read in seconds (SEC-2)" 'blocks && [ $((SECONDS - s)) -lt 3 ]'
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"; printf 'x\033]0;pwn\007y\n' > "$S/status-t1.md"; hook "$TX" a13
check "N-001 control bytes from the status file never reach the reason (SEC-3)" 'blocks && ! LC_ALL=C grep -q "$(printf "\033")" <<<"$out" && ! grep -q "\\\\u001b" <<<"$out"'
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo 0 > "$D/j1.pid"; printf 'READY\n' > "$S/status-t1.md"; hook "$TX" a14
check "N-001 a .pid of 0 is not a live process (SEC-5)" 'blocks && grep -q "died without an exit status" <<<"$out"'

# Review r1 (sonnet): the harness's other background forms, a hand-over with its job running, a long status file.
for bg in "Command did not complete within its 120s timeout and was moved to the background (ID: b1). Output is being written to: /tmp/x" \
          "partial output\nCommand did not complete within its 120s timeout and was moved to the background (ID: b1)." \
          "Monitor started (task b1, expires in 30m unless the source ends first)."; do
  reset; { prompt "$S/status-t1.md"; started j1; result "$bg"; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"
  hook "$TX" a20
  check "S-004 live (F1): ${bg:0:40}... lets the stop through" 'silent'
done
for first in "BLOCKED heavy slot held 130 min" "# Status: t1 (2026-12-31T10:00Z)"; do
  reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"; printf '%s\n' "$first" > "$S/status-t1.md"
  hook "$TX" a21
  check "S-002 a hand-over or BLOCKED with its job running lets the stop through (F2): $first" 'silent'
done
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"; printf 'LANDED abc\n' > "$S/status-t1.md"
hook "$TX" a22
check "S-002 LANDED while its own job still runs is sent back" 'blocks && grep -qF "detach.sh wait j1" <<<"$out"'
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"
{ printf 'still working\n'; head -c 9000 /dev/zero | tr '\0' x; printf '\n'; } > "$S/status-t1.md"; hook "$TX" a23
check "S-003 a status file over 4 KiB is read by its first line (F3)" 'blocks && grep -q "still working" <<<"$out"'
{ printf 'LANDED abc\n'; head -c 9000 /dev/zero | tr '\0' x; printf '\n'; } > "$S/status-t1.md"; echo 0 > "$D/j1.rc"; hook "$TX" a24
check "S-003 a long LANDED status file is final (F3)" 'silent'

# Review r2 (sonnet R2-1): a Monitor's event notification does not end it.
reset; { prompt "$S/status-t1.md"; result "Monitor started (task m1, expires in 30m unless the source ends first)."; endturn
  j '{"type":"user","message":{"role":"user","content":"<task-notification>\n<task-id>m1</task-id>\n<event>line 1</event>\n<status>completed</status>\n</task-notification>"}}'; endturn; } > "$TX"
hook "$TX" a30
check "S-004 a Monitor event notification leaves the Monitor live (R2-1)" 'silent'

# Review r2 (opus security lens).
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo "$DEAD" > "$D/j1.pid"; printf '7\033]0;x\007 junk\n' > "$D/j1.rc"
printf 'wip\n' > "$S/status-t1.md"; hook "$TX" a40
check "N-001 the reason carries no control byte and only the .rc's first word (SEC-R2-2)" 'blocks && grep -q "j1 exited 7" <<<"$out" && ! grep -q "junk" <<<"$out" && ! grep -qi "\\\\u001b" <<<"$out"'
reset; { prompt "$S/status-t1.md"; started j1; endturn; } > "$TX"; echo "$LIVE" > "$D/j1.pid"; printf 'LANDED abc\n' > "$S/status-t1.md"; hook "$TX" a41
check "S-002 LANDED with a running job is not told to overwrite its status with a hand-over (SEC-R2-3)" 'blocks && ! grep -q "ant brief --status" <<<"$out"'
reset; longp="/$(head -c 5000 /dev/zero | tr '\0' a)/status-t1.md"; { prompt "$longp"; endturn; } > "$TX"; hook "$TX" a42
check "S-001 a status path over 4096 characters is not a worker's (SEC-R2-5)" 'silent'

# Review r3 (opus security lens R3-1, sonnet L1 L2; R3-2).
reset; { prompt "$S/status-t1.md"; endturn; } > "$TX"; printf 'READY\n' > "$S/status-t1.md"
printf 'stuck_hook=on\nstuck_status_ok=\n' > "$R/.ant/config"; hook "$TX" a50
check "S-003 an empty stuck_status_ok= is the default list (R3-1)" 'silent'
printf 'stuck_hook=on\nstuck_status_ok=LANDED, READY\n' > "$R/.ant/config"; hook "$TX" a51
check "S-003 spaces around the words do not count (R3-1)" 'silent'
printf 'stuck_hook=on\nstuck_status_ok=DONE,SHIPPED\n' > "$R/.ant/config"; printf 'wip\n' > "$S/status-t1.md"; hook "$TX" a52
check "S-003 the reason names the words in effect (R3-1)" 'blocks && grep -q "DONE" <<<"$out" && grep -q "SHIPPED" <<<"$out" && ! grep -q "READY" <<<"$out"'
printf 'stuck_hook=on\n' > "$R/.ant/config"
reset; { prompt "$S/status-t1.md"; result "Command running in background with ID: b1. x"
  j '{"type":"user","message":{"role":"user","content":"<task-notification>\n<task-id>b1</task-id>\n<status>completed</status>\n<summary>printed <event> tags</summary>\n</task-notification>"}}'; endturn; } > "$TX"
hook "$TX" a53
check "S-004 the text <event> inside a summary does not keep a task live (R3-2)" 'blocks'

# --- N-stuck-hook-002: shipped in the plugin's hooks.json, settings untouched
check "N-002 hooks.json registers subagent-stop.sh for SubagentStop" 'python3 -c "import json,sys; h=json.load(open(sys.argv[1]))[\"hooks\"][\"SubagentStop\"]; assert any(\"subagent-stop.sh\" in x[\"command\"] for e in h for x in e[\"hooks\"])" "$HOME_DIR/hooks/hooks.json"'
check "N-002 no kit file writes a Claude Code settings file" '! grep -rlE "settings(\.local)?\.json" "$HOME_DIR/hooks" "$HOME_DIR/libexec/ant-workers.py" "$HOME_DIR/libexec/ant-workers.sh"'

# --- S-stuck-hook-006: ant workers
W="$T/claude/projects/p/sess/subagents"; mkdir -p "$W"; reset
{ prompt "$S/status-t1.md"; started j1; endturn; } > "$W/agent-aaa111.jsonl"; echo "$LIVE" > "$D/j1.pid"; : > "$D/j1.log"
{ prompt "$S/status-t2.md"; endturn; } > "$W/agent-bbb222.jsonl"; printf 'LANDED abc\n' > "$S/status-t2.md"
{ j '{"type":"user","message":{"role":"user","content":"Find the callers of f."}}'; endturn; } > "$W/agent-ccc333.jsonl"
# shellcheck disable=SC2034 # read by the check string below
before="$(ls -lR "$T" | cksum)"
out="$(bash "$ANT" workers --dir "$T/claude/projects" 2>&1)"; rc=$?
check "S-006 a worker that ended with its job running is named" 'grep -q "t1" <<<"$out" && grep -q "aaa111" <<<"$out" && grep -q "ended, job j1 still running" <<<"$out"'
check "S-006 the job line says how long since its log grew" 'grep -qE "j1 running, log grew [0-9]+ min ago" <<<"$out"'
check "S-006 STUCK verdict, exit 1" '[ "$rc" = 1 ] && tail -n 1 <<<"$out" | grep -q "^ant workers: STUCK -- 1 of 2 ended unfinished"'
check "S-006 a final worker gets no line, a non-worker is not counted" '! grep -q "bbb222" <<<"$out" && ! grep -q "ccc333" <<<"$out"'
check "S-006 it writes nothing" '[ "$before" = "$(ls -lR "$T" | cksum)" ]'
printf 'READY\n' > "$S/status-t1.md"; echo 0 > "$D/j1.rc"
out="$(bash "$ANT" workers --dir "$T/claude/projects" 2>&1)"; rc=$?
check "S-006 all final: OK, exit 0" '[ "$rc" = 0 ] && tail -n 1 <<<"$out" | grep -q "^ant workers: OK -- 2 workers, 2 final, none stuck"'
rm -f "$S/status-t1.md"; { prompt "$S/status-t1.md"; result "Command running in background with ID: b9. x"; endturn; } > "$W/agent-aaa111.jsonl"
out="$(bash "$ANT" workers --dir "$T/claude/projects" 2>&1)"; rc=$?
check "S-006 ended but waiting on its own background task: listed, not stuck" '[ "$rc" = 0 ] && grep -q "aaa111" <<<"$out" && grep -q "waiting on a background task" <<<"$out"'
printf 'x\033[31mred\n' > "$S/status-t1.md"; rm -f "$D/j1.rc"
out="$(bash "$ANT" workers --dir "$T/claude/projects" 2>&1)"; rc=$?
check "S-006 control bytes from a status file never reach the terminal (SEC-3)" '! LC_ALL=C grep -q "$(printf "\033")" <<<"$out"'
touch -t 202001010000 "$W"/agent-*.jsonl
out="$(bash "$ANT" workers --dir "$T/claude/projects" --hours 1 2>&1)"; rc=$?
check "S-006 --hours leaves out older transcripts" '[ "$rc" = 0 ] && tail -n 1 <<<"$out" | grep -q "0 workers"'

echo "stuck-hook: $pass passed, $fail failed"
[ "$fail" = 0 ]
