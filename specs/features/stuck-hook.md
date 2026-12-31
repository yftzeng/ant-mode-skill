# Feature: stuck hook

A root session hands work to fresh sub-agent workers, each started from a brief whose prompt names its status file (`status-<task>.md`) and which starts its long jobs with `detach.sh run`. A worker that ends its run while its own job still runs, or before its status file says how it ended, leaves the root waiting on a notification that already came: the operator finds it hours later. The SubagentStop hook sends such a worker back from files alone, a bounded number of times; `ant workers` shows the root, from the same files, which worker went quiet or ended with its job still running. Off unless the repository's `.ant/config` says `stuck_hook=on`.

The fact it is safe because of: a worker that ends its turn while a background task of its own runs (a Bash `run_in_background` shell, a command moved to the background, a background agent) is woken by the harness when that task finishes, so it is not stuck; the hook reads that from the worker's own transcript (`agent_transcript_path`) and lets such a stop through. Seen in this host's transcripts (2026-12-31): 557 notifications reached a sub-agent after an `end_turn`, across 469 transcripts of four days.

```gherkin
Feature: stuck hook
  @S-stuck-hook-001
  Scenario: off by default, and only for a worker
    Given the plugin's hooks/hooks.json registers hooks/subagent-stop.sh for SubagentStop
    When  a sub-agent stops in a repository whose .ant/config (found from the hook input's cwd upward) does not say stuck_hook=on, outside any repository, without python3, or when the first prompt of its transcript names no absolute path ending in status-<task>.md (under stuck_status_dir= when that is set)
    Then  the hook prints nothing and exits 0: the stop goes through
  @S-stuck-hook-002
  Scenario: its own detach job still running sends it back
    Given stuck_hook=on, a worker transcript whose first prompt names /s/status-t1.md, a tool result "detach: started 'j1' -> /d/j1.log", /d/j1.pid present and /d/j1.rc absent, and no background task of its own live
    When  the worker stops
    Then  the hook prints {"decision":"block","reason":...}; the reason names j1, its log, the minutes since the log last grew, and says to wait on it with `detach.sh wait j1` as a background task (or hand over with `ant brief --status`), never by polling
    And   a /d/j1.pid whose process is gone with no /d/j1.rc is named "died without an exit status"
  @S-stuck-hook-003
  Scenario: a status file that is not final sends it back
    Given stuck_hook=on, a worker naming /s/status-t1.md, no own job without its .rc, and the file missing or its first line not matching stuck_status_ok= (default ^(LANDED|BLOCKED|READY)( |$)|^# Status: , the last being ant brief --status's hand-over)
    When  the worker stops
    Then  the hook blocks; the reason names the file and its first line (or "missing"), each own job that finished with its exit status, and the three final first lines
    And   with the first line "READY", "LANDED abc123" or "BLOCKED load" or a hand-over from ant brief --status, and no own job without its .rc, the stop goes through
  @S-stuck-hook-004
  Scenario: a live background task of its own lets the stop through
    Given a worker the hook would block by S-stuck-hook-002 or S-stuck-hook-003
    And   its transcript has "Command running in background with ID: b1", "Command was moved to the background (ID: b1)" or an async agent launch "agentId: b1", and no later "<task-id>b1</task-id>"
    When  the worker stops
    Then  the stop goes through, without a word: the harness wakes it when b1 ends
    And   once "<task-id>b1</task-id>" appears later in the transcript, b1 no longer counts
  @S-stuck-hook-005
  Scenario: bounded, never a loop
    Given a worker the hook would block
    When  it has already been sent back stuck_hook_max= times (default 3), counted per agent_id in <logs_dir>/ant/stuck-hook/<agent_id>.n
    Then  the stop goes through with a systemMessage that names the worker's status file and says it was released after that many sends
    And   when the count cannot be read or written, the stop goes through: an uncounted block could loop
  @S-stuck-hook-006
  Scenario: ant workers, read-only, for the root
    Given sub-agent transcripts under <claude dir>/projects/*/*/subagents/ changed within --hours (default 12), or under --dir
    When  ant workers
    Then  each worker whose status file is not final gets one line: its task, its agent id prefix, the minutes since its transcript grew, each own job running with the minutes since its log grew, and "ended, job <name> still running" or "ended, status not final" when its last message ended the turn with no live background task of its own
    And   the last line is "ant workers: OK -- <n> workers, <f> final, none stuck" (exit 0) or "ant workers: STUCK -- <k> of <n> ended unfinished" (exit 1); it writes nothing
```

## Must NOT
- @N-stuck-hook-001 the hook runs no command and no test, makes no network call and writes only its own counter; it reads only regular files: a status, .pid or .rc file at most 4 KiB, .ant/config at most 64 KiB, a transcript at most 256 MiB (a larger one lets the stop through); any error, a malformed input or a missing file lets the stop through with exit 0
- @N-stuck-hook-002 the kit edits no Claude Code settings file: the hook ships in the plugin's hooks/hooks.json, and a repository turns it on with .ant/config keys only

## Revisions
- 2026-12-31 · created · decision: none -- no feature covers a sub-agent's stop: review-budget's Stop hook asks the operator about parked reviews in the root session, usage-guard's handoff tells an agent to end; neither looks at whether a worker's own job or status file says it is done
- 2026-12-31 · +S-stuck-hook-001 +S-stuck-hook-002 +S-stuck-hook-003 +S-stuck-hook-004 +S-stuck-hook-005 +S-stuck-hook-006 +N-stuck-hook-001 +N-stuck-hook-002 · decision: none -- docubank operator 2026-12-30 (backlog P2 plan:antmode): a kit-shipped SubagentStop hook, files only, seconds, never tests. Chosen: block on the job or status rule only when the worker's own transcript shows no live background task. Losers: the status rule plus "job .rc exists but status not updated" alone (still blocks a worker that ended its turn to be woken by its own background wait, which then polls); the hook input's background_tasks (scoped to the parent session per the hooks reference, so it lists the worker itself); stuck_detach_dirs= keys (the "detach: started" line in the worker's own tool output names the exact log, so no directory needs configuring)
