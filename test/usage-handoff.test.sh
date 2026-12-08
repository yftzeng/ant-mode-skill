#!/usr/bin/env bash
# The guard's long-agent rules: past usage_ctx_handoff the agent writes its
# status file and ends (S-usage-guard-043), the same wait or check repeated on
# a large context is polling (S-usage-guard-041), and a memory file loaded
# again from a second checkout is named (S-usage-guard-042). A single long
# blocking wait trips neither the hand-over nor the poll rule.
# shellcheck disable=SC2016,SC2034 # the check strings, and the variables they read, are eval'd later
set -uo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$P/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "0 passed, 0 failed -- python3 is not installed, ant usage is not under test"; exit 0; }

export HOME="$T/home" TZ=UTC
unset CLAUDE_CONFIG_DIR
NOW=1762700000
export ANT_USAGE_NOW="$NOW"
C="$HOME/.claude"; U="$C/ant-usage"
PROJ="$C/projects/-work-app"
mkdir -p "$PROJ" "$T/repo/.ant" "$T/main/.git" "$T/main/docs" "$T/wt"
REPO="$T/repo"; : > "$REPO/.ant/config"
echo "gitdir: $T/main/.git/worktrees/wt" > "$T/wt/.git"

# ctx <transcript> <context tokens>: one more call at that context
n=0
ctx() {
  n=$((n + 1))
  python3 -I -c 'import json,sys
from datetime import datetime, timezone
ts = datetime.fromtimestamp(float(sys.argv[3]) - 60, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
open(sys.argv[1], "a").write(json.dumps({"type": "assistant", "timestamp": ts, "message": {"id": "m" + sys.argv[4],
  "role": "assistant", "usage": {"input_tokens": int(sys.argv[2]), "cache_creation_input_tokens": 0,
  "cache_read_input_tokens": 0, "output_tokens": 0}}}) + "\n")' "$1" "$2" "$NOW" "$n"
}
# mem <transcript> <path>: a nested memory file attached
mem() {
  python3 -I -c 'import json,sys
open(sys.argv[1], "a").write(json.dumps({"type": "attachment", "attachment": {"type": "nested_memory",
  "path": sys.argv[2], "content": {"content": "the same rules"}}}) + "\n")' "$1" "$2"
}
# call <session> <transcript> <tool> <json tool_input> -- what the PreToolUse hook prints
call() {
  python3 -I -c 'import json,sys; print(json.dumps({"session_id": sys.argv[1], "transcript_path": sys.argv[2],
    "cwd": sys.argv[3], "hook_event_name": "PreToolUse", "tool_name": sys.argv[4], "tool_input": json.loads(sys.argv[5])}))' \
    "$1" "$2" "$REPO" "$3" "$4" | "$ANT" usage check > "$T/o" 2>&1
}
bash_() { call "$1" "$2" Bash "$(python3 -I -c 'import json,sys; print(json.dumps({"command": sys.argv[1]}))' "$3")"; }
denies() { grep -q '"permissionDecision": "deny"' "$T/o"; }
says() { grep -q -- "$1" "$T/o"; }
# Nothing said but that the account rule cannot see (no statusline snapshot here).
quiet() { ! grep -v "the account rule is unavailable" "$T/o" | grep -q .; }
ucfg() { mkdir -p "$U"; printf '%s\n' "$@" > "$U/config"; }

# ---------------------------------------------------------------- S-usage-guard-043
# @S-usage-guard-043 @S-usage-guard-003
# The warning band (defaults): above usage_ctx_warn (250000) the context rule says "finish the
# current item, then hand over"; above usage_ctx_handoff (300000) the handoff rule takes over.
H="$PROJ/h1.jsonl"; ctx "$H" 249000
call h1 "$H" Read '{"file_path": "/x"}'
check "band: at 249k, below usage_ctx_warn (default 250000), nothing is said" 'quiet || { cat "$T/o"; false; }'
B1="$PROJ/b1.jsonl"; ctx "$B1" 250001
call b1 "$B1" Read '{"file_path": "/x"}'
check "band: past 250k the context rule warns -- finish the current item, then hand over -- and nothing is denied" \
  'says "context per call is large" && says "(warn above 250,000)" && says "finish the current item, then hand over" && ! says "hand-over point" && ! denies || { cat "$T/o"; false; }'
B2="$PROJ/b2.jsonl"; ctx "$B2" 300000
call b2 "$B2" Read '{"file_path": "/x"}'
check "band: at 300k exactly it still only warns (the hand-over is above usage_ctx_handoff)" \
  'says "context per call is large" && ! says "hand-over point" || { cat "$T/o"; false; }'
B3="$PROJ/b3.jsonl"; ctx "$B3" 300001
call b3 "$B3" Read '{"file_path": "/x"}'
check "band: past 300k it hands over, and the context rule is quiet" \
  'says "past the hand-over point" && ! says "context per call is large" || { cat "$T/o"; false; }'
ctx "$H" 350000
call h1 "$H" Read '{"file_path": "/x"}'
check "handoff: past it (warn mode) the agent is told to write its status file with ant brief --status and end; nothing is denied" \
  'says "past the hand-over point" && says "brief --status > <scratchpad>/status-<task>.md" && says "end your run" && ! denies || { cat "$T/o"; false; }'
check "handoff: the context rule does not repeat it" '! says "context per call is large"'
ucfg usage_mode=block
bash_ h1 "$H" "make build"
check "handoff: in block mode any other call is denied, naming what is still allowed" \
  'denies && says "past the hand-over point" && says "allowed until you end: writing or reading a status\*.md file" || { cat "$T/o"; false; }'
call h1 "$H" Write '{"file_path": "/tmp/scratch/status-parser.md", "content": "x"}'
check "handoff: writing the status file is allowed" '! denies || { cat "$T/o"; false; }'
bash_ h1 "$H" "ant brief --status > /tmp/scratch/status-parser.md"
check "handoff: ant brief --status is allowed" '! denies || { cat "$T/o"; false; }'
call h1 "$H" SubagentHandback '{"message": "done; status in /tmp/scratch/status-parser.md"}'
check "handoff: reporting (SubagentHandback) is allowed" '! denies || { cat "$T/o"; false; }'
call h1 "$H" Edit '{"file_path": "/work/app/src/main.py", "old_string": "a", "new_string": "b"}'
check "handoff: editing any other file is denied" 'denies || { cat "$T/o"; false; }'
bash_ h1 "$H" "ant brief --status > /tmp/s.md; make build"
check "handoff: ant brief --status with another command is denied" 'denies || { cat "$T/o"; false; }'
bash_ h1 "$H" "bash scripts/deploy.sh --step 1; sleep 0"
check "handoff: a call that only holds a wait among other commands is no wait: denied (review CD r1)" 'denies || { cat "$T/o"; false; }'
bash_ h1 "$H" "make test 2>&1 | tail -f build.log"
check "handoff: a command piped into a wait is denied too" 'denies || { cat "$T/o"; false; }'
bash_ h1 "$H" "scripts/detach.sh wait build 3600"
check "handoff: one long blocking wait for a running job is allowed" '! denies || { cat "$T/o"; false; }'
bash_ h1 "$H" "scripts/detach.sh wait build 3600"
check "handoff: the same wait again is denied" 'denies || { cat "$T/o"; false; }'
bash_ h1 "$H" "scripts/detach.sh wait deploy 600"
check "handoff: a second, different wait is denied: one wait per hand-over (review CD r1)" 'denies || { cat "$T/o"; false; }'
"$ANT" usage ack --minutes 30 >/dev/null 2>&1
bash_ h1 "$H" "make build"
check "handoff: a bare ack does not cover it" 'denies || { cat "$T/o"; false; }'
"$ANT" usage ack --rule handoff >/dev/null 2>&1
bash_ h1 "$H" "make build"
check "handoff: the user's ack --rule handoff turns the deny into a warning" '! denies && says "would have paused" || { cat "$T/o"; false; }'
rm -f "$U/state/ack.json"
ucfg usage_mode=block usage_ctx_handoff=500000
bash_ h1 "$H" "make build"
check "handoff: the user's usage_ctx_handoff moves the point (350k is under 500k)" '! says "hand-over point" || { cat "$T/o"; false; }'
ucfg usage_mode=block
printf 'usage_ctx_handoff=900000\n' > "$REPO/.ant/config"
bash_ h1 "$H" "make build"
check "handoff: a repo's usage_ctx_handoff may only tighten it" 'denies && says "hand-over point" || { cat "$T/o"; false; }'
: > "$REPO/.ant/config"
"$ANT" brief --status > "$T/st" 2> "$T/st.err"; rc=$?
check "brief --status: the status file template -- goal, decisions, files touched, open items, the exact next step -- with the verdict on stderr only" \
  '[ "$rc" = 0 ] && for s in Goal Decisions "Files touched" "Open items" "Exact next step"; do grep -qx "## $s" "$T/st" || exit 1; done; ! grep -q "^ant brief" "$T/st" && grep -q "^ant brief --status: OK" "$T/st.err"'
"$ANT" brief > "$T/b" 2>&1
check "brief: says how to hand over" 'grep -q "^## Hand over" "$T/b" && grep -q "brief --status > <scratchpad>/status-<task>.md" "$T/b"'
rm -f "$U/config"

# ---------------------------------------------------------------- S-usage-guard-041
# @S-usage-guard-041
ucfg usage_ctx_handoff=900000
Q="$PROJ/q1.jsonl"; ctx "$Q" 350000
bash_ q1 "$Q" "sleep 30; tail -3 build.log"; o1="$(cat "$T/o")"
bash_ q1 "$Q" "sleep 30; tail -3 build.log"; o2="$(cat "$T/o")"
bash_ q1 "$Q" "sleep 30; tail -3 build.log"
check "poll: the same wait or check a third time in the last 10 calls on a context above usage_ctx_warn is named, with the way out" \
  '! grep -q "is polling" <<<"$o1$o2" && says "is polling on a large context" && says "the same wait or check 3 time(s)" && says "launch the job in the background and end the run" && says "one long blocking wait" && ! denies || { echo "$o1$o2"; cat "$T/o"; false; }'
W="$PROJ/q2.jsonl"; ctx "$W" 350000
bash_ q2 "$W" "scripts/detach.sh wait build 3600"
check "poll: a single long blocking wait is not polling" '! says "is polling" || { cat "$T/o"; false; }'
R="$PROJ/q3.jsonl"; ctx "$R" 100000
for i in 1 2 3; do bash_ q3 "$R" "sleep 30; tail -3 build.log"; done
check "poll: below usage_ctx_warn repeats are not named" '! says "is polling" || { cat "$T/o"; false; }'
I="$PROJ/q4.jsonl"; ctx "$I" 350000
for i in 1 2; do bash_ q4 "$I" "scripts/detach.sh status build"; call q4 "$I" Read '{"file_path": "/x"}'; done
bash_ q4 "$I" "scripts/detach.sh status build"
check "poll: other calls in between do not hide it" 'says "is polling" || { cat "$T/o"; false; }'
D="$PROJ/q5.jsonl"; ctx "$D" 350000
bash_ q5 "$D" "sleep 30"; bash_ q5 "$D" "sleep 31"; bash_ q5 "$D" "sleep 32"
check "poll: different waits are not the same wait" '! says "is polling" || { cat "$T/o"; false; }'
K="$PROJ/q6.jsonl"; ctx "$K" 350000
for i in 1 2 3; do call q6 "$K" TaskOutput '{"task_id": "b1"}'; done
check "poll: a wait tool repeated counts too" 'says "is polling" || { cat "$T/o"; false; }'
B="$PROJ/q7.jsonl"; ctx "$B" 350000
for i in 1 2 3; do bash_ q7 "$B" "make build"; done
check "poll: a command that is not a wait or a check is never polling" '! says "is polling" || { cat "$T/o"; false; }'
G="$PROJ/q8.jsonl"; ctx "$G" 350000
for i in 1 2 3; do bash_ q8 "$G" "git commit -m 'wait: sleep 5 then retry'"; done
check "poll: a commit message that says sleep is not a wait (commands, not text)" '! says "is polling" || { cat "$T/o"; false; }'
rm -f "$U/config"

# ---------------------------------------------------------------- S-usage-guard-042
# @S-usage-guard-042
M="$PROJ/d1.jsonl"; ctx "$M" 50000
mem "$M" "$T/main/CLAUDE.md"; mem "$M" "$T/main/docs/CLAUDE.md"
call d1 "$M" Read '{"file_path": "/x"}'
check "dupmem: memory files of one checkout are not named" 'quiet || { cat "$T/o"; false; }'
mem "$M" "$T/wt/CLAUDE.md"
call d1 "$M" Read '{"file_path": "/x"}'
check "dupmem: the same repository file loaded from a second checkout is named, with the way out" \
  'says "loaded again from a second checkout" && says "$T/wt/CLAUDE.md was loaded" && says "working directory in the worktree" && ! denies || { cat "$T/o"; false; }'
call d1 "$M" Read '{"file_path": "/x"}'
check "dupmem: once per load" 'quiet || { cat "$T/o"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
