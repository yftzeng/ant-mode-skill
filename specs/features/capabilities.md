# Feature: capabilities

ant-mode is a method (the skill text), a set of scripts (`ant`, which needs bash and git) and a Claude Code integration (the hooks, the usage guard, `ant claude-batch`, which also need python3 or the claude CLI). On a machine or in an agent that lacks one of these, the layer that needs it must step aside and say so once -- a fallback, a bypass or a lower grade -- and never fail a session, a hook or a step the layer was not asked for. Who relies on it: someone who installs ant-mode outside the author's setup (another agent, no python3, a directory that is not a repository) and must be able to tell "this check did not run here" from "this check passed".

```gherkin
Feature: capabilities
  @S-capabilities-001
  Scenario: ant capabilities says which layers work here, and never fails
    Given any directory, inside a repository or not
    When  ant capabilities
    Then  it prints one line per layer -- scripts (bash, git, a repository here), python (python3), claude (the claude CLI), hooks (run inside Claude Code), bound (timeout or gtimeout) -- each "ok" or "off" with what is missing
    And   under every "off" layer one indented line says what is done in its place
    And   its last line is "ant capabilities: full" or "ant capabilities: degraded (<layers>)", and its exit status is 0 either way: what is missing is a fact, not a failure

  @S-capabilities-002
  Scenario: without python3 the python layer is off and names its commands
    Given python3 is not on PATH
    When  ant capabilities
    Then  the python line is "off" and names ant usage, ant backlog, ant pending and ant claude-batch, the line under it says the usage guard does not watch this session, and the last line is "ant capabilities: degraded (python)"

  @S-capabilities-003
  Scenario: without git, or outside a repository, the scripts layer is off and the method remains
    Given git is not on PATH, or the directory is in no repository
    When  ant capabilities
    Then  the scripts line is "off" and says which of the two it is, the line under it says to follow the skill's loop by judgment and to list each step whose command could not run as not run, and the last line names scripts among the degraded layers

  @S-capabilities-004
  Scenario: without the claude CLI, and outside Claude Code, those layers are off
    Given no claude on PATH and no CLAUDECODE in the environment
    When  ant capabilities
    Then  the claude line is "off" and names ant claude-batch and reviewers run through claude, the hooks line is "off" and points to references/harness.md, and the last line names claude and hooks

  @S-capabilities-005
  Scenario: the session start says once what is off, and nothing when all is here
    Given the SessionStart hook in a session it routes (feature routing)
    When  it runs where git or python3 is missing, or outside a repository
    Then  after the routing it prints one line "ant-mode here: <layers> off -- ..." naming the layers and `ant capabilities`, and still exits 0
    And   inside a repository with git and python3 it prints no such line
    And   the whole output stays within the routing budget

  @S-capabilities-006
  Scenario: ant claude-batch without the claude CLI refuses in one line
    Given python3 is here and claude is not on PATH
    When  ant claude-batch --name j --budget-calls 1 --budget-tokens 1000 -- hi
    Then  stderr is "ant claude-batch: needs the claude CLI, which is not installed here" and the exit status is 2, with no Python error text and no ledger entry

  @S-capabilities-007
  Scenario: a hook whose tool is missing lets the session through
    Given python3 is not on PATH, or git is not on PATH
    When  the PreToolUse hook (ant usage check), the SessionStart hook or the Stop hook runs
    Then  each exits 0 and prints no denial and no error text

  @S-capabilities-009
  Scenario: a tool that is on PATH but is only macOS's stub counts as missing, and is never started
    Given a Mac without the developer tools: git and python3 are on PATH in the system directory, xcode-select -p fails, and running either prints "No developer tools were found, requesting install" and asks to install
    When  ant capabilities, the PreToolUse hook, the SessionStart hook or the Stop hook runs
    Then  ant capabilities says scripts and python are off and names the developer tools (xcode-select --install)
    And   each hook exits 0, prints none of the stub's text, and starts neither stub -- so no install dialog is requested by a hook
    And   where xcode-select -p succeeds the same paths count as present

  @S-capabilities-010
  Scenario: the scripts use nothing a stock macOS lacks without a stand-in
    Given every script under bin, libexec, kit and hooks that is not a test
    Then  none uses a bash feature newer than 3.2 (mapfile, readarray, an associative array, ${x,,} or ${x^^})
    And   none calls timeout except on a line that first asks whether timeout is there
    And   none writes a tab as \t in a sed expression (BSD sed writes the letter t)
    And   none puts a non-ASCII character right after $NAME (bash 3.2 takes its first byte into the name); ${NAME} is used there
    And   none gives grep -E an empty alternative ('a|b|'), which BSD grep matches against every line
    And   the scan says how many files it read, and fails when it read none

  @S-capabilities-011
  Scenario: without timeout and gtimeout a time limit still holds, through perl
    Given neither timeout nor gtimeout is on PATH and perl is (a stock macOS before 27)
    When  a command runs under the limit ant-mode sets (bounded <seconds> <command>, libexec/within.pl)
    Then  a command that finishes in time returns its own exit status
    And   one that runs past the limit is sent TERM, with every process it started, and the status is 124
    And   one that ignores TERM is killed after the grace period, and the status is 137
    And   ant capabilities says bound is ok, through perl
    And   with no perl either the command runs with no limit and ant capabilities says bound is off

  @S-capabilities-012
  Scenario: reached through a linked path, ant judges its own repository the same
    Given the plugin's checkout is reached through a symbolic link (on macOS /tmp and /var are links, so any checkout under them is)
    When  ant spec lint runs in it through that path
    Then  the result is the one the real path gives: the plugin's own tests count as its tests

  @S-capabilities-013
  Scenario: ant's temp files go where TMPDIR says, on macOS too
    Given TMPDIR is set (macOS's mktemp, given no template, ignores it and uses the user's own temp directory)
    When  an ant command makes a temp file or directory
    Then  it is made under TMPDIR
    And   when TMPDIR cannot be written to, making it fails: nothing is made somewhere else instead
    And   with TMPDIR unset the system's own default place is used

  @S-capabilities-014
  Scenario: whether a time limit ran out is judged to the millisecond on an old bash too
    Given bash without EPOCHREALTIME (macOS's 3.2) and perl
    When  a configured command ends by itself with status 124 well inside its limit
    Then  it is not called out of time, whichever second boundary it crossed
    And   without perl either, whole seconds are used

  @S-capabilities-015
  Scenario: another program's ANT_HOME changes nothing
    Given ANT_HOME is exported and names another directory (Apache Ant uses the name; GitHub's runners set it)
    When  a hook, an ant command or a script that sources lib.sh runs
    Then  it uses the plugin's own directory, found from its own file, and prints what it prints without the variable

  @S-capabilities-008
  Scenario: the skill and the adapter say what to do when a layer is off
    Given the skill text and references/harness.md
    Then  the skill names `ant capabilities` and says a command that cannot run is skipped, not retried, and listed in the report as not run
    And   references/harness.md maps each Claude Code name the skill uses (the Agent tool, the hooks, AskUserQuestion, ant claude-batch) to what another agent does, or to a one-line "Skipped" note
```

## Must NOT
- @N-capabilities-001 A missing optional tool never turns into a failed hook, a denied tool call or a red gate for a step that tool was not asked for.
- @N-capabilities-002 A check that did not run is never reported as passed: "off" and "ok" are different words on every surface that names them.

## Revisions
- 2026-12-04 · created · decision: none -- no feature states what ant-mode does when bash, git, python3 or the claude CLI is missing: review-setup, usage-guard and nightly each cover one hook's own exit, none the user-visible question "what still works here"
- 2026-12-04 · +S-capabilities-001..008 +N-capabilities-001 +N-capabilities-002 · decision: none -- the operator (2026-12-04): a missing tool must not make ant-mode error; fall back, bypass or degrade. Probed first: the three hooks already exit 0 without python3 or git (S-007 pins that); the gaps were no single place that says what is off, a routing that sends an agent into commands that will refuse, and claude-batch's raw Errno
- 2026-12-04 · +S-capabilities-013 · decision: none -- found on the same Mac: a private TMPDIR was ignored, so ant setup's "cannot make a temp directory (TMPDIR=...)" could not happen there and a night's runner files were not where its caller put them. The kit's scripts (kit/scripts) do not load lib.sh and still use the system's place: listed, not covered
- 2026-12-04 · +S-capabilities-012 · decision: none -- found on the same Mac: under /tmp (a link to /private/tmp) ant took its own path as written and git's as resolved, no longer recognised the plugin's repository as its own, and ant spec lint reported 31 scenarios with no test
- 2026-12-04 · +S-capabilities-011 · decision: none -- measured on a real Mac with the developer tools (macOS 26.7.1, no timeout, no gtimeout): ant status's stage command ran with no limit, 8 checks of antchup.test.sh failed there, and a hung command could hold a session. perl is on every Mac, so the limit is kept rather than reported as off
- 2026-12-04 · +S-capabilities-009 +S-capabilities-010 · decision: none -- the operator (2026-12-04): macOS must work too. Found on a real Mac without the developer tools (macOS 27.2): git and python3 are stubs that `command -v` finds, so the usage hook printed the stub's text on every tool call and ant capabilities called python ok; and by reading: commit_floor used mapfile -d (bash 4.4), which on bash 3.2 left its file list empty, and ant upstream status called timeout with no stand-in, so every upstream read as unreachable
- 2026-12-04 · ~S-capabilities-005 · decision: none -- the line is for a session sent to the skill; where the repository has not opted in (feature routing) there is nothing to degrade
- 2026-12-04 · +S-capabilities-014 · decision: none -- one run of antchup.test.sh in three on the real Mac called a command that exits 124 at once out of time: with a limit of 1 s, crossing a second boundary read as 1000 ms
- 2026-12-04 · +S-capabilities-015 · decision: none -- GitHub's runner exports ANT_HOME=/usr/share/ant: the SessionStart and Stop hooks source lib.sh without bin/ant, took that directory for the plugin's, and lost the reviewers, the nightly line and the stop reminder without a word. Renaming the variable lost: the value can always be found from the file, so nothing needs to be handed in
