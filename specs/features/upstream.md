# Feature: upstream

ant-mode's references adapt text from other projects (pstack's interrogate and playbooks, old-coder's gauntlet). Each one is recorded with the upstream commit it was read at, so that when the upstream moves, someone can diff exactly what changed since and decide whether to follow. Who relies on it: whoever maintains ant-mode's references, and anyone asking where a rule came from.

The record is `UPSTREAM.tsv` at the plugin root, one row per adapted source, tab separated, after a header line: `local <TAB> source <TAB> repo <TAB> path <TAB> commit <TAB> basis <TAB> recorded <TAB> license`. `local` is a path under the plugin root; `source` is the name the local file uses for it; `repo` is an https git URL; `path` is the file in the upstream repo, or `-` for a whole-repo credit; `commit` is the full 40-character sha; `basis` is `at-adoption` (read at that commit), `inferred` (the upstream's last commit before the local file adopted it, when the commit read was not written down) or `followed` (the local text was updated to that commit); `recorded` is the date (YYYY-MM-DD) the row was last set.

```gherkin
Feature: upstream
  @S-upstream-001
  Scenario: every adapted reference has a row
    Given a file under the plugin root that says "Adapted from <source>" or "Inspired by [<source>]"
    When  ant upstream lint runs
    Then  it fails naming the file and the source unless a row has that local path and a source the line contains
    And   it ends "ant upstream lint: OK (<n> rows)" and exits 0 when every such line has its row

  @S-upstream-002
  Scenario: a row is well formed and still true
    Given a row in UPSTREAM.tsv
    When  ant upstream lint runs
    Then  it fails naming the row when it has not 8 fields, its commit is not 40 hex characters, its basis is not at-adoption, inferred or followed, its recorded date is not YYYY-MM-DD, its repo is not an https URL, its local file does not exist, or its local file no longer mentions its source
    And   a missing UPSTREAM.tsv fails the same way, never passes as "no rows"

  @S-upstream-003
  Scenario: the upstream moved
    Given rows whose repo HEAD (git ls-remote) is not the recorded commit
    When  ant upstream status runs
    Then  it prints, per repo, "moved <short recorded> -> <short head>" and a compare URL <repo>/compare/<recorded>...<head> for a GitHub repo, and "unchanged <short sha>" otherwise
    And   it exits 0 either way unless --strict is given, when a moved repo exits 1; a repo it cannot reach is "unreachable" and exits 2 under --strict
```

## Must NOT
- @N-upstream-001 the lint passes on an empty or missing record: a lost file is not a clean one

## Revisions
- 2026-10-24 · created · +S-upstream-001..003 +N-upstream-001 · decision: none -- no feature recorded where an adapted reference came from or which upstream version it was read at; nearest are reuse (specs) and check-governance (scans), neither covers external sources
- 2026-11-28 · ~S-upstream-001 moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
