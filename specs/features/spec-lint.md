# Feature: feature specs are lintable

Feature specs are long-lived Gherkin in a features directory. `ant spec lint` keeps their ids, their tests, their decisions and their index consistent.

```gherkin
Feature: feature specs are lintable
  @S-spec-lint-001
  Scenario: a well-formed repo passes
    When  ant spec lint
    Then  "ant spec lint: OK (<f> features, <s> scenarios, <t> tests)"
  @S-spec-lint-002
  Scenario: tags and ids
    Then  lint names a Scenario without a @S-<feature>-NNN tag, an id of another feature, an id used twice, a Revisions line changed against HEAD, and a removed id tagged again
  @S-spec-lint-003
  Scenario: scenarios and tests point at each other
    Then  an id no test names in a comment line fails, and a test naming an id no feature has fails; a tag inside a string is a fixture, not a reference
  @S-spec-lint-004
  Scenario: decisions and features point at each other
    Then  a D-id named in Revisions must exist, and a decision's Features header must name existing features
  @S-spec-lint-005
  Scenario: the index is generated and kept current
    When  ant spec index
    Then  the index lists each feature, its scenarios, tests and decisions; lint fails when it is missing or stale
  @S-spec-lint-006
  Scenario: the plugin's own repository lints its own specs
    Given the repository is the plugin itself (ANT_HOME is its root)
    Then  its kit tests count as its tests, though they carry the kit marker, and ant spec lint passes there; ci.sh runs it
```

## Must NOT
- @N-spec-lint-001 a file without a gherkin block in a features directory is a prose spec and is not linted
- @N-spec-lint-002 a vendored copy of the kit's tests is not a test of the host repo

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-28 · +S-spec-lint-006 · decision: none -- ant-mode-skill had no .ant/config, so nothing linted its specs; with one, the kit marker hid its own kit tests and 23 scenarios read as untested
