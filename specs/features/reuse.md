# Feature: reuse what exists before creating

A requirement or a bug first revises the feature spec or decision that already covers it. Creating a new one is allowed, with the reason written where review sees it.

```gherkin
Feature: reuse what exists before creating
  @S-reuse-001
  Scenario: find what already covers a requirement
    Given features and decisions sharing words with "rate limit burst"
    When  ant spec find rate limit burst
    Then  they are listed best match first as path:line, and nothing is written
  @S-reuse-002
  Scenario: a new feature needs a reason when related ones exist
    When  ant spec new-feature rate-limit-burst
    Then  it is refused, listing them, until --because "<why none fits>"; the reason is the file's first Revision
  @S-reuse-003
  Scenario: a new decision needs a reason when related ones exist
    When  ant record new decision "Token bucket burst size"
    Then  it is refused, listing them, until --because; the reason is written into the record
  @S-reuse-004
  Scenario: with several features directories, the new feature goes where it is told
    Given features=docs/specs specs/features
    When  ant spec new-feature runtime-dirs --in specs/features
    Then  the file is created there; without --in it goes to the first; a directory not in features= is refused
  @S-reuse-005
  Scenario: the plan starts from every system the change touches
    Then  SKILL.md says to trace every system a multi-step change touches before stating the plan, and references/workflow.md lists them (callers, data and migrations, wire formats and other readers of the same bytes, jobs, flags, the UI)
  @S-reuse-006
  Scenario: code takes the first rung of a reuse ladder that holds
    Then  SKILL.md's Surgical line says to read the code the change touches, then take the first rung that holds -- not needed, already here (name the path), standard library or platform, an installed dependency, one readable line, the minimum -- and never to cut trust-boundary validation, data-loss handling, security or accessibility
    And   the rule table has the row, enforced by judgment, and references/review.md's reviewer prompt has the lens "reuse: name the existing path"
    And   SKILL.md does not ask to subtract neighbouring code: "remove only what your change orphaned" stays, and a neighbouring simplification is its own change
```

## Must NOT
- @N-reuse-001 nothing related means no reason is asked for

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-10-18 · +S-reuse-004 · decision: none -- new-feature put an ant-mode spec in docs/specs, the first of two directories
- 2026-11-28 · ~S-reuse-004 moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-28 · +S-reuse-005 · decision: none -- operator (2026-11-27, QA uplift from pstack): pstack's architect traces every system first; a system the plan does not name is how a change breaks what nobody tested
- 2026-12-06 · +S-reuse-006 · decision: none -- backlog P0 part 2 (ponytail, MIT): "Reuse first" covered features and decisions only, and code had just "the least code"; pstack's "subtract before you add" for neighbouring code deliberately not adopted: it contradicts "remove only what your change orphaned"
