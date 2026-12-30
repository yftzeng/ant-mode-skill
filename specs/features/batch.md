# Feature: batch

`ant batch changes|bisect` answers the question a red full gate on the mainline asks: which landed change broke it. A repository that gates each change alone and the merged mainline once per batch (a full run, recorded with `ant verdict` on the tree it passed) has a batch: the first-parent commits since the newest one whose tree has a passing verdict of the full run's layer. `changes` lists them; `bisect -- <check>` runs a check the caller names on them, binary search, in a scratch worktree, and names the first commit on which it fails. The repository's own parts come from `.ant/config`: `batch_layer=` (the full run's verdict layer, default `ci`), `batch_trailers=` (the commit trailers shown per commit, default `Change`) and `batch_noverdict=` (an ERE: a check output line matching it means the check was refused, not red). Who relies on it: whoever is on duty when the batch gate goes red.

```gherkin
Feature: batch
  @S-batch-001
  Scenario: changes lists the batch since the last green full run
    Given a trusted repository whose commit c1 has a passing "ci" verdict on its tree (ant verdict) and c2..c5 landed after it on the first-parent line
    When  ant batch changes
    Then  it prints "batch: since <c1 short> <c1 subject> (its tree has a passing ci verdict)", then c2..c5 oldest first, one "  <short> <subject>" line each, followed by an indented line of the trailers batch_trailers= names (Change by default) where the commit has any
    And   the last line is "ant batch: 4 commit(s) since <c1 short>", exit 0
    And   with batch_layer=full the verdict looked up is "full"; a verdict older than ant verdict's age limit does not count (known limit: an older green does not bound the batch)
  @S-batch-002
  Scenario: an empty batch, and none bounded
    Given HEAD's tree has a passing verdict of the layer
    When  ant batch changes
    Then  the last line is "ant batch: the batch is empty -- HEAD's tree has a passing <layer> verdict", exit 0
    And   with no passing verdict among the last BATCH_LIMIT (200) first-parent commits, every one of them is listed and the last line is "ant batch: <n> commit(s), no green base", exit 0
  @S-batch-003
  Scenario: bisect names the first commit the check fails on
    Given the batch c2..c5 where the check passes on c1 and c2 and fails from c3 on
    When  ant batch bisect -- <check>
    Then  it checks the green base and HEAD first, then halves the batch, printing "  pass  <short> <subject>" or "  FAIL  <short> <subject>" per probe
    And   it prints "batch: first red commit <c3 short> <c3 subject>", c3's trailers, and "  revert: git revert --no-commit <c3 short> && scripts/commit.sh -F - -- <paths>; or fix forward"
    And   the last line is "ant batch bisect: OK", exit 0
    And   the check ran in <parent>/<repo>-wt-bisect, a detached worktree made for it and removed at the end, with the check's output kept in a temporary file outside both checkouts and removed with it
  @S-batch-004
  Scenario: a check that does not tell the batch apart is refused
    When  ant batch bisect -- <check> with no green base
    Then  "batch: no green base to bisect from (ant batch changes)", the last line "ant batch bisect: FAILED", exit 2, no worktree made
    And   with an empty batch: "batch: the batch is empty -- nothing to bisect", FAILED, exit 2
    And   a check that passes on HEAD (it never fails): "batch: the check passes on HEAD -- it is not what turned the batch red", FAILED, exit 2, no culprit named
    And   a check that fails on the green base too: "batch: the check fails on the green base <short> too -- it does not tell the batch apart", FAILED, exit 2
    And   either refusal is followed by "  the check's last lines:" and the last 5 lines of the check's output, control characters removed
  @S-batch-005
  Scenario: a check that gives no verdict stops the bisect
    Given a check that leaves the scratch worktree dirty, exits 124 or more (124 timeout(1) expired, 125 cannot test as git bisect run reads it, 126+ not run or killed: a signal, OOM), or prints a line matching batch_noverdict= and exits non-zero
    When  ant batch bisect -- <check>
    Then  dirty, seen right after that probe (the last one too): "batch: the check left <wt> dirty at <short> -- make the check clean up after itself"
    And   124 or more: "batch: the check gave no verdict at <short>: exit <rc> (timed out, cannot test, not run or killed) -- rerun the bisect"
    And   no-verdict: "batch: the check gave no verdict at <short>: <that line, control characters removed> -- rerun the bisect once that clears"
    And   either way no culprit is named, the worktree it made is removed, the last line is "ant batch bisect: FAILED", exit 2
  @S-batch-006
  Scenario: a scratch worktree that exists is used and kept
    Given <parent>/<repo>-wt-bisect already exists as a clean worktree of this repository (made with a database, say)
    When  ant batch bisect -- <check>
    Then  the bisect runs there and leaves the worktree in place at the end, back on the branch or commit it had; when a check left it dirty it stays where it is and a line says at which commit and what it was on
    And   one with uncommitted work, or a path that is a link, another repository's checkout or a worktree git does not list for this repository (a copy of another), is refused before any check: "batch: <wt> ..." naming which, FAILED, exit 2
  @S-batch-008
  Scenario: one bisect per repository, and only this repository
    Given a bisect running in the repository, holding <git common dir>/ant-batch-bisect.lock (a directory with its pid)
    When  a second ant batch bisect starts
    Then  it is refused at once, naming the lock and its pid ("running" when that pid runs here), FAILED, exit 2, and the first one's worktree is not touched
    And   a lock whose pid does not run here (a killed run) is named "not running here" with the commands that remove it; nothing removes it by itself
    And   a run removes the lock only while its pid file holds that run's own pid
    And   GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE and the other repository-locating variables in the caller's environment are dropped: the main checkout's HEAD and index never move
  @S-batch-009
  Scenario: an interrupt cleans up
    Given a bisect running a check
    When  it gets INT, TERM or HUP
    Then  once the running check returns, the worktree it made is removed (a kept one is put back), the log and the lock are removed, it prints "batch: interrupted" and "ant batch bisect: FAILED", exit 130
    And   a temporary file it cannot make, or a worktree add that fails (git's first line shown), leaves nothing behind, FAILED, exit 2
  @S-batch-007
  Scenario: what is refused, exit 2, before any check runs
    Then  a repository the user has not trusted (ant.trustedRepo, as ant claim and ant status ask): "ant batch: this repository is not trusted -- its .ant/config is not read; trust it with: <command>"
    And   batch_layer= outside [a-z][a-z0-9-]{0,31}, batch_trailers= that is not a comma list of trailer keys, a batch_noverdict= that grep -E rejects, a BATCH_LIMIT outside 1-10000: each named with its value
    And   bisect without a check, changes with an argument, an unknown subcommand, or none: the usage
```

## Must NOT
- @N-batch-001 bisect never removes a worktree it did not make, and never names a culprit from a probe that gave no verdict (dirty, refused, killed, not run, or not checked out)
- @N-batch-002 ant batch never runs a command from .ant/config: the only command it runs is the check the caller names

## Revisions
- 2026-12-30 · created · decision: none -- no feature covers a batch since the last green full run: verdict stores per-tree records, evidence batches stack worktree members before landing, debugging names git bisect run by hand; this is the mainline batch after landing, bisected by first-parent commit, moved from docubank scripts/batch.sh (adoption inventory S3)
- 2026-12-30 · +S-batch-001..007 +N-batch-001 +N-batch-002 · decision: none -- docubank's scripts/batch.sh (S-ci-gate-037, S-ci-gate-104) is generic but for three values, now .ant/config keys read only in a trusted repository: the verdict layer that marks a green full run, the trailers shown per commit, and the output line that means "no verdict" (docubank's deploy-chain refusal). The loser: a vendored kit/scripts/batch.sh, which would call back into ant verdict anyway and, being byte-identical in every repository, could hold no repository's values but through the same keys; an ant subcommand reads them where ant claim and ant status read theirs. A default check from config (batch_check=) is left out: the check is the red lane's failing test, which differs per incident, and a config-run command would need the trust a caller-named one does not
- 2026-12-30 · ~S-batch-004 ~S-batch-005 ~S-batch-006 ~S-batch-007 +S-batch-008 +S-batch-009 · decision: none -- review r1 (opus security lens M1-M3, L1-L3; sonnet L1-L4): a killed or not-found check (126+) was read as red and named a wrong culprit with OK; two bisects shared the scratch worktree and named wrong culprits (now a lock in the git common dir, refused not waited on: the loser, a per-run worktree name, leaves the database-backed worktree a caller prepares unused); an exported GIT_DIR moved the main checkout (now unset); a copied worktree was accepted (now git must list it); dirt on the last probe went unseen; a kept worktree was left detached; the refusals at the ends gave no reason (now the check's last 5 lines); an interrupt gave no verdict line
- 2026-12-30 · ~S-batch-005 ~S-batch-006 ~S-batch-008 · decision: none -- review r2 (opus security lens M1; opus L1, L3; sonnet L1, L3): a check under timeout(1) that expired (124) was read as red and named a wrong culprit with OK, so 124 and 125 are no verdict too (the loser, 124 only, leaves git bisect run's 125 "cannot test" as red); a dirty kept worktree was left with no word; a lock whose pid was gone still said wait; a second cleanup could remove another run's lock; a long worktree list was cut by grep under pipefail
