# Feature: verdict

A layer that passed on exactly this git tree need not run again: `ant verdict record` writes "this layer passed (or failed) on this tree", and a later step on the same tree -- a push hook, a deploy chain -- asks `ant verdict check` instead of running the layer a second time. A reuse is a claim made on someone else's evidence, so every doubt reads as "run it". Who relies on it: whoever skips a slow layer because the store said it passed, and whoever reads that skip later.

The store is `.ant/work/verdicts/<tree>.<layer>`, key/value lines: time, epoch, layer, tree, cmd, rc, commit (HEAD when recorded), run and build (optional), ant (the version that wrote it). The tree is ant evidence's source tree: HEAD plus every tracked and untracked, not ignored file, without `.ant/work`, `logs_dir` and the evidence directory.

```gherkin
Feature: verdict
  @S-verdict-001
  Scenario: a layer recorded on a tree is reused on that tree
    Given a clean checkout whose tree is T1
    When  ant verdict record ci --rc 0 --cmd "make ci" runs, then ant verdict check ci T1
    Then  check exits 0 and prints "ant verdict: ci passed on tree <T1:12> at <time> (make ci, commit <HEAD:12>)"
    And   the record holds time, epoch, layer, tree, cmd, rc, commit and ant; ant verdict tree prints T1 on that clean checkout

  @S-verdict-002
  Scenario: another tree or layer is no reuse
    Given a ci verdict on T1
    When  check asks for another layer, a commit that changed a file, a dirty working state or an untracked file
    Then  each exits 1 "ant verdict: no reuse -- <why>"; a missing store says "no verdict store"
    And   an empty commit, an ignored file and anything under .ant/work keep the tree, so the verdict holds

  @S-verdict-003
  Scenario: the exit status is mandatory and a red one is never reused
    When  record runs without --rc, or with a --rc that is not a number
    Then  it exits 2 and writes nothing: a caller that forgets the status must not record a pass
    And   a record with rc 2 is no reuse, and says "ended rc=2"

  @S-verdict-004
  Scenario: a tree that moved while the layer ran is refused
    Given the caller measured T1 before its command ran
    When  record ci T1 --rc 0 runs on a working state that is now T2
    Then  it exits 1 "the tree moved while ci ran" and the earlier record is untouched

  @S-verdict-005
  Scenario: a run id scopes a verdict
    Given semgrep recorded on T2 with --run R1
    Then  check --run R1 reuses it, check --run R2 does not, check with no --run does
    And   a record with no run does not answer a check that asks for one

  @S-verdict-006
  Scenario: a record cannot be forged by its own fields
    When  record gets a --cmd, --run or --build with a newline, a carriage return or another control character
    Then  it exits 2 and writes nothing
    And   check reads a record whose key appears twice, a line that is not "key value", or a missing tree or time as unreadable: no reuse, whichever copy of a key comes first

  @S-verdict-007
  Scenario: a verdict has an age limit
    Given verdict_max_age_hours= in .ant/config (1-8760, default 24)
    Then  a record older than the limit is no reuse ("older than 24 h"), and one from more than five minutes in the future is no reuse
    And   check --max-age <hours> only tightens the limit, never loosens it

  @S-verdict-008
  Scenario: the store is where the repo is, and nothing moves it
    Then  no environment variable moves the store (VERDICT_DIR is ignored)
    And   a store, a record or a .ant/work that is a symlink, or a record another user owns, is not reused and not written

  @S-verdict-009
  Scenario: an equivalent tree reuses a verdict only with the same build and neutral differences
    Given verdict_neutral_<layer>= (an ERE) in both the working and HEAD's .ant/config, and a passing record of tree T5 built as B
    When  check <layer> T6 --build B --equiv runs, and every path between T5 and T6 matches the ERE under both configs
    Then  it exits 0 and says "reused from tree <T5:12> ... <n> path(s) differ, all neutral (verdict_neutral_<layer>=), build B the same"
    And   it is no reuse without --equiv, without --build, with another build, with a path that matches only the working config's ERE, with no such key, or when the exact tree has a record of its own (a red verdict on the tree itself is never overridden)

  @S-verdict-010
  Scenario: records past the age limit are pruned
    When  ant verdict prune runs, or record writes a record
    Then  every readable record older than the limit is removed, and the others stay

  @S-verdict-011
  Scenario: run records the status it measured
    When  ant verdict run <layer> [--run <id>] [--build <id>] -- <command...> runs
    Then  it measures the tree, runs the command, records its exit status on that tree with the command as cmd, and exits with that status
    And   a command that changed the tree records nothing (the tree moved), and no command is a usage error

  @S-verdict-012
  Scenario: a record's fields are checked by shape, and a store in git is not this machine's
    Then  a record whose time is not a UTC timestamp, whose commit is not a sha or none, or whose epoch has a leading zero is no reuse, and it decides alone (no --equiv)
    And   a store any file of which git tracks is not reused and not written: a cloned repo cannot ship its verdicts
    And   a path between two trees that holds a newline or another control character is never neutral
  @S-verdict-013
  Scenario: run measures the command in the gate's environment
    When  ant verdict run runs a command with MAKEFLAGS=i, GNUMAKEFLAGS or a BASH_ENV exported by the caller
    Then  the command sees only the gate's allow-list (gate_env_run), so a failing make is recorded as failing
  @S-verdict-014
  Scenario: a config that would hide source from the tree is refused
    Given evidence_dir= or a relative logs_dir= that is ".", has a ".." or empty component, is a pathspec (":", "*", "?", "[", a backslash), or names a directory git tracks files in (evidence_dir: anything but its <date>-<change>.md reports, untracked files included)
    Then  tree exits 2, record and run record nothing and exit 1, and check is no reuse, each naming the key and a file it would hide
```

## Must NOT
- @N-verdict-001 a doubt -- no repository, no store, an unreadable or foreign record, a moved tree -- ever reads as a reuse

## Revisions
- 2026-11-28 · created · decision: none -- no feature reuses a layer's result: evidence runs every layer fresh (S-evidence-022 chose not to reuse across runs); a verdict store keyed by the exact tree is a separate capability, ported from a repo adapter
- 2026-11-28 · +S-verdict-001..010 +N-verdict-001 · decision: none -- ported from a repo's interim verdict script (record | check | tree, exact tree, rc 0 only, missing store = no reuse) with its review's LOWs fixed: a newline in --cmd could forge a first "rc 0" line, --rc defaulted to 0, an environment variable moved the store, verdicts never expired or were pruned; equivalence reuse compares trees, not patch-ids, because two branches with the same patch-id can still differ in what their base brought in
- 2026-11-28 · +S-verdict-011 +S-verdict-012 · decision: none -- tier 4 review round 1 (sonnet, opus security lens): record writes what the caller claims (run measures it), a committed store came with a clone, an octal epoch fell through to --equiv, a path with a newline passed the per-line neutral ERE
- 2026-11-28 · +S-verdict-013 +S-verdict-014 · decision: none -- tier 4 review round 2 (opus security lens): run measured the command in the caller's whole environment (MAKEFLAGS=i recorded a failing make ci as a pass), and evidence_dir=src made every src change keep the recorded tree. Refusing such a config was chosen over measuring the tree with them included: that would give ant verdict a second definition of the tree, unlike ant evidence's, and logs written during a run would move it
