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
  @S-gauntlet-020
  Scenario: a formal-verification layer is suggested only where its artefacts are
    Given a directory with a TLA+ spec and its .cfg, one with a .tla and no .cfg, a Quint spec, a Lean lakefile, a Dafny file, a crate with kani::proof and one without, a C file with __CPROVER
    When  ant gauntlet suggest
    Then  TLC goes only to the directory whose spec has a .cfg, through scripts/modelcheck.sh with a --min-states placeholder; quint, lake build and dafny verify go where their files are; cargo kani only to the crate with a proof harness; cbmc only where __CPROVER is
  @S-gauntlet-021
  Scenario: a model-check layer states a state floor and carries a negative control
    Given a layer that calls modelcheck.sh
    Then  ant gauntlet lint refuses it without --min-states <n> (n >= 1, at most 15 digits: a longer floor is past what the shell compares)
    And   refuses a passing model-check layer unless a layer with expect fail:<ERE> runs modelcheck.sh on the same spec
  @S-gauntlet-022
  Scenario: the model-check runner tells a violation, a model too small to have looked, and a broken check apart
    Given TLC output for a pass, an invariant violation, a deadlock, a parse error, a run with no state count, and a pass under the floor
    When  scripts/modelcheck.sh reads it
    Then  its last line is the verdict: PASS with the distinct-state count and the floor (exit 0); VIOLATION or DEADLOCK quoting TLC's error line (exit 1); TOO SMALL naming count and floor (exit 1); BROKEN for a TLC that did not finish (exit 2)
    And   a floor past 15 digits is refused (BROKEN) and a state count past 18 digits, one the shell cannot compare, is BROKEN -- never PASS
    And   a spec whose header does not state its abstraction ("Abstraction:") is BROKEN before TLC runs
  @S-gauntlet-023
  Scenario: TLC runs in a pinned container, and a host that cannot run it says so
    Given a pinned eclipse-temurin image digest and a pinned tla2tools.jar version and sha256
    When  ANT_TEST_LIVE_TLC=1 and docker is available
    Then  a known-good spec passes and its buggy configuration ends VIOLATION, end to end
    And   a jar whose sha256 differs is BROKEN before any container runs, and a run that was not asked for or a host without docker reports the live case skipped with its reason, never as a pass
  @S-gauntlet-024
  Scenario: the reference says when formal verification pays and how it reads green without looking
    Then  references/gauntlet.md has a Formal verification section: when (tier 3-4 failure model names concurrency, a state machine, a money or authz invariant), model checking, bounded code verification and proofs where present, the three anti-vacuity rules (state count floor, negative control, stated abstraction), cost, what it cannot do, and spec-code drift
    And   Python, Rust, C and Java rows name CrossHair, Kani, CBMC and JBMC; Go names Gobra as a proof that needs hand-written contracts and says no mature bounded checker; TypeScript says no CI-grade verifier, that tsc already enforces never-exhaustiveness and that Zod is runtime validation
    And   it describes trace validation (test or production logs checked against the spec) as the way to keep a model linked to the code
  @S-gauntlet-025
  Scenario: model-based testing checks the code against an executable model, and is proven able to fail
    Then  references/gauntlet.md has a model-based (stateful property) testing kind with a row per language: hypothesis RuleBasedStateMachine, fast-check fc.commands with fc.modelRun, rapid state machines, proptest-state-machine, jqwik actions
    And   it says a mutant of the implementation must be caught, and the report gives the number of command sequences and their maximum length
    And   ant gauntlet suggest offers Gobra only where *.go files carry Gobra contract comments
  @S-gauntlet-026
  Scenario: Bombadil, property-based testing of a live UI, is offered only where it is used, at a pinned version
    Given a JavaScript project that depends on @antithesishq/bombadil or has a spec importing it, and one that does neither
    When  ant gauntlet suggest
    Then  only the first gets a bombadil layer, with the version pinned in its command
    And   references/gauntlet.md names Bombadil in the JavaScript table and the UI row, with temporal properties over traces, default properties, shrinking with a recorded seed, exploration coverage as anti-vacuity, and a disposable stack and tenant because exploration clicks destructive actions
  @S-gauntlet-027
  Scenario: API property testing, history checking and fault injection are offered where their artefacts are
    Given an OpenAPI schema file, a FastAPI app, a Go module importing porcupine, a *.history.edn file, and a project with none of them
    When  ant gauntlet suggest
    Then  Schemathesis (pinned) goes to the schema and the FastAPI app with a seed, a disposable URL and DELETE excluded; Porcupine to the Go module; Elle (pinned elle-cli in a container) to the history file; nothing to the bare project
    And   references/gauntlet.md has API property testing, history checking (Porcupine for linearizability, Elle for isolation anomalies) and fault injection (Toxiproxy) rows, RESTler as an alternative, and credits Quickstrom and deterministic simulation as concepts, not layers
  @S-gauntlet-028
  Scenario: the rules ask a property test for a pure parser, ordering or money function
    Given skills/ant-mode/SKILL.md
    Then  its rules table has the row "A change to a pure parser, ordering or money function adds at least one property test", enforced by judgment, within the SKILL.md size cap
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
- 2026-12-01 · +S-gauntlet-020 +S-gauntlet-021 +S-gauntlet-022 +S-gauntlet-023 +S-gauntlet-024 +S-gauntlet-025 · decision: none -- check-then-act races and lock order are reached by tests only by luck; a model checker enumerates interleavings, and the failure mode ant-mode guards against (a green that never looked) gets the same three answers as every other layer: a count with a floor, a negative control, a stated premise. TLC's container case runs only when asked (ANT_TEST_LIVE_TLC=1): it pulls an image (salvaged from an earlier in-repo branch)
- 2026-12-01 · +S-gauntlet-026 · decision: none -- Bombadil (antithesishq, MIT) brings property-based testing to live UIs with temporal properties over traces; its concepts (default properties, shrinking with a seed, exploration coverage) apply beyond UIs (salvaged from an earlier in-repo branch)
- 2026-12-01 · +S-gauntlet-027 · decision: none -- defects cluster at API boundaries, isolation anomalies and dependency failures; Schemathesis, Porcupine/Elle and Toxiproxy each check one of those against the running code, under the same anti-vacuity rules (salvaged from an earlier in-repo branch)
- 2026-12-01 · ~S-gauntlet-021 ~S-gauntlet-022 · review C+D round 1 (sonnet, opus security lens) · decision: none -- SCD1-M2 (a floor or count past what the shell compares made the floor test error and read as a pass)
- 2026-12-31 · +S-gauntlet-028 · decision: none -- the operator asked (2026-12-31) for property tests by default on pure logic; a consuming repository already holds the line in its own test guide. A rule row, enforced by judgment: which function is pure and which input space matters is not something a lint can tell, and a lint on file names would miss a parser in a module of another name
