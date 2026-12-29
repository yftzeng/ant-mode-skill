# Feature: a long job survives the caller and leaves its verdict in a file

`scripts/detach.sh run <name> -- <cmd>` starts a job in its own session, with default signal dispositions, and writes `<name>.rc` last; `wait` reports it. It has to work on every userland the kit claims: Linux (util-linux and coreutils of any age) and macOS, which has no `setsid` binary, no `/proc`, bash 3.2 and BSD tools.

```gherkin
Feature: a long job survives the caller and leaves its verdict in a file
  @S-detach-001
  Scenario: no setsid binary at all
    Given a PATH without setsid, as on macOS, and perl present
    When  detach.sh run j -- bash -c 'exit 7', then detach.sh wait j 20
    Then  the job ran in a session of its own (perl's POSIX::setsid), j.rc holds 7, and wait exits 7
  @S-detach-002
  Scenario: no /proc to read inherited signal dispositions
    Given the status file detach reads does not exist, as on macOS and the BSDs
    When  detach.sh run j -- bash -c 'exit 7'
    Then  it takes the conservative branch (resets HUP, INT and TERM through perl) and the job runs; it does not exit before starting it
  @S-detach-003
  Scenario: neither setsid nor perl
    Given a PATH without setsid and without perl
    When  detach.sh run j -- true
    Then  it refuses with exit 4 and names both, and starts nothing
  @S-detach-004
  Scenario: a signal to the pid file stops the whole job, and .rc waits for all of it
    Given detach.sh run j -- scripts/logged.sh j -- <a script that starts a child and waits>, where logged.sh traps nothing and dies on TERM
    When  TERM is sent to the pid in j.pid (the supervisor)
    Then  the supervisor forwards it to the job's own process group (the job is started as a group leader), so logged.sh, the script and its child all get it
    And   j.rc (143, the job's status) is written only once no process of that group is left, and the supervisor survives to write it
  @S-detach-005
  Scenario: a group member that outlives the signal keeps the verdict back and says so
    Given a job whose child ignores TERM
    When  TERM is sent to the pid in j.pid and the job itself exits
    Then  after DETACH_TERM_GRACE seconds (default 10) the log says the job exited but its process group is still alive, naming the group, and j.rc is not written: wait answers 124 (still running), not the job's status
    And   another signal to the pid file is forwarded to the group again, and once the last member is gone j.rc holds the job's status
```

## Must NOT
- @N-detach-001 on a userland that has setsid -f, the job starts exactly as before (the existing launcher cases keep passing)
- @N-detach-002 a job that exits by itself, with no signal sent, has its .rc written at once, even when a background child of it is still running (only a forwarded signal makes .rc wait for the group)
- @N-detach-003 the supervisor signals only the job's own process group: a process the job moved to another group or session (a nested detach.sh, a layer ant evidence starts in a group of its own) is reached only through the job's own handling (known limit)

## Revisions
- 2026-10-20 · +S-detach-001 +S-detach-002 +S-detach-003 · created: runtime-dirs says where detach writes; no feature said how it starts a job, or on which platforms · decision: none -- a portability fix, measured on macOS 26.6.2 (a Mac test host): detach never started a job there
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-12-29 · +S-detach-004 +S-detach-005 +N-detach-002 +N-detach-003 · decision: none -- docubank 12-29 03:55 (idlemark): TERM to the supervisor of `detach.sh run X -- scripts/logged.sh ... -- scripts/ant evidence ...` wrote rc 143 while ant evidence lived on and took the heavy slot 15 min later; the forward reached logged.sh only, which dies on TERM without forwarding (reproduced twice with a stand-in job). The job now starts as its own process group leader (set -m) and the forward goes to that group; the old header's reason for not doing so (a group signal takes the supervisor with it) held only while the two shared a group. The loser: a forwarding trap in logged.sh, which fixes this one wrapper and not any other job that forks
