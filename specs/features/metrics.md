# Feature: metrics

How often the work comes back. A commit that is reverted, or fixed again within days, is code that shipped as done and was not; the rate is the closest thing to a quality signal the history already holds, and nobody reads it unless a command prints it. Who relies on it: the operator, deciding whether the gates in front of a commit are catching enough.

```gherkin
Feature: metrics
  @S-metrics-001
  Scenario: reverts in a window, by trailer and by subject
    Given a branch whose last 30 days hold commits, one whose body says "This reverts commit <sha>" and one whose subject starts "revert:" (or "Revert \"")
    When  ant metrics runs (window --days 30 by default, branch HEAD unless --branch <ref>)
    Then  it prints the commits in the window (merges left out), "reverted: <n> (<rate>%)" with how many came by trailer and by subject, and each revert's short sha and subject, with no control character from a subject reaching the terminal
  @S-metrics-002
  Scenario: fixups of recent commits are an estimate, reported apart
    Given a "fix(...)" or "fix:" commit that touches a file another commit changed within the 7 days before it (--fixup-days N)
    Then  it is counted under "fixups (estimate)" with its rate and the earlier commit it follows, never added to the reverted count
  @S-metrics-003
  Scenario: hotfixes from the ledger
    Given <logs_dir>/hotfix.tsv has rows started inside the window and before it
    Then  "hotfixes: <n> (<open> open)" counts the rows inside the window; with no ledger it says "hotfixes: no ledger (<path>)"
    And   the ledger is read only in a repository the user trusted (git config ant.trustedRepo); otherwise "hotfixes: not read -- the hotfix ledger is read only in a repository you trusted: <how to trust it>"; the line is printed cleaned
  @S-metrics-004
  Scenario: the last line is the summary
    Then  the last line reads "ant metrics: <n> commits in <d> days; <r> reverted (<p>%), <f> fixups est. (<q>%), <h> hotfixes" and the exit status is 0; outside a repository, with a bad --days or --fixup-days, or a --branch that names no commit, it exits 2
```

## Must NOT
- @N-metrics-001 metrics never fails a gate or a commit and writes nothing: it is a report, and a rate has no threshold here

## Revisions
- 2026-12-01 · created · decision: none -- no feature measures what a branch's history says about its own quality: push-scope reads commits ahead of upstream for gates and reviews, hotfix keeps a ledger; a revert and fixup rate over a window is a report, not a gate (salvaged from an earlier in-repo branch)
- 2026-12-01 · +S-metrics-001 +S-metrics-002 +S-metrics-003 +S-metrics-004 +N-metrics-001 · decision: none -- measure reverts; trailers and revert: subjects are exact, fixups of the week's commits are an estimate and are reported apart
- 2026-12-01 · ~S-metrics-003 · review C+D round 1 (sonnet, opus security lens) · decision: none -- OCD1-M6 SCD1-L4 (a clone's logs_dir= chose the ledger read and its path reached the terminal uncleaned)
