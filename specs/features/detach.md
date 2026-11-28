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
```

## Must NOT
- @N-detach-001 on a userland that has setsid -f, the job starts exactly as before (the existing launcher cases keep passing)

## Revisions
- 2026-10-20 · +S-detach-001 +S-detach-002 +S-detach-003 · created: runtime-dirs says where detach writes; no feature said how it starts a job, or on which platforms · decision: none -- a portability fix, measured on macOS 26.6.2 (a Mac test host): detach never started a job there
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
