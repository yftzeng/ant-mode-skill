# Gauntlet: layers by ecosystem, and what enforces each rule

Read this while building `.ant/gauntlet.conf`. Adapted from old-coder's
`references/gauntlet.md` (MIT, (c) 2026 amazingang); the enforcement column is
ant-mode's.

**Prefer what the project already uses.** Its Makefile, CI config and
containers are the commands that already work on its machines; a generic
`cargo test` fails on a host whose Rust only runs in docker. `ant gauntlet
suggest` lists the project's own gate targets first, then the generic lines
below for every ecosystem it finds, and writes nothing.

**A layer that needs something is offered only where it is.** Some tools go red
for reasons unrelated to the change when their premise is missing: `cargo deny
check licenses` with no `deny.toml` refuses every license; a sanitizer on a crate
with no FFI adds nightly cost and finds nothing miri does not. `gauntlet-tools.tsv`
gates such a line on a tracked config file (`file:<glob>`) or on code
(`grep:<glob>:<ERE>`, like miri's `unsafe`). A condition search that breaks is
printed as such, never read as "not there".

## How the rules are enforced

| Rule | Enforced by |
|---|---|
| One command runs every layer, after the last edit; its report is the evidence | `ant evidence <name> --tier N` |
| No stale artifact feeds a layer | `ant evidence` clears `logs/ant/<name>/`; a layer's own outputs (coverage files, reports): delete them at the start of that layer's command |
| Numbers come from one run on one source state | `ant evidence` (tree id before and after) |
| The set of layers is fixed before the run; dropping one is drift | `ant spec approve` binds `.ant/gauntlet.conf`; `ant evidence` refuses a changed one |
| A layer cannot swallow its own failure (`\|\| true`, `\|\| :`, `; true`, `2>/dev/null`, `&>/dev/null`, `set +e`) | `ant gauntlet lint` (reads the conf, not scripts it calls) |
| A coverage layer has a threshold | `ant gauntlet lint`; a threshold in a config file is named with `# threshold: <file and key>` |
| A home-grown check is proven able to fail, for the reason it claims | negative control `expect = fail:<ERE>`: non-zero, not 126/127 or a signal, log matches |
| Changed dependencies are audited and shown | `ant evidence`: a changed manifest requires the `deps_layer` (default `deps`); EVIDENCE lists the manifest diff |
| Manual mutants are applied, run, undone, and proven run | `scripts/mutants.sh` |
| A property layer says what it generated (`# property`: a `property: <name> examples=<n> [max_len=<m>] seed=<s>` line per property; none, `examples=0` or no seed fails) | `ant evidence` (Property runs) |
| A scenario tagged `@property` maps to a property-based test, or carries `# no-property: <reason>` | `ant spec lint` |
| A model-check layer states a state floor (`--min-states`) and has a negative control on the same spec; the spec states its abstraction | `ant gauntlet lint`; `scripts/modelcheck.sh` (TOO SMALL, BROKEN) |
| Dev-tool versions are pinned | judgment: requirements-dev.txt, exact devDependencies, rust-toolchain.toml |
| The assurance boundary is stated | judgment: coverage and mutation target the subject, not every script around it |

**Property runs in EVIDENCE.** A layer marked `# property` in `.ant/gauntlet.conf`
prints one line per property, `property: <name> examples=<n> [max_len=<m>] seed=<s>`,
from the test itself: count the runs in the property (or the state machine's
teardown), and print the seed it used (`--hypothesis-seed`, fast-check's
`seed`, rapid's `-rapid.seed`, proptest's `PROPTEST_RNG_SEED`). `ant evidence`
lists the lines under Property runs and fails the layer when none is printed,
when one says `examples=0`, or when one has no seed: a property that generated
nothing is green and checked nothing, and one without a seed cannot be
replayed. Tag the scenarios a tier 3-4 failure model names as invariants
`@property`; `ant spec lint` then wants a test naming each that calls a
property-based library between its tag comment and the next, or a
`# no-property: <reason>` line in the scenario.

## Python

| Layer | Tool | Command |
|---|---|---|
| Tests | pytest | `pytest -q` |
| Types | mypy | `mypy <pkg>` (or pyright) |
| Lint + format | ruff | `ruff check . && ruff format --check .` (repo-wide, not the file you touched) |
| Coverage | coverage.py | `pytest --cov=<pkg> --cov-branch --cov-fail-under=<n>`; `diff-cover coverage.xml --fail-under=100` gates changed lines |
| Mutation | mutmut 3+ | `[tool.mutmut] source_paths = ["src/"]`, then `mutmut run`; survivors = weak tests |
| Property-based | hypothesis | `@given(...)` for invariants |
| Deps | pip-audit | `pip-audit` |
| Unused deps | deptry | `deptry .` |
| Fuzzing | atheris | coverage-guided, for parsers of untrusted bytes; see Fuzzing under Any ecosystem |
| Model-based | hypothesis.stateful | a `RuleBasedStateMachine` drives the code and a dict model with the same commands, `@invariant()` compares them; see Formal verification |
| API property testing | Schemathesis | `uvx schemathesis==4.26.2 run <base>/openapi.json --checks all --phases examples,coverage,fuzzing,stateful --max-examples 50 --seed <n> --exclude-method DELETE`, where a FastAPI app or an OpenAPI file exists; see API property testing under Any ecosystem |
| Bounded verification | CrossHair | `crosshair check --analysis_kind=PEP316,icontract,deal <module>` on contracts; symbolic, bounded by `--per_condition_timeout`: a clean run is "no counterexample found in the time", not a proof |

## JavaScript

TypeScript included.

| Layer | Tool | Command |
|---|---|---|
| Tests | vitest / jest / node --test | `npx vitest run` / `npx jest` / the project's `npm test` |
| Types | tsc | `npx tsc --noEmit` |
| Lint | eslint | `npx eslint .` |
| Format | prettier / biome | `npx prettier --check .` / `npx biome ci .`, only where the repo configures one: on a repo that uses neither, it would fail every file |
| Coverage | vitest / jest | `npx vitest run --coverage --coverage.thresholds.lines=<n>` / jest `coverageThreshold` |
| Mutation | Stryker | `npx stryker run`, `mutate: [<changed files>]` |
| Property-based | fast-check | `fc.assert(fc.property(...))` |
| Deps | npm audit | `npm audit --audit-level=high` |
| Unused deps + exports | knip | `npx knip` |
| Model-based | fast-check | `fc.assert(fc.property(fc.commands([...]), cmds => fc.modelRun(setup, cmds)))`; `fc.asyncModelRun` for async code |
| UI properties | Bombadil | `npx @antithesishq/bombadil@0.7.10 browser test --headless --time-limit=5m --specification <spec.ts> <disposable url>`: autonomous exploration of the live UI against temporal properties; exit 2 = a property violated. Only where the project depends on it; see Bombadil under Formal verification |
| Verification | none: no CI-grade verifier | exhaustiveness through a `never` check in a `switch` default is already enforced by the tsc layer; Zod is runtime validation, not verification. Not layers: Gillian-JS (academic) |

## Go

| Layer | Tool | Command |
|---|---|---|
| Tests | go test | `go test ./... -race` |
| Types | compiler | `go build ./...` |
| Lint | go vet + staticcheck | `go vet ./... && staticcheck ./...` |
| Format | gofmt | `gofmt -l .` prints unformatted files and still exits 0: the layer fails on any output |
| Coverage | built-in | `go test -coverprofile=c.out ./...`; no built-in threshold: gate `go tool cover -func=c.out` with a script that fails under `<n>` |
| Mutation | none mature | `scripts/mutants.sh` |
| Property-based | rapid / testing/quick | `rapid.Check(t, ...)` |
| Model-based | rapid | a state machine: `t.Repeat(map[string]func(*rapid.T){...})` with one action per command and a `""` check against the model |
| Deps | govulncheck | `govulncheck ./...` |
| Unused deps | go mod tidy | `go mod tidy -diff` (Go 1.23+): non-zero when go.mod or go.sum would change |
| Fuzzing | built-in | `go test -run=^$ -fuzz=FuzzX -fuzztime=60s -race ./pkg`; races are caught by `-race`, not by fuzzing, so pair them; see Fuzzing under Any ecosystem |
| Bounded verification | none mature | no CBMC/Kani counterpart for Go; use model checking on the design and model-based tests on the code |
| Proofs | Gobra | `gobra --recursive --projectRoot .`, only where the code already carries Gobra contracts (`//@ requires`); it needs hand-written contracts and does not cover all of Go (ETH Zurich, Viper; used for the verified SCION router) |

## Rust

| Layer | Tool | Command |
|---|---|---|
| Tests | cargo | `cargo test` |
| Types | compiler | `cargo check --all-targets` |
| Lint + format | rustfmt + clippy | `cargo fmt --check && cargo clippy --all-targets -- -D warnings` |
| Coverage | llvm-cov | `cargo llvm-cov --branch --fail-under-lines <n>` |
| Mutation | cargo-mutants | `cargo mutants --file <changed file>` |
| Undefined behaviour | miri | `cargo +nightly miri test` |
| Property-based | proptest | `proptest!` |
| Deps | cargo-deny | `cargo deny check advisories`: the RustSec database, as `cargo audit` reads |
| Licenses, bans, sources | cargo-deny | `cargo deny check licenses bans sources`, only where `deny.toml` exists: it states the allowed licenses, banned or duplicate crates and allowed git sources |
| Memory, FFI | AddressSanitizer | `RUSTFLAGS=-Zsanitizer=address cargo +nightly test --target <host>`, only where the crate has `extern "C"` |
| Model-based | proptest-state-machine | `ReferenceStateMachine` (the model) + `StateMachineTest` (the code), `prop_state_machine!` |
| Bounded verification | Kani | `cargo kani`, only where the crate has `#[kani::proof]` harnesses; bit-precise over all inputs up to the loop bound, and `#[kani::unwind(n)]` with its unwinding check keeps the bound honest |

**miri** interprets the test suite and stops at undefined behaviour: out-of-bounds or dangling pointers, use after free, invalid values, data races, Stacked/Tree Borrows violations. Plain tests miss these because UB often "works". Use it on any crate with `unsafe`, including `unsafe` inside a dependency the change calls. `ant gauntlet suggest` proposes it only where the crate's own sources contain `unsafe`.

- Setup: `rustup +nightly component add miri`.
- Cost: tier 3. It needs nightly and runs 10-100x slower.
- Cannot do: FFI and most real I/O (network, foreign syscalls).
  - Gate those tests out with `#[cfg_attr(miri, ignore)]`, and record each one ignored that way.
  - `-Zmiri-disable-isolation` lets tests read the clock and environment.
- Race detection is probabilistic. Repeat runs with `MIRIFLAGS=-Zmiri-many-seeds`.

**Sanitizers** cover what miri cannot: FFI and real I/O, at near-native speed.
`--target` is required so build scripts and proc macros are not instrumented.
ThreadSanitizer (`-Zsanitizer=thread`) also needs `-Zbuild-std`, or the
uninstrumented standard library reports false races; it belongs to the
Concurrency row below, picked from the failure model.

**Not layers:** `cargo geiger` counts `unsafe` in the crate and its dependencies
but fails on nothing; forbid it in your own code with `#![forbid(unsafe_code)]`,
and quote geiger's numbers as information. `loom` runs only tests written
against `loom::sync`; `--cfg loom` on a crate without them reruns the plain
suite and is green by construction.

## C / C++

| Layer | Tool | Command |
|---|---|---|
| Tests | CTest / meson | a fresh build dir each run: `rm -rf build-ant && cmake -S . -B build-ant && cmake --build build-ant && ctest --test-dir build-ant --output-on-failure` (meson: `meson setup` + `meson test`) |
| Compile | compiler | `-Wall -Wextra -Werror` in the project's own build; warnings that are not errors are not a layer |
| Lint | cppcheck / clang-tidy | `cppcheck --enable=warning,performance,portability --error-exitcode=1 --inline-suppr .`; clang-tidy needs `compile_commands.json` (`-DCMAKE_EXPORT_COMPILE_COMMANDS=ON`), so take it from the project's own target |
| Format | clang-format | `clang-format --dry-run --Werror` on the tracked sources, only where `.clang-format` exists |
| Memory + UB | AddressSanitizer + UBSan | a second build with `-fsanitize=address,undefined -fno-sanitize-recover=all`, then the tests. **Tier 2, not 3**: in C a memory error is the ordinary bug, and `-fno-sanitize-recover` makes UBSan stop instead of print |
| Uninitialised reads | MemorySanitizer / Valgrind | MSan (clang, every dependency instrumented) or `valgrind --error-exitcode=1 --leak-check=full` on the test binary |
| Concurrency | ThreadSanitizer | `-fsanitize=thread`, its own build: it cannot be combined with ASan |
| Coverage | gcovr / llvm-cov | `--coverage` build, then `gcovr --fail-under-line <n>` |
| Mutation | Mull | `mull-runner` on a build compiled with its plugin; or `scripts/mutants.sh` |
| Fuzzing | libFuzzer / AFL++ | `-fsanitize=fuzzer,address`; see Fuzzing under Any ecosystem |
| Property-based | RapidCheck | C++ only |
| Bounded verification | CBMC / ESBMC | `cbmc <harness.c> --function <harness> --unwind <n> --unwinding-assertions --bounds-check --pointer-check --signed-overflow-check`, where harnesses use `__CPROVER_assume`; without `--unwinding-assertions` a loop deeper than the bound is silently cut and the run is green |
| API / ABI | libabigail | `abidiff old.so new.so` when the library is shipped |
| Deps | OSV-Scanner | `osv-scanner scan source -r .` reads conan / vcpkg lockfiles; with no lockfile it has nothing to check, so take it only where one exists |

## Ruby

Rails included: the checks under the table run only in a Rails app (`bin/rails`).

| Layer | Tool | Command |
|---|---|---|
| Tests | RSpec / Minitest | `bundle exec rspec` (where `.rspec` exists) / `bundle exec rake test` (where `test/test_helper.rb` exists) |
| Lint + format | RuboCop / Standard | `bundle exec rubocop` with rubocop-rails and rubocop-rspec where used / `bundle exec standardrb` |
| Types | Sorbet / Steep | `bundle exec srb tc` / `bundle exec steep check` (RBS), only where configured |
| Coverage | SimpleCov | `SimpleCov.minimum_coverage <n>` in the test helper: name it with `# threshold:` |
| Mutation | mutant | `bundle exec mutant run`; free for open source, a paid licence for commercial code |
| Deps | bundler-audit | `bundle-audit check --update` |
| Licenses | license_finder | `license_finder` against a decisions file |

**Rails:**

| Layer | Tool | Command |
|---|---|---|
| Security | Brakeman | `bundle exec brakeman --quiet --no-pager`: SQL injection, mass assignment, unsafe redirects; it exits non-zero on a warning |
| Autoload | Zeitwerk | `bin/rails zeitwerk:check`: a file whose constant does not match its path loads in development and fails in production (eager load) |
| N+1 queries | Bullet | `Bullet.raise = true` in the test environment, so an N+1 query fails the test that caused it |
| Migrations | strong_migrations + round trip | strong_migrations refuses unsafe migrations when they run; `bin/rails db:migrate && bin/rails db:rollback && bin/rails db:migrate` on a disposable database proves the down direction |
| I18n | i18n-tasks | `bundle exec i18n-tasks missing`, where `config/i18n-tasks.yml` exists |

## PHP

Laravel and Symfony included: their checks run only in their apps (`artisan`, `bin/console`).

| Layer | Tool | Command |
|---|---|---|
| Tests | PHPUnit / Pest | `vendor/bin/phpunit` / `vendor/bin/pest`; a Pest app also has `phpunit.xml`, so keep one of the two lines |
| Types | PHPStan / Psalm | `vendor/bin/phpstan analyse` at the project's level, with Larastan (Laravel) or phpstan-symfony / `vendor/bin/psalm` |
| Taint | Psalm | `vendor/bin/psalm --taint-analysis`: user input reaching SQL, shell or HTML |
| Format | PHP-CS-Fixer / Pint | `vendor/bin/php-cs-fixer fix --dry-run --diff` / `vendor/bin/pint --test` (Laravel) |
| Coverage | PHPUnit / Pest | `vendor/bin/pest --coverage --min=<n>`; PHPUnit has no threshold flag, gate its clover report |
| Mutation | Infection | `vendor/bin/infection --min-msi=<n>` |
| Deps | Composer | `composer validate --strict && composer audit` |
| Unused / missing deps | composer-unused / composer-require-checker | the second finds code using a package that only arrives transitively |
| Upgrade drift | Rector | `vendor/bin/rector process --dry-run`, where `rector.php` exists |
| API compatibility | roave/backward-compatibility-check | when the package is published |

**Laravel:** `php artisan test` runs the same suite as the Tests row; `pint --test` is the format layer.
**Symfony:** `php bin/console lint:container` (services that cannot be built), `lint:yaml config`, `lint:twig templates` where templates exist; `doctrine:schema:validate` needs the database, so it is the project's own target.

## Java

| Layer | Tool | Command |
|---|---|---|
| Tests | JUnit 5 | `./mvnw test` / `./gradlew test` |
| Types | javac | `./mvnw compile` / `./gradlew classes` |
| Lint + format | Checkstyle + Spotless | `./mvnw checkstyle:check spotless:check` / `./gradlew check spotlessCheck` |
| Coverage | JaCoCo | `jacoco:check` with a rule (`./mvnw verify`) / `jacocoTestCoverageVerification` |
| Mutation | PIT | `./mvnw test-compile org.pitest:pitest-maven:mutationCoverage` / `./gradlew pitest` |
| Property-based | jqwik | `@Property` |
| Model-based | jqwik | stateful: `ActionChain` / `Action` per command against a model, `@Property` over `ActionChainArbitrary` |
| Bounded verification | JBMC | `jbmc <Class.method> --classpath <classes> --unwind <n> --unwinding-assertions`, with `org.cprover.CProver` nondet inputs |
| Static analysis | Error Prone / SpotBugs | compiler plugin / `spotbugs:check` |
| Deps | OWASP dependency-check | `./mvnw org.owasp:dependency-check-maven:check -DfailBuildOnCVSS=7` |
| Unused deps | maven-dependency-plugin | `./mvnw dependency:analyze -DfailOnWarning=true` |
| Concurrency | jcstress | stress tests for the Java memory model, Tier 3 |
| Fuzzing | Jazzer | JUnit `@FuzzTest` |
| API compatibility | japicmp | when the artifact is published |

## Scala

| Layer | Tool | Command |
|---|---|---|
| Tests | MUnit / ScalaTest | `sbt test` |
| Types | compiler | `sbt "compile" "Test / compile"` |
| Lint + format | Scalafix + Scalafmt | `sbt scalafmtCheckAll "scalafixAll --check"` |
| Coverage | scoverage | `sbt clean coverage test coverageReport`, with `coverageMinimumStmtTotal` and `coverageFailOnMinimum := true` |
| Mutation | Stryker4s | `sbt stryker` |
| Property-based | ScalaCheck | `Properties` |

## SQL

There is no portable runner. Use the project's migration or query framework against a disposable instance of the production engine.

| Layer | Tool | Command |
|---|---|---|
| Tests | project / dbt | `dbt test`; migrations, constraints, result-set assertions |
| Parse + schema | SQLFluff + the database | `sqlfluff parse --dialect <d> <changed.sql>`, then prepare or explain each changed statement against the disposable database |
| Lint | SQLFluff | `sqlfluff lint --dialect <d> .` |
| Coverage | spec-to-test map | every changed statement, predicate branch, constraint and migration direction maps to a test; list the unexercised ones |
| Mutation | manual | `scripts/mutants.sh` on predicates, joins, aggregates, constraints, migration steps |

## Elisp

Emacs Lisp.

| Layer | Tool | Command |
|---|---|---|
| Tests | ERT | `emacs -Q --batch -L . -l ert -l <test-file> -f ert-run-tests-batch-and-exit` |
| Compile | byte compiler | `emacs -Q --batch -L . --eval '(setq byte-compile-error-on-warn t)' -f batch-byte-compile <files>` |
| Lint | package-lint + checkdoc | in batch mode over every changed `.el` |
| Coverage | testcover / undercover.el | instrument changed files under ERT |
| Mutation | manual | `scripts/mutants.sh` |

## TLA+

Model checking a design. Read Formal verification below first.

| Layer | Tool | Command |
|---|---|---|
| Model check | TLC | `scripts/modelcheck.sh --min-states <n> [--config X.cfg] spec.tla`: TLC 2.19 (tla2tools 1.7.4, sha256-pinned) in a digest-pinned eclipse-temurin container, no host Java |
| Negative control | TLC | the same spec under a buggy config: `expect fail:Invariant <Name> is violated` |
| Bounded, symbolic | Apalache | `apalache-mc check --inv=<Inv> --length=<k> spec.tla` where state spaces are too big to enumerate; it needs type annotations |

## Quint

| Layer | Tool | Command |
|---|---|---|
| Simulation | quint | `npx @informalsystems/quint run --invariant=<Inv> --max-samples=10000 spec.qnt`: random traces, not exhaustive |
| Model check | quint + Apalache | `quint verify --invariant=<Inv> spec.qnt`, bounded and exhaustive to its length; Apalache needs a JVM, so run it in a container |

## Lean

| Layer | Tool | Command |
|---|---|---|
| Proofs | Lean 4 + Lake | `lake build`; a `sorry` compiles with a warning, so fail on it: `! grep -rn sorry --include=*.lean .` as its own layer. A proof can also rest on an axiom of its own or on `native_decide` (one axiom per use), which neither sees: `#print axioms <theorem>` lists everything it rests on, through its lemmas too, and more than `propext`, `Classical.choice` and `Quot.sound` is a finding |

## Dafny

| Layer | Tool | Command |
|---|---|---|
| Proofs | Dafny | `dafny verify *.dfy`; an `assume` or `{:axiom}` is an unproved premise, so list each one |

## OpenAPI

| Layer | Tool | Command |
|---|---|---|
| API property testing | Schemathesis | `uvx schemathesis==4.26.2 run openapi.yaml --url <disposable stack> --checks all --phases examples,coverage,fuzzing,stateful --max-examples 50 --seed <n> --exclude-method DELETE`; report operations and examples run, and the seed |

## History checking

| Layer | Tool | Command |
|---|---|---|
| Isolation anomalies | Elle (elle-cli 0.1.11) | `java -jar elle-cli-0.1.11-standalone.jar --model rw-register --anomalies G0,G1c,G-single,G2 run.history.edn`, in the pinned JRE container |
| Linearizability | Porcupine | `porcupine.CheckOperations(model, history)` in a Go test, run with `-race` |

A history checker is only as good as its history: record operations from the real code against the real database, with concurrency high enough to overlap, and report the operation count and the overlap. Negative control: the history from a build without the lock must show the anomaly.

## Any ecosystem

These are extended layers. Pick them per task from the Tier 3 failure model, or when the domain plainly calls for one.

| Layer | Tools | When |
|---|---|---|
| Dependency audit | pip-audit / npm audit / govulncheck / cargo-audit | the dependency set changed: `ant evidence` requires it |
| License check | pip-licenses / license-checker / go-licenses / cargo-license | new deps in redistributable code |
| Secret scan | gitleaks | on the diff before committing |
| Capability diff | diff review, or semgrep rules | Did the change start using network, subprocess, filesystem or env it did not before? An unrequested capability is a red flag. |
| Suite health | pytest-randomly / `vitest --sequence.shuffle` / `go test -shuffle=on` | random order; repeat suspected flakes |
| API compatibility | griffe / api-extractor / apidiff / cargo-semver-checks | a public API is touched |
| Concurrency | `go test -race` / ThreadSanitizer / loom / miri / stress + rerun | Tier 3, when the failure model names races |
| History checking | Porcupine (Go, MIT) / Elle (Clojure, EPL-2.0) | Tier 3-4, concurrency through a database: record a concurrent history (call, return, result per operation) from the real code and DB, then check it. Porcupine: single-object linearizability. Elle: transactional anomalies (G0, G1, G2, lost update, read skew) against the isolation level claimed. Elle needs a JVM (elle-cli in a container) and grows with history length; offered only where a history file (`*.history.edn`) or the porcupine import exists. See History checking |
| API property testing | Schemathesis / RESTler | Tier 3-4, an HTTP API with a schema: generated requests from OpenAPI find 5xx, schema non-conformance and broken stateful links. RESTler (microsoft/restler-fuzzer) is the alternative for deep request sequences. **Disposable stack and tenant only**; exclude destructive operations (`--exclude-method DELETE`) unless the DB is disposable |
| Fault injection | Toxiproxy (Shopify, MIT) | when the failure model names network or dependency failure: a proxy in front of the DB, broker or upstream adds latency, resets, bandwidth limits and timeouts while the tests run. No suggest row: it has no artefact to gate on until the project wires one, and then the project's own target is the command |
| Duplicate delivery | a test that delivers every message (or reruns every writing step) twice | the failure model names duplicate delivery: one effect, no duplicate row |
| Burst on recovery | a restart-under-backlog test: stop the consumer, build a large backlog, restart it | the failure model names a burst on recovery: the downstream (connections, writes per second) stays under its limit |
| Performance | pytest-benchmark / hyperfine / criterion | only when the spec states a budget |
| UI | axe-core / Playwright screenshots / Lighthouse; Bombadil for properties over the live UI | user-facing UI changed; Bombadil when a UI rule is a property of every trace (see Bombadil) |
| Version matrix | tox / nox / CI matrix | the project claims several versions |
| Unused deps | deptry / knip / `go mod tidy -diff` / cargo-machete / `dependency:analyze` / composer-unused | the manifest changed. Each guesses from imports, so macros, plugins and renamed packages give false positives: allow-list them in the tool's config, never `\|\| true` |
| Fuzzing | cargo-fuzz / `go test -fuzz` / atheris / Jazzer / libFuzzer / AFL++ | Tier 3, for code that parses untrusted input (protocols, file formats, pre-auth requests). A green run says only "nothing found in this time with this corpus": EVIDENCE states both, and a crash input becomes a regression test |
| Observability | assert critical paths emit logs or metrics | the failure model includes "fails silently" |
| Model checking | TLA+ (TLC, Apalache) / Quint / Alloy | Tier 3-4, when the failure model names a race, lock order, a state machine or a money/authz invariant: see Formal verification |
| Model-based testing | hypothesis.stateful / fast-check / rapid / proptest-state-machine / jqwik | the code against an executable model, through random command sequences: see Formal verification |
| Proofs | Lean 4 / Dafny / Verus / Coq | only where the repo already has proofs: they verify their own artefacts, not the Python/TS beside them |

A new dependency is a SPEC matter first: give it a one-line reason in the setup plan. EVIDENCE shows the manifest diff.

## Formal verification

**When.** Tier 3-4, when the failure model names concurrency (a race, check-then-act, lock order), a state machine (illegal or unreachable states), or a money or authz invariant. Tests reach an interleaving by luck; a model checker enumerates them. Not for a pure function an example or property test already pins.

| Kind | What it checks | Tools | Enforced by |
|---|---|---|---|
| Model checking | a **design**: every interleaving of a small model | TLA+/PlusCal with TLC or Apalache, Quint, Alloy | `scripts/modelcheck.sh` + `ant gauntlet lint` (TLC); judgment for the rest |
| Model-based testing | the **code** against an executable model, through random command sequences | Python hypothesis `RuleBasedStateMachine`; JS/TS fast-check `fc.commands` + `fc.modelRun` / `fc.asyncModelRun`; Go rapid state machine (`t.Repeat`); Rust proptest-state-machine; Java jqwik actions | judgment: a mutant (below) |
| Bounded code verification | the code, over all inputs up to a bound | Rust Kani, C CBMC / ESBMC, Java JBMC, Python CrossHair (contracts; symbolic, time-bounded) | the tool's exit status; judgment for the bound |
| Proofs | their own artefacts, completely | Lean 4, Dafny, Verus, Coq, Go Gobra | the tool, **only where the repo already has them** |

Model-based testing is the bridge: TLA+ says the design is right, the stateful test says the code behaves like the design's model. It is the cheapest of the four for a repo whose tests already run.

**A green that never looked.** A model can abstract the bug away (atomic transactions hide a READ COMMITTED snapshot race), explore three states, or describe code that has since changed. Three rules, each enforced where it can be:

1. **A state count with a floor.** The layer reports distinct states and fails under `--min-states <n>` (`TOO SMALL`); `ant gauntlet lint` refuses a model-check layer without one. A model-based test reports its number of command sequences and their maximum length.
2. **A negative control.** A known-bad variant must fail for its reason: the same spec under a buggy config, `expect fail:Invariant <Name> is violated`. Keep the bug behind a CONSTANT in the one module: a mutant kept as a second copy drifts from the model it is meant to break. `ant gauntlet lint` refuses a passing model-check layer without a control on the same spec, and a control ERE that would also match `BROKEN`. For model-based tests: a mutant of the implementation (the language's mutation tool or `scripts/mutants.sh`) must be caught.
3. **A stated abstraction.** The spec's header says what the model assumes: isolation level, what is one atomic step, fairness, what is not modelled. `scripts/modelcheck.sh` refuses a spec without an `Abstraction:` line (`BROKEN`). Whether the abstraction is faithful is judgment, and the reviewer's first question.

`modelcheck.sh` tells five outcomes apart, last line first: `PASS` (0), `VIOLATION` / `DEADLOCK` / `TOO SMALL` (1), `BROKEN` (2: TLC did not finish, no state count, wrong jar, no docker, no abstraction). A broken check is never a violation, so a control whose spec stopped parsing fails "for another reason". `--config` defaults to the spec's name with `.cfg` beside it (TLC's own rule); `--log <file> --rc <n>` reads TLC output already captured, which is how the parser tests run without Java. TLC runs in a container, no Java on the host: the image is pinned by digest and `tla2tools.jar` by version and sha256, fetched once into `${ANT_TLA_CACHE:-~/.cache/ant-mode}`; `ANT_TLA_JAR` names a jar already here (still checked against the sha256) and `ANT_TLC_IMAGE` replaces the image.

**Cost.** Writing the first model of a protocol: an hour to a day. TLC on a 2-3 process model: seconds; each added process or value multiplies the states. Kani / CBMC: minutes per harness, more as the bound grows. Proofs: days, and only where someone maintains them. Run them at tier 3-4, not on every commit.

**Cannot.** A model checker checks the model, not the code; it says nothing beyond its constants (3 processes, not 4) or its stated isolation level. Bounded tools say nothing past the bound. A proof covers its artefact, not the Python or TypeScript that calls it. None of them replaces the tests; liveness needs fairness assumptions that are themselves premises.

**Spec-code drift.** A model describes the code on the day it was written. Keep the link one of two ways:
- **Shared names, checked by a guard**: the states, actions and constants of the spec are the names of the code's enum, functions and settings, and a guard greps both and fails on a name present in one only.
- **Trace validation**: the test suite (or production) logs each step as a state of the spec, and TLC or Quint checks the log is a behaviour the spec allows (as done for CometBFT and etcd raft). A run the spec forbids is code that drifted, or a model that was wrong. Judgment until wired.

**Property runs.** A property layer, model-based tests included, is marked `# property` and reports its examples, maximum sequence length and seed (see Property runs in EVIDENCE above).

### Bombadil

Property-based testing for web and terminal UIs (antithesishq/bombadil, MIT, Rust, 0.7.10): it explores the live UI by generating actions itself, and checks properties written in TypeScript as temporal formulas over the trace of states.

- **Temporal properties over traces**: `always(...)` (an invariant of every state), `eventually(...)` within N steps ("the error eventually disappears"), sliding windows, state machines. This is the shape most UI rules have: they are about sequences, not one render.
- **Default properties** come free: no uncaught exception, no 5xx, no console error. Re-export them before writing any of your own.
- **Shrinking with a recorded seed**: a violation is reduced to a short action sequence and replayed with `--reproduce`; record the output path and seed in EVIDENCE.
- **Exploration coverage is the anti-vacuity number**: report the states and actions explored, and the properties' activations. A property never activated (its antecedent never true) checked nothing.
- **Negative control**: a build with a known UI defect must end with exit 2.
- **It clicks destructive actions.** Run it against a disposable stack and tenant, never a shared dev DB, and restrict its action generators away from delete, purge and anything that mails or bills.

**Concepts, not layers.** Quickstrom (LTL specifications of web apps, Bombadil's predecessor) is where these ideas come from. Deterministic simulation (FoundationDB's simulator, Antithesis, and in Rust/tokio madsim and turmoil) runs a whole distributed system under one seeded scheduler so every interleaving and fault is replayable; it is an architecture the code must be built for, not a layer to add. A verified core compiled to WebAssembly behind a TypeScript app (Rust + Kani) is an architecture choice, not a gauntlet layer.

## Manual mutation: `scripts/mutants.sh`

**Reach for the language's mutation tool first.** It mutates the syntax tree, so it cannot apply a mutant to code that moved. A hand-written list is a second copy of the code and goes stale on every refactor; `mutants.sh` therefore treats a missing or non-unique anchor as an error.

Keep the list in the repo (default `.ant/mutants`) so the rerun is free and the score is auditable:

```
@@ src/clamp.py
- if x < 0:
+ if x <= 0:
```

1. Choose 3-5 plausible bugs in the changed logic. For example:
   - a flipped comparison;
   - an off-by-one bound;
   - a deleted branch or early return;
   - `and` swapped with `or`;
   - a constant returned in place of the value.
2. Run `scripts/mutants.sh -- <test command>`. It works through these steps:
   1. Checks that the suite is green first.
   2. For each mutant: applies it, proves the file changed, runs the tests, restores the file and proves the restore with cmp.
   3. Reruns the suite green.
   4. Ends on `mutants: N/N killed`.
   - A suite of several files: give each as `--case '<command>'` instead of one command after `--`. Each case is traced once (bash `set -x` through `BASH_ENV`) during the baseline; a mutant runs the case whose trace came nearest its line first and stops at the first kill. A survivor has run every case, so the score is the whole suite's: the trace only orders. Under a mutant the command sees `MUTANTS_FAIL_FAST=1`; stop at the first failure there (`pytest -x`; the kit's bash suites exit 1 from `bad()`).
   - During review: run it with `--copy` in the background (`scripts/detach.sh`). It mutates a copy of the checkout taken at the start, so review fixes land meanwhile and nothing reads a mutated file; its last line names the tree it ran on and says when the checkout has moved since. A canary run first proves the test command reads the copy; exit 3 means it does not (a wrapper or container that runs against the checkout): point the command at the copy, by relative paths, or run without `--copy`. Do not rerun mutants after each fix: a survivor found on the copy is still a missing test; the final run is the one in `ant evidence`, on the final state.
3. A survivor is either a missing assertion or an equivalent mutant (one no input can tell apart).
   - Missing assertion: add the test that kills it.
   - Equivalent mutant: replace it with one that is not equivalent.
4. Report the last line, and say how execution was proven.

**The runner must prove it executed each mutant.** This defect can only inflate the score, so it never turns a gauntlet red. old-coder's demo counted kills for mutants it never ran: two same-size mutants written in the same second shared a bytecode cache. `mutants.sh` defends against it in four ways:
- it checks each mutant's content hash before the run;
- it waits a second before every write, so no two versions of a file share an mtime;
- it sets `PYTHONDONTWRITEBYTECODE=1`;
- it treats a test command that could not run (126/127) as an error, not a kill.

## Negative controls

A control is a layer that must fail: `bad-input | 2 | fail:rejects empty name | scripts/check-names.sh test/fixtures/empty.txt`.

`fail:<ERE>` pins the reason. A control can exit non-zero for the wrong reason, such as a typo or a missing fixture, and still report a catch. A control proves only its named bad case, not the whole tool. For each identified fail-open mode, give it:
- one known-bad fixture;
- one input that cannot be read.

A must-find-nothing grep has three outcomes:
- rc 1 (no match) is the only pass;
- rc 0 means the forbidden thing exists;
- rc 2 or higher means the check itself broke.

Spell all three out in the script; never `|| true` it.
