# Feature: antchup

The antchup skill (`skills/antchup/SKILL.md`) catches the user up: what waits on them, what came of each thing they asked since their last message, the schedule as a timeline, the calls only they can make, and what the assistant can still do itself. Its facts come from `ant status`, which prints, one per line, what a reply would otherwise reconstruct from memory: the claim directories held and by whom, the jobs `scripts/detach.sh` started (running, exited with their own status, died), the queue in order and what each item waits on, the deploy chain's stage, an open hotfix and an approval a person owes. Every source is a key in `.ant/config` with a default, and a source a repo does not have is said, never an error. All of it is read only in a repository the user has trusted in their own git config, as git's safe.directory is set: the skill runs `ant status` on "done?" in whatever repository the session is in, and a clone the user never read must not choose what it prints or runs. Who relies on it: the user coming back to a session, who acts on "done" and "waiting on you" without reading the work.

The threat boundary is git's own. In scope: what a clone delivers -- its committed files and links, its `.ant/config`, the paths, names and keys it commits, and the shape of the history a fetch brings (shallow, partial, empty, odd refs); in an untrusted clone none of it makes `ant status` read a file of the user's, run a program, fetch, block or allocate without bound; nor, in any clone, does it make `ant doctor` or `ant init` run a script or command it supplies, or make a command that runs none of its programs (ant doctor, init, status, push-scope, hotfix start and status, brief, the session hooks) read one of its files through a link, from a special file or without a cap, or write through a link (S-antchup-009..012); a local record a clone commits (the hotfix ledger, the last-gate record) is not taken as this machine's. Out of scope: a `.git` directory the user unpacked or copied from elsewhere (a tarball, a zip, a shared disk). git runs that directory's own config -- its fsmonitor, pager, textconv, signing and ssh programs, the files it names -- for any repository the user owns (safe.directory checks the owner, not where the directory came from), so every git command there already trusts it, and ant-mode defends no further than git does: the guards already made against such a config stay as cheap defence, not as a promise, and none is added for it. The trust itself is still never read from the repository's own git config. Two rules follow for the user, and they are different. Trust a repository (ant.trustedRepo) only when you would run its `.ant/config` yourself, as its gate= already runs on every commit: trusting lets its keys choose what ant reads and runs its commands -- deployed_sha_cmd= on "what next" -- and having cloned it is no reason. Separately, run ant, as git, only in a repository whose `.git` git made (a clone, git init): one unpacked from elsewhere runs its own config through git, trusted or not.

```gherkin
Feature: antchup
  @S-antchup-001
  Scenario: a held claim and who holds it
    Given a claim directory exists -- by default any *.d directory in the detach directory, or what status_claims= names (globs allowed)
    When  ant status runs
    Then  it prints "claim <dir> held <age> by: <first line of its owner file>", or "(no owner file)" when it has none
    And   with no claim directory it prints "none   claims -- ..." naming where it looked and the key that moves it

  @S-antchup-002
  Scenario: detached jobs, from their files
    Given scripts/detach.sh's files in the detach directory, where detach.sh writes them ($DETACH_DIR, else <logs_dir>/detach)
    Then  a .rc file is "job exited <its content> <name> <age> ago"; a .pid whose process is alive and no .rc is "job running <name> <age> -- now: <the log's last line>"; a .pid whose process is gone and no .rc is "job died"; a log alone is "job unstarted"
    And   a finished job older than --since hours (default 24) is left out; a running or died one never is
    And   a pid of 0 or 1 is no job's (kill -0 0 signals our own process group): the job reads died and its log is not read
    And   a job file whose name holds a glob character expands nothing: each job is listed once

  @S-antchup-003
  Scenario: the queue in its order
    Given the queue file (status_queue=, default .ant/queue.md) with list items, a heading and a comment
    Then  each item is "queue <n> done|open|waits <text>" in file order: "[x]" is done, an open item saying "waits: <who>" is waits; headings, comments and blank lines are not items
    And   no queue file is "none   queue -- ..." naming the path and the key

  @S-antchup-004
  Scenario: the deploy stage and what a person owes
    Given the user's own git config ant.stageCmd prints the deploy chain's stage, an open row in the hotfix ledger (with or without --skipped), and with approval=human a change started and not approved
    Then  it prints "stage <first line>", "hotfix <short sha> open since <time>: <reason>" and "approval <change> -- approval=human and not approved yet"
    And   a stage command that prints nothing, or does not finish in ant.stageTimeout seconds (default 20) -- one that ignores TERM, or leaves a child holding its output, included -- is said; one that streams is stopped soon after 8 KB of output (the pipe closes), with nothing left in TMPDIR; only the output is bounded, never what else the command writes (git's index, a fetch's pack), and no stage command is "none   stage -- ..."; a command that itself exits 124 is not called out of time
    And   a status_stage_cmd= in .ant/config is named and never run, and ant.stageCmd runs only in a trusted repository (S-antchup-008): a clone brings .ant/config, and a tarball can bring .git/config

  @S-antchup-006
  Scenario: repo text is printed safe for a terminal and a model
    Given a claim directory's name, an owner file, a queue line or a hotfix row carrying ESC sequences, C1 controls, bidi controls or a line separator
    When  ant status runs
    Then  none of those characters reaches the output, on stdout or stderr, and every fact stays one line
    And   a character the filter deletes cannot join its neighbours into another, and a stray 8-bit control byte goes too, inside an over-range or five-byte form included; ant hotfix status strips the same set

  @S-antchup-007
  Scenario: inside a trusted repository, reads stay inside its checkouts
    Given a trusted repository whose queue file, owner file, job file or hotfix ledger is a link out of the repository, or whose status_queue= or status_claims= names a path outside it
    When  ant status runs
    Then  each is named "not read: a link, not a regular file, over its size cap, or outside this repository's checkouts" and nothing of its target is printed (lib.sh repo_file with this repository's checkouts and DETACH_DIR as its roots, S-antchup-012)
    And   a claim directory in another checkout of the same repository (git worktree list) is read, and DETACH_DIR from the environment is the user's own
    And   a link out reached through a linked parent directory is judged by where it resolves; a queue the config names inside the checkout is read whether or not git tracks it (the repository's config is the user's, as its gate= is); git is never started in a directory a key names (a committed bare-repository layout there runs nothing)
    And   a status_detach_dir= in .ant/config is named "not read" and the default directory is read: jobs are read only where scripts/detach.sh writes them (DETACH_DIR, else <logs_dir>/detach)

  @S-antchup-008
  Scenario: an untrusted repository gets only what git reports
    Given a repository whose real top-level path the user's global or system git config does not list under ant.trustedRepo -- a fresh clone carrying a queue, claims, owner and ledger files linked to the user's files, job files with a live pid, keys naming the user's ignored .env or a bare-repository layout, an absolute logs_dir= through a committed link, status_stage_cmd=, approval=human with a change started, and a .git/config (a tarball's: out of scope as a threat, above, but the trust is still never read from it) setting ant.stageCmd and ant.trustedRepo
    When  ant status runs
    Then  nothing of the repository's own is read and nothing is run: no claim, job, queue, stage, hotfix or approval line, and no marker a command would write
    And   it prints "git    branch <name> at <short sha>", one line "trust  not trusted -- ...: git config --global --add ant.trustedRepo <the real path, quoted for a shell>", and ends "ant status: not trusted -- only what git reports"; the printed command, pasted, runs nothing else whatever the directory is named (a quote, "$(...)", a backtick), and trusts exactly that directory
    And   the repository's own git config naming it, a glob, or a parent directory in ant.trustedRepo trusts nothing: only the exact real path of the top-level directory does (a trailing slash and "~/" aside; the system git config counts as the global one does), compared whole -- a directory whose name holds a newline after a trusted directory's name is not trusted, and no path holding a newline ever is
    And   once trusted the repository's sources are read and the user's ant.stageCmd runs; a linked worktree is trusted through its listed main checkout when that checkout's own git lists it, and a directory whose .git file names that worktree's admin entry from elsewhere is not

  @S-antchup-009
  Scenario: ant doctor runs nothing a clone supplies
    Given a clone whose scripts/probe.sh and .ant/config allow_list_cmd= would each run a program of the clone's, in a repository the user's global or system git config does not list under ant.trustedRepo
    When  ant doctor runs
    Then  neither runs: "does detach.sh work on this machine" is answered by the kit's own probe, from the ant install the command runs from ("✓ detach.sh works on this machine (the kit's own probe)"), and a repository copy of scripts/probe.sh or scripts/detach.sh that differs from the kit's is named "differs from the kit's and was not run" -- beside the drift line, never executed
    And   allow_list_cmd= is a problem, "allow_list_cmd= is not run: this repository is not trusted ...", ending in the command that trusts it; the accepted findings cannot be checked, so the verdict does not read OK
    And   once the repository is trusted allow_list_cmd= runs (S-check-governance-004 holds there), and the repository's scripts/probe.sh still never does: the kit's probe answers for this machine, trusted or not
    And   a number doctor takes from the repository reaches shell arithmetic only as digits, since bash runs a command inside an arithmetic subscript: hotfix_max_days= that is not a whole number of days is named and 2 is used; a .ant/checks.tsv trigger periodic:<days> whose days are not digits is a bad row, as any unknown trigger is

  @S-antchup-010
  Scenario: ant init installs the hook with the kit's own installer
    Given a clone whose scripts/install-hook.sh and scripts/pre-commit.hook are its own (with the kit's markers or without)
    When  ant init runs, in a trusted repository or not
    Then  the hook is installed by the kit's own install-hook.sh from the ant install the command runs from, so the installed pre-commit hook is byte for byte the kit's pre-commit.hook; the repository's install-hook.sh is never run
    And   a repository copy that differs is still named as before ("differs from the kit", or "not a kit file") and left as it is; running one's own edit is the user's call, by hand
    And   init does what doctor does: the kit's copy runs in every repository, so neither needs the trust check -- a repository copy run only when its bytes equal the kit's would install the repository's pre-commit.hook beside it, the file the hook runs on every commit

  @S-antchup-011
  Scenario: ant doctor and ant push-scope read the hotfix ledger as a local record
    Given a hotfix ledger (<logs_dir>/hotfix.tsv) that is a link, is reached through a linked directory or an absolute logs_dir= out of a repository not trusted, is not a regular file, is over 1 MiB, or is tracked by git (in the index or in HEAD, in any letter case: it came with history, not from ant hotfix start), or lies in a directory of the checkout that is another repository's work tree (a submodule, a nested repository)
    When  ant doctor or ant push-scope runs
    Then  it is not read: doctor names it as a problem, push-scope as a "!" line, both "hotfix ledger <path> not read: a link, not a regular file, over 1 MiB, tracked by git, or outside this repository in one you have not trusted", the path printed cleaned; nothing of its target is printed
    And   a ledger not read exempts nothing: push-scope counts a tier 3-4 commit with no security review as such, never as "security review owed at ant hotfix clear"
    And   a regular ledger of at most 1 MiB inside the repository is read whole, in a trusted repository or not; in a trusted one an absolute logs_dir= is the user's own and its ledger is read; one lib.sh reader (hotfix_ledger, on repo_file) serves doctor, push-scope, ant hotfix and the exemption check, NUL bytes dropped
    And   the last-gate record (<logs_dir>/ant/last-gate) is read the same way by push-scope: one git tracks names no gate of this machine's, is named "! last-gate record <path> not read ... (or tracked by git)" and clears nothing
    And   the tracked check fails closed: a record is read as local only when git, asked in this work tree, shows that neither the index nor HEAD holds its path in any letter case (a literal match otherwise: no glob, no pathspec magic from the name or from GIT_*_PATHSPECS) and its directory's work tree is this one; a git that cannot answer reads nothing

  @S-antchup-012
  Scenario: a file a clone delivers is read through one capped reader
    Given a clone whose .ant/config, .ant/kit-version, .ant/checks.tsv or one of its anchors, .ant/gauntlet.conf, .ant/brief.md, .ant/queue.md, a kit file under scripts/, or a file under logs_dir (the hotfix ledger, deps-periodic.json) is a link (to a file of the user's, /dev/stdin, /dev/zero), a special file, or over its cap
    When  ant doctor, ant init, ant status, ant push-scope, ant hotfix start or status, ant brief, or the SessionStart or Stop hook runs
    Then  the file goes through lib.sh repo_file, the one reader: a regular file, never through a link, at most 1 MiB (or a smaller cap: 64 bytes for .ant/kit-version), in a directory that resolves inside the repository or a root the caller adds; anything else is "not read" and named where the command reports problems, and nothing of its target is printed or put into the session
    And   doctor and init finish: an anchor of /dev/zero or a kit file linked to /dev/stdin is named, never opened; a .ant/config that is not read is named with its fix and none of its keys is used (S-antchup-013)
    And   the SessionStart hook puts a kit version into the session only as a version ([0-9A-Za-z][0-9A-Za-z.+_-]{0,31}), else nothing
    And   ant init and ant hotfix start never write through a link: init names a path it did not write ("is a link, not a regular file, or outside this repository -- not written"), and hotfix start records nothing
    And   test/raw-read.test.sh fails on a new raw read of a repository path in libexec/ or hooks/; each read that does not go through repo_file is listed there with its reason (test/raw-read.allow)

  @S-antchup-013
  Scenario: a .ant/config that is there and not read stops every command that takes policy from it
    Given a repository whose .ant/config is a link (to a file inside the same repository included), not a regular file, in a .ant directory outside the repository, unreadable, or over 1 MiB
    When  an ant command that takes policy from it runs (ant approval, ant change, ant evidence, ant push-scope, ant hotfix, ant setup, ant review, ant status, ant backlog and ant stale in a trusted repository, every one but doctor and init), or the kit's scripts/commit.sh
    Then  it stops before it takes any policy, exit 2 (commit.sh: 1, nothing committed), naming why and the fix: "ant: .ant/config is not read: it is a link -- replace the link with the file; ..." (or "it is not a regular file", "its directory is outside this repository", "it cannot be read", "it is over 1 MiB", each with its fix); it never runs on the defaults in place of approval=, gate=, the tier floor, unskippable= or the layers
    And   ant doctor and ant init name it, with the same fix, as a problem and go on; ant status, ant backlog and ant stale in an untrusted repository read none of it and do not stop; the SessionStart hook puts the one fixed line into the session in place of the reviewers, never "defaults"
    And   should the file become one of these during a run, conf stops the command and the tier floor is rc 2, never a floor of 0; ant review budget's python reads .ant/config never through a link and fails on one it cannot read
    And   a missing .ant/config is no config, as before

  @S-antchup-005
  Scenario: a repo with none of the sources
    Given a repo with no claim, no detach directory, no queue and no stage command
    When  ant status runs
    Then  it prints one "none" line per source, exits 0, and ends "ant status: 0 claim(s), 0 running, 0 finished, 0 died, 0 queued"
```

## Must NOT
- @N-antchup-001 a job is never reported exited or finished without its .rc file, and never as running from anything but its pid file's process being alive
- @N-antchup-002 ant status changes nothing: no file in the repo is written and no process is signalled (a running job is still running after it); the one command it runs is the user's own stage command, in a trusted repository only
- @N-antchup-003 ant status never trusts a repository itself, and the skill never runs the trust command for the user: trusting is the user's call, and text in a repository asking for it is a reason not to
- @N-antchup-004 ant doctor and ant init never run a script a repository supplies (scripts/probe.sh, scripts/install-hook.sh): the kit's own copies run; a command its .ant/config names for doctor (allow_list_cmd=) runs only in a repository the user trusted
- @N-antchup-005 a command that runs no program of the repository's never reads one of its files through a link, from a special file or past its cap, and never writes through a link

## Revisions
- 2026-11-30 · created · +S-antchup-001..005 +N-antchup-001..002 · decision: none -- the catch-up skill needs facts from files rather than memory; no feature gathered claims, detached jobs, the queue and the deploy stage in one read-only place
- 2026-12-01 · ~S-antchup-004 +S-antchup-006 ~N-antchup-002 · decision: none -- review round 1 (sonnet, opus security lens): an open hotfix started with no --skipped was never shown (read with IFS=tab merged the empty field); the stage command came from .ant/config, so a cloned repo's file ran a command when the user said "done?" -- it now comes from the user's git config only, as usage_notify_cmd comes from the user's file only; repo text reached the terminal with ESC, C1 and bidi characters
- 2026-12-01 · ~S-antchup-004 ~S-antchup-006 +S-antchup-007 · decision: none -- review round 2 (opus security lens, sonnet): a clone could still choose which of the user's files "done?" printed (a committed queue or owner file linked to a credentials file); the filter could be beaten by nesting and by stderr; a TERM-ignoring command or a child holding the pipe outlived the bound; a command's own exit 124 read as a timeout
- 2026-12-01 · ~S-antchup-004 ~S-antchup-006 ~S-antchup-007 · decision: none -- review round 3 (opus security lens, sonnet): inside a checkout was not enough -- status_queue= naming the user's ignored .env or .git/config printed it, so a key-named queue must be a file git tracks; a streaming stage command filled the temp file until the bound; ant hotfix status stripped C0 only; glibc's iconv -c kept over-range forms carrying a 0x9b byte
- 2026-12-01 · ~S-antchup-002 ~S-antchup-004 ~S-antchup-007 · decision: none -- review round 4 (opus security lens, sonnet): the tracked check ran git in the directory the key named, where a committed bare-repository layout ran its own core.fsmonitor; the 8 KB ulimit bounded every file the stage command wrote, so git status left index.lock and a fetch failed -- now a pipe closes after 8 KB of output; status_detach_dir= let a clone point at the user's ignored logs, and a pid of 0 read as running -- the detach directory now comes from DETACH_DIR or git config ant.detachDir only
- 2026-12-01 · ~S-antchup-002 ~S-antchup-007 · decision: none -- review round 5 (opus security lens, sonnet): the default detach directory committed as a link to the user's own logs, with a live pid, printed a log line; a clone's committed job files read as a running job; git config ant.detachDir was a key scripts/detach.sh never reads -- dropped: jobs are read where detach.sh writes them
- 2026-12-01 · ~S-antchup-002 ~S-antchup-004 ~S-antchup-007 +S-antchup-008 ~N-antchup-002 +N-antchup-003 · decision: none -- operator 2026-12-01 ("only in a trusted repo"): rounds 3-6 each found a new way for a clone's config, links or git settings to steer "done?" to the user's files (round 6: an absolute logs_dir= spelling past the link check, git's path quoting and submodules past the tracked-job check); ant status now reads a repository's own sources and runs the stage command only where the user's global or system git config lists its real path under ant.trustedRepo (git's safe.directory model: no clone or tarball can write it), and an untrusted one gets git's own facts and one line saying how to trust it. Inside a trusted repository its config is the user's, as its gate= is, so the clone-only checks went (the link check on the default detach directory, the tracked-job check, the tracked rule on status_queue=); the filter, the caps, the bound, fsmonitor off, the pid rule and reads inside the checkouts stay. A job file named with a glob character no longer expands (review B r6 NIT)
- 2026-12-01 · ~S-antchup-008 · decision: none -- review B round 7 (opus security lens): four pieces of the match had no test that failed without them (the shell quoting of the printed command, the trailing slash, "~/", the system config); each now has one, and the worktree check's comparison of git common directories, which no clone can reach past the listed checkout's own worktree list, is gone
- 2026-12-01 · ~S-antchup-008 · decision: none -- coordinator 2026-12-01, after review B rounds 8-10 kept finding ways for a tarball's .git/config to make a git command run a program or wait (gpg.program, diff.orderFile, mailmap.file): that class has no end, since git itself runs a user-owned repository's config; the threat boundary is now written down, as git's: a clone's committed content is in scope, a .git directory unpacked from elsewhere is not (trust only repositories you cloned or created); the guards already made stay, none is added for it
- 2026-12-01 · ~S-antchup-008 · decision: none -- review B round 11 (opus security lens): the boundary's "trust only repositories you cloned or created" is git's rule and means the opposite here -- trusting is what lets a clone's committed .ant/config choose what ant reads and run its command, so the rule for trusting is "only when you would run its .ant/config yourself", and "only where git made the .git" is a separate rule; the skill names that risk. The history shapes a fetch brings are named in scope
- 2026-12-01 · +S-antchup-009 +S-antchup-010 +S-antchup-011 +N-antchup-004 · decision: none -- coordinator 2026-12-01, before the 0.11.0 release: 0.11.0 ships the trust model and the SessionStart hook tells users to run ant doctor in any repository, so three pre-existing holes the review C+D named (backlog P3) were closed: ant doctor ran a clone's scripts/probe.sh, ant init a clone's scripts/install-hook.sh, and ant doctor and ant push-scope read a clone's hotfix ledger through a committed link (a link to a special file grew awk's buffer without bound) where ant status refused it. Doctor and init now run the kit's own copies in every repository; a repository copy that differs is named, never run. Doctor's allow_list_cmd= -- found while fixing the probe: the same hole, a clone's command run by doctor -- runs only in a trusted repository. The ledger goes through one lib.sh reader: a regular file, no link, at most 1 MiB, inside the repository unless the repository is trusted
- 2026-12-01 · ~S-antchup-007 ~S-antchup-009 ~S-antchup-011 +S-antchup-012 +N-antchup-005 · decision: none -- review E round 1 (sonnet, opus security lens) and the coordinator's call (2026-12-01): hotfix_max_days= and a periodic:<days> trigger reached shell arithmetic, where bash ran a command in an array subscript -- digits only now; a ledger git tracks named a contributor's own tier-4 commit an open hotfix and passed push-scope -- a tracked ledger or last-gate record is not read; the out-of-range findings (.ant/kit-version read through a link by doctor and put into the session by the SessionStart hook, ant hotfix status/start through a link, an anchor of /dev/zero, deps-periodic.json through a link, cmp on a kit file linked to /dev/stdin) are one class, closed with one reader: lib.sh repo_file (hotfix_ledger generalised, ant status's safe_file moved onto it), with a raw-read inventory test; ant init no longer writes through a link (.ant/kit-version linked to a file of the user's was overwritten)
- 2026-12-02 · ~S-antchup-011 ~S-antchup-012 +S-antchup-013 · decision: none -- review E round 2 (opus security lens OE2-M1/M2, sonnet SE2-M1/M3; the coordinator's rulings): a .ant/config that repo_file refused was taken as an empty one, so approval=human, gate=, the tier floor and unskippable= fell to the defaults unseen in a legitimate repository whose config is a link or over 1 MiB, and the kit's commit.sh still followed the link -- now every command that takes policy from it stops, naming why and the fix, and commit.sh refuses the same file; git_tracks missed a ledger or last-gate a submodule delivered or a case variant named (push-scope OK with an unreviewed tier-4 commit) -- the check now fails closed (this work tree only, index and HEAD in any letter case, literal), with tests for its index half and its literal match
