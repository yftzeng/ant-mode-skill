# Feature: manual mutants that prove they ran

`scripts/mutants.sh` is for code no mutation tool covers. The list is kept in the repo; a kill counts only for a mutant the runner can prove it applied and ran.

```gherkin
Feature: manual mutants that prove they ran
  @S-mutants-001
  Scenario: every mutant is killed
    Given a list of two mutants the suite catches
    When  scripts/mutants.sh -f <list> -- <test command>
    Then  the last line is "mutants: 2/2 killed" and it exits 0
  @S-mutants-002
  Scenario: a survivor fails the run
    Then  it is named SURVIVED, the last line is "mutants: FAILED (1/2 killed ...)", exit 1
  @S-mutants-003
  Scenario: what it cannot prove is an error
    Then  exit 2 for an absent or non-unique anchor, a mutant that changes nothing, a "- " line without "+ ", a suite red before mutating, a test command that cannot run (126/127), no list
  @S-mutants-004
  Scenario: an interrupt restores the file
    Given the run is killed while a mutant's test runs
    Then  the original is back and the run says it was interrupted
  @S-mutants-005
  Scenario: a suite red after restoring is an error
    Then  exit 2, "red after restoring"
  @S-mutants-006
  Scenario: only the runner's "tests failed" is a kill
    Given --kill-rc <codes> (default 1; cargo test is 101) and, optionally, --kill-match <ERE> the log must match
    When  the test command ends under a mutant with a status not in --kill-rc (pytest's 2-5: interrupted, internal error, usage, no tests), or with rc 1 whose log does not match --kill-match (a setup error)
    Then  it is not a kill: exit 2, "ended rc <n> ... does not count as tests failing" or "does not match --kill-match", the file restored
    And   --kill-rc refuses 0, 126 and above, and anything that is not a number
  @S-mutants-007
  Scenario: cases run nearest the mutated line first, and stop at a kill
    Given --case '<command>' twice: case 1 never reaches the mutated file, case 2 does
    When  scripts/mutants.sh -f <list> --case '<case 1>' --case '<case 2>' runs a mutant case 2 kills
    Then  case 2 runs first and case 1 does not run for it: "killed (rc 1) <label> [case 2]", and "case runs: <n>, against <cases x mutants> ..." before the last line
    And   a mutant no case kills has run every case, so a survivor and the score are the ones the whole suite would give
    And   --case together with a command after -- is refused (exit 2), and a case red before any mutant is named (exit 2)
  @S-mutants-008
  Scenario: a suite may stop at its first failure under a mutant
    Then  the test command sees MUTANTS_FAIL_FAST=1 under a mutant, and empty before mutating and after restoring
    And   this kit's bash suites exit 1 from their first failing check when it is set
  @S-mutants-009
  Scenario: --copy runs on a copy, so the checkout can change meanwhile
    Given scripts/mutants.sh --copy, started in a git checkout
    When  a file of the checkout is edited while a mutant's tests run
    Then  the edit stays, no mutated text ever appears in the checkout, and the last line ends "on tree <12 hex> (the checkout has moved since: ...)"
    And   with no edit it ends "on tree <12 hex>" alone; outside a git checkout --copy is refused (exit 2)
    And   a mutated file that is a link or an absolute path is refused (exit 2), a directory link HEAD has and the index dropped is never written through, an exported GIT_DIR (or another git location variable) is unset first, a list inside the checkout is read from the copy (a checkout reached through a link too), no directory is made through a link an earlier entry put in the copy (a directory name ending in or holding a newline included), a checkout whose path holds a colon runs, and the source state is hashed into an object store of the run's own; cases name files by relative paths (an absolute one reads the checkout)
  @S-mutants-010
  Scenario: --copy proves the test command reads the copy before any mutant
    Given scripts/mutants.sh --copy, and a suite green before mutating
    When  the first listed file is replaced in the copy by a canary (a line no source or data file parses) and the suite runs once
    Then  a run that is not green (a status 1-125, test failure or setup error alike) is "  canary   seen (rc <n>) <file>", one line before the mutants, counted apart from the score
    And   a status of 126, 127 or 128 and up (could not run, a signal: proof of nothing) stops before any mutant, exit 2
    And   a green run stops before any mutant: exit 3, the last line "mutants: ERROR (canary survived: the test command did not read the copy at <path>; it may run against <checkout> instead)"
    And   the canary is restored from its cp backup and proven by cmp before the first mutant; without --copy there is no canary
```

## Must NOT
- @N-mutants-001 every mutated file is byte-identical to its original when the run ends, whatever the outcome; under --copy no file of the checkout is written at all

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-28 · +S-mutants-006 · decision: none -- every status but 0/126/127 counted as a kill, so pytest rc 2-5 (interrupted, internal error, usage, no tests) and rc 1 from a setup error scored mutants as killed; a repo had to wrap its runner to tell them apart
- 2026-12-08 · +S-mutants-007 +S-mutants-008 +S-mutants-009 ~N-mutants-001 · decision: none -- an operator (backlog P1, 2026-11-19): a tier 3 change spent about 45 minutes on mutants, each rerunning a whole suite file, and they reran after each review fix. Cases ordered by a bash trace taken during the baseline, chosen over leaving out the cases the trace never reached: the trace misses code run under env -i and copied scripts, so a left-out case could turn a kill into a false survivor; a survivor still runs every case, so the score is the whole suite's. --copy lets review fixes land while mutants run; a fresh evidence run stays the final check on the final state (S-evidence-022 option B, reuse across runs, still not done). Parallel mutant jobs left out: one more knob on a shared dev box
- 2026-12-08 · ~S-mutants-009 · decision: none -- review round 1 (sonnet; opus security lens): under --copy a mutant reached the checkout through a link to an absolute path, a directory link HEAD had and the index dropped let the overlay write outside the copy, an exported GIT_DIR detached the checkout's HEAD, the list was read live from the checkout, and the tree hash wrote objects into the checkout's store. The copy is now built from the listing alone (no checkout of HEAD) with each parent checked inside the copy; the trace stays uncapped and a signal still stops only the top process of a case (known limits, as before this change)
- 2026-12-08 · ~S-mutants-009 · decision: none -- review round 2 (sonnet; opus security lens): a ':' in the checkout's path split the alternate object list (every --copy run exited 2), mkdir -p made an empty directory outside the copy through a link an earlier entry had put there before the parent check stopped the write, and a checkout reached through a link read its list live
- 2026-12-08 · ~S-mutants-009 · decision: none -- review round 3 (opus security lens): a directory name ending in a newline slipped past both link checks ($(dirname) drops trailing newlines, read takes one line), so the overlay overwrote a file outside the copy through a link; the parent is now taken by parameter expansion. A checkout whose path holds a newline fails closed (exit 2): a known limit
- 2026-12-25 · +S-mutants-010 · decision: none -- docubank billlow13 (2026-12-24): under --copy the test command (scripts/wt.sh test, pytest in a container mounting the worktree) never read the copy, so every mutant ran against the unmutated tree and survived with nothing naming why. A canary run before the mutants now stops that (exit 3). The canary counts as seen on any non-green status, not only a --kill-rc/--kill-match kill: a whole-file canary in a Python module is a pytest collection error (rc 2), so the kill rule would refuse every pytest --copy run, while the baseline was green and the canary is the only change, so any red shows the copy was read. A survivor of a target the suite does not test at all is a false alarm by design: no mutant of it could be killed either
- 2026-12-25 · ~S-mutants-010 · decision: none -- review round 1 (sonnet; opus security lens, both): a canary run ended by a signal (rc 137, a killed wrapper reading the checkout) read as seen, and every mutant then survived against the checkout -- the billlow13 shape again; a status of 128 and up is now exit 2, as --kill-rc already holds (128+ is a signal, not a test result)
