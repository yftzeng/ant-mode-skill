#!/usr/bin/env bash
# Part of the ant-mode kit -- exit 2 when stdout is a pipe.
#
#   scripts/gate-stdout.sh <gate name>      call it as the gate's first command
#
# A gate's last line is its verdict. `gate | tail -3` shows the last lines but
# the pipeline's status is tail's, so a red gate followed by `&&` reads green.
# The rule was prose; this makes the wrong way fail. A file, a terminal,
# scripts/logged.sh and scripts/detach.sh (both write the job's output to a
# file) pass; a pipe into stdin is not looked at. A command substitution is a
# pipe too: capture to a file. Test: scripts/gate-stdout.test.sh.
if [ -p /dev/stdout ]; then
  {
    echo "${1:-this gate}: refused -- stdout is a pipe, so the pipeline's status would be the reader's, not the gate's"
    echo "  run it with: scripts/logged.sh <name> -- ${1:-<gate>}   (or redirect to a file: > logs/x.log 2>&1)"
  } >&2
  exit 2
fi
exit 0
