# Feature: one change, one approval

A change is one requirement or one bug. Its working files live in `.ant/work/<name>/` (ignored); the specs it revises are versioned. Approval is a switch, auto by default.

```gherkin
Feature: one change, one approval
  @S-change-001
  Scenario: a change starts from a base
    When  ant change new rate-limit
    Then  .ant/work/rate-limit/base holds HEAD
  @S-change-002
  Scenario: approval is auto by default
    Given approval=auto
    When  ant change approve rate-limit
    Then  "mode auto" is recorded with the hash of every feature changed since base and of .ant/gauntlet.conf
  @S-change-003
  Scenario: human approval needs the words
    Given ant approval human
    When  ant change approve rate-limit
    Then  it is refused without --by, and with --by the words are recorded
  @S-change-004
  Scenario: an edit after approval is drift
    When  a feature in the change or the gauntlet changes after approval
    Then  ant change status says drifted, and ant evidence and commit.sh refuse
  @S-change-005
  Scenario: a change states its outcome
    When  ant change new rate-limit --outcome "<who can do or see what>" [--not "<what it will not do>"], or ant change outcome rate-limit "<who can do or see what>" [--not "<what it will not do>"] on an existing one
    Then  .ant/work/rate-limit/outcome holds two lines, "Outcome: <text>" and "Not: <text>" ("Not: none" when --not is left out), each one line with control characters removed
    And   an outcome that is empty or says only none, n/a, no, nil, nothing, tbd, todo, unknown, later or see above (case, punctuation and spaces ignored), or is wholly one unfilled <...> slot, is refused: the one reading ant evidence uses and nothing is written; ant change outcome replaces the file, and after approval that is drift (S-change-007)
    And   an outcome or Not over 1000 characters, a value that starts with "--" (a flag taken as the text), or an outcome file that is a link is refused and nothing is written; a Not that says only none in any case is stored as "none"
  @S-change-006
  Scenario: approval needs the outcome from tier 2 up
    Given a change whose outcome file has no Outcome line that says something
    When  ant change approve rate-limit, or ant evidence approves it under approval=auto
    Then  it is refused, nothing is recorded, and the message names ant change outcome
    And   ant change approve rate-limit --tier 1 (ant evidence passes its --tier) approves without one and records "outcome none (tier 1)"; a later approval at tier 2+ needs it
    And   a change whose approval was recorded before this rule (an approval file with no outcome line) is grandfathered: approving it again does not ask for an outcome
    And   ant evidence --tier 2+ on a change approved with "outcome none (tier 1)" approves again under approval=auto (so it needs the outcome) and fails naming ant change outcome under a human approval
    And   an outcome file that exists but is not read (unreadable, over 4096 bytes) is refused, never approved as if absent
  @S-change-007
  Scenario: the outcome is part of what was approved
    Given an approved change with an outcome file
    When  the outcome file changes or is removed after approval
    Then  ant change status says drifted, and ant evidence and scripts/commit.sh refuse, as for a feature spec
  @S-change-008
  Scenario: a change can start from a named base
    When  ant change new rate-limit --base <rev>
    Then  .ant/work/rate-limit/base holds <rev> resolved to its full commit sha
    And   a <rev> that names no commit, is not an ancestor of HEAD (HEAD itself counts), starts with "-" or is left empty is refused with exit 2 and nothing is written; a value starting with "-" is refused by ant itself ("is not a revision") and never reaches git as an argument
  @S-change-009
  Scenario: a base behind which the change's own commits may hide is named
    Given mainline_ref names a branch and HEAD, on a branch or detached, has N > 0 commits not in it
    When  ant change new rate-limit without --base
    Then  the base is still HEAD (a change stacked on another change's branch is legitimate) and one line says: "ant change: HEAD is N commit(s) ahead of <mainline> -- they count as already in the base; if they are this change's, start it from there: ant change new rate-limit --base <merge-base sha>" (the full sha), and that command, run as printed, leaves the base at the merge-base and the outcome given with --outcome as it was
    And   with no mainline, a "!" answer from mainline_ref, HEAD not ahead (a detached HEAD at the mainline included), or --base given, no such line is printed
  @S-change-010
  Scenario: an unapproved change's base can move, and nothing else of it
    Given a change rate-limit with no approval, and an outcome, notes or a walk in .ant/work/rate-limit/
    When  ant change new rate-limit --base <rev>
    Then  only .ant/work/rate-limit/base changes, to <rev> resolved to its full commit sha, refused as in S-change-008 (then the base is as it was), and the line says the base moved from the old sha to the new one
    And   on a change with an approval file it is refused with exit 1 and nothing is written: the approval is bound to the specs changed since the base, so the message says to remove .ant/work/rate-limit/approval, move the base and approve again
    And   --outcome or --not beside it on an existing change is refused with exit 2 and nothing is written (the outcome has its verb: ant change outcome), and ant change new rate-limit without --base on an existing change stays refused as existing
```

## Must NOT
- @N-change-001 a drifted human approval is never replaced by an auto one

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-12-07 · +S-change-005 +S-change-006 +S-change-007 · decision: none -- operator (2026-12-07, Optimal): misalignment is a gap between the outcome the user means and the one built, in two directions, under-reach (the literal task done, the outcome not reached) and over-reach (scope creep); the outcome line written before approval separates depth (all that outcome needs: the definition of done) from breadth (another outcome: proposed, not done). Approvals recorded before this rule are not re-checked; tier 1 needs no outcome (no spec change)
- 2026-12-07 · ~S-change-005 ~S-change-006 · decision: none -- review round 1 (M1): a tier 1 waiver in the approval let a later tier 2+ evidence pass with no outcome; flags taken as text, links, oversize or unreadable outcome files and a capitalised None closed with it
- 2026-12-07 · ~S-change-005 · decision: none -- review round 2 (MEDIUM): approve took "no", "nil" and "see above", which evidence read as none, so no commit could carry the change; one predicate (none_word in lib.sh) now serves both
- 2026-12-07 · ~S-change-005 · decision: none -- review round 3: an unfilled <...> slot reads as none (the same predicate as evidence); the listed words now match the code
- 2026-12-25 · +S-change-008 +S-change-009 · decision: none -- a branch that already held the change's commits (commit first, change record later) recorded the change's own last commit as its base, so its diff, evidence and approval covered nothing and nothing said so; --base names the true one, and the ahead-of-mainline line makes the silent case visible without refusing a stacked change
- 2026-12-25 · ~S-change-009 · decision: none -- the printed advice named ant change new on the change it had just created, which is refused as existing; the line now removes the change record first, so the command works as printed
- 2026-12-25 · ~S-change-008 ~S-change-009 +S-change-010 · decision: none -- operator (ant-mode 改進 item 6): the ahead advice `rm -r .ant/work/<name> && ant change new ...` deleted an outcome written with new --outcome, so ant change new --base on an existing unapproved change now moves only its base and the advice is that command (loser: a separate verb such as `ant change base`, one more verb for the same act; the advice and S-change-008 already name `new --base`); the "-" guard test passed without the guard because git refused those values first, so the test now asserts ant refuses them and no git argument carries them; the ahead line on a detached HEAD is tested, not traced
