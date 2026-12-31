# Feature: wt

`ant wt new|check|test|land|rm` gives each change a short-lived worktree of its own: made from the mainline, checked for age and drift, landed onto the mainline as one commit through the repository's `scripts/commit.sh --change`, and removed once its work is in the mainline. The worktree's local commits are WIP: the land squashes them into one commit on the mainline and they stay on the branch. What the repository needs per worktree beyond a checkout (a test database, a cache, an environment overlay) plugs in through `.ant/config`: `wt_setup_cmd=` (after `new`), `wt_test_cmd=` (`test`) and `wt_teardown_cmd=` (after `rm`), each run with the worktree's name and path, from the main checkout, and only in a repository the user trusted (`ant.trustedRepo`). A repository whose own rules for "needs attention" and "landed" differ from the kit's plugs them in the same way: `wt_check_cmd=` replaces `check`'s judgment and output, and `wt_landed_cmd=` replaces `rm`'s judgment of the worktree's work and prepares it for removal (an archive, caches git cannot delete); a repository whose land does more than one branch onto a clean mainline (a stack of branches landed all or nothing, its own gate, a slot it releases) plugs its whole land in as `wt_land_cmd=`. `wt_max_age_hours=` (default 24) is the age `check` flags; `wt_claim=` (default `main-busy`) is the `ant claim` the land holds. The mainline is `mainline=`, else main or master. Who relies on it: every agent and person that works on a change beside others in one repository.

```gherkin
Feature: wt
  @S-wt-001
  Scenario: new makes a worktree on its own branch from the mainline
    Given a repository at <top> whose mainline is main
    When  ant wt new feat-1
    Then  <parent of top>/<top's name>-wt-feat-1 is a linked worktree on the new branch feat-1 at main's HEAD
    And   it prints "wt: <dir> on branch feat-1 (from main <short>)" and the last line "ant wt new: OK", exit 0
    And   a name that is not [a-z0-9][a-z0-9-]{0,39}, or is main or the mainline's name, is refused with exit 2 and nothing made; a directory or branch already there, exit 1, nothing made
  @S-wt-002
  Scenario: the repository's setup, test and teardown run through its keys, in a trusted repository only
    Given a trusted repository whose .ant/config sets wt_setup_cmd=, wt_test_cmd= and wt_teardown_cmd=
    When  ant wt new feat-1, then ant wt test feat-1 -- -k x, then ant wt rm feat-1
    Then  each key runs once, split on blanks into a command and its words (no shell), from the main checkout, with the worktree's name and path appended (test: then the words after --), stdin closed for setup and teardown
    And   a setup that fails says "wt: wt_setup_cmd exited <rc>; the worktree is kept -- fix it and rerun the setup, or: ant wt rm feat-1 --force" and exits 1; a teardown that fails says "wt: wt_teardown_cmd exited <rc>" and exits 1 after the worktree and branch are gone; test exits with the command's own status
    And   in a repository the user has not trusted, with any of the three keys set, new, test and rm refuse with exit 2 before anything changes, naming the key and the command that trusts the repository; with none set, new, check and rm work there and run nothing from .ant/config; test without wt_test_cmd= exits 2; land refuses there with exit 2 before anything (it takes ant claim, whose directory is the config's logs_dir=) unless DETACH_DIR names the claim directory
  @S-wt-003
  Scenario: check names the worktrees that need attention, warn-only
    Given linked worktrees of the repository: one whose branch was made over wt_max_age_hours (24) ago, one with uncommitted or untracked files, one whose base main has moved past, one with commits whose content main does not have, one clean at main's HEAD
    When  ant wt check
    Then  it prints one line per worktree that needs attention, "wt: <dir> [<branch>]: " and its reasons joined by "; ": "<n> h old", "<n> uncommitted file(s)", "main moved since its base -- rebase before land", "<n> commit(s) not in main", or "landed, ready for rm" when its commits' content is in main; a directory that is gone: "directory gone (git worktree prune)"
    And   the clean one at main's HEAD is not named; the last line is "ant wt check: <k> of <n> worktree(s) need attention (warn-only)" or "ant wt check: <n> worktree(s), none old, dirty, behind or holding work not in main", exit 0 either way
  @S-wt-004
  Scenario: land applies the branch to the mainline as one commit through commit.sh --change
    Given a worktree feat-1 whose branch is fully committed (two local WIP commits), based on main's HEAD, its change records in <dir>/.ant/work/feat-1/, and a clean main checkout
    When  ant wt land feat-1 -F <message file>
    Then  it takes the claim wt_claim= (main-busy) with ant claim, applies the branch's diff against main to the main checkout, copies <dir>/.ant/work/feat-1/ to the main checkout's .ant/work/feat-1/, and runs scripts/commit.sh --change feat-1 -F <message file> --trailer "Worktree: feat-1" -- <every path the diff touches>, from the main checkout
    And   on commit.sh's exit 0 main has one new commit holding the diff, the claim is released, the last line is "ant wt land: OK <short>", exit 0
    And   on commit.sh's failure the main checkout's paths are put back as they were, the claim is released, the last line is "ant wt land: FAILED", exit 1
    And   when commit.sh committed and then failed, nothing is put back: "wt: scripts/commit.sh exited <rc> after committing <short>: left as it is, check it", FAILED, exit 1, the claim released
  @S-wt-005
  Scenario: land refuses what it cannot land as the tree that was evidenced
    When  ant wt land feat-1 -F <message file>
    Then  with main moved past the branch's base: "wt: main moved since feat-1's base (<base short> -> <main short>) -- rebase first: git -C <dir> rebase main", exit 1, main untouched
    And   with uncommitted or untracked files in the worktree: "wt: <dir> has uncommitted work -- commit it on the branch first", the files listed, exit 1; a dirty main checkout: "wt: the main checkout has uncommitted work -- land refuses to mix it in", exit 1; no commit on the branch: "wt: feat-1 has nothing to land", exit 1
    And   with a branch that changes scripts/commit.sh or scripts/pre-commit.hook (the gate land commits through, which would judge its own change): "wt: feat-1 changes <path>, the gate land commits through -- commit it from the main checkout, where the gate that judges it is the one in force", exit 1
    And   with the branch moved after land read it (a commit in the worktree while land checks): "wt: branch feat-1 moved while land checked it -- nothing landed; rerun once its worktree is done", exit 1; land applies the commit it read and checked, never the branch's later one
    And   with the claim held by someone else: "wt: the mainline is claimed (<claim>) -- land waits for no one: rerun once it is released", exit 1, and that claim is left as it was
    And   every refusal ends with the last line "ant wt land: FAILED" and leaves main's HEAD, index and files as they were
  @S-wt-006
  Scenario: rm removes a landed worktree and refuses one holding work
    Given worktree feat-1
    When  ant wt rm feat-1
    Then  with uncommitted or untracked files it refuses: "wt: <dir> is dirty -- nothing removed:" and the files, exit 1
    And   with commits whose content main does not have (merging the branch into main would change main's tree) it refuses: "wt: feat-1 holds work not in main -- nothing removed:" and the commits, exit 1
    And   the work looked at is the branch's and the worktree's own HEAD (a detached HEAD's commits have no other ref); a commit is in main when every path changed since its merge-base with main (in the net diff, or by any commit since the base: a later commit that puts a path back is work) has its content in main (a deleted one absent), or in a main commit since that base with the trailer "Worktree: feat-1" (land's) -- a land main edited since; tree entries are compared, never merged, with no submodule ignore=, diff driver or textconv in the way (a keep-ours merge driver or ignore=all would hide work); when git cannot read the history it says so and exits 2, nothing removed; check says the same in place of a reason
    And   otherwise it removes the worktree and deletes the branch, prints "wt: removed <dir> and branch feat-1", then runs wt_teardown_cmd= if set; the last line is "ant wt rm: OK", exit 0
    And   a worktree that was not on branch feat-1 (detached, or another branch) keeps the branch: "wt: removed <dir>; branch feat-1 kept: the worktree was on <branch or a detached HEAD>, not on it"
    And   --force removes it anyway and says what was discarded; rm main, or a name that is not a worktree of this repository at <parent>/<top's name>-wt-<name>, is refused with exit 2
  @S-wt-007
  Scenario: a repository's own check replaces the kit's through wt_check_cmd=
    Given a trusted repository whose .ant/config sets wt_check_cmd=
    When  ant wt check
    Then  it runs that command once, split on blanks (no shell), from the main checkout, with nothing appended and stdin closed; its output is check's output and its exit status check's, and the kit's own age, dirt, base and landed checks do not run
    And   in a repository the user has not trusted, with wt_check_cmd= set, check refuses with exit 2 naming the key and the command that trusts the repository, and runs nothing
    And   with wt_check_cmd= unset, check is as in S-wt-003
  @S-wt-008
  Scenario: a repository's own landed judgment decides rm through wt_landed_cmd=
    Given a trusted repository whose .ant/config sets wt_landed_cmd=, and worktree feat-1
    When  ant wt rm feat-1, or ant wt rm feat-1 --force
    Then  after the name and the listed-worktree checks, and before anything is removed, it runs that command once, split on blanks (no shell), from the main checkout, with feat-1, the worktree's path and (with --force) --force appended, stdin closed, its output shown; the kit's own dirt and in-main checks do not run
    And   on its exit 0 (the repository judged the work in the mainline, or accepted discarding it under --force, and prepared the worktree) the worktree is removed as git worktree remove --force does, untracked and ignored files with it, then the branch and wt_teardown_cmd= as in S-wt-006; the last line is "ant wt rm: OK", exit 0
    And   on its exit 1: "wt: wt_landed_cmd: feat-1 holds work the repository does not count as landed -- nothing removed", the last line "ant wt rm: FAILED", exit 1, with or without --force; on any other status: "wt: wt_landed_cmd exited <rc>: cannot tell whether feat-1 is landed -- nothing removed", exit 2
    And   in a repository the user has not trusted, with wt_landed_cmd= set, rm refuses with exit 2 naming the key, before anything; with it unset, rm is as in S-wt-006
  @S-wt-009
  Scenario: a repository's own land replaces the kit's through wt_land_cmd=
    Given a trusted repository whose .ant/config sets wt_land_cmd=
    When  ant wt land <words...>, for instance ant wt land feat-1 -F msg.txt --gate "<cmd>" or ant wt land --batch a,b -F msgs
    Then  it reads the key from the main checkout's .ant/config, never a worktree's (run from a worktree, the branch being landed would choose its own land), and a main .ant/config that is there and not read is exit 2
    And   it execs that command in place of ant (the same pid: a signal to it or its group reaches the land alone), split on blanks (no shell), from the main checkout, with the words given after land appended unchanged and in order, except that the word after each -F that is not absolute, not empty and does not start with "-" is made absolute against the directory ant wt land ran in; stdin is passed through
    And   its output is land's output and its exit status land's; the kit's own name, message, trust-for-claim and worktree checks, claim, apply and commit do not run
    And   in a repository the user has not trusted, with wt_land_cmd= set, land refuses with exit 2 naming the key and the command that trusts the repository, and runs nothing
    And   with wt_land_cmd= unset, land is as in S-wt-004 and S-wt-005
```

## Must NOT
- @N-wt-001 ant wt never runs a command from .ant/config in a repository the user has not trusted, and runs a key's command without a shell
- @N-wt-002 rm never removes a worktree that holds uncommitted work or work not in the mainline without --force, unless the trusted repository's wt_landed_cmd= exited 0 for it, and never removes the main checkout or a directory git does not list as this repository's worktree
- @N-wt-003 a land that does not exit 0 leaves the mainline's HEAD where it was and its checkout's files as they were, and releases only the claim it took; with wt_land_cmd= set, that promise is the trusted repository's command's, and the kit takes no claim and touches nothing

## Revisions
- 2026-12-30 · created · decision: none -- no feature covers a worktree's life: batch bisects in a scratch worktree, evidence batches stack worktree members, claim holds the mainline; making, checking, landing and removing a change's worktree moves from docubank scripts/wt.sh (adoption inventory S1)
- 2026-12-30 · +S-wt-001 +S-wt-002 +S-wt-003 +S-wt-004 +S-wt-005 +S-wt-006 +N-wt-001 +N-wt-002 +N-wt-003 · decision: none -- the generic skeleton of docubank's scripts/wt.sh (S-ci-gate scenarios there) as ant wt: new, check, test, land and rm, with the repository's per-worktree setup, test and teardown as three keys run only in a trusted repository, like walk_up_cmd= (adoption inventory S1, R8's one-day life and local WIP commits). Chosen over a vendored kit/scripts/wt.sh: it would call back into ant claim anyway and, byte-identical in every repository, could hold no repository's values but through the same keys (the antbisect reasoning). Land refuses a moved mainline rather than rebasing for the caller: the evidence names the branch's tree, and a rebase in the land would commit a tree no layer ran on
- 2026-12-30 · ~S-wt-002 ~S-wt-004 ~S-wt-005 ~S-wt-006 · decision: none -- review r1 (sonnet M1-M3, L5, L7; opus security lens M1, M2, L3-L5, L7): land in an untrusted repository read as a held claim (now refused with the trust command: the loser, a claim directory of wt's own, would be a second claim place ant status does not read); a land main edited since read as work not in main, so rm needed --force (now also by land's Worktree trailer); git before 2.38 read as not in main (now said); a detached HEAD's commits were removed without --force; a branch changing scripts/commit.sh was judged by its own version (now refused: the loser, running HEAD's commit.sh from git show, breaks the scripts it sources); names with tabs reached commit.sh quoted (now -z); rm deleted a branch its worktree was not on; the claim owner line now has ant claim's user@host pid form and is set before the take
- 2026-12-30 · ~S-wt-005 ~S-wt-006 · decision: none -- review r2 (opus security lens M1, M2): a commit to the branch between land's checks and its patch carried an unchecked scripts/commit.sh in (now the branch is read once and re-checked under the claim); merging to test "in main" let a keep-ours merge driver hide unlanded work, so rm removed it (now blobs are compared on the paths the branch changed, which also drops the git 2.38 need: the loser, merge-tree with attributes disabled, still merges and needs 2.38)
- 2026-12-30 · ~S-wt-006 · decision: none -- review r3 (opus security lens M1, M2; sonnet M1): a submodule bump under ignore=all and a commit after a land that put a path back both read as landed, so rm removed them; a history git could not read read as landed (now said, exit 2). The loser for the second, comparing every commit since the base one by one, costs a diff per commit for the same answer as the union of their paths
- 2026-12-30 · ~S-wt-006 · decision: none -- review r4 (opus security lens 1, 2; sonnet 1): the log of paths since the base obeyed ignore=all (a revert of a landed bump read as landed) and its failure was lost in the pipe (git before 2.31, an unreadable tree inside the history); every diff and log of a branch's work now shares one option set, and that log is asked alone first, exit 2 when it fails
- 2026-12-31 · +S-wt-007 +S-wt-008 ~N-wt-002 · decision: none -- docubank adoption S1, check and rm (backlog plan:antmode): its scripts/wt.sh check reads age from its own start record and prints its own lines, and its rm accepts a dirty worktree whose work is landed by its content rules, archives .ant/work and removes root-owned caches through a container first; the kit had no place for either, so the project's judgment plugs in as two keys like wt_setup_cmd=. Chosen: wt_check_cmd= replaces check whole, wt_landed_cmd= replaces rm's judgment and may prepare the tree, the kit still removing it, the branch and running the teardown. Losers: options for check's output format (a second format the kit would own for one repository) and a pre-remove hook beside the kit's own checks (a landed dirty worktree would still be refused, so the project could not express its rule)
- 2026-12-31 · +S-wt-009 ~N-wt-003 · decision: none -- docubank adoption S1, land (backlog plan:antmode): its scripts/wt.sh land lands a stack of 2-4 branches all or nothing after one batch evidence, takes --gate for a change to the gate keys, gives back the heavy-slot hold of ant evidence --hold-to-land, checks the kit pin and accepts a branch stacked on a change since landed; the kit's land does one branch onto an unmoved mainline. Chosen: wt_land_cmd= replaces land whole, with the words passed through (a relative -F made absolute, since the key runs from the main checkout), like wt_check_cmd=. Losers: batch land and the stacked-branch rule in the kit (a second land the kit would own for one repository's evidence format), and a pre-commit hook inside the kit's land (the batch and --gate forms have no single <name> -F <file> the kit could check first)
- 2026-12-31 · ~S-wt-009 · decision: none -- review r1 (opus security lens H1, M1; sonnet L1, L2): run from a worktree the key came from that worktree's .ant/config, so the branch being landed could name its own land and skip the gate (now the main checkout's, its unread config exit 2); the kit's bash waited on the land in a subshell, so a group TERM ended it while the land held the signal and committed (now exec'd: the loser, trap and wait, would still give the caller a pid other than the land's); a word after -F that starts with "-" or is empty is no longer made a path
