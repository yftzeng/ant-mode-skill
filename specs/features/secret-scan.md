# Feature: secret-scan

A secret that reaches a commit is in history for good, and once pushed it is public. So the scan runs on what is about to be committed, every commit, before the gate -- not on push, not in CI. Who relies on it: everyone who commits through scripts/commit.sh.

```gherkin
Feature: secret-scan
  @S-secret-scan-001
  Scenario: the staged change is scanned before every commit
    Given secret_scan= in .ant/config names a command that reads a unified diff on stdin (e.g. "gitleaks stdin --redact --no-banner"), and secret_scan_found_rc= its exit status on a finding (default 1)
    When  scripts/commit.sh commits named paths
    Then  it feeds the scan the diff from HEAD to the tree it will commit -- exactly the named paths, nothing merely staged -- before the gate, and a finding stops the commit, printing the scanner's redacted lines
    And   it exports SECRET_SCAN_REV, the id of that tree, so a scanner that reads whole files reads the committed ones
    And   with no secret_scan= nothing is scanned at commit, and check-governance names the missing secret-scan on commit

  @S-secret-scan-002
  Scenario: a scanner that cannot run stops the commit
    Given the scan command is not installed or exits with a status that is neither 0 nor secret_scan_found_rc
    Then  the commit stops naming the command and how to install it; it is never skipped silently
    And   --red commits are scanned too: a failing test can carry a secret as easily as an implementation

  @S-secret-scan-003
  Scenario: a deliberate bypass is visible
    Given a bare "git commit --no-verify" (the only way past commit.sh and its hook)
    Then  the scan and the gate are both skipped, and ant push-scope names the commit as one no green gate cleared, as it already does

  @S-secret-scan-004
  Scenario: the tree committed after the gate is the tree scanned
    Given the tree to commit is computed again after the gate, because HEAD may have moved while it ran
    When  that tree differs from the one scanned before the gate
    Then  the scan runs again on the diff from the new HEAD to the new tree, with SECRET_SCAN_REV set to it, and a finding or a scanner that cannot run stops the commit

  @S-secret-scan-005
  Scenario: a scanner that copies files reads them from the committed tree
    Given a scanner that copies each changed file into a scratch tree, because its config allowlists by path (a gitleaks wrapper, for example)
    When  the working tree differs from the commit -- the file edited again, or deleted, after it was staged
    Then  it reads every file, and its own config, from SECRET_SCAN_REV with git cat-file, so it judges the bytes that are committed
    And   without SECRET_SCAN_REV, or with a path the tree does not hold, it is "could not run", never clean
    And   the other callers (the hotfix lane, the deploy chain) scan the diff to HEAD with SECRET_SCAN_REV=HEAD
```

## Must NOT
- @N-secret-scan-001 a commit never proceeds because the scanner was absent

## Revisions
- 2026-10-23 · created · decision: none -- the operator approved a mandatory staged secret scan in the commit path (2026-10-23)
- 2026-10-28 · ~S-secret-scan-001 +S-secret-scan-004 +S-secret-scan-005 · decision: none -- backlog P2 (retroactive review round 3, opus and fable): the repo's scanner took paths from the diff and bytes from the working tree, so an edit or delete after staging scanned other bytes or skipped the file with rc 0, .gitleaks.toml came from the working tree, and commit.sh rebuilt the tree after the gate without scanning it again
- 2026-11-28 · ~S-secret-scan-005 moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
