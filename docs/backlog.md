# Backlog

Not done yet. An entry is a shape seen once, not a fact: check it is still true before working on it, and delete it in the change that lands it. Ranked with `ant backlog` (`skills/ant-mode/references/backlog.md`); this file uses the generic layout, so no `backlog*` key is set.

Open items: 35 -- `P0` 0 / `P1` 0 / `P2` 11 / `P3` 24 / `P4` 0

## Evidence: the base and the tier floor

- `P2` **branch floor off when the mainline is unusable** -- the tier floor that reads a branch's WIP commits is off whenever `mainline=` is not usable or HEAD is detached, so an uncommitted `mainline=` line or a detached checkout of the branch tip passes below a floor its WIP commits set (the land recomputes the floor over the squash, later). Fix: read the floor as on a branch whenever HEAD is not on the trunk's name, or read `mainline=` from the base's config too.
- `P2` **a recorded base a rebase rewrote** -- a change started on WIP commits of its own branch keeps a recorded base that the rebase left behind: it over-counts the mainline's scenarios and feeds the branch floor (a red at a floor the land will not carry). Fix: take the floor's file list from the merge-base when the recorded base is not an ancestor of HEAD.
- `P2` **a base that never moves after a pull merge** -- a change started right after a pull merge on a branch with local commits has a recorded base that is never an ancestor of the merge-base, so it never moves, and the report gives no reason. Fix: name that hold in the EVIDENCE base line.
- `P2` **a foxtrot merge on the mainline** -- a pull merge pushed to the mainline puts an earlier merge-base off its first-parent line: the base holds, another change's scenario counts as this one's, and a shared feature's Revisions line can satisfy the land's "new Revisions line" check.
- `P2` **replace refs and grafts move the base** -- a replace ref or a `.git/info/grafts` line can move the base past the change's own commits (neither arrives by clone or a default fetch). Fix: run the base walk with replace refs and grafts off.
- `P2` **a landed part with no ancestry** -- a branch reset or fast-forwarded to a mainline that merged it, then more commits, moves the base past the change's landed commits; a part landed by content (squash, rebase-merge, a PR merge followed by a rebase) leaves no ancestry, so its scenarios drop out after the catch-up. Named in the docs; telling it apart needs the reflog.
- `P3` **a merged colleague branch holds the base** -- a colleague's branch merged into the feature branch and later into the mainline holds the base (fail-closed) with the reason "the mainline took this branch's commits"; the reason could name the merged branch.
- `P3` **a fast-forward back-merge, worded twice** -- the rebase scenario's "with or without a fast-forward" holds for a fast-forward back-merge only when the develop branch had moved past the mainline when the change started, and the same sentence names that case as open. Fix the wording.
- `P3` **a symbolic mainline to a non-branch** -- a `main` that is a symbolic ref to something other than a branch holds the base with no fallback to `master`; the report says why.
- `P3` **the base walk's cost** -- the walk reads every commit since the base (seconds and hundreds of MB at 200k commits); walking `HEAD ^<merge-base>` would cost only the branch's own commits. HEAD is also read twice, so a checkout between the reads gives an empty walk.
- `P3` **a stacked change keeps its recorded base** -- a change started on a branch the mainline later merged keeps its recorded base after that branch lands, so the mainline's commits since then count as its own (a false red, fail-closed by choice).

## Evidence: the gate environment and the report

- `P2` **env pass-through still passes some git and bash variables** -- `ANT_GATE_ENV_PASS` refuses loader, shell-option and git-relocating names but still passes names that change what git shows or bash runs (`GIT_EXTERNAL_DIFF`, `GIT_ATTR_SOURCE`, `GIT_REPLACE_REF_BASE`, `GIT_SHALLOW_FILE`, `GIT_CEILING_DIRECTORIES`, `GLOBIGNORE`, `CDPATH`, `EXECIGNORE`, `POSIXLY_CORRECT`, `BASH_COMPAT`, `GCONV_PATH`); they are named in the report and the trailer, on the caller's word. Fix: refuse them.
- `P2` **gate_env= is unchecked and unreported** -- `gate_env=` is read from the working `.ant/config` only, skips the pass-through refusal list and is never named in the report.
- `P2` **an unverified-fixes line with a reason** -- `ant evidence` accepts only a bare `unverified fixes: none`; `none -- <why>` becomes an Evidence-unverified trailer. Accept a reason after the dash.
- `P3` **refusals without a mutant** -- most of the pass-through refusals have no mutant pair of their own.
- `P3` **a base config that does not compile** -- when the base's `.ant/config` holds a floor pattern that does not compile, the message names the working file.
- `P3` **the bash floor** -- the README and `bin/ant` say bash 3.2+, but `lib.sh` reads the commit floor's file list with `mapfile -d ''` (bash 4.4+). Replace it with a read loop, or state the real floor.
- `P3` **hand-built EVIDENCE headers in a test** -- `commit.test.sh` writes the EVIDENCE header by hand instead of taking it from `ant evidence`, so the two can drift.
- `P3` **stale mutant anchors** -- some anchors in `test/mutants/*.list` no longer match their files; `mutants.sh` skips them.

## Nightly

- `P2` **a placeholder address qualifies the fix agent** -- `EMAIL_TO=changeme`, or a local mailbox, qualifies the fix agent when a local mail transfer agent returns 0. Fix: qualify only an address with `@` and a dotted domain.
- `P3` **a planted verdict silences a re-run** -- the "nothing sent on a skipped re-run of a red date" rule trusts tonight's VERDICT on disk, so an agent's planted future VERDICT silences later nights (the same class as a planted lock pid).
- `P3` **a linked file is read unbounded** -- the notification files are hashed through a link with no size bound and no timeout, so a link to a huge file, or to a mount that never answers, stalls the runner; and a linked `~/.curlrc` (which curl ignores under `-q`) still raises the notify-file red when its target changes. Read with a bound and a timeout.
- `P3` **mail and a leading dash** -- `mail` is called without `--`, so an `EMAIL_TO` starting with `-` is read as an option.
- `P3` **no overall bound on the runner** -- a read that blocks (outside the guarded ones) still holds the night's lock with no overall time limit.
- `P3` **check, then open** -- a notification file swapped for a FIFO between the regular-file test and the read (a leftover child looping) still blocks the read. A non-blocking open or a timeout around it would close it.

## Backlog counter and catch-up

- `P2` **repo commands run by a read command** -- `deployed_sha_cmd=` from a repo's `.ant/config` runs on `ant stale`, `ant backlog check` and `ant post-deploy`, and the backlog method runs the first two on "what next": in a cloned repo that is a command the user never saw. Consider a per-user approval of the exact value (repo root and a hash of the command, in a user-owned file), as the stage command of `ant status` now comes from the user's git config only.
- `P3` **the kit's python imports through the repo's scripts/** -- the vendored counter finds its sibling and the standard library through `scripts/`, so a package directory, an extension module or a file named like a standard module there runs instead of the checked source while `ant doctor` reports the kit files equal. Load the sibling by its path and drop the script directory from the import path first.
- `P3` **two premises for one citation check** -- a backlog whose only backticked hex runs are not commits passes `check` but fails the standalone `_backlog_dangling_shas.py`. Share one premise function.
- `P3` **a gate whose cost grows faster than the file** -- the top-table heading pattern and the entry bodies are quadratic on long input, the deploy-claim check starts one git process per claim line and base, and no git call has a time limit. Anchor the pattern, index the lines, reduce the bases with `git merge-base --independent`, bound the calls.
- `P3` **a crash instead of a verdict** -- a number of thousands of digits in a summary or table, or a host without git, ends the counter with a traceback and no verdict line (it fails closed). Bound the numbers the patterns read, and say "git not found".
- `P3` **heading and band edge cases** -- headings of levels 5-6 and `#` lines inside code fences start sections, and the default band row pattern takes any `| A | text | 7 |` row inside a bands section; both can make a table read differently from what its writer meant.
- `P3` **job states at the edges** -- a job's pid owned by another user reads as died (kill -0 is refused), a recycled pid reads as running, and a job in the instant between its log and its pid file reads as unstarted. A claim's age is its directory's modification time, not when it was taken.
- `P3` **queue words** -- an open item saying "waits: none" reads as waiting on someone called none, and a bare `- [x]` reads as an open item named "[x]".
- `P3` **emoji sequences in the renderers** -- a zero-width joiner sequence or a variation selector is counted per code point, so a row with a family emoji comes out misaligned while the renderer's own width check passes.
- `P3` **no bound without timeout(1)** -- where neither `timeout` nor `gtimeout` exists (a stock macOS), the stage command and `deployed_sha_cmd` run unbounded (both commands say so); and where they exist, a child the command starts in a session of its own outlives the bound (it no longer holds the caller).
