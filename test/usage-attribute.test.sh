#!/usr/bin/env bash
# ant usage report --attribute: where the units went -- by role, by step, by
# the context at the call -- a memory file loaded from a second checkout, the
# share spent waiting, and compactions; US$ only from prices the user wrote
# down with their source (S-usage-guard-040).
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
last() { tail -n 1 "$1"; }

command -v python3 >/dev/null 2>&1 || { echo "0 passed, 0 failed -- python3 is not installed, ant usage is not under test"; exit 0; }

export HOME="$T/home" TZ=UTC
unset CLAUDE_CONFIG_DIR
NOW=1762700000
export ANT_USAGE_NOW="$NOW"
C="$HOME/.claude"; U="$C/ant-usage"
PROJ="$C/projects/-work-app"
SID=aaaaaaaa-1111
mkdir -p "$PROJ/$SID/subagents" "$U"
# Two checkouts of one repository: a main checkout and a worktree.
mkdir -p "$T/main/.git" "$T/main/docs" "$T/wt"
echo "gitdir: $T/main/.git/worktrees/wt" > "$T/wt/.git"

# The fixture: one JSON line per item. call <id> <minutes ago> <context> [<tool> [<command>]] ;
# split <id> ... (the same message, its tool in a second line); user <prompt>; mem <path> <chars>;
# compact <trigger> <tokens before>.
python3 -I - "$NOW" "$PROJ/$SID.jsonl" "$PROJ/$SID/subagents/agent-r1.jsonl" "$PROJ/$SID/subagents/agent-i1.jsonl" "$T" <<'PY'
import json, sys
from datetime import datetime, timezone
now, main, rev, imp, T = float(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
def ts(ago): return datetime.fromtimestamp(now - ago * 60, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
def user(p): return {"type": "user", "timestamp": ts(60), "message": {"role": "user", "content": p}}
def call(mid, ago, ctx, model, tool=None, ti=None, usage=True):
    content = [{"type": "tool_use", "id": "t" + mid, "name": tool, "input": ti or {}}] if tool else [{"type": "text", "text": "ok"}]
    m = {"id": mid, "role": "assistant", "model": model, "content": content}
    if usage:
        m["usage"] = {"input_tokens": ctx, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0, "output_tokens": 0}
    return {"type": "assistant", "timestamp": ts(ago), "message": m}
def mem(path, chars): return {"type": "attachment", "timestamp": ts(30), "attachment": {"type": "nested_memory", "path": path, "content": {"content": "x" * chars}}}
op, so = "claude-opus-x", "claude-sonnet-y"
with open(main, "w") as f:
    for x in (user("hello"),
              call("m1", 50, 50000, op, "Bash", {"command": "sleep 60"}),
              call("m2", 40, 200000, op, "Read", {"file_path": "/x"}),
              call("m3", 30, 600000, op, "Bash", {"command": "bash test/unit.test.sh"}),
              call("m4", 20, 400000, op),
              call("m4", 20, 400000, op, "Edit", {"file_path": "/x"})):
        f.write(json.dumps(x) + "\n")
with open(rev, "w") as f:
    for x in (user("You are a reviewer. Review the diff of the change and report findings."),
              call("r1", 25, 100000, so, "Bash", {"command": "git diff HEAD"}),
              call("r2", 24, 50000, so)):
        f.write(json.dumps(x) + "\n")
with open(imp, "w") as f:
    for x in (user("Implement the parser; do not review anything."),
              mem(T + "/main/CLAUDE.md", 4000), mem(T + "/main/docs/CLAUDE.md", 800),
              call("i1", 15, 100000, so, "Bash", {"command": "until [ -f done ]; do sleep 5; done"}),
              {"type": "user", "timestamp": ts(14), "message": {"role": "user", "content": [
                  {"type": "tool_result", "tool_use_id": "ti1", "content": "a reviewer would flag this"}]}},
              mem(T + "/wt/CLAUDE.md", 4000),
              {"type": "system", "subtype": "compact_boundary", "timestamp": ts(12), "content": "Conversation compacted",
               "compactMetadata": {"trigger": "auto", "preTokens": 967000}},
              call("i2", 10, 100000, so, "TaskOutput", {"task_id": "b1"})):
        f.write(json.dumps(x) + "\n")
PY
rep() { "$ANT" usage report --attribute "$@" > "$T/r" 2>&1; echo $? > "$T/r.rc"; }
row() { grep -qE "^ +$1 +[0-9.]+M +$2 +$3\$" "$T/r"; }   # <share %> <calls> <name>, no US$ column

# @S-usage-guard-040
rep
check "attribute: the last line counts calls once (a message split over two lines is one call), the wait/poll share, the share above 500k, memory loaded twice and compactions" \
  '[ "$(cat "$T/r.rc")" = 0 ] && last "$T/r" | grep -qx "ant usage report --attribute: 8 calls, 1.6M units in 7 days; wait/poll 15.6%; above 500k context 37.5%; 1 memory load(s) from a second checkout; 1 compaction(s)" || { cat "$T/r"; false; }'
check "attribute: by role -- the session itself, and each subagent by the role its first prompt names first" \
  'row "78.1%" 4 "main session" && row "9.4%" 2 reviewer && row "12.5%" 2 implement || { cat "$T/r"; false; }'
check "attribute: by step -- the tool each call issued, a split message by its tool" \
  'row "37.5%" 1 test && row "25.0%" 1 edit && row "15.6%" 3 wait/poll && row "12.5%" 1 read && row "3.1%" 1 final/report && grep -qE " 1 +git$" "$T/r" || { cat "$T/r"; false; }'
check "attribute: by context at the call, in the four buckets" \
  'grep -qE " 2 +<100k$" "$T/r" && grep -qE " 4 +100-300k$" "$T/r" && row "25.0%" 1 300-500k && row "37.5%" 1 ">500k" || { cat "$T/r"; false; }'
check "attribute: memory loaded twice names the file from the second checkout (not the same checkout's other file)" \
  'grep -A1 "^memory loaded twice" "$T/r" | grep -q "1 later calls .* 4,000 chars  agent-i1 .*/wt/CLAUDE.md$" && ! grep -q "docs/CLAUDE.md" "$T/r" || { cat "$T/r"; false; }'
check "attribute: a compaction lists its trigger and the context before it" \
  'grep -A1 "^compactions" "$T/r" | grep -qE "auto +before +967,000 +agent-i1" || { cat "$T/r"; false; }'
check "attribute: with no price configured it says so and shows units only" 'grep -q "no usage_price_\* in the user.s usage config: units only" "$T/r" && ! grep -q "US\\$" "$T/r"'
printf 'usage_price_opus=10,0,0,0\n' > "$U/config"
rep
check "attribute: a price without its source line is not used, and the report says so" \
  'grep -q "without usage_price_source=" "$T/r" && ! last "$T/r" | grep -q "US\\$" || { cat "$T/r"; false; }'
printf 'usage_price_op=1,0,0,0\nusage_price_opus=10,0,0,0\nusage_price_source=a pricing page, read 2025-11-09\n' > "$U/config"
rep
check "attribute: with prices and their source, US\$ per row and in total; the longest family name a model id contains wins; models with no price are counted" \
  'last "$T/r" | grep -q "1.6M units (US\$12.50) in 7 days" && grep -q "source: a pricing page, read 2025-11-09; 4 call(s) of a model with no price" "$T/r" || { cat "$T/r"; false; }'
rep --session zzzz
check "attribute: --session filters, and no record says so" 'last "$T/r" | grep -q "no usage records in the last 7 days"'
rep --bogus
check "attribute: an unknown option is a usage error" '[ "$(cat "$T/r.rc")" = 2 ]'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
