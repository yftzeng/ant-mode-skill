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
```

## Must NOT
- @N-mutants-001 every mutated file is byte-identical to its original when the run ends, whatever the outcome

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-28 · +S-mutants-006 · decision: none -- every status but 0/126/127 counted as a kill, so pytest rc 2-5 (interrupted, internal error, usage, no tests) and rc 1 from a setup error scored mutants as killed; a repo had to wrap its runner to tell them apart
