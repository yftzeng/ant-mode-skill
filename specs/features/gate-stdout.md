# Feature: gate stdout

A gate's last line is its verdict, and `gate | tail -3` shows the last lines while the pipeline's status is tail's, so a red gate followed by `&&` reads green. `scripts/gate-stdout.sh <name>` exits 2 when stdout is a pipe (a command substitution is one too), and `scripts/precommit.sh` calls it first when `.ant/config` has `gate_refuse_pipe=on`. A file, a terminal, `scripts/logged.sh` and `scripts/detach.sh` (which write to a file) pass; a pipe into stdin is not looked at. A repository with its own gate calls the kit script as that gate's first command. Who relies on it: an agent that was told, in prose, never to pipe a gate.

```gherkin
Feature: gate stdout
  @S-gate-stdout-001
  Scenario: a piped stdout is refused before any check
    Given a gate script whose first command is scripts/gate-stdout.sh fake-gate, then a command that leaves a mark
    When  it runs with its stdout in a pipe (`gate | cat`) or in a command substitution
    Then  exit 2, the mark is absent, stdout is empty, and stderr names "fake-gate" and "scripts/logged.sh"
  @S-gate-stdout-002
  Scenario: where the output goes to a file or a terminal it runs
    When  the same gate runs with stdout redirected to a file, under scripts/logged.sh, under scripts/detach.sh run, with a pipe into stdin, or on a pty
    Then  exit 0 and the mark is present
  @S-gate-stdout-003
  Scenario: the minimal gate asks for it by key
    Given a repository with scripts/precommit.sh and .ant/config gate_refuse_pipe=on
    When  scripts/precommit.sh runs with stdout in a pipe
    Then  exit 2 and no test ran; with the key absent or off it runs as before; any other value is refused, exit 2, naming the key
```

## Must NOT
- @N-gate-stdout-001 the guard never reads stdin and never writes to stdout

## Revisions
- 2026-12-27 · created · decision: none -- no feature covers a gate that refuses a piped stdout; commit and sigpipe-scan are about other mechanisms
- 2026-12-27 · +S-gate-stdout-001 +S-gate-stdout-002 +S-gate-stdout-003 +N-gate-stdout-001 · decision: none -- a consuming repository had the rule as prose twice before an agent piped a gate into tail on 2026-12-17; the check moves into the kit. The losers: refusing in commit.sh (it already redirects the gate to a file, so it never sees a pipe), and a mandatory check (a repo that wants to read the gate on a terminal-less CI pipe would break; opt-in key)
