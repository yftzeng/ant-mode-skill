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
  @S-metrics-005
  Scenario: revert rate over two adjacent equal windows
    Given an attribution rule from --scope <rule> or metrics_scope= in .ant/config (read only in a repository the user trusted): all, author:<ERE> (matched against "name <email>"), trailer:<Key> (the commit carries that trailer) or message:<ERE>
    When  ant metrics revert-rate runs (--days N, default 30; --branch <ref>, default HEAD)
    Then  for the current window (the last N days) and the previous one (the N days before it) it prints "<reverted>/<originals> (<p>%)", where originals are the in-scope commits of that window that are not merges and not reverts, and reverted are those of them that some commit on the branch reverts by a "This reverts commit <sha>" trailer, each original counted once
    And   it prints the change in percentage points ("change: +12.5 pp") and the attribution rule with where it came from, and the last line reads "ant metrics revert-rate: current <r>/<n> (<p>%), previous <r>/<n> (<p>%), change <d> pp; scope <rule>"
  @S-metrics-006
  Scenario: no attribution rule or a zero denominator is unavailable, never 0
    Given no --scope and no metrics_scope= (or metrics_scope= in a repository not trusted), or a window with no in-scope original
    Then  that window's fraction, and the change, read "unavailable" with the reason ("no attribution rule: --scope all|author:<ERE>|trailer:<Key>|message:<ERE>, or metrics_scope=" / "no in-scope commits"), never 0, and the exit status is 0; a rule of another form exits 2
  @S-metrics-007
  Scenario: double reverts and reverts of reverts count each original once
    Given an original reverted by two commits, and a revert that is itself reverted (the original re-applied)
    Then  the original is one reverted original; a revert, and a revert of a revert, are never originals; a subject-only "Revert ..." with no trailer reverts nothing here
```

## Must NOT
- @N-metrics-001 metrics never fails a gate or a commit and writes nothing: it is a report, and a rate has no threshold here

## Revisions
- 2026-12-01 · created · decision: none -- no feature measures what a branch's history says about its own quality: push-scope reads commits ahead of upstream for gates and reviews, hotfix keeps a ledger; a revert and fixup rate over a window is a report, not a gate (salvaged from an earlier in-repo branch)
- 2026-12-01 · +S-metrics-001 +S-metrics-002 +S-metrics-003 +S-metrics-004 +N-metrics-001 · decision: none -- measure reverts; trailers and revert: subjects are exact, fixups of the week's commits are an estimate and are reported apart
- 2026-12-01 · ~S-metrics-003 · review C+D round 1 (sonnet, opus security lens) · decision: none -- OCD1-M6 SCD1-L4 (a clone's logs_dir= chose the ledger read and its path reached the terminal uncleaned)
- 2026-12-06 · +S-metrics-005 +S-metrics-006 +S-metrics-007 · decision: none -- a revert rate is honest only against an agreed scope and the window before it: two adjacent windows, distinct reverted originals over originals, the change in points, the rule stated, unavailable rather than 0 (P0 batch part 8); the existing report keeps its counts
