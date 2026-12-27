# Feature: logged

`scripts/logged.sh <name> [--progress <ere>] -- <command>` runs a noisy command with its full output in a log file, a digest on the terminal and the command's own exit status back. A wrapper that swallows a failure gives the caller a green light never earned, so each property is a test. Who relies on it: an agent reading a gate through it instead of through `| tail`.

```gherkin
Feature: logged
  @S-logged-001
  Scenario: the command's own exit status comes back and nothing is lost
    When  logged.sh runs `exit 0` and `exit 42` jobs that print to stdout and stderr
    Then  it exits 0 and 42, and the log holds both streams
  @S-logged-002
  Scenario: the terminal gets a digest, never a silence
    When  a job prints 500 lines and succeeds, and another prints 100 lines then a marker and exits 3
    Then  fewer than 5 lines reach the terminal, naming the log, all 500 are in the log, a success prints a verdict line, and a failure shows the log's tail with the marker
  @S-logged-003
  Scenario: --progress lines reach the terminal, others stay in the log
    When  --progress '^== ' and a script that prints two matching and two other lines
    Then  both matching lines are on the terminal and no other line is
  @S-logged-004
  Scenario: the sink is bounded and the arguments are checked
    Then  a log older than the retention window is swept by the next run; a name that is not a plain file name and a command not following -- are refused, exit 2
```

## Must NOT
- @N-logged-001 a failing command is never reported as success by the wrapper

## Revisions
- 2026-12-27 · created · decision: none -- no feature covers scripts/logged.sh itself; runtime-dirs only says where its files go
- 2026-12-27 · +S-logged-001 +S-logged-002 +S-logged-003 +S-logged-004 +N-logged-001 · decision: none -- logged.sh had only smoke uses (runtime.test.sh, ant.test.sh); a consuming repository carries a 150-line suite for it, which moves here
