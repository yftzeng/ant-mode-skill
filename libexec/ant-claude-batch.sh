#!/usr/bin/env bash
# ant claude-batch --name <job> --budget-calls N --budget-tokens T [--tools X] [--add-dir D]...
#                  [--system-prompt S] [--model M] [--max-call-tokens K] [--timeout S] [--json-out FILE] -- [prompt]
# ant claude-batch --name <job> --reset-ledger [--confirm-halt]   (a halted job needs --confirm-halt)
#
# One scripted `claude -p` call, always lean: a fresh mktemp working directory,
# --setting-sources user --strict-mcp-config --disable-slash-commands
# --no-session-persistence --output-format json --permission-mode dontAsk, and
# only the tools given (default none; given tools are pre-allowed, Read / Glob /
# Grep only under each --add-dir, so a read elsewhere is denied). A call past
# --timeout (600 s) is killed (exit 124). The prompt is the words
# after `--`, else stdin. The result text goes to stdout, so it replaces
# `claude -p` in a script; --json-out keeps the whole JSON result.
#
# Every call appends one line to <claude dir>/ant-usage/batch.jsonl (ts, job,
# pid, the calling session's id, input / cache write / cache read / output and
# their weighted units), which `ant usage check` (rule batch) and `ant usage
# report` read. Each job keeps a ledger: once it has started --budget-calls
# calls, or its units pass --budget-tokens, the next call is refused (exit 3)
# with the numbers. A call over --max-call-tokens (20000 units) is a warning;
# when it is the job's first call the job halts there -- that call is the
# measurement, and a lean call is a few thousand units, so twenty thousand
# means something besides the task is in the context.
#
# Exit: 0 the result was printed; 1 or claude's own code the call failed;
# 2 usage, or a state file that is a symlink; 3 refused by the ledger; 124 timed out.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./have.sh
. "$HERE/have.sh"
have python3 || { echo "ant claude-batch: needs python3, which is not installed here" >&2; exit 2; }
# Feature capabilities (S-capabilities-006): asked before the ledger reserves
# anything. --reset-ledger starts no call, so it needs no binary.
case " $* " in *" --reset-ledger "*) ;; *)
  command -v "${ANT_CLAUDE_BIN:-claude}" >/dev/null 2>&1 || { echo "ant claude-batch: needs the claude CLI, which is not installed here" >&2; exit 2; } ;;
esac
exec python3 -I "$HERE/../plugins/ant-usage/libexec/ant-usage.py" batch "$@"
