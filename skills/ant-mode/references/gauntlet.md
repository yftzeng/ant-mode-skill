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
| Deps | govulncheck | `govulncheck ./...` |
| Unused deps | go mod tidy | `go mod tidy -diff` (Go 1.23+): non-zero when go.mod or go.sum would change |
| Fuzzing | built-in | `go test -run=^$ -fuzz=FuzzX -fuzztime=60s ./pkg`; see Fuzzing under Any ecosystem |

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
| Performance | pytest-benchmark / hyperfine / criterion | only when the spec states a budget |
| UI | axe-core / Playwright screenshots / Lighthouse | user-facing UI changed |
| Version matrix | tox / nox / CI matrix | the project claims several versions |
| Unused deps | deptry / knip / `go mod tidy -diff` / cargo-machete / `dependency:analyze` / composer-unused | the manifest changed. Each guesses from imports, so macros, plugins and renamed packages give false positives: allow-list them in the tool's config, never `\|\| true` |
| Fuzzing | cargo-fuzz / `go test -fuzz` / atheris / Jazzer / libFuzzer / AFL++ | Tier 3, for code that parses untrusted input (protocols, file formats, pre-auth requests). A green run says only "nothing found in this time with this corpus": EVIDENCE states both, and a crash input becomes a regression test |
| Observability | assert critical paths emit logs or metrics | the failure model includes "fails silently" |

A new dependency is a SPEC matter first: give it a one-line reason in the setup plan. EVIDENCE shows the manifest diff.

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
