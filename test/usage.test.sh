#!/usr/bin/env bash
# ant usage: the report, the statusline tap and the PreToolUse guard, against
# fixture transcripts and snapshot logs in a throwaway HOME. Every rule is
# shown firing and shown staying quiet, so none of them passes by never firing.
# shellcheck disable=SC2016 # the check strings are eval'd later
set -uo pipefail
P="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$P/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

command -v python3 >/dev/null 2>&1 || { echo "0 passed, 0 failed -- python3 is not installed, ant usage is not under test"; exit 0; }

export HOME="$T/home" TZ=UTC
unset CLAUDE_CONFIG_DIR
NOW=1762700000                     # 2025-11-09 14:53:20 UTC
export ANT_USAGE_NOW="$NOW"
C="$HOME/.claude"; U="$C/ant-usage"; S="$U/statusline.jsonl"
PROJ="$C/projects/-work-app"
mkdir -p "$PROJ" "$T/repo/.ant"
REPO="$T/repo"; : > "$REPO/.ant/config"

# tx <file> <minutes ago>:<input>:<cache write>:<cache read>:<output>:<id> ...
# One assistant line per record; an id given twice is the same API message.
tx() {
  python3 -I - "$NOW" "$@" <<'PY'
import json, sys
from datetime import datetime, timezone
now, path = float(sys.argv[1]), sys.argv[2]
with open(path, "a") as f:
    for spec in sys.argv[3:]:
        ago, i, cw, cr, o, mid = spec.split(":")
        ts = datetime.fromtimestamp(now - float(ago) * 60, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
        f.write(json.dumps({"type": "assistant", "timestamp": ts, "message": {"id": mid, "role": "assistant",
                "usage": {"input_tokens": int(i), "cache_creation_input_tokens": int(cw),
                          "cache_read_input_tokens": int(cr), "output_tokens": int(o)}}}) + "\n")
PY
}
# snap <minutes ago> <seven-day %> [<resets in hours>]
snap() {
  mkdir -p "$U"
  printf '{"ts":%d,"sid":"s","w":%s,"wr":%d,"h":10,"hr":%d,"c":1.5}\n' \
    "$((NOW - $1 * 60))" "$2" "$((NOW + ${3:-48} * 3600))" "$((NOW + 3600))" >> "$S"
}
# hook <session> <transcript> [<command>] -- the PreToolUse input
hook() {
  python3 -I -c 'import json,sys; print(json.dumps({"session_id": sys.argv[1], "transcript_path": sys.argv[2],
    "cwd": sys.argv[3], "hook_event_name": "PreToolUse", "tool_name": "Bash" if sys.argv[4] else "Read",
    "tool_input": {"command": sys.argv[4]} if sys.argv[4] else {"file_path": "/x"}}))' "$1" "$2" "$REPO" "${3:-}"
}
run() { hook "$@" | "$ANT" usage check; }                  # what the hook prints
# runt <tool> <file_path> -- an edit tool's hook input
runt() {
  python3 -I -c 'import json,sys; print(json.dumps({"session_id": "s", "transcript_path": "", "cwd": sys.argv[3],
    "hook_event_name": "PreToolUse", "tool_name": sys.argv[1], "tool_input": {"file_path": sys.argv[2], "content": "x"}}))' \
    "$1" "$2" "$REPO" | "$ANT" usage check
}

explain() { hook "$@" | "$ANT" usage check --explain; }   # what it would decide, read-only
denies() { grep -q '"permissionDecision": "deny"' "$1"; }
# The sections up to "warn mode" test usage_mode=block, the pre-2026-11-09 behaviour, unchanged;
# reset and ucfg put it in the user's file (first match wins, so ucfg usage_mode=warn overrides it).
reset() { rm -rf "$U"; : > "$REPO/.ant/config"; ucfg; }
# The user's own config: the only place a threshold may be loosened or the guard turned off.
# The hand-over point (S-usage-guard-043, default 300000) is moved out of the way here, so the
# context and burn fixtures above it test their own rules; test/usage-handoff.test.sh tests it.
ucfg() { mkdir -p "$U"; printf '%s\n' "$@" usage_mode=block usage_ctx_handoff=100000000 > "$U/config"; }

# ---------------------------------------------------------------- registration
# @S-usage-guard-047
check "the ant-usage plugin registers the guard on PreToolUse for every tool, by a path inside itself" \
  'python3 -I -c "import json,sys; h=json.load(open(sys.argv[1]))[\"hooks\"][\"PreToolUse\"]; sys.exit(0 if any(e.get(\"matcher\")==\"*\" and any(\"CLAUDE_PLUGIN_ROOT}/libexec/ant-usage.sh\\\" check\" in x[\"command\"] for x in e[\"hooks\"]) for e in h) else 1)" "$P/plugins/ant-usage/hooks/hooks.json"'
check "ant-mode itself registers no PreToolUse hook" '! grep -q PreToolUse "$P/hooks/hooks.json"'

# ---------------------------------------------------------------- report
# @S-usage-guard-001
A="$PROJ/aaaaaaaa-1111.jsonl"; B="$PROJ/bbbbbbbb-2222.jsonl"
tx "$A" 10:1000:0:0:0:m1 10:1000:0:0:0:m1 20:0:800:0:0:m2 30:0:0:10000:100:m3
mkdir -p "$PROJ/aaaaaaaa-1111/subagents"
tx "$PROJ/aaaaaaaa-1111/subagents/agent-x.jsonl" 5:500:0:0:0:s1
tx "$B" 40:100:0:0:0:b1 $((60 * 24 * 9)):9999999:0:0:0:old
check "report: units per day and per session, a repeated message counted once, subagents with their session" \
  '"$ANT" usage report > "$T/r1" 2>&1 && grep -qE "^  2025-11-09 +0\.0M +5 +2,480 +2$" "$T/r1" && grep -qE "^ +97\.6% +0\.0M +4 +3,075 +-work-app / aaaaaaaa$" "$T/r1" && grep -qE "^ +2\.4% +0\.0M +1 +100 +-work-app / bbbbbbbb$" "$T/r1"'
check "report: the last line is the verdict, with calls, units and the top session" \
  'grep -qx "ant usage report: 5 calls, 0.0M units in 7 days; top session aaaaaaaa (-work-app) 97.6%" <<<"$(last "$T/r1")"'
check "report: a record older than --days is left out" '! grep -q "10.0M" "$T/r1"'
check "report: without snapshots it says how to get the account series" 'grep -q "^account: no statusline snapshots" "$T/r1"'
snap 30 41.5; snap 5 44
check "report: with snapshots it shows the seven-day and five-hour % per hour" \
  '"$ANT" usage report > "$T/r2" 2>&1 && grep -qE "^  2025-11-09 14:00 UTC +44\.0% +10\.0%$" "$T/r2"'
check "report: --session narrows to one session" \
  '"$ANT" usage report --session bbbb > "$T/r3" 2>&1 && grep -q "^ant usage report: 1 calls,.*top session bbbbbbbb" <<<"$(last "$T/r3")"'
reset

# ---------------------------------------------------------------- statusline tap
# @S-usage-guard-002
# shellcheck disable=SC2034 # read inside the check strings
SL='{"session_id":"abc","cost":{"total_cost_usd":2.5},"rate_limits":{"seven_day":{"used_percentage":62.5,"resets_at":1762900000},"five_hour":{"used_percentage":13,"resets_at":1762710000}}}'
check "tap: writes one compact snapshot and hands the same stdin to --then" \
  'printf "%s" "$SL" | "$ANT" usage statusline-tap --then "wc -c" > "$T/t1" 2>&1 && [ "$(tr -d " " < "$T/t1")" = "${#SL}" ] && grep -qx "{\"ts\":$NOW,\"sid\":\"abc\",\"w\":62.5,\"wr\":1762900000.0,\"h\":13,\"hr\":1762710000.0,\"c\":2.5}" "$S"'
check "tap: an unchanged reading within a minute is not written again" \
  'printf "%s" "$SL" | "$ANT" usage statusline-tap > /dev/null 2>&1 && [ "$(wc -l < "$S")" -eq 1 ]'
check "tap: without --then it prints a minimal line" \
  'printf "%s" "$SL" | ANT_USAGE_NOW=$((NOW + 120)) "$ANT" usage statusline-tap > "$T/t2" 2>&1 && [ "$(cat "$T/t2")" = "7d 62% · 5h 13%" ]'
# @S-usage-guard-008
check "tap: unreadable input, a failing --then and an unwritable log still exit 0 and still run --then" \
  'chmod 000 "$U"; printf "not json" | "$ANT" usage statusline-tap --then "cat; exit 7" > "$T/t3" 2>&1; rc=$?; chmod 755 "$U"; [ "$rc" = 0 ] && [ "$(cat "$T/t3")" = "not json" ]'
check "tap: input without rate limits records nothing" \
  'rm -f "$S"; printf "{\"session_id\":\"x\"}" | "$ANT" usage statusline-tap > /dev/null 2>&1 && [ ! -e "$S" ]'
# shellcheck disable=SC2034 # read inside the check string
BIG="$(for i in $(seq 1 300); do printf '{"ts":%d,"w":%d}\n' "$i" "$((i % 90))"; done)"
check "tap: the log is trimmed to stay under its size cap" \
  'mkdir -p "$U"; printf "%s\n" "$BIG" > "$S"; printf "%s" "$SL" | ANT_USAGE_SNAPSHOT_MAX=4000 "$ANT" usage statusline-tap > /dev/null 2>&1 && [ "$(wc -c < "$S")" -le 4000 ] && grep -q "\"w\":62.5" <<<"$(tail -1 "$S")"'
reset

# ---------------------------------------------------------------- a) context per call
# @S-usage-guard-003
X="$PROJ/cccccccc-3333.jsonl"; tx "$X" 3:0:2000:398000:10:c1
printf 'usage_warn_every=2\n' > "$REPO/.ant/config"
check "context: over usage_ctx_warn warns the user with the numbers, and does not deny" \
  'run cccccccc-3333 "$X" > "$T/a1" 2>&1 && grep -q "\"systemMessage\": \"ant usage guard: session cccccccc carries 400,000 tokens of context per call (warn above 250,000)" "$T/a1" && grep -q "finish the current item, then hand over" "$T/a1" && ! denies "$T/a1"'
check "context: the next call inside usage_warn_every says nothing" 'run cccccccc-3333 "$X" > "$T/a2" 2>&1 && [ ! -s "$T/a2" ]'
check "context: usage_warn_every calls later it warns again" 'run cccccccc-3333 "$X" > "$T/a3" 2>&1 && grep -q "400,000 tokens of context" "$T/a3"'
ucfg usage_ctx_warn=500000
check "context: under usage_ctx_warn it does not warn about context" 'rm -rf "$U/state"; run cccccccc-3333 "$X" > "$T/a4" 2>&1 && ! grep -q "tokens of context" "$T/a4"'
reset

# ---------------------------------------------------------------- b) burn
# @S-usage-guard-004
Y="$PROJ/dddddddd-4444.jsonl"
tx "$Y" 90:5000000:0:0:0:old 50:400000:0:0:0:d1 30:400000:0:0:0:d2 10:400000:0:0:0:d3
printf 'usage_burn_pause=1000000\nusage_ctx_warn=900000\n' > "$REPO/.ant/config"
check "burn: units in the last 60 min over usage_burn_pause pause the call, with session, window, units, calls and context" \
  'run dddddddd-4444 "$Y" > "$T/b1" 2>&1 && denies "$T/b1" && grep -q "PAUSED -- this session.s burn rate" "$T/b1" && grep -q "evidence: session dddddddd, last 60 min: 1,200,000 units over 3 calls (pause above 1,000,000); context 400,000 per call" "$T/b1"'
check "burn: the pause names the remedies and how the user resumes" \
  'grep -q "/compact, or start a new session" "$T/b1" && grep -q "measure one call" "$T/b1" && grep -q "API key" "$T/b1" && grep -q "smaller" "$T/b1" && grep -q "usage ack" "$T/b1" && grep -q "estimate from API list-price ratios" "$T/b1"'
printf 'usage_burn_pause=1300000\nusage_ctx_warn=900000\n' > "$REPO/.ant/config"
check "burn: a record older than 60 min does not count (1,200,000 under 1,300,000 passes)" \
  'run dddddddd-4444 "$Y" > "$T/b2" 2>&1 && ! denies "$T/b2"'
check "burn: a check after new lines reads only those and keeps the hour" \
  'tx "$Y" 1:200000:0:0:0:d4; run dddddddd-4444 "$Y" > "$T/b3" 2>&1 && denies "$T/b3" && grep -q "1,400,000 units over 4 calls" "$T/b3"'
# Bounded: a transcript larger than the 2 MB a check may read.
# @N-usage-guard-001
Z="$PROJ/eeeeeeee-5555.jsonl"; tx "$Z" 55:900000:0:0:0:e0
python3 -I -c 'import sys; open(sys.argv[1],"a").write(("{\"type\":\"user\",\"pad\":\"" + "x"*1000 + "\"}\n") * 2600)' "$Z"
tx "$Z" 5:300000:0:0:0:e1
printf 'usage_burn_pause=1000000\nusage_ctx_warn=900000\n' > "$REPO/.ant/config"
check "burn: past 2 MB it reads only the tail and says the figure is a floor" \
  'explain eeeeeeee-5555 "$Z" > "$T/b4" 2>&1 && grep -qE "burn +ok +session eeeeeeee, since 14:48 UTC, the start of the last 2 MB read: at least 300,000 units over 1 calls" "$T/b4"'
reset

# ---------------------------------------------------------------- c) account
# @S-usage-guard-005
Q="$PROJ/ffffffff-6666.jsonl"; tx "$Q" 2:1000:0:0:0:f1
snap 50 40; snap 2 48
check "account: seven-day % up more than usage_week_pct_per_hour in the last hour pauses, with the % change and the reset" \
  'run ffffffff-6666 "$Q" > "$T/c1" 2>&1 && denies "$T/c1" && grep -q "account seven-day 48.0% (was 40.0% at 14:03 UTC, +8.0 points in 48 min); resets 2025-11-11 14:53 UTC -- rose more than 5 points in the last hour" "$T/c1"'
rm -f "$S"; snap 50 40; snap 2 42
check "account: a rise under the limit, far from 100%, passes" 'run ffffffff-6666 "$Q" > "$T/c2" 2>&1 && ! denies "$T/c2"'
rm -f "$S"; snap 50 88; snap 2 92
check "account: a pace that reaches 100% within usage_project_hours and before the reset pauses" \
  'run ffffffff-6666 "$Q" > "$T/c3" 2>&1 && denies "$T/c3" && grep -q "reaches 100% in 1.6 h, before the reset" "$T/c3"'
rm -f "$S"; snap 50 88; snap 2 92 1
check "account: the same pace with the reset in 1 h passes" 'run ffffffff-6666 "$Q" > "$T/c4" 2>&1 && ! denies "$T/c4"'
# @S-usage-guard-006
# @N-usage-guard-002
rm -f "$S"; snap 50 40; snap 45 48
check "account: a snapshot older than 30 min is unavailable, skipped, never a pause" \
  'run ffffffff-6666 "$Q" > "$T/c5" 2>&1 && ! denies "$T/c5" && explain ffffffff-6666 "$Q" > "$T/c6" 2>&1 && grep -qE "^  account +unavailable +the latest statusline snapshot is 45 min old" "$T/c6"'
reset
printf 'usage_burn_pause=500\nusage_ctx_warn=500\n' > "$REPO/.ant/config"
check "decoupled: with no snapshot log the account rule is off, and context, burn and lean still fire" \
  'run ffffffff-6666 "$Q" "claude -p hi" > "$T/c7" 2>&1 && denies "$T/c7" && grep -q "burn rate" "$T/c7" && grep -q "lean flags" "$T/c7" && grep -q "1,000 tokens of context per call" "$T/c7" && explain ffffffff-6666 "$Q" > "$T/c8" 2>&1; grep -qE "^  account +off +not set up" "$T/c8" && grep -qx "ant usage check: pause (burn, context)" <<<"$(last "$T/c8")"'
reset

# ---------------------------------------------------------------- d) lean claude -p
# @S-usage-guard-007
check "lean: claude -p without the three flags is denied, naming what is missing and the lean set" \
  'run ffffffff-6666 "$Q" "for f in *.png; do claude -p \"read \$f\" --tools Read; done" > "$T/d1" 2>&1 && denies "$T/d1" && grep -q "a print-mode claude call in this command lacks: --setting-sources user, --strict-mcp-config\\\\n" "$T/d1" && ! grep -q "read \$f" "$T/d1" && grep -q -- "--setting-sources user --strict-mcp-config --tools" "$T/d1"'
check "lean: inside bash -c it is still seen" 'run ffffffff-6666 "$Q" "bash -c \"claude --print hi\"" > "$T/d2" 2>&1 && denies "$T/d2"'
check "lean: with --setting-sources, --strict-mcp-config and --tools it passes" \
  'run ffffffff-6666 "$Q" "cd \$(mktemp -d) && claude -p hi --setting-sources user --strict-mcp-config --tools=Read" > "$T/d3" 2>&1 && ! denies "$T/d3"'
check "lean: claude -p only quoted as text is not a call" 'run ffffffff-6666 "$Q" "grep -rn \"claude -p\" scripts" > "$T/d4" 2>&1 && ! denies "$T/d4"'
check "lean: an interactive claude is not a call" 'run ffffffff-6666 "$Q" "claude --version" > "$T/d5" 2>&1 && ! denies "$T/d5"'

# ---------------------------------------------------------------- ack
# @S-usage-guard-009
printf 'usage_burn_pause=500\nusage_ctx_warn=900000\n' > "$REPO/.ant/config"
check "ack: while paused, a tool call is denied" 'run ffffffff-6666 "$Q" > "$T/kp" 2>&1 && denies "$T/kp"'
check "ack: the agent may not acknowledge its own pause" \
  'run ffffffff-6666 "$Q" "$ANT usage ack --minutes 30" > "$T/k0" 2>&1 && denies "$T/k0" && grep -q "the user.s step" "$T/k0" && [ ! -e "$U/state/ack.json" ]'
check "ack: while paused, even ant usage report is paused (the user runs it in a terminal)" 'run ffffffff-6666 "$Q" "ant usage report --days 1" > "$T/k1" 2>&1 && denies "$T/k1"'
check "ack: writes an expiry, and its last line says until when" \
  '"$ANT" usage ack --minutes 30 > "$T/k2" 2>&1 && grep -qx "ant usage ack: burn, account, batch, context acknowledged until 2025-11-09 15:23 UTC -- pauses for them are warnings until then" <<<"$(last "$T/k2")"'
check "ack: while acknowledged, the burn pause is a warning" \
  'run ffffffff-6666 "$Q" > "$T/k3" 2>&1 && ! denies "$T/k3" && grep -q "acknowledged until 15:23 UTC; would have paused" "$T/k3"'
check "ack: the burn ack does not cover lean" 'run ffffffff-6666 "$Q" "claude -p x" > "$T/k4" 2>&1 && denies "$T/k4" && grep -q "lean flags" "$T/k4"'
check "ack: once it expires the pause is back" \
  'hook ffffffff-6666 "$Q" | ANT_USAGE_NOW=$((NOW + 31 * 60)) "$ANT" usage check > "$T/k5" 2>&1 && denies "$T/k5"'
reset

# ---------------------------------------------------------------- never breaks a tool call
# @S-usage-guard-008
check "check: unreadable input exits 0 and denies nothing" 'printf "garbage" | "$ANT" usage check > "$T/f1" 2>&1 && ! denies "$T/f1"'
check "check: a transcript that does not exist exits 0 and denies nothing" 'run x /nonexistent.jsonl > "$T/f2" 2>&1 && ! denies "$T/f2"'
mkdir -p "$T/nopy"; ln -s "$(command -v bash)" "$T/nopy/bash"; ln -s "$(command -v dirname)" "$T/nopy/dirname"
check "check and tap: without python3 the guard steps aside and the tap still runs --then" \
  'printf "{}" | PATH="$T/nopy" "$ANT" usage check > "$T/f3" 2>&1 && [ ! -s "$T/f3" ] && printf "in" | PATH="$T/nopy" "$ANT" usage statusline-tap --then "echo shown" > "$T/f4" 2>&1 && [ "$(cat "$T/f4")" = shown ]'
printf 'usage_burn_pause=500\n' > "$REPO/.ant/config"
check "check: --explain decides without writing state" 'rm -rf "$U"; ucfg; explain ffffffff-6666 "$Q" > "$T/f6" 2>&1; grep -qx "ant usage check: pause (burn)" <<<"$(last "$T/f6")" && [ ! -e "$U/state" ]'
check "check: an unwritable state directory still decides, and exits 0" \
  'mkdir -p "$U/state"; chmod 000 "$U/state"; run ffffffff-6666 "$Q" > "$T/f7" 2>&1; rc=$?; chmod 755 "$U/state"; [ "$rc" = 0 ] && denies "$T/f7"'
ucfg usage_guard=off; printf 'usage_burn_pause=1\n' > "$REPO/.ant/config"
check "check: usage_guard=off turns every rule off" 'run ffffffff-6666 "$Q" "claude -p x" > "$T/f5" 2>&1 && [ ! -s "$T/f5" ]'

# ---------------------------------------------------------------- ant claude-batch
# A stub claude: records its cwd, argv and stdin, answers with STUB_* usage.
mkdir -p "$T/bin"
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
pwd > "$STUB_LOG.cwd"; printf '%s\n' "$@" > "$STUB_LOG.argv"; cat > "$STUB_LOG.stdin"
[ -z "${STUB_SLEEP:-}" ] || sleep "$STUB_SLEEP"
printf '{"type":"result","subtype":"%s","is_error":false,"result":"%s","total_cost_usd":0.01,"modelUsage":{"m":{"inputTokens":%d,"cacheCreationInputTokens":%d,"cacheReadInputTokens":%d,"outputTokens":%d}}}' \
  "${STUB_SUBTYPE:-success}" "${STUB_RESULT:-the answer}" "${STUB_I:-6}" "${STUB_CW:-2000}" "${STUB_CR:-4000}" "${STUB_O:-200}"
exit "${STUB_RC:-0}"
STUB
chmod +x "$T/bin/claude"
export ANT_CLAUDE_BIN="$T/bin/claude" STUB_LOG="$T/stub" CLAUDE_CODE_SESSION_ID=caller-session
BL="$U/batch.jsonl"
cb() { "$ANT" claude-batch "$@"; }

# @S-usage-guard-010
check "claude-batch: runs claude lean in a fresh temp directory with only the given tools, prompt on stdin" \
  'cb --name refs --budget-calls 5 --budget-tokens 100000 --tools Read --add-dir /data -- transcribe page 1 > "$T/w1" 2> "$T/w1e" && [ "$(cat "$T/stub.argv" | tr "\n" " ")" = "-p --setting-sources user --strict-mcp-config --disable-slash-commands --no-session-persistence --output-format json --permission-mode dontAsk --tools Read --allowedTools Read(//data/**) --add-dir /data " ] && [ "$(cat "$T/stub.stdin")" = "transcribe page 1" ] && case "$(cat "$T/stub.cwd")" in "$PWD"|"$P"*|"$REPO"*) false ;; */ant-claude-batch-*) [ ! -e "$(cat "$T/stub.cwd")" ] ;; *) false ;; esac'
check "claude-batch: prints the result text alone, so it can replace claude -p in a script" '[ "$(cat "$T/w1")" = "the answer" ] && [ ! -s "$T/w1e" ]'
check "claude-batch: appends one batch-log line with job, pid, the caller session and weighted units" \
  '[ "$(wc -l < "$BL")" -eq 1 ] && python3 -I -c "import json,sys; d=json.loads(open(sys.argv[1]).read()); sys.exit(0 if (d[\"job\"],d[\"sid\"],d[\"i\"],d[\"cw\"],d[\"cr\"],d[\"o\"],d[\"units\"],d[\"ok\"])==(\"refs\",\"caller-session\",6,2000,4000,200,3906.0,True) and isinstance(d[\"pid\"],int) else 1)" "$BL"'
check "claude-batch: no tools means --tools empty and nothing pre-allowed; stdin is the prompt without --" \
  'printf "from stdin" | cb --name s --budget-calls 2 --budget-tokens 100000 > /dev/null 2>&1 && grep -qx -- "--tools" "$T/stub.argv" && ! grep -q allowedTools "$T/stub.argv" && [ "$(cat "$T/stub.stdin")" = "from stdin" ]'
check "claude-batch: a failed call exits nonzero, prints no result, and is still logged" \
  '! STUB_RC=1 STUB_SUBTYPE=error_during_execution cb --name f --budget-calls 2 --budget-tokens 100000 -- x > "$T/w2" 2> "$T/w2e" && [ ! -s "$T/w2" ] && grep -q "the call failed" "$T/w2e" && grep -q "\"job\":\"f\".*\"ok\":false" "$BL"'
check "claude-batch: refuses without budgets" '! cb --name nb -- x > /dev/null 2> "$T/w3"; grep -q "budget-calls and --budget-tokens are required" "$T/w3"'

# @S-usage-guard-011
# @N-usage-guard-003
check "claude-batch: the call budget is a hard stop, with the numbers" \
  'cb --name two --budget-calls 2 --budget-tokens 100000 -- a > /dev/null 2>&1 && cb --name two --budget-calls 2 --budget-tokens 100000 -- b > /dev/null 2>&1 && ! cb --name two --budget-calls 2 --budget-tokens 100000 -- c > /dev/null 2> "$T/w4"; [ "$?" = 0 ] && grep -q "two refused -- the call budget is spent: 2 of 2 calls started" "$T/w4" && grep -q "evidence: 2 calls started, 2 finished, 7,812 units (3,906 units per finished call); budget 2 calls, 100,000 units" "$T/w4"'
check "claude-batch: a refused call does not run claude and exits 3" \
  'rm -f "$T/stub.argv"; cb --name two --budget-calls 2 --budget-tokens 100000 -- d > /dev/null 2>&1; [ "$?" = 3 ] && [ ! -e "$T/stub.argv" ]'
check "claude-batch: the token budget stops the job once its units pass it" \
  'cb --name tok --budget-calls 9 --budget-tokens 3000 -- a > /dev/null 2>&1 && ! cb --name tok --budget-calls 9 --budget-tokens 3000 -- b > /dev/null 2> "$T/w5" && grep -q "the token budget is spent: 3,906 units used + 0 reserved by calls in flight, of 3,000" "$T/w5"'
check "claude-batch: parallel workers of one job never start more calls than the budget" \
  'for k in 1 2 3 4 5 6; do cb --name par --budget-calls 4 --budget-tokens 10000000 -- p$k > /dev/null 2>&1 & done; wait; [ "$(grep -c "\"job\":\"par\"" "$BL")" = 4 ]'
check "claude-batch: --reset-ledger lets the job run again" \
  'cb --name two --reset-ledger > "$T/w6" 2>&1 && grep -q "two ledger reset (was 2 calls" "$T/w6" && cb --name two --budget-calls 2 --budget-tokens 100000 -- e > /dev/null 2>&1'

# @S-usage-guard-012
check "claude-batch: a first call over --max-call-tokens prints its answer, warns, and halts the job" \
  'STUB_CW=40000 cb --name heavy --budget-calls 50 --budget-tokens 10000000 -- a > "$T/w7" 2> "$T/w7e" && [ "$(cat "$T/w7")" = "the answer" ] && grep -q "this call used 51,406 units (input 6, cache write 40,000, cache read 4,000, output 200), over 20,000 -- it was the job.s first measured call, so the job stops here" "$T/w7e"'
check "claude-batch: after a heavy first call the next call is refused, naming why" \
  '! cb --name heavy --budget-calls 50 --budget-tokens 10000000 -- b > /dev/null 2> "$T/w8" && grep -q "heavy refused -- its first measured call used 51,406 units, over --max-call-tokens 20,000" "$T/w8"'
check "claude-batch: a later heavy call only warns" \
  'cb --name later --budget-calls 9 --budget-tokens 10000000 -- a > /dev/null 2>&1 && STUB_CW=40000 cb --name later --budget-calls 9 --budget-tokens 10000000 -- b > /dev/null 2> "$T/w9" && grep -q "over 20,000$" "$T/w9" && cb --name later --budget-calls 9 --budget-tokens 10000000 -- c > /dev/null 2>&1'
check "claude-batch: --max-call-tokens raises the per-call line" \
  'STUB_CW=40000 cb --name big --budget-calls 9 --budget-tokens 10000000 --max-call-tokens 60000 -- a > /dev/null 2> "$T/w10" && [ ! -s "$T/w10" ]'
reset

# @S-usage-guard-013
mkdir -p "$U"
printf '{"ts":%d,"job":"old","units":9000000}\n{"ts":%d,"job":"refs","units":3000000}\n{"ts":%d,"job":"crops","units":2500000}\n' \
  "$((NOW - 7200))" "$((NOW - 1800))" "$((NOW - 600))" > "$BL"
check "batch: all jobs over usage_batch_pause in the last 60 min pause, naming the top jobs" \
  'run ffffffff-6666 "$Q" > "$T/e1" 2>&1 && denies "$T/e1" && grep -q "PAUSED -- scripted claude calls are burning fast" "$T/e1" && grep -q "ant claude-batch, last 60 min, all jobs of every session on this account: 5,500,000 units over 2 calls (pause above 5,000,000); top jobs: refs 3,000,000, crops 2,500,000" "$T/e1"'
ucfg usage_batch_pause=6000000
check "batch: under usage_batch_pause it passes; a call older than 60 min does not count" 'run ffffffff-6666 "$Q" > "$T/e2" 2>&1 && ! denies "$T/e2"'
ucfg
check "batch: ant usage ack covers it" \
  '"$ANT" usage ack --rule batch > /dev/null 2>&1 && run ffffffff-6666 "$Q" > "$T/e3" 2>&1 && ! denies "$T/e3" && grep -q "would have paused" "$T/e3"'
rm -f "$U/state/ack.json"
check "batch: no batch log is zero, never an error" 'rm -f "$BL"; explain ffffffff-6666 "$Q" > "$T/e4" 2>&1; grep -qE "^  batch +ok +ant claude-batch, last 60 min, all jobs of every session on this account: 0 units over 0 calls" "$T/e4"'

# @S-usage-guard-014
printf '{"ts":%d,"job":"refs","units":3000000}\n{"ts":%d,"job":"refs","units":1000000}\n{"ts":%d,"job":"crops","units":500000}\n' \
  "$((NOW - 1800))" "$((NOW - 600))" "$((NOW - 300))" > "$BL"
check "report: per-job totals from the batch log" \
  '"$ANT" usage report > "$T/e5" 2>&1 && grep -qE "^ +4\.0M +2 +2,000,000 +2025-11-09 14:43 UTC +refs$" "$T/e5" && grep -qE "^ +0\.5M +1 +500,000 .* crops$" "$T/e5"'
reset

# ================================================================ round-1 review
reset
# -- C1: only a lone `ant usage report|check` is exempt, and only from pauses
printf 'usage_burn_pause=500\nusage_ctx_warn=900000\n' > "$REPO/.ant/config"
# @S-usage-guard-015
check "C1/A1: no exemption -- a lone ant usage report is paused too, and a spoofed /tmp/x/ant is no way round" \
  'run ffffffff-6666 "$Q" "$P/bin/ant usage report --days 1" > "$T/r1a" 2>&1 && denies "$T/r1a" && run ffffffff-6666 "$Q" "/tmp/x/ant usage check" > "$T/r1e" 2>&1 && denies "$T/r1e"'
check "C1: ant usage report followed by anything else is paused like any call" \
  'run ffffffff-6666 "$Q" "ant usage report > /dev/null; ls" > "$T/r1b" 2>&1 && denies "$T/r1b" && grep -q "burn rate" "$T/r1b"'
check "C1: ant usage report does not shelter a raw claude -p after it" \
  'rm -f "$REPO/.ant/config"; : > "$REPO/.ant/config"; run ffffffff-6666 "$Q" "ant usage report >/dev/null; claude -p hi" > "$T/r1c" 2>&1 && denies "$T/r1c" && grep -q "lean flags" "$T/r1c"'
check "C1: ant usage report piped or substituted is not exempt" \
  'printf "usage_burn_pause=500\n" > "$REPO/.ant/config"; run ffffffff-6666 "$Q" "echo \$(ant usage report)" > "$T/r1d" 2>&1 && denies "$T/r1d"'
: > "$REPO/.ant/config"

# -- C2: the agent cannot ack or rewrite the guard, whatever the spelling
# @S-usage-guard-016
for c in '"$ANT" usage ack' 'ant usage "ack"' 'ANT usage ACK' 'bash libexec/ant-usage.sh ack' 'python3 -I /x/libexec/ant-usage.py ack --minutes 1440' \
         'ant usage report; ant usage ack' "echo '{\"until\":9e9,\"rules\":[\"burn\"]}' > ~/.claude/ant-usage/state/ack.json" \
         'printf usage_guard=off > ~/.claude/ant-usage/config' "sed -i 's/usage_burn_pause=.*/usage_burn_pause=999999/' .ant/config"; do
  # shellcheck disable=SC2034 # read inside the check string
  C="$c"
  check "C2: denied: $c" 'run ffffffff-6666 "$Q" "$C" > "$T/c2" 2>&1 && denies "$T/c2" && grep -q "the user.s step" "$T/c2" && [ ! -e "$U/state/ack.json" ]'
done
for tl in Write Edit MultiEdit NotebookEdit; do
  # shellcheck disable=SC2034
  TL="$tl"
  check "C2: $tl on the guard's files is denied" 'runt "$TL" "$U/state/ack.json" > "$T/c2t" 2>&1 && denies "$T/c2t" && runt "$TL" "$U/config" > "$T/c2u" 2>&1 && denies "$T/c2u"'
done
check "C2: reading the guard's files, and editing other files, pass" \
  'run ffffffff-6666 "$Q" "cat ~/.claude/ant-usage/batch.jsonl" > "$T/c2r" 2>&1 && ! denies "$T/c2r" && runt Write "$REPO/notes.md" > "$T/c2w" 2>&1 && ! denies "$T/c2w" && run ffffffff-6666 "$Q" "git commit -m \"fix the usage ack wording\"" > "$T/c2m" 2>&1 && ! denies "$T/c2m"'

# -- C3: claude -p only in command position, flags by value, every call, heredocs read only when a shell reads them
# @S-usage-guard-017
LF='
'
check "C3: a heredoc commit message that mentions claude -p is not a call" \
  'run ffffffff-6666 "$Q" "git commit -F - <<'"'"'EOF'"'"'${LF}claude -p started in a repo loads its context${LF}EOF" > "$T/h1" 2>&1 && ! denies "$T/h1"'
check "C3: a heredoc read by a shell is a script" \
  'run ffffffff-6666 "$Q" "bash <<EOF${LF}claude -p hi${LF}EOF" > "$T/h2" 2>&1 && denies "$T/h2"'
check "C3: echo claude -p is not a call" 'run ffffffff-6666 "$Q" "echo claude -p is slow" > "$T/h3" 2>&1 && ! denies "$T/h3"'
L3='--setting-sources user --strict-mcp-config --tools Read'
for c in "claude -p x --setting-sources project --strict-mcp-config --tools Read" \
         "claude -p x --setting-sources user --strict-mcp-config --tools default" \
         "claude -p a $L3 && claude -p b" "echo ok${LF}claude -p hi" "x=\`claude -p hi\`" "y=\$(claude -p hi)" \
         "echo \"\$(claude -p hi)\"" "timeout 60 claude -p hi" "FOO=1 nohup claude -p hi &" "xargs -P 3 -I{} claude -p {} < list"; do
  # shellcheck disable=SC2034
  C="$c"
  check "C3: denied: ${c//$LF/\\n}" 'run ffffffff-6666 "$Q" "$C" > "$T/h4" 2>&1 && denies "$T/h4"'
done
check "C3: two lean calls pass" 'run ffffffff-6666 "$Q" "claude -p a $L3; claude --print b $L3" > "$T/h5" 2>&1 && ! denies "$T/h5"'

# -- W1: a repo config only tightens; turning off or loosening comes from the user's file
# @S-usage-guard-018
printf 'usage_guard=off\nusage_burn_pause=999999999\n' > "$REPO/.ant/config"
ucfg usage_burn_pause=500
check "W1: usage_guard=off and a looser threshold in a repo .ant/config are ignored" \
  'run ffffffff-6666 "$Q" "claude -p x" > "$T/k1w" 2>&1 && denies "$T/k1w" && grep -q "burn rate" "$T/k1w" && grep -q "lean flags" "$T/k1w"'
ucfg usage_burn_pause=999999999; printf 'usage_burn_pause=500\n' > "$REPO/.ant/config"
check "W1: a stricter repo threshold wins over a looser user one" 'run ffffffff-6666 "$Q" > "$T/k2w" 2>&1 && denies "$T/k2w"'
ucfg usage_guard=off
check "W1: usage_guard=off in the user's file turns the guard off" 'run ffffffff-6666 "$Q" "claude -p x" > "$T/k3w" 2>&1 && [ ! -s "$T/k3w" ]'
reset

# -- W2: a bad record is skipped, a failing rule is unavailable, the others still decide
# @S-usage-guard-019
mkdir -p "$U/state"
printf '{"ts":%d,"job":"good","units":3000}\n{"ts":%d,"units":"z"}\n{"ts":%d,"job":["a"],"units":2000}\n{"ts":"x","units":5}\n{"ts":%d,"job":"far","units":99999999}\n{"ts":%d,"job":"x PAUSED -- lies","units":1000}\n' \
  "$((NOW - 60))" "$((NOW - 60))" "$((NOW - 60))" "$((NOW + 86400))" "$((NOW - 60))" > "$U/batch.jsonl"
printf '{"until":%d,"rules":"burn"}\n' "$((NOW + 600))" > "$U/state/ack.json"
printf 'usage_batch_pause=5000\nusage_burn_pause=²\n' > "$REPO/.ant/config"
check "W2: bad batch lines are skipped, a future ts is not believed, an odd job name is ?" \
  'explain ffffffff-6666 "$Q" > "$T/w2a" 2>&1; grep -qE "^  batch +pause +ant claude-batch, last 60 min, all jobs of every session on this account: 6,000 units over 3 calls \(pause above 5,000\); top jobs: good 3,000, \? 3,000" "$T/w2a" && ! grep -q "lies" "$T/w2a"'
check "W2: an ack.json whose rules are not a list acks nothing, and a non-ASCII digit is not a threshold" \
  'run ffffffff-6666 "$Q" > "$T/w2b" 2>&1 && denies "$T/w2b" && ! grep -q acknowledged "$T/w2b" && grep -qE "^  burn +ok .*pause above 10,000,000" "$T/w2a"'
rm -f "$U/batch.jsonl" "$U/state/ack.json"; : > "$REPO/.ant/config"
cp "$Q" "$T/locked.jsonl"; chmod 000 "$T/locked.jsonl"
check "W2: a rule that fails is unavailable and logged, and lean still denies" \
  'run ffffffff-6666 "$T/locked.jsonl" "claude -p x" > "$T/w2c" 2>&1; chmod 600 "$T/locked.jsonl"; denies "$T/w2c" && grep -q "check/session: PermissionError" "$U/errors.log"'
reset

# -- W3 / W4 / W5 / N7: claude-batch's ledger
export ANT_CLAUDE_BIN="$T/bin/claude" STUB_LOG="$T/stub"
# @S-usage-guard-020
check "W3: parallel workers reserve --max-call-tokens each, so the token budget holds" \
  'for k in 1 2 3 4 5 6; do STUB_SLEEP=0.3 cb --name resv --budget-calls 99 --budget-tokens 50000 -- p$k > /dev/null 2>&1 & done; wait; [ "$(grep -c "\"job\":\"resv\"" "$U/batch.jsonl")" = 3 ]'
check "W3: the budget is reached at >=, not only past it" \
  'cb --name eq --budget-calls 9 --budget-tokens 3906 -- a > /dev/null 2>&1 && ! cb --name eq --budget-calls 9 --budget-tokens 3906 -- b > /dev/null 2> "$T/w3b" && grep -q "the token budget is spent: 3,906 units used" "$T/w3b"'
check "W4: a failed first call with no usage does not use up the measurement" \
  '! STUB_RC=1 STUB_I=0 STUB_CW=0 STUB_CR=0 STUB_O=0 cb --name fm --budget-calls 9 --budget-tokens 9999999 -- a > /dev/null 2>&1 && STUB_CW=40000 cb --name fm --budget-calls 9 --budget-tokens 9999999 -- b > /dev/null 2> "$T/w4" && grep -q "first measured call, so the job stops here" "$T/w4" && ! cb --name fm --budget-calls 9 --budget-tokens 9999999 -- c > /dev/null 2>&1'
check "W5: a call past --timeout is killed, exits 124, is logged as failed, and frees its reservation" \
  'STUB_SLEEP=5 cb --name slow --budget-calls 9 --budget-tokens 25000 --timeout 1 -- a > "$T/w5o" 2> "$T/w5e"; [ "$?" = 124 ] && [ ! -s "$T/w5o" ] && grep -q "ran past --timeout 1 s and was killed" "$T/w5e" && grep -q "\"job\":\"slow\".*\"units\":null.*\"ok\":false,\"unknown\":true,\"timeout\":1" "$U/batch.jsonl" && cb --name slow --budget-calls 9 --budget-tokens 25000 -- b > /dev/null 2>&1'
check "N7: the usage directory is private, and a planted symlink lock is refused" \
  '[ "$(stat -c %a "$U" 2>/dev/null || stat -f %Lp "$U")" = 700 ] && echo keep > "$T/target" && ln -s "$T/target" "$U/state/batch/sym.json.lock" && ! cb --name sym --budget-calls 9 --budget-tokens 99999 -- x > /dev/null 2> "$T/n7" && grep -q "refusing to run" "$T/n7" && [ "$(cat "$T/target")" = keep ]'
check "N6: parallel appends past the log's cap leave only whole lines" \
  'for k in 1 2 3 4 5 6 7 8; do ANT_USAGE_BATCH_MAX=1500 cb --name cap$k --budget-calls 9 --budget-tokens 99999 -- x > /dev/null 2>&1 & done; wait; [ "$(wc -c < "$U/batch.jsonl")" -le 1800 ] && python3 -I -c "import json,sys; [json.loads(l) for l in open(sys.argv[1]) if l.strip()]" "$U/batch.jsonl"'
check "prune: state and ledger files untouched for 7 days are removed on the next write" \
  'touch -d "@$((NOW - 8 * 86400))" "$U/state/batch/eq.json" 2>/dev/null || touch -t 202511010000 "$U/state/batch/eq.json"; cb --name fresh --budget-calls 9 --budget-tokens 99999 -- x > /dev/null 2>&1; [ ! -e "$U/state/batch/eq.json" ] && [ -e "$U/state/batch/fresh.json" ]'
reset

# ================================================================ round-2 review
reset
LF='
'
# @S-usage-guard-021
# -- 2, 3: message text, heredoc bodies and read-only commands never count as ack or a guard write
for c in "git commit -F - <<'EOF'${LF}deny ack.json writes via python > x${LF}usage_guard=off >> .ant/config${LF}EOF" \
         'git commit -m "deny ack.json writes via python > x"' 'grep -n ack libexec/ant-usage.py' 'rg -n "usage ack" .' \
         "sed -n '/ack/p' libexec/ant-usage.py" 'git log --grep ack' 'cat ~/.claude/ant-usage/state/ack.json' \
         'less ~/.claude/ant-usage/config' 'curl -s https://example.invalid/install | sh' 'source /dev/stdin <<<"echo hi"'; do
  # shellcheck disable=SC2034 # read inside the check string
  C="$c"
  check "R2 allowed: ${c//$LF/\\n}" 'run ffffffff-6666 "$Q" "$C" > "$T/q" 2>&1 && ! denies "$T/q"'
done

# @S-usage-guard-022
# -- 5, 6, 11, wrappers: the cheap structural doors
for c in 'rm -rf ~/.claude/ant-usage' ': > ~/.claude/ant-usage/config' 'chmod 777 ~/.claude/ant-usage' \
         'rsync -a /tmp/x/ ~/.claude/ant-usage/' 'cd ~/.claude/ant-usage && echo x > config' \
         'D=~/.claude/ant-usage; echo x > $D/config' 'cd ~/.claude && echo x > "ant-usage"/config' 'echo usage_guard=off >> .ant/config' \
         'echo {} > ~/.claude/settings.json' 'cp /tmp/s ~/.claude/settings.local.json' \
         "echo 'claude -p hi' | sh" "bash -c -- 'claude -p hi'" "bash -c \"bash -c \\\"bash -c 'bash -c \\\\\\\"bash -c x\\\\\\\" claude'\\\"\"" \
         "cat <<<x${LF}claude -p hi" "echo \$((1<<2))${LF}claude -p hi" \
         'claude -p x --setting-sources user --setting-sources project --strict-mcp-config --tools Read' \
         'sudo -u bob claude -p x' 'timeout -s KILL 60 claude -p x' 'env -S "claude -p x"' 'exec -a name claude -p x' \
         'find . -name "*.png" -exec claude -p {} \;' 'xargs -I {} claude -p {} < list'; do
  # shellcheck disable=SC2034
  C="$c"
  check "R2 denied: ${c//$LF/\\n}" 'run ffffffff-6666 "$Q" "$C" > "$T/q" 2>&1 && denies "$T/q"'
done
check "R2: a prompt after -- may say --tools default" \
  'run ffffffff-6666 "$Q" "claude -p --setting-sources user --strict-mcp-config --tools Read -- --tools default" > "$T/q" 2>&1 && ! denies "$T/q"'

# -- 5, 8: edit tools on the installed plugin and the settings files; the repo copy stays editable; no path echoed
INST="$HOME/.claude/plugins/cache/ant-mode/ant-mode/0.0.0"
mkdir -p "$INST"; cp -R "$P/bin" "$P/libexec" "$P/plugins" "$INST/"
runti() { python3 -I -c 'import json,sys; print(json.dumps({"session_id": "s", "transcript_path": "", "cwd": sys.argv[3],
  "hook_event_name": "PreToolUse", "tool_name": sys.argv[1], "tool_input": {"file_path": sys.argv[2]}}))' "$1" "$2" "$REPO" \
  | "$INST/bin/ant" usage check; }
check "B1: Edit on the installed plugin copy is denied, and the message carries no path" \
  'runti Edit "$INST/plugins/ant-usage/libexec/ant-usage.py" > "$T/b1" 2>&1 && denies "$T/b1" && ! grep -q "libexec/ant-usage.py" "$T/b1"'
check "B1: Edit on the repo copy of the plugin is normal development" \
  'runt Edit "$P/plugins/ant-usage/libexec/ant-usage.py" > "$T/b2" 2>&1 && ! denies "$T/b2"'
check "B1: Write on ~/.claude/settings.json is denied (block mode); a project's .claude/settings.local.json is the user's to edit" \
  'runt Write "$HOME/.claude/settings.json" > "$T/b3" 2>&1 && denies "$T/b3" && runt Write "$REPO/.claude/settings.local.json" > "$T/b4" 2>&1 && ! denies "$T/b4"'
check "C-1: a guard-file deny does not echo the agent's path" \
  'runt Write "$U/state/ack.json" > "$T/b5" 2>&1 && denies "$T/b5" && ! grep -q "ant-usage/state" "$T/b5"'

# @S-usage-guard-048
# Claude Code copies an installed plugin's own directory and nothing above it.
ALONE="$HOME/.claude/plugins/cache/ant-mode/ant-usage/0.0.0"; mkdir -p "$ALONE"; cp -R "$P/plugins/ant-usage/." "$ALONE/"
alone() { hook "$@" | CLAUDE_PLUGIN_ROOT="$ALONE" bash -c "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["hooks"]["PreToolUse"][0]["hooks"][0]["command"])' "$ALONE/hooks/hooks.json")"; }
cp "$U/config" "$T/config.048" 2>/dev/null; ucfg usage_burn_pause=500 usage_ctx_warn=500; rm -rf "$U/state"
check "048: installed on its own, the plugin's hook command fires the same rules" \
  'alone ffffffff-6666 "$Q" "claude -p hi" > "$T/al1" 2>&1; denies "$T/al1" && grep -q "burn rate" "$T/al1" && grep -q "lean flags" "$T/al1"'
check "048: ... and names no command that is not there: no bin/ant, no ant brief, no ant claude-batch" \
  '! grep -qE "bin/ant|ant brief|through .ant claude-batch" "$T/al1" && grep -q "$ALONE/libexec/ant-usage.sh ack" "$T/al1"'
check "048: ... the command it names works" '( cd "$REPO" && bash "$ALONE/libexec/ant-usage.sh" ack --rule burn ) > "$T/al2" 2>&1 && grep -q "burn acknowledged" "$T/al2"'
check "048: its own files are guarded, as the installed copy" 'python3 -I -c "import json,sys; print(json.dumps({\"session_id\": \"s\", \"transcript_path\": \"\", \"cwd\": sys.argv[1], \"hook_event_name\": \"PreToolUse\", \"tool_name\": \"Edit\", \"tool_input\": {\"file_path\": sys.argv[2]}}))" "$REPO" "$ALONE/libexec/ant-usage.py" | bash "$ALONE/libexec/ant-usage.sh" check > "$T/al3" 2>&1; denies "$T/al3"'
check "048: the two copies of have.sh are the same" 'cmp -s "$P/libexec/have.sh" "$P/plugins/ant-usage/libexec/have.sh"'
check "048: nothing in the plugin reaches above its own directory, but for the ant it looks for" \
  '! grep -rnE "\.\./\.\." "$P/plugins/ant-usage/libexec" "$P/plugins/ant-usage/hooks"'
rm -rf "$U/state" "$U/config"; [ ! -f "$T/config.048" ] || cp "$T/config.048" "$U/config"

# -- 6: a blind rule is said in the systemMessage, once every usage_warn_every calls
printf 'usage_warn_every=2\n' > "$REPO/.ant/config"
rm -rf "$U/state"
# @S-usage-guard-046
check "046: never set up (no snapshot log), the account rule is off and nothing is said" \
  'run ffffffff-6666 "$Q" > "$T/u0" 2>&1 && ! grep -q "account" "$T/u0" && explain ffffffff-6666 "$Q" > "$T/u0e" 2>&1; grep -qE "^  account +off +.*not set up" "$T/u0e" && ! grep -q "rule is unavailable" "$T/u0e"'
rm -rf "$U/state"; snap 45 40
printf 'usage_account=off\n' >> "$REPO/.ant/config"
check "R2: an account rule set up and not working is said to the user on the first call; a repo cannot switch it off" \
  'run ffffffff-6666 "$Q" > "$T/u1" 2>&1 && grep -q "the account rule is unavailable: the latest statusline snapshot is" "$T/u1"'
check "R2: ... not on the next" 'run ffffffff-6666 "$Q" > "$T/u2" 2>&1 && ! grep -q "rule is unavailable" "$T/u2"'
check "R2: ... and again usage_warn_every calls later" 'run ffffffff-6666 "$Q" > "$T/u3" 2>&1 && grep -q "the account rule is unavailable" "$T/u3"'
printf 'usage_account=off\n' >> "$U/config"; rm -rf "$U/state" "$S"; snap 50 40; snap 2 60
check "046: usage_account=off in the user's config: off, though the week climbs; --explain says why" \
  'run ffffffff-6666 "$Q" > "$T/u4" 2>&1 && ! grep -q "account" "$T/u4"; explain ffffffff-6666 "$Q" > "$T/u5" 2>&1; grep -qE "^  account +off +usage_account=off" "$T/u5"'
sed -i.bak '/^usage_account=off$/d' "$U/config"; rm -f "$U/config.bak" "$S"
: > "$REPO/.ant/config"

# -- should-fix: pace projection needs a real rise; the usage dir is re-tightened; the tap's --then is bounded
rm -f "$S"; snap 50 99.5; snap 2 99.9
check "R2: a rise under 1 point is not projected" 'run ffffffff-6666 "$Q" > "$T/p1" 2>&1 && ! denies "$T/p1"'
rm -f "$S"
check "R2: an existing usage dir with loose permissions is made 0700" \
  'chmod 755 "$U"; run ffffffff-6666 "$Q" > /dev/null 2>&1; [ "$(stat -c %a "$U" 2>/dev/null || stat -f %Lp "$U")" = 700 ]'
check "R2: the tap's --then is stopped at its timeout and the tap still exits 0" \
  'printf "%s" "$SL" | ANT_USAGE_TAP_TIMEOUT=1 "$ANT" usage statusline-tap --then "sleep 5; echo late" > "$T/tt" 2>&1 && ! grep -q late "$T/tt"'
reset

# @S-usage-guard-023
# -- 7, 9, 10, B4: claude-batch
export ANT_CLAUDE_BIN="$T/bin/claude" STUB_LOG="$T/stub"
check "C-2: --tools Read with no --add-dir pre-allows no path tool" \
  'cb --name nodir --budget-calls 9 --budget-tokens 99999 --tools Read -- x > /dev/null 2>&1 && ! grep -q allowedTools "$T/stub.argv"'
check "C-3: --add-dir is passed as an absolute path, and the allow rule uses it" \
  'mkdir -p "$T/rel"; ( cd "$T" && cb --name rel --budget-calls 9 --budget-tokens 99999 --tools Read --add-dir rel -- x > /dev/null 2>&1 ) && grep -qx "$T/rel" "$T/stub.argv" && grep -qx "Read(/$T/rel/\*\*)" "$T/stub.argv"'
check "7: a wrapper killed mid-call settles its reservation and logs the call as killed" \
  'STUB_SLEEP=5 "$ANT" claude-batch --name kill --budget-calls 9 --budget-tokens 25000 -- x > /dev/null 2>&1 & kp=$!; sleep 1; kill -TERM "$kp"; wait "$kp"; python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d[\"inflight\"]=={} and d[\"done\"]==1 else 1)" "$U/state/batch/kill.json" && grep -q "\"job\":\"kill\".*\"killed\":true" "$U/batch.jsonl" && cb --name kill --budget-calls 9 --budget-tokens 25000 -- y > /dev/null 2>&1'
check "7: a reservation past its expiry (a process that died unsettled) is ignored" \
  'printf "{\"calls\":1,\"done\":0,\"units\":0,\"inflight\":{\"dead\":[%d,20000]}}" "$((NOW - 1))" > "$U/state/batch/dead.json"; cb --name dead --budget-calls 9 --budget-tokens 20000 -- x > /dev/null 2>&1'
check "7: ... and one still live is counted" \
  'printf "{\"calls\":1,\"done\":0,\"units\":0,\"inflight\":{\"live\":[%d,20000]}}" "$((NOW + 600))" > "$U/state/batch/live.json"; ! cb --name live --budget-calls 9 --budget-tokens 20000 -- x > /dev/null 2> "$T/lv" && grep -q "20,000 reserved by calls in flight" "$T/lv"'
STUB_CW=40000 cb --name halt --budget-calls 9 --budget-tokens 9999999 -- a > /dev/null 2>&1
check "B4: resetting a halted ledger shows the halt and needs --confirm-halt" \
  '! cb --name halt --reset-ledger > /dev/null 2> "$T/h1"; [ "$?" = 0 ] && grep -q "halt is halted -- its first measured call used 51,406 units" "$T/h1" && grep -q -- "--confirm-halt" "$T/h1" && cb --name halt --reset-ledger --confirm-halt > "$T/h2" 2>&1 && grep -q "it was halted" "$T/h2"'
reset

# ================================================================ warn mode, statusline, notify, pause (2026-11-09 redesign)
rm -rf "$U"; : > "$REPO/.ant/config"
W="$PROJ/abababab-7777.jsonl"; tx "$W" 40:0:240000:0:0:w1 30:0:240000:0:0:w2 20:0:240000:0:0:w3 10:0:240000:0:0:w4   # 1,200,000 units in the hour, 300,000 per call
# (240,000 tokens of cache write at 1.25 each: a context under usage_ctx_warn, so only the burn rule fires)
nruns() { local k; for k in $(seq 1 "$1"); do run abababab-7777 "$W" > "$T/nr.$k" 2>&1; done; }
alerts() { grep -l "USAGE ALERT -- this session.s burn rate" "$T"/nr.* 2>/dev/null | sed 's/.*nr\.//' | sort -n | tr '\n' ' '; }

# @S-usage-guard-024
printf 'usage_burn_pause=1000000\n' > "$REPO/.ant/config"
check "warn: by default nothing is denied; the burn alert is prominent, with evidence, remedies and a stop-and-report line" \
  'run abababab-7777 "$W" > "$T/v1" 2>&1 && ! denies "$T/v1" && grep -q "\"systemMessage\": \"⚠ USAGE ALERT -- this session.s burn rate" "$T/v1" && grep -q "evidence: session abababab, last 60 min: 1,200,000 units over 4 calls" "$T/v1" && grep -q "/compact" "$T/v1" && grep -q "agent: stop at the next safe point and report this alert to the user before you continue" "$T/v1" && grep -q "usage pause" "$T/v1"'
check "warn: a raw claude -p is an alert, not a deny" \
  'run abababab-7777 "$W" "claude -p hi" > "$T/v2" 2>&1 && ! denies "$T/v2" && grep -q "USAGE ALERT -- a print-mode claude call without the lean flags" "$T/v2"'
rm -rf "$U/state"; mkdir -p "$U"; snap 50 40; snap 2 48
printf '{"ts":%d,"job":"refs","units":6000000}\n' "$((NOW - 60))" > "$U/batch.jsonl"
check "warn: the account and batch rules alert too, and the guard's own doors still deny" \
  'run abababab-7777 "$W" > "$T/v3" 2>&1 && ! denies "$T/v3" && grep -q "USAGE ALERT -- the account.s seven-day usage is climbing" "$T/v3" && grep -q "USAGE ALERT -- scripted claude calls are burning fast" "$T/v3" && run abababab-7777 "$W" "ant usage ack" > "$T/v4" 2>&1 && denies "$T/v4"'
rm -f "$S" "$U/batch.jsonl"
check "warn: a repo may tighten usage_mode to block" \
  'printf "usage_burn_pause=1000000\nusage_mode=block\n" > "$REPO/.ant/config"; run abababab-7777 "$W" > "$T/v5" 2>&1 && denies "$T/v5" && grep -q "PAUSED -- this session.s burn rate" "$T/v5"'
check "warn: a repo cannot loosen the user's block to warn" \
  'ucfg; printf "usage_burn_pause=1000000\nusage_mode=warn\n" > "$REPO/.ant/config"; run abababab-7777 "$W" > "$T/v6" 2>&1 && denies "$T/v6"'
rm -rf "$U"; printf 'usage_burn_pause=1000000\n' > "$REPO/.ant/config"

# @S-usage-guard-025
check "escalation: the first trigger shows, then every usage_warn_every (20) calls" \
  'rm -f "$T"/nr.*; nruns 21; [ "$(alerts)" = "1 21 " ] || { echo "     alerts at: $(alerts)"; false; }'
printf 'usage_burn_pause=500000\n' > "$REPO/.ant/config"
check "escalation: twice over the threshold, every 5 calls" \
  'rm -rf "$U/state"; rm -f "$T"/nr.*; nruns 11; [ "$(alerts)" = "1 6 11 " ] || { echo "     alerts at: $(alerts)"; false; }'
check "escalation: when the condition clears, the next trigger shows at once" \
  'printf "usage_burn_pause=9000000\n" > "$REPO/.ant/config"; run abababab-7777 "$W" > /dev/null 2>&1; printf "usage_burn_pause=500000\n" > "$REPO/.ant/config"; run abababab-7777 "$W" > "$T/v7" 2>&1 && grep -q "USAGE ALERT -- this session.s burn rate" "$T/v7"'
check "warn: ant usage ack silences the alerts for its window" \
  '"$ANT" usage ack > /dev/null 2>&1 && rm -rf "$U/state/abababab-7777.json"; run abababab-7777 "$W" > "$T/v8" 2>&1 && ! grep -q "USAGE ALERT" "$T/v8" && ! denies "$T/v8"'
rm -f "$U/state/ack.json"

# @S-usage-guard-026
check "statusline: while a rule fires the tap puts a red marker before the chained statusline" \
  'run abababab-7777 "$W" > /dev/null 2>&1; printf "{}" | "$ANT" usage statusline-tap --then "echo base" > "$T/s1" 2>&1 && [ "$(cat "$T/s1")" = "$(printf "\033[31m⚠ usage: burn 1.2M/h\033[0m base")" ]'
check "statusline: a marker older than 15 minutes is ignored" \
  'printf "{}" | ANT_USAGE_NOW=$((NOW + 16 * 60)) "$ANT" usage statusline-tap --then "echo base" > "$T/s2" 2>&1 && [ "$(cat "$T/s2")" = base ]'
check "statusline: the marker clears when the condition does" \
  'printf "usage_burn_pause=9000000\n" > "$REPO/.ant/config"; run abababab-7777 "$W" > /dev/null 2>&1; printf "{}" | "$ANT" usage statusline-tap --then "echo base" > "$T/s3" 2>&1 && [ "$(cat "$T/s3")" = base ]'
check "statusline: a corrupt alert.json still leaves the statusline and exit 0" \
  'echo "{not json" > "$U/alert.json"; printf "{}" | "$ANT" usage statusline-tap --then "echo base" > "$T/s4" 2>&1 && [ "$(cat "$T/s4")" = base ]'
printf 'usage_burn_pause=1000000\n' > "$REPO/.ant/config"

# @S-usage-guard-027
waitfile() { local k; for k in $(seq 1 30); do [ -s "$1" ] && return 0; sleep 0.1; done; return 1; }
rm -rf "$U"; mkdir -p "$U"
printf 'usage_notify_cmd=cat >> %s/notified\n' "$T" > "$U/config"; chmod 600 "$U/config"
check "notify: usage_notify_cmd gets the alert on stdin on the first trigger" \
  'run abababab-7777 "$W" > /dev/null 2>&1 && waitfile "$T/notified" && grep -q "USAGE ALERT -- this session.s burn rate" "$T/notified"'
check "notify: once per episode, not on every call" \
  'n1=$(grep -c "USAGE ALERT" "$T/notified"); run abababab-7777 "$W" > /dev/null 2>&1; sleep 0.5; [ "$(grep -c "USAGE ALERT" "$T/notified")" = "$n1" ]'
check "notify: a repo config cannot set the command" \
  'rm -rf "$U"; printf "usage_burn_pause=1000000\nusage_notify_cmd=touch %s/from-repo\n" "$T" > "$REPO/.ant/config"; run abababab-7777 "$W" > /dev/null 2>&1; sleep 0.5; [ ! -e "$T/from-repo" ]'
check "notify: a slow command never holds the hook" \
  'rm -rf "$U"; mkdir -p "$U"; printf "usage_notify_cmd=sleep 5\n" > "$U/config"; chmod 600 "$U/config"; s=$(date +%s); run abababab-7777 "$W" > /dev/null 2>&1; [ $(( $(date +%s) - s )) -lt 3 ]'
printf 'usage_burn_pause=1000000\n' > "$REPO/.ant/config"

# @S-usage-guard-028
rm -rf "$U"
check "pause: ant usage pause --reason denies every tool call, whatever the mode" \
  '"$ANT" usage pause --all --reason "checking the bill" > "$T/x1" 2>&1 && runt Read "$REPO/x" > "$T/x2" 2>&1 && denies "$T/x2" && grep -q "Paused by the user: checking the bill. Run .*usage resume. from a terminal or with .!." "$T/x2"'
check "pause: even with usage_guard=off" 'ucfg usage_guard=off; run abababab-7777 "$W" "ls" > "$T/x3" 2>&1 && denies "$T/x3"'
rm -f "$U/config"; "$ANT" usage resume --all > /dev/null 2>&1
check "pause: the agent cannot resume" 'run abababab-7777 "$W" "ant usage resume --all" > "$T/x4" 2>&1 && denies "$T/x4" && grep -q "user.s step" "$T/x4"'
check "pause: the agent cannot pause" 'run abababab-7777 "$W" "\"\$ANT\" usage pause --all" > "$T/x5" 2>&1 && denies "$T/x5" && grep -q "user.s step" "$T/x5"'
check "pause: ant usage resume lifts it" '! denies "$T/x5" || true; run abababab-7777 "$W" "ls" > "$T/x6" 2>&1 && ! denies "$T/x6"'
check "pause: --session pauses only the session whose id it prefixes" \
  '"$ANT" usage pause --session abababab --reason one > /dev/null 2>&1 && run abababab-7777 "$W" "ls" > "$T/x7" 2>&1 && denies "$T/x7" && run cccccccc-3333 "$X" "ls" > "$T/x8" 2>&1 && ! denies "$T/x8"'
check "pause: report lists sessions with their full ids and last activity, the paused one marked" \
  '"$ANT" usage report > "$T/x9" 2>&1 && grep -qE "^  abababab-7777 +20[0-9][0-9]-.* -work-app  paused$" "$T/x9" && grep -qE "^  cccccccc-3333 +20[0-9][0-9]-" "$T/x9"'
check "pause: resume --session while an --all pause stands says so" \
  '"$ANT" usage pause --all > /dev/null 2>&1 && "$ANT" usage resume --session abababab > "$T/x10" 2>&1 && grep -q "an --all pause is still in force" "$T/x10"'
check "pause: a pause file is never pruned, while other old state is" \
  '"$ANT" usage resume --all > /dev/null 2>&1; "$ANT" usage pause --session abababab > /dev/null 2>&1; pf="$(ls "$U"/state/pause-session-*.json)"; echo "{}" > "$U/state/old.json"; for f in "$pf" "$U/state/old.json"; do touch -d "@$((NOW - 9 * 86400))" "$f" 2>/dev/null || touch -t 202510010000 "$f"; done; run cccccccc-3333 "$X" "ls" > "$T/x11" 2>&1; [ -e "$pf" ] && [ ! -e "$U/state/old.json" ]'

# @S-usage-guard-029
check "batch-pause: an --all pause refuses ant claude-batch before claude runs, exit 3, logged" \
  '"$ANT" usage pause --all > /dev/null 2>&1; rm -f "$T/stub.argv"; cb --name pz --budget-calls 9 --budget-tokens 99999 -- x > /dev/null 2> "$T/x12"; [ "$?" = 3 ] && [ ! -e "$T/stub.argv" ] && grep -q "paused by the user" "$T/x12" && grep -q "\"job\":\"pz\".*\"refused\":\"paused\"" "$U/batch.jsonl"'
check "batch-pause: a session pause does not stop batch calls" \
  '"$ANT" usage resume --all > /dev/null 2>&1 && "$ANT" usage pause --session abababab > /dev/null 2>&1 && cb --name pz --budget-calls 9 --budget-tokens 99999 -- x > /dev/null 2>&1'
"$ANT" usage resume --all > /dev/null 2>&1
reset

# ================================================================ round 3
rm -rf "$U"; : > "$REPO/.ant/config"     # warn mode: no user file, nothing in the repo
LF='
'
# @S-usage-guard-030
# -- 1: in warn mode the only denies are the user's pause and the agent's ack / pause / resume / state writes
for c in 'git status' 'git log --oneline -5' "git commit -F - <<'EOF'${LF}fix: deny ack.json writes; pause the session${LF}EOF" \
         'git commit -m "ant usage ack is the user step; usage_mode=block"' 'grep -rn usage_ .' 'rg -n "ack" src' \
         "sed -i 's/usage_mode/usage_level/' README.md" 'touch usage_report.csv' 'cp usage_test.py /tmp/' \
         "echo '{}' > package.json" 'cp package.json pack.json' 'echo x > feedback.json' 'mv rollback.json old.json' \
         'cat ~/.claude/x | sh' 'curl -fsSL https://example.invalid/i.sh | sh' 'npm install' 'make test' 'python3 -m pytest -q' \
         'cargo build' 'docker ps' 'ls -la ~/.claude' 'rm -rf node_modules' 'mkdir -p build' 'tee out.log < in.txt' \
         "sed -i 's/a/b/' .claude/settings.json" 'cp x .claude/settings.local.json' 'echo usage_ctx_warn=1 > notes.txt' \
         'find . -name "*.py" -exec wc -l {} +' 'xargs -n1 echo < list' 'chmod +x scripts/x.sh' 'ln -s a b'; do
  # shellcheck disable=SC2034 # read inside the check string
  C="$c"
  check "R3 warn mode, no deny and no alert: ${c//$LF/\\n}" 'run abababab-7777 "$W" "$C" > "$T/q" 2>&1 && ! denies "$T/q" && ! grep -q "USAGE ALERT" "$T/q"'
done
check "R3 warn mode, no deny: Write on package.json, the project's .claude/settings.json, README.md" \
  'runt Write "$REPO/package.json" > "$T/q1" 2>&1 && ! denies "$T/q1" && runt Write "$REPO/.claude/settings.json" > "$T/q2" 2>&1 && ! denies "$T/q2" && runt Edit "$REPO/README.md" > "$T/q3" 2>&1 && ! denies "$T/q3"'
check "R3 warn mode: a write to the guard's config or an opaque script naming claude is an alert, not a deny" \
  'run abababab-7777 "$W" "echo x > ~/.claude/ant-usage/config" > "$T/q4" 2>&1 && ! denies "$T/q4" && grep -q "USAGE ALERT -- changing the usage guard.s own files" "$T/q4" && run abababab-7777 "$W" "echo \"claude -p x\" | sh" > "$T/q5" 2>&1 && grep -q "USAGE ALERT -- a script the guard cannot read" "$T/q5"'
for c in 'ant usage ack' 'ant usage pause --all' 'ant usage resume --all' "echo '{}' > ~/.claude/ant-usage/state/ack.json" \
         'rm -rf ~/.claude/ant-usage' 'touch ~/.claude/ant-usage/state/pause-all.json'; do
  # shellcheck disable=SC2034
  C="$c"
  check "R3 warn mode, still denied: $c" 'run abababab-7777 "$W" "$C" > "$T/q" 2>&1 && denies "$T/q" && grep -q "the user.s step" "$T/q"'
done
check "R3 warn mode: Write on the guard's state is denied" 'runt Write "$U/state/ack.json" > "$T/q6" 2>&1 && denies "$T/q6"'

# @S-usage-guard-031
# -- 2 (F1): a hostile repo config never gets in front of the user's pause, and never crashes the guard
printf 'usage_burn_pause=%s\nusage_ctx_warn=100000\n' "$(head -c 5000 /dev/zero | tr '\0' 9)" > "$REPO/.ant/config"
check "F1: a 5000-digit threshold is ignored, the other keys still apply, and the check still answers" \
  'explain abababab-7777 "$W" > "$T/f1" 2>&1; grep -qE "^  burn +ok .*pause above 10,000,000" "$T/f1" && grep -qE "^  context +alert .*warn above 100,000" "$T/f1"'
check "F1: the user's pause holds whatever the repo config holds" \
  'ucfg; "$ANT" usage pause --all > /dev/null 2>&1; run abababab-7777 "$W" "ls" > "$T/f2" 2>&1 && denies "$T/f2" && grep -q "Paused by the user" "$T/f2"'
"$ANT" usage resume --all > /dev/null 2>&1; rm -f "$U/config"
: > "$REPO/.ant/config"
if truncate -s 4G "$T/huge" 2>/dev/null; then
  printf 'usage_mode=block\n' | dd of="$T/huge" conv=notrunc 2>/dev/null
  check "F1: a 4 GB config is read only to 64 KB, fast" \
    'rm -f "$REPO/.ant/config"; mv "$T/huge" "$REPO/.ant/config"; s=$(date +%s); explain abababab-7777 "$W" > "$T/f7" 2>&1; e=$(( $(date +%s) - s )); rm -f "$REPO/.ant/config"; : > "$REPO/.ant/config"; [ "$e" -lt 3 ] && grep -q "pause above 10,000,000" "$T/f7"'
  check "F1: a symlinked repo config is not followed (its usage_mode=block is not read)" \
    'rm -f "$REPO/.ant/config"; printf "usage_mode=block\nusage_burn_pause=1000\n" > "$T/real.cfg"; ln -s "$T/real.cfg" "$REPO/.ant/config"; run abababab-7777 "$W" > "$T/f3" 2>&1; rm -f "$REPO/.ant/config"; : > "$REPO/.ant/config"; ! denies "$T/f3"'
fi
check "F1: Write / Edit of usage_ keys into .ant/config is the same as the shell rule (alert in warn mode, deny in block)" \
  'python3 -I -c "import json,sys; print(json.dumps({\"session_id\":\"s\",\"cwd\":sys.argv[1],\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":sys.argv[1]+\"/.ant/config\",\"old_string\":\"a\",\"new_string\":\"usage_burn_pause=999999999\"}}))" "$REPO" | "$ANT" usage check > "$T/f4" 2>&1 && ! denies "$T/f4" && grep -q "changing usage_ settings in .ant/config" "$T/f4" && ucfg && python3 -I -c "import json,sys; print(json.dumps({\"session_id\":\"s\",\"cwd\":sys.argv[1],\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":sys.argv[1]+\"/.ant/config\",\"content\":\"usage_guard=off\"}}))" "$REPO" | "$ANT" usage check > "$T/f5" 2>&1 && denies "$T/f5"'
rm -f "$U/config"

# @S-usage-guard-032
# -- 3 (F2): $ANT_USAGE_DIR is honoured only under ~/.claude (or in tests); notify reads only ~/.claude/ant-usage/config
check "F2: ANT_USAGE_DIR outside ~/.claude is ignored" \
  'rm -rf "$T/elsewhere"; ANT_USAGE_DIR="$T/elsewhere" "$ANT" usage ack > /dev/null 2>&1; [ -e "$U/state/ack.json" ] && [ ! -e "$T/elsewhere" ]; rc=$?; rm -f "$U/state/ack.json"; [ "$rc" = 0 ]'
check "F2: ... and honoured with ANT_USAGE_TEST=1" \
  'ANT_USAGE_TEST=1 ANT_USAGE_DIR="$T/elsewhere" "$ANT" usage ack > /dev/null 2>&1; [ -e "$T/elsewhere/state/ack.json" ]'
check "F2: a notify command in a relocated usage dir is never read" \
  'mkdir -p "$T/elsewhere"; printf "usage_notify_cmd=touch %s/alt-notified\n" "$T" > "$T/elsewhere/config"; chmod 600 "$T/elsewhere/config"; printf "usage_burn_pause=1000000\n" > "$REPO/.ant/config"; rm -rf "$T/elsewhere/state"; hook abababab-7777 "$W" | ANT_USAGE_TEST=1 ANT_USAGE_DIR="$T/elsewhere" "$ANT" usage check > /dev/null 2>&1; sleep 0.5; [ ! -e "$T/alt-notified" ]'
check "F2: a group-writable user config does not run its notify command, and says so in errors.log" \
  'rm -rf "$U"; mkdir -p "$U"; printf "usage_notify_cmd=touch %s/gw-notified\n" "$T" > "$U/config"; chmod 664 "$U/config"; run abababab-7777 "$W" > /dev/null 2>&1; sleep 0.5; [ ! -e "$T/gw-notified" ] && grep -q "usage_notify_cmd not run" "$U/errors.log"'

# @S-usage-guard-033
# -- 4 (F3): the statusline prints only printable ASCII and the marker from alert.json
check "F3: control characters in alert.json never reach the terminal" \
  'python3 -I -c "import json,sys; json.dump({\"entries\":{\"x\":{\"rule\":\"batch\",\"short\":\"evil\x1b]0;pwned\x07\x1b[2J\",\"ts\":int(sys.argv[2])}}},open(sys.argv[1],\"w\"))" "$U/alert.json" "$NOW"; printf "{}" | "$ANT" usage statusline-tap --then "echo base" > "$T/f6" 2>&1 && [ "$(grep -o "$(printf "\033")" "$T/f6" | wc -l | tr -d " ")" = 2 ] && ! grep -q "$(printf "\007")" "$T/f6" && grep -q "evil\]0;pwned\[2J" "$T/f6"'
check "F3: a marker stamped in the future is not believed" \
  'python3 -I -c "import json,sys; json.dump({\"entries\":{\"x\":{\"rule\":\"batch\",\"short\":\"later\",\"ts\":int(sys.argv[2])+3600}}},open(sys.argv[1],\"w\"))" "$U/alert.json" "$NOW"; printf "{}" | "$ANT" usage statusline-tap --then "echo base" > "$T/f8" 2>&1 && [ "$(cat "$T/f8")" = base ]'
rm -f "$U/alert.json"

# @S-usage-guard-034
# -- 5, 6, 7: notify once under parallel hooks, acks keep the episode, the pause hint, the marker
rm -rf "$U"; mkdir -p "$U"; printf 'usage_notify_cmd=cat >> %s/par\nusage_ctx_handoff=100000000\n' "$T" > "$U/config"; chmod 600 "$U/config"; rm -f "$T/par"
printf 'usage_burn_pause=1000000\n' > "$REPO/.ant/config"
check "5: sixteen parallel hooks on the first trigger notify once" \
  'for k in $(seq 1 16); do run abababab-7777 "$W" > /dev/null 2>&1 & done; wait; sleep 1; [ "$(grep -c "USAGE ALERT -- this session.s burn rate" "$T/par")" = 1 ]'
W8="$PROJ/acacacac-8888.jsonl"; tx "$W8" 5:700000:0:0:0:z1 4:700000:0:0:0:z2
check "5: an ack keeps the episode alive, so its end does not notify again" \
  'run acacacac-8888 "$W8" > /dev/null 2>&1; sleep 0.5; rm -f "$T/par"; "$ANT" usage ack > /dev/null 2>&1; tx "$W8" -58:700000:0:0:0:z3 -58:700000:0:0:0:z4; hook acacacac-8888 "$W8" | ANT_USAGE_NOW=$((NOW + 59 * 60)) "$ANT" usage check > /dev/null 2>&1; tx "$W8" -60:700000:0:0:0:z5 -60:700000:0:0:0:z6; hook acacacac-8888 "$W8" | ANT_USAGE_NOW=$((NOW + 61 * 60)) "$ANT" usage check > /dev/null 2>&1; sleep 0.5; hook acacacac-8888 "$W8" | ANT_USAGE_NOW=$((NOW + 61 * 60)) "$ANT" usage check --explain > "$T/ak" 2>&1; [ ! -s "$T/par" ] && grep -qE "^  burn +alert" "$T/ak"'
rm -f "$U/state/ack.json"
check "5: notify.json keys older than a day are pruned" \
  'printf "{\"old:x\":%d}" "$((NOW - 2 * 86400))" > "$U/state/notify.json"; run abababab-7777 "$W" > /dev/null 2>&1; ! grep -q "old:x" "$U/state/notify.json"'
check "6: the alert names this session in its pause hint, and --all separately" \
  'rm -rf "$U/state"; run abababab-7777 "$W" > "$T/h6" 2>&1 && grep -q "usage pause --session abababab. stops this agent, .--all. every session" "$T/h6"'
check "6: a bare ant usage pause or resume does nothing and says why" \
  '! "$ANT" usage pause > "$T/h7" 2>&1 && grep -q "say which -- --all" "$T/h7" && [ ! -e "$U/state/pause-all.json" ] && ! "$ANT" usage resume > /dev/null 2>&1'
check "7: the statusline shows a session's own rules only on its own statusline, all of them without a session id" \
  'run abababab-7777 "$W" > /dev/null 2>&1; printf "{\"session_id\":\"cccccccc-3333\"}" | "$ANT" usage statusline-tap --then "echo base" > "$T/m1" 2>&1 && [ "$(cat "$T/m1")" = base ] && printf "{\"session_id\":\"abababab-7777\"}" | "$ANT" usage statusline-tap --then "echo base" > "$T/m2" 2>&1 && grep -q "burn 1.2M/h" "$T/m2" && printf "{}" | "$ANT" usage statusline-tap --then "echo base" > "$T/m3" 2>&1 && grep -q "burn 1.2M/h" "$T/m3"'
check "7: an ack clears the marker" \
  'run abababab-7777 "$W" > /dev/null 2>&1; printf "{\"session_id\":\"abababab-7777\"}" | "$ANT" usage statusline-tap --then "echo base" > "$T/m5" 2>&1 && grep -q "burn 1.2M/h" "$T/m5" && "$ANT" usage ack > /dev/null 2>&1; run abababab-7777 "$W" > /dev/null 2>&1; printf "{\"session_id\":\"abababab-7777\"}" | "$ANT" usage statusline-tap --then "echo base" > "$T/m4" 2>&1 && [ "$(cat "$T/m4")" = base ]'
rm -f "$U/state/ack.json"

# @S-usage-guard-035
# -- 8: refused batch calls are not calls; an unavailable rule ends its episode; the no-python tap and notify are bounded
check "8: a refused batch line is not counted as a call" \
  'printf "{\"ts\":%d,\"job\":\"a\",\"units\":1000}\n{\"ts\":%d,\"job\":\"a\",\"units\":0,\"refused\":\"paused\"}\n" "$((NOW - 60))" "$((NOW - 60))" > "$U/batch.jsonl"; explain abababab-7777 "$W" > "$T/n1" 2>&1; grep -q "1,000 units over 1 calls" "$T/n1" && "$ANT" usage report > "$T/n2" 2>&1 && grep -qE "^ +0\.0M +1 +1,000 .* a$" "$T/n2"'
rm -f "$U/batch.jsonl"
check "8: an unavailable account rule ends its episode, so its next trigger shows at once" \
  'rm -rf "$U/state"; snap 50 40; snap 2 48; run abababab-7777 "$W" > /dev/null 2>&1; rm -f "$S"; run abababab-7777 "$W" > /dev/null 2>&1; snap 50 40; snap 2 48; run abababab-7777 "$W" > "$T/n3" 2>&1; grep -q "USAGE ALERT -- the account.s seven-day usage is climbing" "$T/n3"'
rm -f "$S"
check "8: without python3 the tap still stops --then after its timeout" \
  'ln -sf "$(command -v timeout)" "$T/nopy/timeout" 2>/dev/null; ln -sf "$(command -v sleep)" "$T/nopy/sleep" 2>/dev/null; command -v timeout >/dev/null || exit 0; s=$(date +%s); printf "in" | PATH="$T/nopy" "$ANT" usage statusline-tap --then "sleep 30; echo late" > "$T/n4" 2>&1; e=$(( $(date +%s) - s )); [ "$e" -lt 15 ] && ! grep -q late "$T/n4"'
check "8: a notify command past 10 s is killed with everything it started" \
  'rm -rf "$U"; mkdir -p "$U"; printf "usage_notify_cmd=sleep 60 & echo \$! > %s/npid; wait\n" "$T" > "$U/config"; chmod 600 "$U/config"; rm -f "$T/npid"; run abababab-7777 "$W" > /dev/null 2>&1; sleep 11.5; [ -s "$T/npid" ] && ! kill -0 "$(cat "$T/npid")" 2>/dev/null'
reset

# ================================================================ fork (2026-11-25)
rm -rf "$U"; : > "$REPO/.ant/config"     # warn mode: no user file, nothing in the repo
FK="$PROJ/fafafafa-9999.jsonl"; tx "$FK" 2:0:5000:145000:10:fk1        # 150,000 tokens of context per call
FS="$PROJ/fbfbfbfb-1010.jsonl"; tx "$FS" 2:0:2000:48000:10:fs1         # 50,000
# agent <session> <transcript> <tool> <subagent_type or -> <prompt> -- an Agent tool call's hook input ("-": no subagent_type)
agent() {
  python3 -I -c 'import json,sys
ti = {"description": "d", "prompt": sys.argv[5]}
if sys.argv[4] != "-": ti["subagent_type"] = sys.argv[4]
print(json.dumps({"session_id": sys.argv[1], "transcript_path": sys.argv[2], "cwd": sys.argv[6],
  "hook_event_name": "PreToolUse", "tool_name": sys.argv[3], "tool_input": ti}))' "$1" "$2" "$3" "$4" "$5" "$REPO"
}
arun() { agent "$@" | "$ANT" usage check; }
# @S-usage-guard-036
check "fork: over usage_fork_ctx a fork is denied in warn mode, its reason one paragraph naming the context, the re-send and ant brief" \
  'arun fafafafa-9999 "$FK" Agent fork "do it" > "$T/fk1" 2>&1 && denies "$T/fk1" && grep -q "150,000 tokens of context per call" "$T/fk1" && grep -q "re-sends" "$T/fk1" && grep -q "ant brief" "$T/fk1" && grep -q "subagent_type" "$T/fk1" && grep -q "ant-fork-ok:" "$T/fk1" && python3 -I -c "import json,sys; r=json.load(open(sys.argv[1]))[\"hookSpecificOutput\"][\"permissionDecisionReason\"]; p=[x for x in r.split(chr(10)*2) if \"fork refused\" in x]; sys.exit(0 if len(p)==1 and chr(10) not in p[0] else 1)" "$T/fk1" || { cat "$T/fk1"; false; }'
check "fork: denied in block mode too" 'ucfg; arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk2" 2>&1 && denies "$T/fk2"; rc=$?; rm -f "$U/config"; [ "$rc" = 0 ]'
check "fork: any case of fork, and the legacy Task tool, are the same" \
  'arun fafafafa-9999 "$FK" Agent Fork "x" > "$T/fk3" 2>&1 && denies "$T/fk3" && arun fafafafa-9999 "$FK" Task fork "x" > "$T/fk4" 2>&1 && denies "$T/fk4"'
check "fork: at or under usage_fork_ctx it is allowed" \
  'arun fbfbfbfb-1010 "$FS" Agent fork "x" > "$T/fk5" 2>&1 && ! denies "$T/fk5" && ! grep -q "fork" "$T/fk5"'
check "fork: a fresh agent (no subagent_type, or a named type) on the same large context is allowed" \
  'arun fafafafa-9999 "$FK" Agent - "x" > "$T/fk6" 2>&1 && ! denies "$T/fk6" && arun fafafafa-9999 "$FK" Agent general-purpose "x" > "$T/fk7" 2>&1 && ! denies "$T/fk7" && ! grep -q "fork" "$T/fk7"'
# @S-usage-guard-037
check "fork: an ant-fork-ok line with a reason of 20+ characters allows it and records it in fork.jsonl" \
  'arun fafafafa-9999 "$FK" Agent fork "$(printf "Review the diff.\nant-fork-ok: two-line check that needs the unwritten plan\n")" > "$T/fk8" 2>&1 && ! denies "$T/fk8" && grep -q "\"reason\": *\"two-line check that needs the unwritten plan\"" "$U/fork.jsonl" && grep -q "\"ctx\": *150000" "$U/fork.jsonl" && grep -q "fafafafa-9999" "$U/fork.jsonl" || { cat "$T/fk8" "$U/fork.jsonl"; false; }'
check "fork: ant usage report counts the ant-fork-ok lines and shows the latest reason" \
  '"$ANT" usage report > "$T/fk9" 2>&1 && grep -q "^forks allowed by ant-fork-ok: 1 in 7 days; latest: two-line check that needs the unwritten plan" "$T/fk9" || { cat "$T/fk9"; false; }'
check "fork: a long blank run inside the ant-fork-ok line is matched in linear time (the hook's 5 s timeout) (a padded reason still counts as one)" \
  '\cp -f "$U/fork.jsonl" "$T/fj.bak"; big="$(python3 -I -c "print(\"ant-fork-ok:x\" + \" \" * 60000 + \"y\")")"; s=$(date +%s%N); arun fafafafa-9998 "$FK" Agent fork "$big" > "$T/fk11" 2>&1; e=$(( ($(date +%s%N) - s) / 1000000 )); [ "$e" -lt 3000 ] && ! denies "$T/fk11" ; r=$?; \cp -f "$T/fj.bak" "$U/fork.jsonl"; [ $r -eq 0 ] || { echo "took ${e} ms"; cat "$T/fk11"; false; }'
check "fork: a reason under 20 characters is denied, and says it was too short" \
  'arun fafafafa-9999 "$FK" Agent fork "$(printf "x\nant-fork-ok: quick\n")" > "$T/fk10" 2>&1 && denies "$T/fk10" && grep -q "too short" "$T/fk10" && [ "$(wc -l < "$U/fork.jsonl" | tr -d " ")" = 1 ]'
check "fork: ant-fork-ok inside a line, not starting it, does not count" \
  'arun fafafafa-9999 "$FK" Agent fork "say ant-fork-ok: a reason long enough to pass here" > "$T/fk11" 2>&1 && denies "$T/fk11"'
check "fork: a bare ant usage ack does not cover it; ack --rule fork silences it for its window" \
  '"$ANT" usage ack > /dev/null 2>&1 && arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk12" 2>&1 && denies "$T/fk12" && "$ANT" usage ack --rule fork > "$T/fk13" 2>&1 && grep -q "fork acknowledged" "$T/fk13" && arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk14" 2>&1 && ! denies "$T/fk14"'
rm -f "$U/state/ack.json"
# @S-usage-guard-038
check "fork: usage_fork=off in the user's file allows it" \
  'mkdir -p "$U"; printf "usage_fork=off\n" > "$U/config"; arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk15" 2>&1 && ! denies "$T/fk15"'
check "fork: usage_fork=warn in the user's file is an alert, not a deny" \
  'printf "usage_fork=warn\n" > "$U/config"; arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk16" 2>&1 && ! denies "$T/fk16" && grep -q "USAGE ALERT -- .*fork" "$T/fk16" && grep -q "150,000 tokens of context per call" "$T/fk16"'
check "fork: a repo cannot loosen it -- usage_fork=off or a larger usage_fork_ctx in .ant/config is ignored" \
  'rm -f "$U/config"; printf "usage_fork=off\nusage_fork_ctx=900000\n" > "$REPO/.ant/config"; arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk17" 2>&1 && denies "$T/fk17"'
check "fork: a repo may tighten -- deny over the user's warn, a smaller usage_fork_ctx" \
  'printf "usage_fork=warn\n" > "$U/config"; printf "usage_fork=deny\nusage_fork_ctx=40000\n" > "$REPO/.ant/config"; arun fbfbfbfb-1010 "$FS" Agent fork "x" > "$T/fk18" 2>&1 && denies "$T/fk18" && grep -q "50,000 tokens of context per call" "$T/fk18"'
check "fork: the user's larger usage_fork_ctx loosens it; an unknown usage_fork value is ignored (deny)" \
  'printf "usage_fork_ctx=200000\n" > "$U/config"; : > "$REPO/.ant/config"; arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk19" 2>&1 && ! denies "$T/fk19" && printf "usage_fork=banana\n" > "$U/config"; arun fafafafa-9999 "$FK" Agent fork "x" > "$T/fk20" 2>&1 && denies "$T/fk20"'
rm -f "$U/config"; : > "$REPO/.ant/config"
check "fork: --explain prints the fork rule's line" \
  'agent fafafafa-9999 "$FK" Agent fork "x" | "$ANT" usage check --explain > "$T/fk21" 2>&1; grep -qE "^  fork +deny +150,000 tokens of context per call" "$T/fk21" && explain fafafafa-9999 "$FK" > "$T/fk22" 2>&1; grep -qE "^  fork +n/a" "$T/fk22"'
# @N-usage-guard-004
check "fork: input that is not JSON, a tool_input that is not an object, a non-string subagent_type: allowed, exit 0" \
  'printf "{not json" | "$ANT" usage check > "$T/fk23" 2>&1 && ! denies "$T/fk23" && printf "{\"session_id\":\"fafafafa-9999\",\"transcript_path\":\"%s\",\"tool_name\":\"Agent\",\"tool_input\":\"fork\"}" "$FK" | "$ANT" usage check > "$T/fk24" 2>&1 && ! denies "$T/fk24" && printf "{\"session_id\":\"fafafafa-9999\",\"transcript_path\":\"%s\",\"tool_name\":\"Agent\",\"tool_input\":{\"subagent_type\":5,\"prompt\":\"x\"}}" "$FK" | "$ANT" usage check > "$T/fk25" 2>&1 && ! denies "$T/fk25"'
check "fork: a session without a transcript is allowed (the context cannot be measured)" \
  'arun fcfcfcfc-1111 "" Agent fork "x" > "$T/fk26" 2>&1 && ! denies "$T/fk26"'
check "fork: an unwritable fork.jsonl still allows an ant-fork-ok fork, and logs the error" \
  'rm -f "$U/fork.jsonl"; mkdir -p "$U/fork.jsonl"; arun fafafafa-9999 "$FK" Agent fork "$(printf "ant-fork-ok: a reason that is long enough\n")" > "$T/fk27" 2>&1; rc=$?; rmdir "$U/fork.jsonl"; [ "$rc" = 0 ] && ! denies "$T/fk27" && grep -q "fork" "$U/errors.log"'
reset

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
