# Feature: where ant writes what it runs

Run traces are not product knowledge and never enter a repo. Everything ant and its kit write while running lives under one root, `logs_dir=` in `.ant/config` (default `.ant/work/logs`), and `.ant/work/` ignores itself, so installing ant-mode edits none of the repo's own files. A repo whose tooling already reads another directory sets it (for example `logs_dir=logs`); every path below that root stays the same.

```gherkin
Feature: where ant writes what it runs
  @S-runtime-dirs-001
  Scenario: the work directory ignores itself
    Given a repo with or without a .gitignore
    When  ant init
    Then  .ant/work/.gitignore holds "*", git check-ignore .ant/work/<anything> succeeds, and the repo's .gitignore is byte-identical (absent stays absent)
  @S-runtime-dirs-002
  Scenario: every sink is under one root, .ant/work/logs by default
    When  detach.sh, logged.sh, commit.sh, mutate-check.sh, precommit.sh and ant evidence run
    Then  their files are under .ant/work/logs (detach/, logged/, commit-gate.<pid>.log, ant/last-gate, ant/<change>/<layer>.log, precommit/, mutate-check/), and nothing is written to logs/
  @S-runtime-dirs-003
  Scenario: logs_dir moves every sink, keeping the paths below it
    Given logs_dir=logs in .ant/config
    Then  the same files land at logs/detach/, logs/ant/last-gate, logs/ant/<change>/ ...; ant push-scope and probe.sh read them there; DETACH_DIR and LOGGED_DIR still override
  @S-runtime-dirs-004
  Scenario: a logs_dir git would commit is named
    Given logs_dir=build-logs and nothing ignores it
    When  ant doctor
    Then  it fails naming build-logs as not ignored by git
  @S-runtime-dirs-005
  Scenario: a repo's own logs/ is left alone
    Given a tracked logs/keep.txt
    When  ant init, then a run of detach.sh
    Then  logs/keep.txt is untouched and still tracked, and nothing new appears under logs/
  @S-runtime-dirs-006
  Scenario: ci.sh keeps a caller's override away from the suites
    Given LOGGED_DIR and DETACH_DIR exported by the job that runs bash ci.sh (logged.sh or detach.sh with an override)
    When  ci.sh runs the platform probe and the suites
    Then  each runs with both unset, so it gets the verdict of a plain run, and the caller's own job still writes where its override says
```

## Must NOT
- @N-runtime-dirs-001 ant init never edits the repo's .gitignore
- @N-runtime-dirs-002 the kit reads logs_dir from .ant/config by itself; no script needs the plugin to find its sink

## Revisions
- 2026-10-18 · +S-runtime-dirs-001 +S-runtime-dirs-002 +S-runtime-dirs-003 +S-runtime-dirs-004 +S-runtime-dirs-005 · created: no feature said where ant writes (change and evidence say what) · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-12-28 · +S-runtime-dirs-006 · decision: none -- ci.sh under logged.sh or detach.sh with LOGGED_DIR or DETACH_DIR exported went red (lib-job-output 4 FAILs, probe.sh rc 1) because the suites inherit the override S-runtime-dirs-003 keeps; ci.sh unsets both for the probe and suites. Loser: make each suite unset them itself (the suites are in kit/, the pin payload, so every consumer's pin would move for a ci.sh-only problem, and the next new suite would need the same line)
