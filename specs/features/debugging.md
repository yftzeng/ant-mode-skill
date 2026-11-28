# Feature: debugging

A bug whose cause is not yet known is found before it is fixed: reproduced where it was seen, narrowed by checks rather than guesses, and fixed only once a run has shown the mechanism. Whoever reads the fix relies on its cause having been observed, not inferred.

```gherkin
Feature: a bug's cause is found before it is fixed
  @S-debugging-001
  Scenario: reproduce where it was seen, then narrow by checks
    Then  references/workflow.md has a section for a bug whose cause is unknown, and SKILL.md's tier 2 points at it
    And   it says: reproduce on the surface where it was reported, a passing unit test is not a repro; list the candidate causes and run the check that rules out the most; bisect a regression with the repro (git bisect run); confirm the mechanism from a run before the fix; verify the fix on the same repro
  @S-debugging-002
  Scenario: two failed fixes on one premise test the premise
    Then  SKILL.md's rule table has a row: two fixes sharing one premise failed the same check -> write the premise down and test it, every condition it needs, before a third; enforced by judgment
    And   the bug section of references/workflow.md says the same
  @S-debugging-003
  Scenario: the symptom is reproduced twice through the real path, never injected
    Then  the bug section of references/workflow.md says the symptom is shown twice, each through the path a user or caller takes; preconditions (an account, a row, a clock) may be seeded; the symptom itself -- the wrong value, the error, the broken state -- is never injected
    And   SKILL.md's rule table has the row, enforced by judgment
```

## Must NOT
- @N-debugging-001 a fix ships for a cause no run has shown

## Revisions
- 2026-10-21 · +S-debugging-001 +S-debugging-002 · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-28 · +S-debugging-003 · decision: none -- operator (2026-11-27, QA uplift from pstack): a symptom injected into a fixture reproduces the injection, not the bug; once is not enough to tell a bug from a one-off
