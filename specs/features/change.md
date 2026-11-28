# Feature: one change, one approval

A change is one requirement or one bug. Its working files live in `.ant/work/<name>/` (ignored); the specs it revises are versioned. Approval is a switch, auto by default.

```gherkin
Feature: one change, one approval
  @S-change-001
  Scenario: a change starts from a base
    When  ant change new rate-limit
    Then  .ant/work/rate-limit/base holds HEAD
  @S-change-002
  Scenario: approval is auto by default
    Given approval=auto
    When  ant change approve rate-limit
    Then  "mode auto" is recorded with the hash of every feature changed since base and of .ant/gauntlet.conf
  @S-change-003
  Scenario: human approval needs the words
    Given ant approval human
    When  ant change approve rate-limit
    Then  it is refused without --by, and with --by the words are recorded
  @S-change-004
  Scenario: an edit after approval is drift
    When  a feature in the change or the gauntlet changes after approval
    Then  ant change status says drifted, and ant evidence and commit.sh refuse
```

## Must NOT
- @N-change-001 a drifted human approval is never replaced by an auto one

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
