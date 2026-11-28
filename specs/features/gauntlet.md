# Feature: the gauntlet cannot read green by accident

`ant evidence` runs `.ant/gauntlet.conf` once, after the last edit. Every way a layer could pass without having looked is refused by a script, not left to a note.

```gherkin
Feature: the gauntlet cannot read green by accident
  @S-gauntlet-001
  Scenario: a negative control names the failure it expects
    Given a layer "c | 1 | fail:boom | echo boom; exit 1"
    When  ant evidence runs it
    Then  it passes; with "echo other" instead it fails as "failed for another reason"
  @S-gauntlet-002
  Scenario: a control that could not run is not a catch
    Given a control whose command does not exist (rc 127)
    Then  the layer fails as "could not run (rc 127)"
  @S-gauntlet-003
  Scenario: a bare fail is refused
    Given expect = fail with no ERE
    Then  ant gauntlet lint names "fail:<ERE>"
  @S-gauntlet-004
  Scenario: the gauntlet is approved with the spec
    Given an approved change
    When  a layer is deleted from .ant/gauntlet.conf
    Then  ant change status says drifted and ant evidence fails
  @S-gauntlet-005
  Scenario: a layer cannot swallow its own failure
    Given a command with "|| true", "|| :", "; true", "2>/dev/null" or "set +e"
    Then  ant gauntlet lint names the layer and the text
  @S-gauntlet-006
  Scenario: a coverage layer has a threshold
    Given a layer whose name or command says cov without fail-under, threshold or minimum
    Then  lint refuses it; "# threshold: <file and key>" names one kept in a config file
  @S-gauntlet-007
  Scenario: one name per layer, and every layer has one
    Then  lint names a duplicate layer name and a layer without a name
  @S-gauntlet-008
  Scenario: a gauntlet that fails lint runs nothing
    Then  ant evidence stops before the first layer
  @S-gauntlet-009
  Scenario: changed dependency manifests are audited
    Given a manifest changed since the change's base
    Then  the deps_layer runs whatever its tier, or the run fails naming the manifest
  @S-gauntlet-010
  Scenario: a layer reading stdin does not eat the layers after it
    Given a first layer "cat > /dev/null"
    Then  every later layer still runs, and PASS needs every layer accounted for
  @S-gauntlet-011
  Scenario: a last line with no newline is still a layer
    Then  it runs and is reported
  @S-gauntlet-012
  Scenario: suggest names layers for the repo's languages
    When  ant gauntlet suggest
    Then  the project's own make/just/npm targets come first, then candidate lines per ecosystem, miri only for crates with unsafe, and nothing is written
  @S-gauntlet-013
  Scenario: the reference covers every ecosystem suggest knows
    Then  references/gauntlet.md has a section for each, Rust with cargo miri test
  @S-gauntlet-014
  Scenario: a reported number is vetted before it is trusted
    Then  SKILL.md points at references/measure.md, and it asks the seven questions: the limiter, tuned, limits, errors, reproduces, matters end to end, the work happened
    And   the report names its run count, its range and its limiter, or says inconclusive and why
  @S-gauntlet-015
  Scenario: a layer cannot be named review or cross-vendor
    Then  ant gauntlet lint refuses it: both are keys of the tier 3-4 model review in the skip file and the report
  @S-gauntlet-016
  Scenario: one metric over many rounds is a logged loop
    Then  references/measure.md has a section for improving one metric over many rounds
    And   it says: the harness is proven to tell the target case from easier ones, then frozen, and prints its error and work counts; one hypothesis per round, kept only past the noise with the gate green, otherwise reverted in full; every round is a line of .ant/work/<change>/attempts.tsv (hypothesis, change, before, after, delta, verdict); the stop rule pairs a target with a minimum number of rounds and is never relaxed to be met
  @S-gauntlet-017
  Scenario: a layer a higher tier's layer covers stops at a tier
    Given a layer whose tier is a range "2-2" (lowest-highest, each 1 to 4, lowest <= highest)
    When  ant evidence runs at tier 3 or 4
    Then  that layer does not run and its row reads "not required (tiers 2-2)"; at tier 2 it runs as before
    And   ant gauntlet lint refuses a range out of 1-4 or whose lowest is above its highest
  @S-gauntlet-018
  Scenario: a layer that needs a config or a kind of code is suggested only where it is there
    Given a layer conditioned on a file (file:deny.toml) or on code (grep:*.rs:extern "C")
    When  ant gauntlet suggest reads a directory that has it and one that does not
    Then  only the directory that has it gets the layer, and a search that breaks is said, not read as "not there"
    And   Rust's lint layer checks formatting (cargo fmt --check) as Python's does, and its deps layer is cargo deny check advisories
  @S-gauntlet-019
  Scenario: C, Ruby and PHP projects get their layers, and a framework's only in its apps
    Given a CMake project, a Rails app and a plain Ruby gem, and a Laravel app, a Symfony app and a plain PHP library
    When  ant gauntlet suggest
    Then  each gets its ecosystem's layers, the C one with a sanitizer build (AddressSanitizer + UBSan) at tier 2
    And   brakeman and zeitwerk:check go to the Rails app only, pint to the Laravel app only, lint:container to the Symfony app only
```

## Must NOT
- @N-gauntlet-001 a passing layer, a skip with its kind and reason, and the fresh-run check keep working as before

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-10-21 · +S-gauntlet-014 · decision: none -- recorded before ant-mode-skill
- 2026-10-21 · +S-gauntlet-015 · decision: none -- recorded before ant-mode-skill
- 2026-10-21 · +S-gauntlet-016 · decision: none -- recorded before ant-mode-skill
- 2026-10-23 · ~S-gauntlet-015 · decision: none -- cross-vendor is a review key too (tier 4)
- 2026-10-24 · +S-gauntlet-017 · decision: none -- ci-fast is a subset of ci, so tier 3-4 ran it twice (~12 min per run); a tier range lets a covered layer stop at the tier below its cover
- 2026-10-24 · +S-gauntlet-018 · decision: none -- a layer whose tool needs a config (cargo deny licenses) or a kind of code (ASan for FFI) goes red for reasons unrelated to the change where that is missing; miri's unsafe condition is generalised instead of a new mechanism
- 2026-10-24 · +S-gauntlet-019 · decision: none -- C/C++, Ruby and PHP had no lines; the framework checks (brakeman, zeitwerk:check, pint, lint:container) find what the language's tests cannot, and fail on a project without that framework
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
