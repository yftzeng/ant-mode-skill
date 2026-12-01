# Feature: hotfix

An emergency fix sometimes cannot wait for the full gate. The rule is not "never skip"; it is that a skip is declared, minimal, recorded, and paid back. Who relies on it: the operator shipping a fix under pressure, and whoever later asks what reached production without its gate.

The ledger is `<logs_dir>/hotfix.tsv`, one row per hotfix: `sha <TAB> started <TAB> reason <TAB> skipped <TAB> open|closed <commit> <time>`.

```gherkin
Feature: hotfix
  @S-hotfix-001
  Scenario: a hotfix names its reason
    Given ant hotfix start "<reason>" --skipped "<checks>"
    Then  it appends "<HEAD sha> <TAB> <time> <TAB> <reason> <TAB> <checks> <TAB> open" to hotfix.tsv and ends "ant hotfix: <short sha> open"
    And   with no reason it refuses and records nothing

  @S-hotfix-002
  Scenario: what a hotfix lane may not skip
    Given hotfix_lane=<file> in .ant/config names the script the repo's hotfix deploy runs
    Then  ant doctor requires that file to contain the secret_scan= command and "ant post-deploy"; each one missing is a problem, and with no secret_scan= that is a problem too
    And   with no hotfix_lane it prints a notice ("-")

  @S-hotfix-003
  Scenario: the debt is visible until paid
    Given an open row in hotfix.tsv
    Then  ant doctor warns naming the short sha, its age in hours and the reason, and ant push-scope lists it, both printed cleaned (no control, C1, bidi or zero-width character from the ledger reaches the terminal)
    And   ant hotfix clear <sha> runs hotfix_full_gate= (from .ant/config) on HEAD; only when HEAD contains <sha> and the gate passes does the row become "closed <HEAD sha> <time>"
    And   a failing gate, a HEAD that does not contain <sha>, or no hotfix_full_gate leaves the row open and says which

  @S-hotfix-004
  Scenario: an old open hotfix is a problem
    Given an open row older than hotfix_max_days (default 2)
    Then  ant doctor turns the warning into a problem
  @S-hotfix-005
  Scenario: a hotfix's security review is owed, not skipped
    Given an open hotfix whose commit needs a security review by push-scope's rule (S-commit-007): tier 3-4 by its trailer, or a file with a floor of 3 or more
    When  ant hotfix clear <sha>
    Then  it stays open until .ant/security-reviewed.tsv lists the sha with an Evidence-security commit behind it (S-commit-007), and says so; a hotfix below that floor clears on the full gate as before
    And   nothing in the hotfix lane runs a security review before the deploy: the review comes after, so an emergency ships first
```

## Must NOT
- @N-hotfix-001 a hotfix row is never closed by a gate that ran on a commit not containing it

## Revisions
- 2026-10-23 · created · decision: none -- the operator asked for an emergency deploy lane that runs only what is needed, recorded and paid back (2026-10-23)
- 2026-10-26 · +S-hotfix-005 · decision: none -- operator (2026-10-27, option C): a hotfix runs no security review before it ships; the review is a debt cleared like the full gate
- 2026-10-27 · ~S-hotfix-005 · decision: none -- tier 4 review (astra, fable): clear checked only the floor, so a tier-declared hotfix closed with the review push-scope promised never collected; one predicate now serves both
- 2026-10-27 · ~S-hotfix-005 · decision: none -- round 3 (fable): ant hotfix clear's full gate ran in the caller's environment; it runs in the allow-listed one (S-evidence-015)
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-12-01 · ~S-hotfix-003 · review C+D round 2 (sonnet, opus security lens) · decision: none -- SCD2-M1 (a ledger row reached the terminal with its escape sequences)
