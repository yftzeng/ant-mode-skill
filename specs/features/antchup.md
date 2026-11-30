# Feature: antchup

The antchup skill (`skills/antchup/SKILL.md`) catches the user up: what waits on them, what came of each thing they asked since their last message, the schedule as a timeline, the calls only they can make, and what the assistant can still do itself. Its facts come from `ant status`, which prints, one per line, what a reply would otherwise reconstruct from memory: the claim directories held and by whom, the jobs `scripts/detach.sh` started (running, exited with their own status, died), the queue in order and what each item waits on, the deploy chain's stage, an open hotfix and an approval a person owes. Every source is a key in `.ant/config` with a default, and a source a repo does not have is said, never an error. Who relies on it: the user coming back to a session, who acts on "done" and "waiting on you" without reading the work.

```gherkin
Feature: antchup
  @S-antchup-001
  Scenario: a held claim and who holds it
    Given a claim directory exists -- by default any *.d directory in the detach directory, or what status_claims= names (globs allowed)
    When  ant status runs
    Then  it prints "claim <dir> held <age> by: <first line of its owner file>", or "(no owner file)" when it has none
    And   with no claim directory it prints "none   claims -- ..." naming where it looked and the key that moves it

  @S-antchup-002
  Scenario: detached jobs, from their files
    Given scripts/detach.sh's files in the detach directory, where detach.sh writes them ($DETACH_DIR, else <logs_dir>/detach)
    Then  a .rc file is "job exited <its content> <name> <age> ago"; a .pid whose process is alive and no .rc is "job running <name> <age> -- now: <the log's last line>"; a .pid whose process is gone and no .rc is "job died"; a log alone is "job unstarted"
    And   a finished job older than --since hours (default 24) is left out; a running or died one never is
    And   a pid of 0 or 1 is no job's (kill -0 0 signals our own process group): the job reads died and its log is not read
    And   the default directory reached through a link (other than into the same place in another checkout of this repository) is named "not read: reached through a link", and a job whose files git tracks is "job unread <name> -- its files are in git", never running

  @S-antchup-003
  Scenario: the queue in its order
    Given the queue file (status_queue=, default .ant/queue.md) with list items, a heading and a comment
    Then  each item is "queue <n> done|open|waits <text>" in file order: "[x]" is done, an open item saying "waits: <who>" is waits; headings, comments and blank lines are not items
    And   no queue file is "none   queue -- ..." naming the path and the key

  @S-antchup-004
  Scenario: the deploy stage and what a person owes
    Given the user's own git config ant.stageCmd prints the deploy chain's stage, an open row in the hotfix ledger (with or without --skipped), and with approval=human a change started and not approved
    Then  it prints "stage <first line>", "hotfix <short sha> open since <time>: <reason>" and "approval <change> -- approval=human and not approved yet"
    And   a stage command that prints nothing, or does not finish in ant.stageTimeout seconds (default 20) -- one that ignores TERM, or leaves a child holding its output, included -- is said; one that streams is stopped soon after 8 KB of output (the pipe closes), with nothing left in TMPDIR; only the output is bounded, never what else the command writes (git's index, a fetch's pack), and no stage command is "none   stage -- ..."; a command that itself exits 124 is not called out of time
    And   a status_stage_cmd= in .ant/config is named and never run: a clone brings .ant/config, never .git/config, and this runs on "done?"

  @S-antchup-006
  Scenario: repo text is printed safe for a terminal and a model
    Given a claim directory's name, an owner file, a queue line or a hotfix row carrying ESC sequences, C1 controls, bidi controls or a line separator
    When  ant status runs
    Then  none of those characters reaches the output, on stdout or stderr, and every fact stays one line
    And   a character the filter deletes cannot join its neighbours into another, and a stray 8-bit control byte goes too, inside an over-range or five-byte form included; ant hotfix status strips the same set

  @S-antchup-007
  Scenario: a file a clone brings does not choose what of the user's is read
    Given a committed queue file, owner file, job file or hotfix ledger that is a link out of the repository, or status_queue= or status_claims= naming a path outside it
    When  ant status runs
    Then  each is named "not read: a link, or outside this repository's checkouts" and nothing of its target is printed
    And   a claim directory in another checkout of the same repository (git worktree list) is read, and DETACH_DIR from the environment is the user's own
    And   a link out reached through a linked parent directory is judged by where it resolves; and status_queue= naming a file inside the checkout that git does not track (the user's ignored .env, the git directory's config) is named "not read: status_queue= names a file git does not track" -- a tracked file, or the default .ant/queue.md, is read; git is never started in a directory the key names (a committed bare-repository layout there runs nothing)
    And   a status_detach_dir= in .ant/config is named "not read" and the default directory is read: jobs are read only where scripts/detach.sh writes them (DETACH_DIR, else <logs_dir>/detach), since a job log is untracked by nature

  @S-antchup-005
  Scenario: a repo with none of the sources
    Given a repo with no claim, no detach directory, no queue and no stage command
    When  ant status runs
    Then  it prints one "none" line per source, exits 0, and ends "ant status: 0 claim(s), 0 running, 0 finished, 0 died, 0 queued"
```

## Must NOT
- @N-antchup-001 a job is never reported exited or finished without its .rc file, and never as running from anything but its pid file's process being alive
- @N-antchup-002 ant status changes nothing: no file in the repo is written and no process is signalled (a running job is still running after it); the one command it runs is the user's own stage command

## Revisions
- 2026-11-30 · created · +S-antchup-001..005 +N-antchup-001..002 · decision: none -- the catch-up skill needs facts from files rather than memory; no feature gathered claims, detached jobs, the queue and the deploy stage in one read-only place
- 2026-12-01 · ~S-antchup-004 +S-antchup-006 ~N-antchup-002 · decision: none -- review round 1 (sonnet, opus security lens): an open hotfix started with no --skipped was never shown (read with IFS=tab merged the empty field); the stage command came from .ant/config, so a cloned repo's file ran a command when the user said "done?" -- it now comes from the user's git config only, as usage_notify_cmd comes from the user's file only; repo text reached the terminal with ESC, C1 and bidi characters
- 2026-12-01 · ~S-antchup-004 ~S-antchup-006 +S-antchup-007 · decision: none -- review round 2 (opus security lens, sonnet): a clone could still choose which of the user's files "done?" printed (a committed queue or owner file linked to a credentials file); the filter could be beaten by nesting and by stderr; a TERM-ignoring command or a child holding the pipe outlived the bound; a command's own exit 124 read as a timeout
- 2026-12-01 · ~S-antchup-004 ~S-antchup-006 ~S-antchup-007 · decision: none -- review round 3 (opus security lens, sonnet): inside a checkout was not enough -- status_queue= naming the user's ignored .env or .git/config printed it, so a key-named queue must be a file git tracks; a streaming stage command filled the temp file until the bound; ant hotfix status stripped C0 only; glibc's iconv -c kept over-range forms carrying a 0x9b byte
- 2026-12-01 · ~S-antchup-002 ~S-antchup-004 ~S-antchup-007 · decision: none -- review round 4 (opus security lens, sonnet): the tracked check ran git in the directory the key named, where a committed bare-repository layout ran its own core.fsmonitor; the 8 KB ulimit bounded every file the stage command wrote, so git status left index.lock and a fetch failed -- now a pipe closes after 8 KB of output; status_detach_dir= let a clone point at the user's ignored logs, and a pid of 0 read as running -- the detach directory now comes from DETACH_DIR or git config ant.detachDir only
- 2026-12-01 · ~S-antchup-002 ~S-antchup-007 · decision: none -- review round 5 (opus security lens, sonnet): the default detach directory committed as a link to the user's own logs, with a live pid, printed a log line; a clone's committed job files read as a running job; git config ant.detachDir was a key scripts/detach.sh never reads -- dropped: jobs are read where detach.sh writes them
