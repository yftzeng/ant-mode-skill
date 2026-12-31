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
    And   a /d/j1.pid whose process is gone (or a pid of 0 or less) with no /d/j1.rc is named "died without an exit status"
    And   with the status file's first line a hand-over -- its first word in stuck_status_handover= (a comma list, default BLOCKED) or ant brief --status's "# Status: " -- the stop goes through with the job running; READY or LANDED with its own job running or died is sent back, without the hand-over sentence (a final status is not to be overwritten)
  @S-stuck-hook-003
  Scenario: a status file that is not final sends it back
    Given stuck_hook=on, a worker naming /s/status-t1.md, no own job without its .rc, and the file missing or its first line neither opening with a word of stuck_status_ok= (a comma list of words, each stripped, not a pattern; unset or empty: LANDED,BLOCKED,READY) nor with ant brief --status's "# Status: "
    When  the worker stops
    Then  the hook blocks; the reason names the file and its first line (or "missing"), each own job that finished with its exit status, and the final words in effect
    And   with the first line "READY", "LANDED abc123" or "BLOCKED load" or a hand-over from ant brief --status, and no own job without its .rc, the stop goes through
  @S-stuck-hook-004
  Scenario: a live background task of its own lets the stop through
    Given a worker the hook would block by S-stuck-hook-002 or S-stuck-hook-003
    And   its transcript has, in a tool result of its own, "Command running in background with ID: b1" or "Monitor started (task b1" opening a line, "... moved to the background (ID: b1)" anywhere (the timeout form included), or an async agent launch ("Async agent launched successfully." ... "agentId: b1"), and no later notification "<task-id>b1</task-id>" without a line opening with <event> (a Monitor's event notifications leave it live)
    When  the worker stops
    Then  the stop goes through, without a word: the harness wakes it when b1 ends
    And   known limit, failing open: "moved to the background (ID: x)" quoted anywhere in its tool output (a fetched page) counts as a live task of its own
    And   once "<task-id>b1</task-id>" appears later in the transcript, b1 no longer counts
  @S-stuck-hook-005
  Scenario: bounded, never a loop
    Given a worker the hook would block
    When  it has already been sent back stuck_hook_max= times (default 3), counted per agent_id in <logs_dir>/ant/stuck-hook/<agent_id>.n
    Then  the stop goes through with a systemMessage that names the worker's status file and says it was released after that many sends; stuck_hook_max= above 10 counts as 10
    And   a counter directory that resolves (links followed) outside the repository is neither made nor written: no count, so no send
    And   when the count cannot be read or written, the stop goes through: an uncounted block could loop
  @S-stuck-hook-006
  Scenario: ant workers, read-only, for the root
    Given sub-agent transcripts under <claude dir>/projects/*/*/subagents/ changed within --hours (default 12), or under --dir
    When  ant workers
    Then  each worker whose status file is not final gets one line: its task, its agent id prefix, the minutes since its transcript grew, each own job running with the minutes since its log grew, and "ended, job <name> still running" or "ended, status not final" when its last message ended the turn with no live background task of its own
    And   the last line is "ant workers: OK -- <n> workers, <f> final, none stuck" (exit 0) or "ant workers: STUCK -- <k> of <n> ended unfinished" (exit 1); it writes nothing
```

## Must NOT
- @N-stuck-hook-001 the hook runs no command and no test, makes no network call and writes only its own counter, inside the repository; it reads only regular files: a .pid or .rc file at most 4 KiB, the first 4 KiB of a status file, .ant/config at most 64 KiB, a transcript at most 256 MiB (a larger one lets the stop through), in time linear in their size; any error, a malformed input or a missing file lets the stop through with exit 0; a status path is made only of letters, digits and ._/+@-, at most 4096 characters (a longer one names no worker), and is shell-quoted in the reason; the reason carries a finished job's .rc first word only and no control byte; ant workers replaces control, C1, bidi and zero-width characters before they reach a terminal
- @N-stuck-hook-002 the kit edits no Claude Code settings file: the hook ships in the plugin's hooks/hooks.json, and a repository turns it on with .ant/config keys only

## Revisions
- 2026-12-31 · created · decision: none -- no feature covers a sub-agent's stop: review-budget's Stop hook asks the operator about parked reviews in the root session, usage-guard's handoff tells an agent to end; neither looks at whether a worker's own job or status file says it is done
- 2026-12-31 · +S-stuck-hook-001 +S-stuck-hook-002 +S-stuck-hook-003 +S-stuck-hook-004 +S-stuck-hook-005 +S-stuck-hook-006 +N-stuck-hook-001 +N-stuck-hook-002 · decision: none -- docubank operator 2026-12-30 (backlog P2 plan:antmode): a kit-shipped SubagentStop hook, files only, seconds, never tests. Chosen: block on the job or status rule only when the worker's own transcript shows no live background task. Losers: the status rule plus "job .rc exists but status not updated" alone (still blocks a worker that ended its turn to be woken by its own background wait, which then polls); the hook input's background_tasks (scoped to the parent session per the hooks reference, so it lists the worker itself); stuck_detach_dirs= keys (the "detach: started" line in the worker's own tool output names the exact log, so no directory needs configuring)
- 2026-12-31 · ~S-stuck-hook-002 ~S-stuck-hook-004 ~S-stuck-hook-005 ~N-stuck-hook-001 · review r1 (sonnet, opus security lens) · decision: none -- F1 high (the timeout form "did not complete ... moved to the background", Monitor tasks: 20% of notified ids had no recognised start; now 1736 of 1738 in 469 transcripts), F2 (a hand-over or BLOCKED with its job running was sent back three times to hand over; the operator's ".pid and no .rc" rule now yields to a hand-over, not to READY or LANDED), F3 (a status file over 4 KiB read as unreadable), F5 = SEC-2 (the status path pattern was quadratic: 19 s on 80 KB), SEC-1 (an untrusted .ant/config could set a million sends and a counter outside the repository: capped at 10, counter inside only; the loser, a trust check, needs git config, a child process the hook does not start), SEC-3 SEC-4 SEC-5 SEC-6 (control bytes, an unquoted path, pid 0, a stray temp file). F4 (12% of this host's status files start RELEASED, PUSHED, DONE ...: other briefs' words; stuck_status_ok= widens), F6 F7 F8 to the backlog
- 2026-12-31 · ~S-stuck-hook-002 ~S-stuck-hook-003 ~S-stuck-hook-004 ~N-stuck-hook-001 · review r2 (sonnet, opus security lens) · decision: none -- R2-1 medium (a Monitor's event notifications ended it: an <event> notification no longer does), SEC-R2-1 medium (stuck_status_ok= and stuck_status_handover= were regexes from .ant/config: one backtracked past 30 s, so every stop hit the hook timeout; now comma lists of first words, the loser a regex timeout, which Python's re does not have), SEC-R2-2 (control bytes and a whole .rc in the reason), SEC-R2-3 (READY or LANDED with a running job was told to overwrite its status with the template), SEC-R2-5 (a path over 4096 characters cut to its tail). R2-3 R2-4 R2-5 SEC-R2-4 (pid 1) to the backlog
- 2026-12-31 · ~S-stuck-hook-003 ~S-stuck-hook-004 · review r3 (sonnet, opus security lens) · decision: none -- R3-1 medium (an empty stuck_status_ok= meant no words and " READY" kept its space, so a READY worker was sent back; the reason named the default words, not the ones in effect), R3-2 (the text <event> in a summary kept a task live). Sonnet L3 (three invisible characters outside CTRL_RE in a reason read by the model) to the backlog
