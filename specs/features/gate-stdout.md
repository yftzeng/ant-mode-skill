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
  @S-gate-stdout-004
  Scenario: a repository whose gate is not scripts/precommit.sh runs the rest of the test
    Given a copy of the kit's gate-stdout.test.sh beside gate-stdout.sh, logged.sh, detach.sh and lib-job-output.sh, with no precommit.sh there (doctor does not ask such a repository to vendor it)
    When  gate-stdout.test.sh runs
    Then  exit 0, the S-gate-stdout-001 and -002 cases pass, the S-gate-stdout-003 cases are not run, and one line starting "SKIP @S-gate-stdout-003" says precommit.sh is absent
  @S-gate-stdout-005
  Scenario: scripts/commit.sh asks for it by the same key, before it reads or commits anything
    Given a repository with scripts/commit.sh and .ant/config gate_refuse_pipe=on
    When  scripts/commit.sh runs with stdout in a pipe (`commit.sh ... | tail`, `| cat`) or in a command substitution, in any mode (--red, --change, a gate it runs or skips)
    Then  exit 2, nothing is committed, the gate does not run, and stderr names "scripts/commit.sh" and "scripts/logged.sh"
    And   with stdout redirected to a file, under scripts/logged.sh or scripts/detach.sh run, or with a pipe into stdin (`-F -`), it commits as before
    And   with the key absent or off it commits as before; any other value is refused, exit 2, naming the key
    And   known limit: the key is read from the working copy, so an uncommitted gate_refuse_pipe=off turns it off for that commit
```

## Must NOT
- @N-gate-stdout-001 the guard never reads stdin and never writes to stdout

## Revisions
- 2026-12-27 · created · decision: none -- no feature covers a gate that refuses a piped stdout; commit and sigpipe-scan are about other mechanisms
- 2026-12-27 · +S-gate-stdout-001 +S-gate-stdout-002 +S-gate-stdout-003 +N-gate-stdout-001 · decision: none -- a consuming repository had the rule as prose twice before an agent piped a gate into tail on 2026-12-17; the check moves into the kit. The losers: refusing in commit.sh (it already redirects the gate to a file, so it never sees a pipe), and a mandatory check (a repo that wants to read the gate on a terminal-less CI pipe would break; opt-in key)
- 2026-12-28 · +S-gate-stdout-004 · decision: none -- the 0.20.1 test copied scripts/precommit.sh unconditionally, but doctor requires gate-stdout.test.sh in every repo and precommit.sh only where it is the gate, so a repo with gate=make precommit went red (5 failed). The test skips its precommit cases when precommit.sh is absent; the loser, doctor skipping gate-stdout.test.sh with precommit.sh, would drop the -001/-002 checks of the guard such a repo calls from its own gate
- 2026-12-29 · +S-gate-stdout-005 · decision: none -- deliberately reverses the 2026-12-27 loser "refusing in commit.sh": that reason held for the gate commit.sh runs (it goes to a file), not for commit.sh's own status, which is the verdict a --red commit (no gate), a covered commit (gate skipped) or a refusal hands back; on 2026-12-28 workers piped commit.sh into tail or cat four times. Fastest: this guard in commit.sh on the existing opt-in key (one test, no new file). Optimal-looking loser: a PreToolUse hook refusing `commit.sh ... |` (matches command text, so a wrapper script, an alias, a human or another harness passes, and it needs per-harness wiring); logged.sh and detach.sh need no marker: both give the command a file as stdout, measured with [ -p /dev/stdout ] (the Claude Code Bash tool gives a file too, so a plain call still commits)
