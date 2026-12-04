#!/usr/bin/env bash
# ant capabilities -- which layers of ant-mode work on this machine, in this
# directory, in this agent; and what is done in place of one that does not.
#
# The method (the skill text) needs nothing. The scripts need bash and git, in
# a repository. ant usage, ant backlog, ant pending and ant claude-batch need
# python3; ant claude-batch and reviewers run through claude need the claude
# CLI; the hooks run only inside Claude Code. What is missing is a fact, not a
# failure: every path exits 0, and the last line is the verdict.
#
# Reads no file of the repository and sources nothing: it has to answer where
# lib.sh would stop ("not inside a git repository").
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./have.sh
. "$HERE/have.sh"
TOOLS="macOS without the developer tools: xcode-select --install"
off=""
line() { printf '%-8s %-4s %s\n' "$1" "$2" "$3"; }
gone() { off="${off:+$off, }$1"; line "$1" off "$2"; printf '  %s\n' "$3"; }

if stub git; then
  gone scripts "git is not installed ($TOOLS) -- every ant command that reads a repository refuses" \
    "in its place: follow the skill's loop by judgment; list each step whose command could not run as not run, with this reason"
elif ! have git; then
  gone scripts "git is not installed -- every ant command that reads a repository refuses" \
    "in its place: follow the skill's loop by judgment; list each step whose command could not run as not run, with this reason"
elif ! git rev-parse --show-toplevel >/dev/null 2>&1; then
  gone scripts "not in a git repository -- ant spec, change, evidence, record, doctor and status refuse here" \
    "in its place: follow the skill's loop by judgment and list each such step as not run; \`git init\` turns the scripts on"
else
  line scripts ok "bash ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}, git, a repository here"
fi

if have python3; then
  line python ok "python3 -- ant usage, ant backlog, ant pending, ant claude-batch"
else
  if stub python3; then why="no python3 ($TOOLS)"; else why="no python3"; fi
  gone python "$why -- ant usage, ant backlog, ant pending and ant claude-batch refuse" \
    "in its place: the usage guard does not watch this session (measure one call yourself before a batch); rank the backlog by hand"
fi

if command -v "${ANT_CLAUDE_BIN:-claude}" >/dev/null 2>&1; then
  line claude ok "the claude CLI -- ant claude-batch, reviewers run through claude"
else
  gone claude "no claude CLI -- ant claude-batch refuses, and a review cannot start a claude reviewer" \
    "in its place: run the reviewers this agent can start, or review in a fresh context, and name in the report who reviewed"
fi

if [ -n "${CLAUDECODE:-}" ] || [ -n "${CLAUDE_PLUGIN_ROOT:-}" ]; then
  line hooks ok "inside Claude Code -- the session-start routing, the stop reminder; the usage guard with the ant-usage plugin"
else
  gone hooks "not inside Claude Code -- no routing at session start, no usage guard, no stop reminder" \
    "in its place: load the skill yourself and map its Claude Code names with references/harness.md"
fi

if command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1; then
  line bound ok "timeout or gtimeout -- commands a repository configures run under a limit"
elif command -v perl >/dev/null 2>&1; then
  line bound ok "through perl (no timeout or gtimeout here) -- commands a repository configures run under a limit"
else
  gone bound "no timeout, gtimeout or perl -- commands a repository configures run with no time limit" \
    "in its place: nothing is skipped; a hung command is yours to stop (macOS: brew install coreutils)"
fi

if [ -z "$off" ]; then echo "ant capabilities: full"; else echo "ant capabilities: degraded ($off)"; fi
exit 0
