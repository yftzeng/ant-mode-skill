# Feature: claim

`ant claim take|release|show <name>` is the writer of the claim `ant status` already reads (S-antchup-001): the directory `<detach dir>/<name>.d` (DETACH_DIR, else `<logs_dir>/detach`), whose first owner-file line says by whom. `mkdir` is the atomic test-and-set, so two agents taking the mainline at once cannot both succeed. `take` prints the owner line it wrote; `release` removes the claim only when it is given that same line. It does not wait, queue or break a stale claim: a claim whose taker died is shown with the command a person runs. Who relies on it: agents landing on one mainline.

```gherkin
Feature: claim
  @S-claim-001
  Scenario: take writes the claim ant status reads
    Given no claim "main-busy" and DETACH_DIR=<d>
    When  ant claim take main-busy --owner "wt-land one pid 7"
    Then  <d>/main-busy.d holds an owner file of that one line, the output ends "ant claim: main-busy taken by: wt-land one pid 7", exit 0, and ant status prints "claim  ... held ... by: wt-land one pid 7"
    And   with no DETACH_DIR the directory is <logs_dir>/detach of the main checkout, from a linked worktree too, so every worktree sees one claim
    And   without --owner the owner is "<user>@<host> <UTC time>"; with --pid <N> instead of --owner it is "<user>@<host> pid <N> <UTC time>"
  @S-claim-002
  Scenario: a held claim is refused and left as it is
    Given main-busy held by "A"
    When  ant claim take main-busy --owner "B"
    Then  exit 1, "ant claim: main-busy is held by: A (<age>)", the owner file still says A
    And   the same for a claim directory with no owner file or an empty one: shown as held by "(no owner file)", never taken over
  @S-claim-003
  Scenario: only the owner releases, and only a claim it can remove whole
    Given main-busy held by "A"
    When  ant claim release main-busy --owner "B"
    Then  exit 1, the claim stays; with --owner "A" exit 0 and the directory is gone
    And   a claim not held, or a directory holding any file but owner, is refused, exit 1, nothing removed (rmdir, never rm -r)
    And   release without --owner is refused, exit 2
  @S-claim-004
  Scenario: show says who and whether the owner is still there
    When  ant claim show main-busy for a held claim, and for none
    Then  held: "ant claim: main-busy held by: <owner> (<age>)" exit 0; none: "ant claim: main-busy is not held", exit 1
    And   an owner line "<user>@<host> pid <N> ..." (taken with --pid) from this host, by this user, whose pid is not running adds "owner process gone: ant claim release main-busy --owner '<line>'"; a default owner carries no pid and is never judged; a claim with no owner line names its rmdir
  @S-claim-005
  Scenario: two takers at once, one wins
    When  twelve ant claim take main-busy run together, each with its own --owner
    Then  exactly one exits 0 and the owner file holds its owner; the other eleven exit 1
  @S-claim-006
  Scenario: what is refused, exit 2, nothing written
    Then  a name outside a-z 0-9 _ -, an --owner that is empty, over 200 bytes or holds a byte but printable ASCII, a claim directory or the detach directory that is a link, and, with no DETACH_DIR or a relative one (a path in the repository's own tree), a directory above them that is a link, a relative DETACH_DIR or a logs_dir= that holds .. or resolves outside the repository (an absolute DETACH_DIR is the user's own path and may cross links, as macOS /tmp does), an unknown subcommand or option, and a missing name; the same for take, show and release, before any directory is made or read
  @S-claim-007
  Scenario: every worktree sees the claim
    Given ant claim take main-busy run in a linked worktree, no DETACH_DIR
    When  ant status runs in that worktree
    Then  it prints "claim ... main-busy.d held ... by: <owner>" (one helper names the directory for both commands)
  @S-claim-008
  Scenario: an ownerless claim is never released by a typed placeholder
    Given a claim directory with no owner line
    When  ant claim release main-busy --owner "(no owner file)" (or take with an --owner starting with "(")
    Then  exit 2 for the owner text, exit 1 for release of an ownerless claim; the directory stays
    And   release of a directory taken but not yet written, then a second take, ends with exactly one winner
  @S-claim-009
  Scenario: a claim in an untrusted repository
    Given a repository not listed in ant.trustedRepo, no DETACH_DIR
    When  ant claim take|show|release
    Then  exit 2, nothing read from .ant/config and nothing written (as ant status); with DETACH_DIR set it works
    And   a relative DETACH_DIR through a link the repository commits is refused, exit 2, for take, show and release
  @S-claim-010
  Scenario: the owner write
    Given ant claim take main-busy --owner "A" has made main-busy.d
    When  another owner file appears there before A's is written
    Then  exit 1, "ant claim: main-busy is held by: <that owner> (<age>) -- it was taken while this wrote", that file unchanged
    And   when A's write itself fails (disk full, file size limit): exit 2 "cannot write the owner file -- main-busy not taken", and main-busy.d is removed
```

## Must NOT
- @N-claim-001 take never replaces an existing claim directory, whatever it holds
- @N-claim-002 release never removes a claim whose owner line it was not given, and never removes anything inside the repository but the claim's own owner file and directory

## Revisions
- 2026-12-27 · created · decision: none -- antchup describes how ant status reads a claim; no feature covers writing one
- 2026-12-27 · +S-claim-001 +S-claim-002 +S-claim-003 +S-claim-004 +S-claim-005 +S-claim-006 +N-claim-001 +N-claim-002 · decision: none -- ant status reads claims but no ant command writes one, and a consuming repository carries its own mkdir-and-token code; tier 3 (concurrency, deletion). The losers: a lock file with flock (not portable to macOS, and a dead holder keeps no file to show), and a waiting take (a wait is a poll; the caller decides to wait or stop)
- 2026-12-27 · ~S-claim-001 · decision: none -- a claim taken from a linked worktree landed in that worktree's own logs dir, invisible to every other worktree, which is the one thing a mainline claim is for; the main checkout's dir is used
- 2026-12-27 · ~S-claim-006 · decision: none -- the repository's own logs_dir= text chose where take wrote, and an untrusted clone could aim it at the user's files; it has to stay inside a checkout (DETACH_DIR, the user's environment, is exempt)
- 2026-12-27 · +S-claim-007 +S-claim-008 +S-claim-009 ~S-claim-001 ~S-claim-002 ~S-claim-004 ~S-claim-006 · decision: none -- review round r1: ant status read the worktree's own dir, not the claim's; "(no owner file)" typed as --owner released an ownerless claim; the default owner's pid was a short-lived shell, so show suggested releasing a live claim (pid is now only recorded when the caller names it); links above the detach dir were followed by show and release and mkdir ran before the check; claim reads logs_dir= so it refuses an untrusted repository as ant status does (the alternative, exempting it because containment limits the damage, still lets a clone choose where a claim lives)
- 2026-12-27 · ~S-claim-006 ~S-claim-009 +S-claim-010 · decision: none -- review round r2: a relative DETACH_DIR skipped the trust and link checks, so a clone that commits a link chose where take, show and release worked; it is now checked as the repository's own path (the loser, refusing a relative DETACH_DIR in an untrusted repository only, leaves a trusted repository's committed links followed and refuses a use that is safe once checked); an unresolvable checkout path was an empty root that matched every path; a lost owner write exited 2 and a failed one was reported as lost and left an ownerless claim (owner now written to a temporary file and hard-linked)
