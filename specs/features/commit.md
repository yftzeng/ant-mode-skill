# Feature: the commit carries the change

`scripts/commit.sh --change <name>` commits the named paths on a green gate and appends what has to be shared: the approval, the scenarios, the verdict, the decisions. It reads the files ant wrote; the kit needs no plugin.

```gherkin
Feature: the commit carries the change
  @S-commit-001
  Scenario: trailers
    When  scripts/commit.sh --change one -m "feat: s1" -- <paths>
    Then  the message ends with Change, Spec-approval, Spec-scenarios, Evidence, Evidence-not-run and Decision trailers, and the subject is unchanged
  @S-commit-002
  Scenario: what --change refuses
    Then  nothing is committed for: a recorded base that names no commit (never handed to git); no or drifted approval; no PASS EVIDENCE; a named path changed since the EVIDENCE run (paths not named do not count); a changed feature not among the paths; no new Revisions line; a Revisions line naming no decision; a removed scenario not recorded; a D-id not in the commit; the report not among the paths with evidence=commit; --red
  @S-commit-003
  Scenario: auto approvals are reviewed before push
    Given commits ahead of upstream carrying "Spec-approval: auto"
    When  ant push-scope
    Then  each is named "spec approved by no one" with the git show command for its spec diff
  @S-commit-004
  Scenario: text inside the report cannot speak for it
    Given an EVIDENCE whose last line is "verdict: FAILED ..." and whose notes or review quote "verdict: PASS ..." and a not-run table row
    Then  --change refuses: the verdict is the report's last line, and Evidence-not-run trailers come from the layer table only
    And   a tier 3 or 4 review leaves "Evidence-review: <reviewers> (author <model>)" as a trailer, and its usage line "Evidence-review-usage: <usage>"
  @S-commit-005
  Scenario: a gate the EVIDENCE already ran on this tree is not run again
    Given .ant/config has gate_covered_by=<layers> (one or more, space-separated) and change one has a PASS EVIDENCE whose layer table shows each of them "pass"
    When  scripts/commit.sh --change one commits a tree (HEAD plus the named paths) equal to the EVIDENCE's source tree
    Then  it does not run the gate, prints "commit.sh: gate covered by EVIDENCE layer <layers> on this tree", and commits
    And   with a different tree, no gate_covered_by, any of those layers not "pass" (not run, skipped, substituted), or a gate named by --gate (S-commit-010), it runs the gate as before
    And   only the report's first layer table counts: a table quoted in the notes cannot cover the gate
  @S-commit-006
  Scenario: the commit's own files decide its floor
    Given .ant/config (working or HEAD's) has tier4_paths / tier3_paths / tier4_content / tier3_content and a named path matches one
    When  scripts/commit.sh --change one commits them with an EVIDENCE whose tier is below that floor and that has no "- tier override:" line
    Then  nothing is committed: "<change>: EVIDENCE tier 2 is below the floor 4 set by <file> -- rerun ant evidence"
    And   with the override line it commits, carrying the Evidence-tier-override trailer
    And   without --change (plain or --red), a file with a floor of 3 or more, checked again on the tree actually committed, is refused ("needs --change"), unless --floor-because "<why>" (one line, with a message), which leaves "Floor-override: <floor> (<file>): <why>"
    And   a --red commit carries only files matching red_paths= (else tests=, else the plugin's default), feature specs, the spec index and decision records -- under the working .ant/config and HEAD's both, so an uncommitted edit cannot widen it; anything else is refused, with no override
    And   the floor checked again after the gate must equal the one checked before, for --change as for plain commits, or nothing is committed
    And   an Evidence-tier-override trailer leaves only when the file it names is among the commit's files
    And   an override line counts only when the floor it names is at least the floor computed now and the file it names is among the commit's files
    And   ant push-scope names every commit ahead that carries Floor-override or Evidence-tier-override, and counts them
  @S-commit-007
  Scenario: a push carries no tier 3-4 commit without a security review
    Given commits ahead of upstream
    When  ant push-scope
    Then  each commit whose "Evidence: PASS tier N" is 3 or 4, or whose files have a floor of 3 or more under the current .ant/config or the one its parent carried (a commit that narrows the floor keys is judged by the keys it narrowed) -- a merge judged by the paths it changed against any parent (a merge that drops a guard by taking an older side is named), content keys read from the commit's own tree and its parents' -- and that has no Evidence-security trailer, is named "-- no security review" and the verdict says FAILED, after the gate summary
    And   such a commit is covered when .ant/security-reviewed.tsv at HEAD has a line whose first field is its sha and the commit that added it -- the newest on the first-parent chain whose ledger lists the sha while its first parent's does not -- carries Evidence-security -- how a review of commits made before the rule is recorded; a line removed and re-added belongs to whoever re-added it; the sha is the full 40 characters; a ledger git cannot read is an error, not "not covered"; a ledger holding a NUL byte covers nothing
    And   push-scope lists every commit, one line each: a commit with a note (no security review, a floor or tier override, a spec approved by no one, a hotfix, an unverified fix, a credited red commit) in full, any other as its short sha and subject (another session's commit is still seen); -v prints every line in full; the counts and the verdict are the same either way
    And   a commit with an open row in the hotfix ledger is not refused here: its review is owed when it is cleared (S-hotfix-005); a closed or malformed row (not five fields, no timestamp, no reason) exempts nothing
  @S-commit-008
  Scenario: a red commit is covered by its change's evidence
    Given scripts/commit.sh --red --change <name>, which carries "Change: <name>" and nothing else of the change (no evidence exists yet)
    When  ant push-scope
    Then  that commit needs no security review of its own when it is not a merge, its subject says "(red)", every file it changed is one a red commit may carry (red_paths=, else tests=) under its own .ant/config and under its parent's, the Change is read from git's trailer block, and a commit on HEAD's first-parent chain that descends from it carries "Change: <name>" and Evidence-security; it is then listed with "-- red: covered by <sha>"; until then it is named like any other
  @S-commit-009
  Scenario: a red commit is red where it can be run
    Given .ant/config (working or HEAD's) sets red_run= to an ERE, e.g. red_run=\.test\.sh$
    When  scripts/commit.sh --red commits a file that matches it
    Then  that file is run with bash from the repo root, in the gate's allow-listed environment (S-evidence-015), stdin closed, before anything is committed; a name starting with a dash is a file, not an option
    And   a named file that changes while its test runs (a test rewriting itself to `exit 0`, at once or from a background job, up to the tree the hook binds) commits nothing: "a named file changed while its test ran"
    And   when it exits 0 nothing is committed: "commit.sh --red: <file> passes -- a failing-test commit has to fail"
    And   when every such file exits non-zero the commit lands as before; red_run= unset in both configs runs nothing
    And   a --red commit removes no file (a rename is a removal; a symlink, dangling or not, is not), red_run= or not: "commit.sh --red: <file> is removed -- a failing-test commit adds or changes tests"
    And   a test the gate runs (a *.test.sh under ops-lint) cannot leave weakened through a red commit; a test that fails for the wrong reason, or detects that it is being checked, still can (judgment, review)
  @S-commit-010
  Scenario: the gate is chosen on the command line, not by the environment
    When  scripts/commit.sh --gate "<cmd>" commits
    Then  <cmd> is the gate in place of gate= in .ant/config, and the command that ran it shows it, as --no-verify shows a skipped hook
    And   a green --gate commit writes no last-gate record, so ant push-scope names it as it names a --no-verify commit
    And   with COMMIT_GATE set in the environment, to anything (empty included), nothing is committed and no gate runs: "commit.sh: COMMIT_GATE is not read -- name the gate with --gate"
  @S-commit-011
  Scenario: the gate is read from the committed .ant/config
    Given HEAD has an .ant/config
    And   the working .ant/config sets gate=, gate_covered_by=, batch_land_env=, gate_env=, secret_scan= or secret_scan_found_rc= other than HEAD's
    When  scripts/commit.sh commits without --gate
    Then  nothing is added, scanned or committed and no gate runs: "commit.sh: .ant/config has an uncommitted <key>= ('<working>', HEAD '<head>') ..." naming the key, both values printed without control, C1, bidi or zero-width characters (they come from a file)
    And   gate=, gate_covered_by= and batch_land_env= may differ when --gate "<cmd>" names the gate (S-commit-010); gate_env=, secret_scan= and secret_scan_found_rc= only when .ant/config is one of the named paths, so the commit carries the change that decides it
    And   with no .ant/config in HEAD (a repo not yet set up) the working one is read as before
    And   logs_dir= is not one of these keys: the one read that decides a gate cover, the main-busy claim of S-commit-018, takes it from HEAD's .ant/config, so an uncommitted one moves no claim and refuses no commit
  @S-commit-012
  Scenario: the caller's shell cannot rewrite commit.sh
    Given the caller exported a function named like a command commit.sh calls (git, env, sed) or set BASH_ENV
    When  scripts/commit.sh, executed directly, commits on a red gate
    Then  nothing is committed: its first line starts `bash -p`, which imports no function and reads no BASH_ENV, SHELLOPTS or BASHOPTS
    And   run as `bash scripts/commit.sh` it starts itself again under `bash -p`, best effort only: that outer bash has already read BASH_ENV and the caller's functions
    And   with GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE, GIT_OBJECT_DIRECTORY, GIT_ALTERNATE_OBJECT_DIRECTORIES, GIT_COMMON_DIR, GIT_CONFIG_PARAMETERS, GIT_CONFIG_COUNT, GIT_CONFIG_GLOBAL, GIT_CONFIG_SYSTEM, GIT_EXEC_PATH, LD_PRELOAD, LD_LIBRARY_PATH, LD_AUDIT, DYLD_INSERT_LIBRARIES or DYLD_LIBRARY_PATH set, nothing is committed and no gate runs: "commit.sh: <name> is set -- ..."
    And   the secret scan reads a text diff (no textconv, no binary or -diff attribute, from the repository root) whatever .gitattributes or git config say, with no replace ref, and runs in the gate's allow-listed environment: no BASH_ENV and no exported function reaches it (a scanner that needs more, such as DOCKER_HOST, names it in gate_env=)
  @S-commit-013
  Scenario: a change that lands after others landed uses the base its EVIDENCE ran against
    Given scripts/commit.sh --change <name> and an EVIDENCE whose header says "- base: <sha> (...)" (ant evidence, S-evidence-029)
    Then  that base stands for the recorded one when the recorded base is its ancestor and it is an ancestor of HEAD: the changed features, their new Revisions lines, the decisions and the approval state are read from it, so another change's feature or decision that landed meanwhile stays out of this commit's checks and trailers
    And   any other base line (not a descendant of the recorded base, not in HEAD's history, malformed) is ignored and the recorded base stands
    And   the line is trusted as written: an EVIDENCE edited by hand can name a later base, as it can claim a PASS -- the source-tree hash binds what ran, not the base
    And   "- gate env passed: <names> (ANT_GATE_ENV_PASS)" in the header leaves as "Evidence-env-pass: <names>"
  @S-commit-014
  Scenario: the outcome leaves as a trailer
    Given scripts/commit.sh --change <name> and .ant/work/<name>/outcome
    Then  its Outcome line leaves as "Outcome: <text>", its Not line, unless none, as "Outcome-not: <text>", and the walk's outcome line as "Outcome-walk: <VERIFIED|NOT VERIFIED|INCONCLUSIVE> <how>"
    And   an outcome file that changed or went away since approval (its hash in the approval) refuses the commit as drift; an approval with no outcome line (tier 1, or recorded before the rule) leaves no Outcome trailer
    And   with an outcome in the approval, the EVIDENCE outcome row carries the hash of the outcome it walked ("outcome <hash>" in its log cell); a missing row or another hash refuses the commit: the walk is of this outcome
    And   the outcome is hashed as ant change approve hashes it (NUL bytes dropped, at most 4096 bytes; a larger one is refused)
  @S-commit-015
  Scenario: a change to the security lens a repo names is flagged at commit and at push
    Given .ant/config's security_lens_names= decides which lens ant evidence accepts (S-evidence-014)
    When  scripts/commit.sh (plain, --red or --change) commits a tree whose .ant/config changes a security_lens_names= line against HEAD -- added, edited or removed
    Then  nothing is committed unless --lens-because "<why>" (one line, with a message) is given: the refusal quotes HEAD's and the new security_lens_names= lines and says the key decides which lens a tier 3-4 review is judged under
    And   with --lens-because it commits and leaves "Lens-override: <why>" in the same trailer block as the others; --lens-because on a commit that changes no such line is refused; the line is checked again on the tree committed after the gate
    And   ant push-scope lists every commit ahead that changes a security_lens_names= line (its parent's and its own value) and every commit whose Evidence-security names a lens other than security-audit and security-review that its parent's .ant/config (<commit>^) does not list; each is shown for a human to read before the push, and one without a Lens-override trailer makes the verdict FAILED
    And   a line is a security_lens_names= line exactly as ant evidence reads the key (^security_lens_names=); an indented or spaced line, which ant evidence ignores, is neither refused nor listed
    And   a merge is listed only when its line matches none of its parents' lines, and its Evidence-security only for a lens none of its parents lists, so merging a branch whose lens change carries its own Lens-override is not FAILED
    And   push-scope reads the lens names from every Evidence-security line of the message, body lines included, and from every Evidence-security trailer value, unfolded, since every reader of the security review accepts a body line; it reads Lens-override from the trailers only, never from a body line above them, and a blank Lens-override counts as none
    And   each FAILED commit's line says how to clear it: a commit that changes the line is made again with scripts/commit.sh --lens-because "<why>"; a merge, or a commit that only names a lens, gets a Lens-override trailer in the message's own last paragraph, by amending (git commit --amend --trailer 'Lens-override: <why>', git 2.32 or later) or rebasing (git rebase -i --rebase-merges, reword, since a plain rebase -i flattens a merge), then re-runs the gate, since the new commit is past the last green gate; a merge's lens line says no parent's .ant/config lists the lens
    And   this flags a deliberate route as well as an accident; it does not close every route (a detached HEAD, a soft reset, an edited .ant/work/<name>/base reach ant evidence unflagged): commit and push are where the line change is seen
  @S-commit-016
  Scenario: a repository can require ASCII commit messages
    Given .ant/config sets commit_msg_ascii=on (default off; any value but on or off refuses, naming the key)
    When  scripts/commit.sh (plain, --red or --change) is given a message with a byte other than TAB, LF or printable ASCII, in any -m or -F
    Then  nothing is committed and no gate runs: "commit.sh: commit_msg_ascii=on: the message has non-ASCII bytes" with the line number and the line as cat -v shows it, for each of the first 5 such lines
    And   a message given any other way (an editor, -C, -c, --amend with no -m or -F, a joined -mtext) is refused, naming -m or -F, since it cannot be read before the commit; so is every long option but those known to carry no message text (--amend, --no-edit, --no-verify, --quiet, --allow-empty, --cleanup=, --author=, --date=, ...), since git takes any abbreviation (--mess=), and -s/--signoff, which adds text
    And   a --trailer <value> or --trailer=<value>, spelled in full, is message text: each value, every repeat, is checked with the message, and the commit goes ahead when all are ASCII; an abbreviated --trailer (--trai) or one with no value is refused like any other unread option. A trailer a git config trailer.<key>.cmd adds is the caller's git config, trusted like its hooks (N-commit-003), and is not read
    And   each -F file is copied when read, so the bytes checked are the bytes committed though the gate takes minutes; a refused message leaves no copy in TMPDIR
    And   --floor-because and --lens-because are the caller's words and are checked with the message; the other trailers commit.sh writes itself are not (an approval quoted in another language is the approver's words)
    And   commit_msg_ascii= is read like secret_scan= (S-commit-011): one other than HEAD's commits only with .ant/config among the named paths
  @S-commit-017
  Scenario: a batch's commit says what its layers ran on
    Given scripts/commit.sh --change <name> and an EVIDENCE whose header says "- batch: <text>" (a member's or the top's, S-evidence-047/048)
    Then  the commit carries "Evidence-batch: <text>" when the text has the shape ant evidence writes ("top of <n> (<names>)" or "member <k> of <n> (<names>) -- layers ran on tree <sha> in the run of <name> at <time>"); any other text refuses the commit
    And   a member lands as a change lands from a worktree: its diff applied to a checkout of its base, its record copied beside it, committed by scripts/commit.sh --change
    And   the gate counts as covered as for any change (the commit's tree is the EVIDENCE's source tree), and for a member only as S-commit-018 says; the line then says "gate covered by the batch run on <top tree>": a member's own tree ran no layer, so the land carries the whole stack
  @S-commit-018
  Scenario: a batch member skips the gate only on its top's passing report
    Given scripts/commit.sh --change <member> whose EVIDENCE says "- batch: member <k> of <n> (<names>) -- layers ran on tree <top tree> in the run of <top> at <time>" and would cover the gate (S-commit-005)
    Then  the gate counts as covered only when all of these hold: <names> lists <n> distinct names, <k> is below <n>, the <k>th name is <member> and the last is <top>; the object <top tree> is a tree in this repository; a worktree of this repository holds .ant/work/<top>/EVIDENCE.md (neither it nor its directory a link) whose last line is a PASS, whose header says "- source tree <top tree>", "- run: <time>,", "- batch: top of <n> (<names>)" and "- batch member: <member> tree <the member's source tree>", and whose first layer table shows each gate_covered_by layer "pass"; and, when HEAD's .ant/config sets batch_land_env=<VAR>, the variable <VAR> is set, not empty, and equal to the first line of the owner file of the held main-busy claim (<logs_dir>/detach/main-busy.d/owner of the main checkout, <logs_dir> as HEAD's .ant/config sets it, neither main-busy.d nor owner a link, where ant claim and the land wrapper take it), and that line has the land wrapper's shape "wt-land-batch pid <pid> ..." with <pid> a running ancestor of commit.sh: the land wrapper's marker is the claim it holds on main, while it runs
    And   a report whose verdict says "PASS (batch <top>: ...)" (a promoted member's) takes no cover at all unless its batch line is a member line of that <top>: a batch line edited to the top's, or removed, cannot pass for a plain run (S-commit-005)
    And   when any of them fails, commit.sh says which ("commit.sh: batch cover not taken -- <why>; running the gate") and runs the gate as for any commit: a red gate commits nothing, a green one commits with the Evidence-batch trailer unchanged
    And   the marker is tied to the claim, not a credential: a caller that does not hold main-busy cannot borrow it by setting the variable, a claim taken by hand (`ant claim take main-busy`) or left by a killed land does not count, and a process that writes the wrapper's line naming its own running ancestor, or copies a running holder's line, acts for the holder on purpose (known limit: the claim is a same-user file); a claim taken under another DETACH_DIR is not read, so the gate runs; likewise the top's report and the member's are files: one written by hand, with a plain verdict, is self-attested as any EVIDENCE is (S-commit-005, known limit)
  @S-commit-019
  Scenario: a repository can require Conventional Commits subjects
    Given .ant/config sets commit_msg_conventional=on (default off; any value but on or off refuses, naming the key)
    When  scripts/commit.sh (plain, --red or --change) is given a message whose subject (its first line with any non-blank character, trailing blanks dropped, as git keeps it) does not read <type>[(<scope>)][!]: <description>, <type> one of build chore ci docs feat fix perf refactor revert style test, <scope> one or more characters but parentheses and line breaks (a list such as "api, ui" is one scope), <description> starting with a non-blank character
    Then  nothing is committed and no gate runs: "commit.sh: commit_msg_conventional=on: the subject is not a Conventional Commits subject" with the subject as cat -v shows it and the form expected
    And   a subject that matches commit_msg_subject_allow=<ERE> (grep -E, default none) passes as well: a repository's own shapes, such as the subject of its merge commits, without a code change here; an ERE grep cannot read refuses, naming the key
    And   a message not given as -m or -F, or with no subject at all, is refused as S-commit-016 refuses it, naming -m or -F
    And   commit_msg_conventional= and commit_msg_subject_allow= are read like secret_scan= (S-commit-011): one other than HEAD's commits only with .ant/config among the named paths
  @S-commit-020
  Scenario: push-scope reads the gate record of every checkout of the clone, and names the base it picked
    Given a clone with linked worktrees (git worktree add), each with its own <logs_dir>/ant/last-gate written by a green scripts/commit.sh there
    When  ant push-scope runs in any of them, or in the main checkout
    Then  a commit is cleared when it is an ancestor of the commit any of those records names, not only this checkout's
    And   another checkout's record is read the way this one's is (S-antchup-011): a link, not a regular file, over the cap or tracked by git in that checkout is not read and clears nothing; logs_dir= is this checkout's (an absolute one is shared, read once); a worktree directory that is gone is skipped
    And   another checkout's record clears only by a full commit id on its commit line, never a name this checkout resolves (HEAD, a branch); on a git older than 2.36 (no worktree list -z) no other checkout is read, said on a "!" line
    And   with no upstream and no origin/<branch>, the base is origin's default branch: the remote-tracking branch refs/remotes/origin/HEAD points at, named on its own line "(no upstream: comparing with origin/<b>, origin's default branch)"; with no origin/HEAD, refs/remotes/origin/main, else refs/remotes/origin/master, the line ending "origin/HEAD is not set"; full refs, so a tag of the same short name never stands for it; with none it stops as before, naming git remote set-head origin --auto; a base named on the command line that does not resolve never falls to the default branch
```

## Must NOT
- @N-commit-001 commit.sh without --change behaves exactly as before in a repo whose .ant/config (working or HEAD's) sets no tier floor key
- @N-commit-002 the vendored kit reads files only; it calls nothing from the plugin, except scripts/ant, whose one job is to run the pinned plugin (S-pin-001)
- @N-commit-003 the caller's environment does not change what the gate checks: the gate runs in the allow-listed environment of S-evidence-015 (--gate, named on the command line, is the one deliberate override; an exported COMMIT_GATE is refused (S-commit-010); an uncommitted gate key is refused (S-commit-011); exported functions, BASH_ENV and git's location variables do not reach commit.sh itself (S-commit-012); PATH and HOME are kept, so the tools on PATH and the caller's own git config are trusted; the gate runs the working tree, so an uncommitted edit to the gate's own files is still unseen -- backlog P4)

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-10-21 · +S-commit-004 · decision: none -- recorded before ant-mode-skill
- 2026-10-23 · ~S-commit-004 · decision: none -- tier 4 reviews leave the trailer too, and it names the author
- 2026-10-23 · ~S-commit-004 · decision: none -- the review's usage travels with the commit
- 2026-10-26 · +S-commit-005 · decision: none -- with --change, the gate ran on the tree the EVIDENCE's ci layer had just checked (ruff + ops-lint again, about 7 min per commit); reused only when the committed tree is that tree, so nothing the gate would see is unseen
- 2026-10-26 · ~S-commit-005 · decision: none -- make ci does not run docs-lint (the docs layer does), so one layer cannot cover make precommit; every named layer must pass
- 2026-10-26 · ~S-commit-005 · decision: none -- tier 3 review (astra): a layer table quoted in the notes could stand in for the real one, and a gate named by COMMIT_GATE was skipped although the layers cover only the repo's gate
- 2026-10-26 · +S-commit-006 · decision: none -- tier 4 review (fable): ant evidence sees the working tree, the commit sees its named paths; the floor is enforced on the files that actually leave
- 2026-10-26 · ~S-commit-006 · decision: none -- tier 4 review round 2 (fable): a plain or --red commit carried a floored file with no tier, after which ant evidence (which reads only uncommitted work) saw nothing
- 2026-10-26 · ~S-commit-006 · decision: none -- tier 4 review round 3 (astra, fable): --red skipped the floor and tests= admits production .rs and *spec* files; the floor was checked before the gate and not on the committed tree; red commits carry the spec index; overrides left unread before push; an override for a lower floor was reused
- 2026-10-26 · ~N-commit-001 · decision: none -- the floor (S-commit-006) applies to plain and --red commits too, so "exactly as before" now holds where no floor is set; a repo that sets one opted into the check
- 2026-10-26 · ~S-commit-006 · decision: none -- tier 4 review round 4 (astra, fable): tests= is the scenario-tag filter and admits production .rs and *spec* files, so red commits get red_paths=; the allow-list widened with the working config; a floor that rose or appeared during the gate left a stale trailer or none; the override trailer could name a file another session left uncommitted
- 2026-10-26 · ~S-commit-006 · decision: none -- tier 4 review round 5 (astra, fable): an override for a file the commit does not carry still counted; a floor that dropped to none, or a floor key added, during the gate escaped the recheck
- 2026-10-26 · +S-commit-007 · decision: none -- operator (2026-10-26): before every push, check that tier 3-4 work had a security review; hotfixes ship first and are reviewed after (option C)
- 2026-10-27 · ~S-commit-007 · decision: none -- tier 4 review (astra, fable): merges listed no paths; content floors read today's files; git log -S credited a removal; any ledger row exempted a commit
- 2026-10-27 · ~S-commit-007 · decision: none -- tier 4 review round 2 (astra, fable): diff-tree -c missed a merge that took an older side; the revisions to read were an inheritable variable; coverage rested on git blame and the operator's blame config; a ledger row with empty fields exempted
- 2026-10-27 · ~S-commit-007 · decision: none -- tier 4 review round 3 (astra, fable): git log -p shows no merge diff and walks by date, and a NUL byte made the ledger binary, so an older review was borrowed; the adder is now read from content on the first-parent chain
- 2026-10-27 · ~S-commit-007 · decision: none -- retroactive security review (opus): a commit that narrowed .ant/config's floor keys under --floor-because was judged by the narrowed keys it carried, so it and the floored file it changed left with no review
- 2026-10-27 · +N-commit-003 · decision: none -- retroactive security review round 2 (opus): an exported MAKEFLAGS=i made make ignore every failing recipe, so a red make precommit committed
- 2026-10-27 · ~N-commit-003 · decision: none -- round 3 (fable, opus): GNUMAKEFLAGS, a `?=` make variable and BASH_ENV reached the gate too; the gate's environment is an allow-list (S-evidence-015)
- 2026-10-27 · ~S-commit-007 +S-commit-008 · decision: none -- a red commit that touches a floored test (scripts/_* is tier 3 since 66eeadddf) needed a ledger entry and a second evidence run each time (pipefail-grep-q, 2026-10-27); push-scope printed all 60 commits
- 2026-10-27 · ~S-commit-007 ~S-commit-008 · decision: none -- review round 1 (fable, opus, opus lens): a red commit was credited by its Change line alone (any commit, any files, an evidence commit that never saw it); quiet output hid another session's commits
- 2026-10-27 · ~S-commit-008 · decision: none -- review round 2 (fable): a merge named (red) listed no files and passed the allow-list; a red commit that widened red_paths in its own .ant/config cleared itself
- 2026-10-29 · +S-commit-009 · decision: none -- backlog P3: red_paths admits every *.test.sh, so a gate's own test changed to `exit 0` left as (red) and every later green ran one check fewer; nothing checked that a red commit's tests fail. Run only what the repo names (red_run=), since pytest and node tests need their own runner; removing a test is refused outright
- 2026-10-29 · ~S-commit-009 · decision: none -- tier 4 review r1 (sonnet, opus lens): a test reading stdin ate the file list and hid the files after it; a test could rewrite itself to exit 0 after failing; a leading-dash name was a bash option; a dangling symlink read as a removal
- 2026-10-29 · ~S-commit-009 · decision: none -- tier 4 review r2 (opus lens): a background job rewriting the test after the first tree check landed; the check is made on the tree the hook's mark binds
- 2026-10-29 · +S-commit-010 ~S-commit-005 ~N-commit-003 · decision: none -- backlog P3 (fable, 2026-10-27, same class as MAKEFLAGS): `export COMMIT_GATE=true` replaced the gate on every later commit, unseen in the command; the override moves to --gate, which the command shows, and an exported COMMIT_GATE is refused rather than ignored so a shell that still sets it learns why
- 2026-10-29 · ~S-commit-010 · decision: none -- tier 4 review r1 (opus lens): a green --gate commit wrote last-gate, so push-scope counted it as gated though the repo's gate never ran
- 2026-10-29 · +S-commit-011 +S-commit-012 ~N-commit-003 · decision: none -- backlog P3 x2 (opus, S-commit-010 review r1): an uncommitted gate=true decided every later commit unseen, as COMMIT_GATE did, so the gate keys are read only when they match HEAD's or --gate names the gate; an exported function or BASH_ENV ran before line 1 and a red gate committed, so the shebang starts bash -p (an env -i re-exec was rejected: it runs after BASH_ENV has already run, and would drop the variables gate_env= keeps)
- 2026-10-29 · ~S-commit-011 ~S-commit-012 · decision: none -- tier 4 review r1 (sonnet; opus security lens): with --gate an uncommitted secret_scan= turned the scan off unseen; LD_PRELOAD loaded into commit.sh's own env and committed on a red gate; a textconv driver (.git/info/attributes + git config) hid a secret from the scan; a function named exec, or BASH_ENV doing `set -p`, defeats the `bash scripts/commit.sh` restart, which no script can prevent, so only direct execution is promised
- 2026-10-29 · ~S-commit-012 ~N-commit-003 · decision: none -- tier 4 review r2 (sonnet; opus security lens): a -diff or binary attribute still hid a file from the scan, and BASH_ENV or an exported grep reached the scanner (it ran outside the gate's environment), so a secret committed; a replace ref could show the checks another tree; the new pipe into grep -q was the pipefail-into-grep -q shape
- 2026-10-29 · ~S-commit-012 · decision: none -- tier 4 review r3 (opus lens): GIT_NO_REPLACE_OBJECTS was exported but the allow-list dropped it, so a replace ref still showed a scanner that reads blobs (git cat-file) clean bytes; it is now set inside the gate's environment
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-30 · +S-commit-013 · decision: none -- a change landed from a worktree into the mainline carried the Spec-scenarios and Decision trailers of changes that landed between its start and its rebase (seen twice in a consuming repo, 2026-11-29); the EVIDENCE's base is read back rather than a second derivation, because at land time HEAD is the mainline and a merge-base there would say nothing
- 2026-12-01 · ~S-commit-013 · decision: none -- review A round 1 (sonnet): the scenario had been inserted inside S-commit-012, taking its last clause; the base line's trust is now stated (an EVIDENCE edited by hand can name a later base, as it can claim a PASS)
- 2026-12-01 · ~S-commit-002 · review C+D round 2 (sonnet, opus security lens) · decision: none -- SCD2-H1 (a recorded base reached git as an option and --output= wrote a file; the script runs the repository's gate= anyway, fixed as defence in depth)
- 2026-12-06 · ~N-commit-002 · decision: none -- the kit now ships scripts/ant, the pin launcher, which runs the plugin by design; every other kit script still calls nothing from it
- 2026-12-07 · +S-commit-014 · decision: none -- operator (2026-12-07, Optimal): the outcome a change promised and how it was walked travel with the commit, so ant push-scope and a later reader see what the change was for, not only what it touched
- 2026-12-07 · ~S-commit-014 · decision: none -- review round 1 (M2): an outcome edited and approved again after evidence left as "Outcome: B" with the walk of A, and an approved outcome with no walk row left no trailer and no refusal
- 2026-12-20 · +S-commit-015 · decision: none -- review r2 of security_lens_names= (opus security lens M1, sonnet M1): a lens key committed as WIP on the trunk, then git reset --soft, or a detached HEAD, a key committed before ant change new, or an edited base let a change be judged under a lens it added itself; operator (2026-12-20): flag it at commit and push time and say so in the docs. The loser: closing every route in ant evidence (detach, reset --soft, the base file), which the operator declined as more machinery than the risk
- 2026-12-20 · ~S-commit-015 · decision: none -- review r3 (sonnet M1 L1 L2, opus security lens M1 L1): a merge was flagged against its first parent only, with a remedy it could not follow; body lines could hide the real Evidence-security or forge a Lens-override; the line match was looser than ant evidence's reader. The loser: skipping merges outright, which would let a merge that changes the line itself leave unlisted
- 2026-12-20 · ~S-commit-015 · decision: none -- review r4 M1 (opus security lens): reading Evidence-security from the trailers only let a body line, which still clears the security review, escape the lens check; with r4 L1 (fold), and the sonnet r4 LOWs (merge wording, remedy names the last paragraph)
- 2026-12-20 · ~S-commit-015 · decision: none -- review r5 (opus L2, sonnet L2): the remedy said plain git rebase -i, which flattens a merge and drops the commit to reword, and did not say that an amended or rebased commit is past the last green gate, so the gate runs again
- 2026-12-26 · +S-commit-016 · decision: none -- a consuming repository enforced English commit messages with a pre-commit framework commit-msg hook that only a separate installer wired, and that installer also rewrote the pre-commit hook the kit owns; the rule is general with one parameter, so it is a key here, default off. The loser: a commit_msg_check=<command> call point, which leaves every repository to write the same byte check
- 2026-12-26 · ~S-commit-016 · decision: none -- review r1 (sonnet M1, opus security lens M1 L1-L5): an ASCII -m next to an abbreviated long option (--mess=), --trailer or -s committed non-ASCII text, so long options are an allow-list; a -F file was read again after the gate; a refused -F - message stayed in TMPDIR (the trap was set after the check); --floor-because and --lens-because went out unchecked; refusals now print through the C1 and bidi filter. The loser: a deny list of prefixes, which the next git option would outgrow
- 2026-12-26 · ~S-commit-016 · decision: none -- 0.17.0 refused every --trailer, and a consuming repository lands every worktree through commit.sh --trailer "Worktree: <name>", so no land could pass with commit_msg_ascii=on; a full --trailer value is now read as message text. The loser: allow every --trailer unread, which reopens the review r1 M1 route (an ASCII -m next to a non-ASCII trailer)
- 2026-12-26 · +S-commit-017 · decision: none -- operator (2026-12-26): batch evidence (S-evidence-046..049); a member's commit names the tree its layers ran on, so an intermediate commit is never read as evidenced on its own
- 2026-12-26 · ~S-commit-017 · decision: none -- review r1 (opus security lens H1 disproved by the land path, now tested; L3): dropping C0 controls let C1 and bidi characters reach the trailer; only the shape ant evidence writes is accepted, anything else refuses (the loser: stripping more character classes, one round at a time)
- 2026-12-27 · ~S-commit-011 ~S-commit-017 +S-commit-018 · decision: none -- tier 4 review of the 0.18.0 pin bump (opus security lens M F1, sonnet L): a member's batch line alone covered the gate, so commit.sh --change <member> committed a tree no layer ran on, naming a top tree that did not exist, and "member k of n" was not tied to the names listed. The cover now needs the top's PASS report on that tree naming the member, and the land marker where a repo names one (batch_land_env=, committed like gate=); otherwise the gate runs. The losers: refusing such a commit outright (a member landed alone on a green gate is a fair commit, and a refusal would need its own bypass), and never covering a member (every member land runs the full gate, undoing the batch saving the operator asked for on 2026-12-26)
- 2026-12-27 · ~S-commit-018 · decision: none -- review r1 (opus security lens M1, sonnet L1): a promoted member's report with its batch line edited to the top's, or removed, took the plain cover on a tree no layer ran on; its verdict "PASS (batch <top>: ...)" now has to match a member line of that top (the loser: refusing such a report outright, which S-commit-017 does only for a line not in ant evidence's shape, and running the gate is the same safe outcome); a hand-written report is named as the known limit it already was
- 2026-12-27 · +S-commit-019 · decision: none -- operator (2026-12-26): a consuming repository asked for English Conventional Commits in prose only, its commit-msg hook wired by a second installer that also rewrote the kit's pre-commit hook (S-commit-016 took the ASCII half); the type list is the Conventional Commits one, so it is a switch with a generic default, and the project part (its merge subject) is an ERE key. The losers: a single commit_msg_subject=<ERE> key, which leaves every repository to write the same type list, and a commit_msg_check=<command> call point, rejected for S-commit-016 for the same reason
- 2026-12-27 · ~S-commit-019 · decision: none -- a consuming repository's history writes multi-scope subjects ("fix(a, b): ..."), which Conventional Commits parsers read as one scope; a scope now takes blanks, still no parentheses. The loser: keep the blank-free scope, which refused subjects the repository writes on purpose
- 2026-12-28 · ~S-commit-011 ~S-commit-018 · decision: none -- pin181 review LOWs (L2, L3): the batch_land_env= marker was checked only as non-empty, so any caller could set it; it must now equal the owner line of the main-busy claim the land wrapper holds (the losers: checking the marker's pid is our parent, which is the wrapper's own shape and not the kit's, and a new claim-name key, one more key S-commit-011 would have to guard for one repository); and the refusal of an uncommitted key printed .ant/config values raw, now cleaned as the reminders are
- 2026-12-28 · ~S-commit-011 ~S-commit-018 · decision: none -- pin181low review r1 (opus security lens M1, M2, L1, L3; sonnet LOW-1): an uncommitted logs_dir= moved the claim the marker was read from, and any claim holder's owner line passed, a hand-taken or stale one included; logs_dir= is now read from HEAD's .ant/config for this check (the loser: adding it to the guarded keys, which would refuse every commit with an unrelated logs_dir edit unless --gate), the owner line must be the wrapper's "wt-land-batch pid <pid> " with <pid> a running ancestor of commit.sh (a config-free kit convention that docubank's wt.sh land --batch already writes; the loser: a new owner-shape key, one more key S-commit-011 would guard), and a linked main-busy.d is refused like a linked owner
- 2027-01-01 · +S-commit-020 · decision: none -- docubank backlog P2 (plan antmode), seen at the 0.18.0 release: push-scope in a checkout other than the one that committed (another worktree, or the main clone after a fast-forward) reported every commit "not cleared by the last green gate", because last-gate is one file per checkout; and on a branch with no upstream it needed the base by hand. The reader now looks in every worktree of the clone; the loser: commit.sh also writing a record into the shared git directory, which would change the vendored kit script every consuming repository re-vendors, for the same result
- 2027-01-01 · ~S-commit-020 · decision: none -- review r1 (sonnet L1, opus security lens L1 L2 L4) and the outcome walk on the kit clone, which has no origin/HEAD: the default base falls to origin/main, then origin/master; full refs (a tag origin/main shortened the name); another checkout's commit line must be a commit id; git older than 2.36 says it reads no other checkout
