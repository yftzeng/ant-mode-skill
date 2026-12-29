# The ant-mode workflow in detail

SKILL.md holds the loop in seven lines; this file is what each step means, where the files live, and what refuses a step done wrong. Approving the spec is the only human step, and it is a switch (`ant approval auto|human`, default auto). `ant setup --author <model>` walks every such setting in one go -- approval, EVIDENCE mode, reviewers, round minimum, review budget -- and `ant setup --show` / `--set` do it without a terminal. Everything else is a skill step that a script checks.

## Layout (paths are settings in `.ant/config`)

```
specs/                        product knowledge: readable without ant-mode
  README.md                   index=      generated: feature -> scenarios -> tests, decisions
  features/<feature>.md       features=   one per capability, long-lived, Gherkin
  decisions/D-NNNN-<slug>.md  decisions=  flat, global ids, never rewritten
  evidence/<date>-<change>.md evidence_dir=  only with evidence=commit
.ant/                         tool settings: config, gauntlet.conf, kit-version
.ant/work/<change>/           ignored, transient: base, approval, skip, notes, EVIDENCE.md
```

Decision records sit beside the features, not inside them. Features are renamed, split and merged; decisions are history and often span several features. A decision names its features in a `| Features | a, b |` header row, and the index shows the decisions of each feature. A repo with its own layout maps it: `features=docs/specs`, `decisions=docs/decisions`. A file in a features directory without a ```gherkin block is a prose spec and is left alone.

A repository that pins its ant (`ant_mode_version=`, `ant_mode_tree=` in `.ant/config`) calls `scripts/ant <cmd>`, the kit's launcher, instead of the plugin's `bin/ant`: it runs only the pinned ant-mode, exits 127 when none is found and 126 when none matches, and hashes only the payload ant loads, so a docs-only ant-mode commit re-pins nobody (specs/features/pin.md in ant-mode). A hand-written launcher is replaced by the vendored one, and the pin moves once. To move the pin: `ant pin keep-old <dir>` (the mainline runs with `ANT_MODE_HOME=<dir>` until the pin lands), move the default tree (`~/ant-mode-skill`) to the new release, `ant pin set <it>` (refused while the default search would not find it), commit, land, `rm -r <dir>`.

## A feature spec

````markdown
# Feature: rate limit

```gherkin
Feature: Rate limit per API key
  @S-rate-limit-001
  Scenario: a burst over the limit is refused
    Given a key with a limit of 10 requests per minute
    When  it sends 11 requests within one minute
    Then  the 11th gets 429 with Retry-After: 60
```

## Must NOT
- @N-rate-limit-001 a refused request still counts against the quota

## Revisions
- 2026-10-18 · +S-rate-limit-001 · D-0001
````

- **Ids.** `@S-<feature>-NNN` for a scenario and `@N-<feature>-NNN` for a Must NOT item. The feature part is the file's name. Ids come from `ant spec next-id <feature>`, which reads the file's history. A removed id is never reused.
- **Tests name the ids they cover in a comment line**: `# @S-rate-limit-001` or `// @S-rate-limit-001`. One scenario may have many tests, and one test may cover several scenarios. A tag inside a string is a fixture, not a reference.
- **Revisions is append-only**, one line per change.
  - It names the ids the change added (`+`), changed (`~`) and removed (`-`).
  - It names its decision: `D-<n>`, or `decision: none -- <reason>`.

## One requirement or one bug

0. **Trace every system it touches** before the plan (adapted from pstack's `architect`): the callers and what they assume, the data and its migrations, wire formats and the other languages or services reading the same bytes, jobs and workers, feature flags, the UI that shows it. The plan's steps name them; one the plan does not name is how a change breaks something nobody tested.
1. **`ant change new <name> [--base <rev>] --outcome "<text>" [--not "<text>"]`** records the base commit and the outcome (next section). The base is HEAD, or `--base <rev>`: a commit HEAD descends from, recorded as its full sha (anything else is refused, nothing written). Commits made before the change record count as already in the base, so when HEAD is ahead of the mainline `new` says how many and prints the `--base <merge-base>` command to run if they are this change's (a change stacked on another change's branch keeps HEAD); `ant change outcome <name> "<text>" [--not "<text>"]` sets or replaces it before approval.
2. **Find before creating.** Run `ant spec find <the requirement's words>` and revise what it lists.
   - A bug is a missing or wrong scenario: add or correct the scenario that reproduces it, then go RED. When its cause is not yet known, find it first (next section).
   - A new feature file is allowed only with `ant spec new-feature <slug> --because "<why none fits>"`. The same holds for `ant record new decision "<title>" --because`. Both refuse while related ones exist, and the reason is written into the new file, where review sees it.
3. **Approve.**
   - From tier 2 up approval needs the outcome (`--tier 1` waives it and records so; `ant evidence` passes its `--tier`). Changes approved before 0.13.5 are not re-checked.
   - `approval=auto`: `ant change approve <name>`, or let `ant evidence` do it. The commit says `Spec-approval: auto`, and `ant push-scope` lists it with the `git show` command for its spec diff. That is where a human reads the spec, after the fact.
   - `approval=human`: show the spec diff, then `ant change approve <name> --by "<their words>"`. An answer to your question is not approval.
   - Either way, an edit to a changed feature, the gauntlet or the outcome after approval is drift. An auto approval is re-recorded by `ant evidence`; a human one is never replaced by auto.
4. **RED, GREEN, REFACTOR.** Each scenario added or changed needs a tagged test.
5. **Decisions.** A design choice extends or supersedes an existing record. A superseded section is reversed in place, never deleted.
6. **`ant spec lint`** passes, and `ant spec index` is current.
7. **`ant evidence <name> --tier N`** writes the report. Its base is the change's: the commit `ant change new` recorded or, on a branch that is not the mainline (`mainline=` in `.ant/config` -- a branch found by its exact ref, `main` or `origin/main`, never a tag, HEAD or a revision, and only when the working `.ant/config` and HEAD's agree -- default `main`, else `master`), HEAD's merge-base with the mainline once a rebase onto it (or a merge of it) moved past the recorded one -- never when the mainline merged the branch or a part of it, nor for a change started on a branch the mainline later merged (a stacked branch keeps its recorded base until it lands); a fast-forward cannot be told from a rebase and a squash or rebase-merge leaves no ancestry, so git-flow sets `mainline=develop`, and a worktree made from `origin/main` sets `mainline=origin/main`; a symbolic ref (`origin/HEAD`, a `main` kept as an alias of `master`) is the branch it points at; `main` with `mainline=origin/main`, and a detached HEAD, are the trunk -- what other changes landed meanwhile is not this change's (scenarios, manifests, the approval state); the report says `- base: <sha> (<how>; <branch|trunk>)` and `scripts/commit.sh --change` reads it back when the change lands. Each layer runs in an allow-listed environment (PATH, HOME, USER, LOGNAME, LANG, LC_ALL, TERM, TMPDIR and `gate_env=`'s names; never MAKEFLAGS, BASH_ENV and their kin); `ANT_GATE_ENV_PASS=VAR1,VAR2` passes more for one run, on your word -- each must be set, never one of those, `LD_*`/`DYLD_*`, the shell's option variables or a git variable that points git elsewhere; the report names them and the commit carries `Evidence-env-pass`. The tier has a floor: a file not yet committed (against HEAD, both ends of a rename, untracked) -- on a branch of its own, every file changed since the base, WIP commits included, as the land commit will carry them, plus what is not committed against HEAD, under the base's `.ant/config` too -- that matches `tier4_paths=`/`tier3_paths=` by path or `tier4_content=`/`tier3_content=` by what it holds -- its working copy or HEAD's, for files matching `content_scope=` -- (EREs, read from the working `.ant/config` and HEAD's, so editing the file does not lift its floor) raises it. A lower `--tier` stops before anything runs unless `--because "<why>"` (one line) names the override; the report says `- tier floor:` and `- tier override:`, the verdict says `tier override 2<4`, and the commit carries `Evidence-tier-override`. `scripts/commit.sh --change` recomputes the floor over the files it commits and refuses an EVIDENCE below it without the override; without `--change` (plain or `--red`) a file with a floor of 3 or more needs `--floor-because "<why>"` (a `Floor-override` trailer), checked again on the tree actually committed, and a `--red` commit carries only what `red_paths=` allows (else `tests=`; checked under the working and HEAD's config both, no override), feature specs, the spec index and decisions; both only where a floor is set. A `--red` commit removes no file, and each file it carries that `red_run=` names (an ERE; the working or HEAD's config) is run with `bash` in the gate's environment and must exit non-zero, else nothing is committed. The floor checked after the gate must equal the one checked before, or nothing is committed; an `Evidence-tier-override` leaves only when the file it names is in the commit. The floor is computed under the working `.ant/config` and under HEAD's, each whole, and the higher counts. `ant push-scope` names and counts every commit carrying a `Floor-override` or `Evidence-tier-override`. Any commit that changes the `security_lens_names=` line of `.ant/config` needs `--lens-because "<why>"` (a `Lens-override` trailer); `ant push-scope` lists it, and a commit whose `Evidence-security` (any such line or trailer, as every reader of the review counts it) names a lens its parent's `.ant/config` did not list, and fails on one without a non-blank `Lens-override` trailer; a merge counts only when its line matches none of its parents' (or its lens none of their lists), and a commit that changes no lens line clears it with a `Lens-override` trailer in the message's own last paragraph, by amending (`git commit --amend --trailer 'Lens-override: <why>'`, git 2.32 or later) or rebasing (`git rebase -i --rebase-merges`, reword; a plain `rebase -i` flattens a merge), then re-runs the gate. An ERE that does not compile fails. A layer in `unskippable=` (spaces, tabs or commas; `review` included) fails the run when a skip line names it at a tier that requires it, and an unknown name fails too. The report:
   - every layer;
   - the spec -> test mapping (UNMAPPED fails the run);
   - layers not run, as `<layer> n-a|unavailable|substituted <reason>` lines in `.ant/work/<name>/skip`;
   - the honest notes, from `.ant/work/<name>/notes.md`;
   - `- heavy slot:` how long it waited for the host's one heavy slot. A run that executes a layer takes the slot first (a lock in `${ANT_HEAVY_DIR:-${XDG_RUNTIME_DIR:-/tmp}/ant-heavy-<uid>}`), waits for a live holder with one line and none per poll (`--no-wait`: `BUSY`, exit 75), takes over a dead one (pid gone, or reused: another start time in `/proc`) in one line, and gives it back on every way out; the wait is no layer's time. A run started from a layer of the holder does not wait on it (`ANT_HEAVY_HELD`). The line names the slot directory: it keeps runs from overlapping by accident and is not a gate (a directory of one's own is a queue of one). `heavy_slot=off`, read from HEAD's `.ant/config` only, turns it off for a host that wants parallel runs. A run meant to land (`--hold-to-land`, off by default) keeps the slot on a pass as a land hold, so the next run's verdict is computed on a main that holds this change: the land script gives it back with `ant slot release <name>` on every way out (same change, same repository, any worktree; run it with the evidence run's `ANT_HEAVY_DIR`, or it looks in another directory), the holder's own rerun takes it over at once, and a hold no one releases ends at its deadline (`land_hold_minutes=` at HEAD, default 30). `ant slot show` says who holds it.
   - a batch of up to 4 stacked changes, one run of the layers: each member below the top, every file committed, runs `ant evidence <member> --tier N --batch-member` (all checks, no layer: `BATCH-READY`, which commits nothing); the top runs `ant evidence <top> --tier N --batch <member dir>,...` (bottom first, `.ant/work/<name>` in any worktree of the repository). The top checks each member (BATCH-READY, its tier, gauntlet, records unchanged, its tree a commit below HEAD in that order) before any layer, runs the layers once on its own tree and, on a pass only, gives each member the layer rows, a `- batch:` line naming the top's tree and a PASS. A member's own tree ran no layer: land the whole stack (`Evidence-batch` trailer). A red batch passes no member. Its run prints `! batch attribution: <layer>: <hint>` for each red layer (also under `## Batch attribution` in the top's report): `likely <change> (<path>)` when the layer's red lines, or failing that its `<path>:<line>` location lines, name a path that change changed over its stack range; `likely one of ...`; `flaky-or-unattributed` when a red line was seen red then green on one tree before (`runs.tsv`); or `unattributed`. It costs no run and is a hint, never a verdict: drop the change it names (restacking the members above it) and run the top again; with no change named, drop the member stacked last (the lowest plan rank goes on top). Nothing is bisected: each probe would be a full run, and at 4 members bisecting costs more runs than dropping from the top.
8. **`scripts/commit.sh --change <name> -F - -- <code> <tests> <features> <decisions>`** checks every link above and appends the trailers.

## The outcome: one line before approval

Misalignment is a gap between the outcome the user means and the one built. It runs two ways: **under-reach**, the literal task done and the outcome not reached (a deadline added, but the page gave up at 30 s, so the admin never saw the result), and **over-reach**, work nobody asked for. Writing the request as an outcome tells them apart:

- `Outcome:` who can do or see what, when the change is done -- the target user's view, not the code's (".ant/work/<name>/outcome", two lines, `Not:` may be `none`).
- **Depth** is everything that outcome needs to be true: do it, without asking; it is the definition of done (section 6 of the skill, moved to the start).
- **Breadth** is a different outcome: propose it with its cost, or put it in the backlog; do not do it. `Not:` names the nearest one.
- Show the outcome line to the user only when it differs from their literal words; otherwise just work to it.
- Ask only when the request reads as two or more different outcomes: list two or three, each with the sign that tells it apart from the others, and say which you would pick and why (adapted from pstack's `reframe`).
- At evidence, walk the outcome through its real entry point -- the page, the CLI, the API, the job -- and write one line in `.ant/work/<name>/walk`: `Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <how it was walked, or why not> [outcome <hash>]`, the hash `ant change outcome` printed: a walk of an earlier outcome is stale and fails. A change with no user-visible surface walks it the same way. `ant evidence` fails without the line; the last two words are debt, as for a journey, and the commit carries `Outcome:`, `Outcome-not:` and `Outcome-walk:` trailers.
- A correction from the user is classed **under-reach** or **over-reach** and becomes a lesson (`ant record new lesson`) with the check that would have caught it.

Whether the outcome is the right one stays judgment; the tools check only that it was stated and walked.

## A bug whose cause is unknown

Adapted from pstack's bug-fix playbook and `principle-attack-the-premise` (MIT, (c) 2026 Lauren Tan and Cursor), the playbook read again in its current version. Every line of the fix traces to something a run showed; a change that "might help" is a hypothesis, and it does not ship.

1. **Reproduce it on the surface where it was reported**: the same page, endpoint, job or host. A unit test that passes says how one branch behaves; it is not a repro. When it will not fire, tighten the conditions, synthesize the trigger or add logging until it does; ask the user only for what you cannot reach, and say why.
   - **Twice, through the real path**: the symptom shows two times, each through the path a user or caller takes (the UI, the API, the job), so a one-off is not taken for the bug.
   - **Preconditions may be seeded, the symptom never injected**: create the account, the row, the clock state that the bug needs; never write the wrong value, the error or the broken state itself -- that reproduces your injection, not the bug.
2. **Narrow by checks, not by reading.** List the candidate causes, then run the check that rules out the most of them; repeat until one survives. Unclear state gets logging read during a run, not a guess.
3. **A regression is bisected with the repro**: `git bisect start <bad> <good>`, then `git bisect run <the repro as a script that exits non-zero on the bug>`. The first bad commit names the change; the repro must be the one from step 1, or the bisect finds something else.
4. **Confirm the mechanism from a run before the fix**: the log line, the value, the trace that shows it. A cause read off the code is still a candidate.
5. **Two fixes that shared one premise and failed the same check: test the premise before a third.** Write it down as one sentence, list every condition it needs, and run an observation that would come out differently were it false, covering all of them. An experiment that covers half the conditions says nothing about the premise.
6. **Verify on the same repro**: the step 1 repro now passes. A green unit test or a different surface is not the verification; say so if that is all there is. The RED test then holds it (the loop above).

## UI walk outcomes

A walk of a user-visible change ends in one of three words per journey, written to `.ant/work/<name>/walk`:

- `VERIFIED <journey> -- <what was seen>`: walked through the real UI as the target role, the outcome observed;
- `NOT VERIFIED <journey> -- needs: <the concrete prerequisite>`: not reachable here -- a role account, a seed company, a mail sink; "no time" is not a prerequisite;
- `INCONCLUSIVE <journey> -- needs: <what would decide it>`: walked, but what was seen does not settle it -- or the walk could not run (no browser, the app not up, a runner error before its first step).

A walk that ran and failed is none of these: the runner writes `FAILED <journey> -- <why>: <dir>/ (run.log)`, the journey is broken, and `ant evidence` fails until it is fixed and walked again -- also when the newest walk of a journey under `.ant/work/<name>/ui/` failed and the walk file says otherwise. A journey that no longer exists: delete its walk directories.

`ant evidence` refuses any other line and a vague `needs:`; the last two are not failures but debt: they leave as `Evidence-walk-debt` trailers, and `ant push-scope` lists them before the push and the deploy. "UI unverified" written in the notes is no longer an outcome.

**The runner: `scripts/ui-walk.sh`.** A walk is a script (Playwright, or any runner) that opens the pages as the target role and saves what it saw:

```
scripts/ui-walk.sh --change <name> --journey login --base-url http://localhost:3000 --role member -- npx playwright test e2e/walks/login.spec.ts
```

It runs the command with `UI_WALK_BASE_URL`, `UI_WALK_DIR`, `UI_WALK_ROLE` and `UI_WALK_JOURNEY` set; the script saves its screenshots or video into `$UI_WALK_DIR` and prints `route: <path>` and `step: <text>` lines. Everything lands in `.ant/work/<name>/ui/<stamp>-<journey>/` (`walk.md`, `run.log`, the images), and the journey's line in the walk file is written for you: `VERIFIED login -- 2 step(s) on /login as member: .ant/work/<name>/ui/<dir>/ (...)` on a pass. The runner tells a failed walk from one that could not run by the command's own result, never by what it printed: exit 77 (the script's "cannot start": check the browser and the app before the first step and exit 77), 126/127 (not executable, not found), or a non-zero exit before the first `step:` line (print each `step:` as it begins) is "could not run" -- `INCONCLUSIVE login -- needs: a walk that runs (...)`, exit 2, walk debt; any other non-pass -- a non-zero exit after a step began, or exit 0 with no screenshot, route or step -- is `FAILED`, exit 1. Walk against a disposable stack and tenant, never a shared one.

**The app to walk: `walk_up_cmd=`, `walk_seed_cmd=`, `walk_down_cmd=`.** A repository that can start a disposable copy of its app names its own commands in `.ant/config`, and `scripts/ui-walk.sh` run with no `--base-url` uses them:

```
walk_up_cmd=scripts/walk-up.sh      # <cmd> <app>: last stdout line = the base URL, http(s)://<host>[:<port>]
walk_seed_cmd=scripts/walk-seed.sh  # <cmd> <app> [<flag>...]: "<role>=<credentials file>" lines, never a secret
walk_down_cmd=scripts/walk-down.sh  # <cmd> <app>: exit 0 only when nothing of the app is left
```

`<app>` is `--app <name>`, else the change's name; `--seed <flag>` (repeated) passes flags to the seed. The walk command then sees `UI_WALK_SEED` (the seed's lines) and `UI_WALK_CREDENTIALS` (the file on the `--role`'s line). Down runs on every exit after an up that did not fail, a failed walk, an INT or TERM included (a failed up removes what it started itself: it may have refused because an app of that name runs, so walk one journey of an app at a time); a down that fails is a failed cleanup (exit 1, the app may still be up). An up or seed that fails, or an up whose last line is no URL, is a walk that could not run (INCONCLUSIVE). Each value is split on blanks and run without a shell, from the repository root, stdin closed, output in the walk's `app.log`. They are the repository's text, so they run only in a repository you trusted (`git config --global --add ant.trustedRepo <its top-level directory>`, the same trust `ant status` asks for); elsewhere the run is refused and nothing runs. With `--base-url` none of them runs.

**Which changes must be walked: `ui_paths=`.** With `ui_paths=frontend/** web/**/*.tsx` in `.ant/config` (space separated; `**` any depth, `*` within one directory), `ant evidence` wants a walk file for a change that touches a matching file, and every VERIFIED line in it to cite the ui-walk directory that shows it; the cited walk must have passed, hold a screenshot or video, and be newer than the changed UI files. A journey you cannot walk here is `NOT VERIFIED <journey> -- needs: ...`: that is the recorded waiver, and it leaves as walk debt. Without `ui_paths=` nothing is required, and a cited walk is still checked.

## Reusing a verdict: `ant verdict`

A slow layer that passed on exactly this tree need not run again in a later step (a push hook after the deploy chain's audit, a deploy after `make ci`): the step that ran it records `ant verdict record <layer> <tree> --rc $? --cmd "<command>"` with the tree it measured *before* running, and the later step asks `ant verdict check <layer> [<tree>]`. Anything but rc 0 from check means "run it". The rules -- exact tree, rc 0, younger than `verdict_max_age_hours=` (24), one line per field, no symlink, no variable that moves the store -- are in `libexec/ant-verdict.sh`'s header. `--equiv --build <id>` also accepts another tree when every path between the two matches `verdict_neutral_<layer>=` in both the working and HEAD's `.ant/config` and the build is the same: for a rebase that brought in only docs, say. A test path is neutral only for a layer that does not run it. `ant verdict run <layer> -- <command>` is the form to prefer: it measures the status itself, in the gate's environment (no MAKEFLAGS or BASH_ENV from your shell); a `record --rc $?` caller must have run its command the same way. A config whose `evidence_dir=` or `logs_dir=` would hide source from the tree is refused, never measured. Trees, not patch-ids: two branches with the same patch-id can still differ in what their base brought in.

## Comments

A comment that states a constraint is a claim nothing checks. Offer it as a test, a type or a lint; once encoded, keep a one-line pointer to that guard ("enforced by tests/test_order.py"). Narration, commented-out code and banners are noise a reviewer flags as LOW. `references/review.md` has the review side.

## Delegating: a fresh agent with a brief, not a fork

A fork (`subagent_type: "fork"`) re-sends the parent's whole context on every one of its calls; a fresh agent pays only for its prompt. Implementation, evidence, mutants and reports are call-heavy and need only a written brief: `ant brief > <scratchpad>/brief-<task>.md` (the ant path, the mechanics, who runs reviews, the red rule, the report format, then the repo's `.ant/brief.md`), and the agent's prompt names that file plus the task. The usage guard refuses a fork once the session carries more than `usage_fork_ctx` (100000) tokens per call, in both usage modes. A fork is still right for a short task that needs context nobody has written down: put a line `ant-fork-ok: <why, 20+ characters>` in its prompt; the guard records it and `ant usage report` counts them.

## Corrections become checks

A correction is enforced from the first time it is made, not the second: prose in a lessons file is read by nobody at the moment it matters, and an agent takes the codebase, not the lessons, as its example. So the lesson `ant record new lesson` writes ends in a line that names what will catch the mistake next time:

- `Enforced by: tests/test_orders.py::test_refund_twice` -- a test, guard or lint rule; the path must exist in the repository (a `::name` or `:line` suffix is fine; an absolute path or one through `..` never counts). Write the check in the same change as the lesson.
- `Enforced by: judgment: <why it cannot be mechanised>` -- the escape hatch, when no check can see it (tone, a trade-off, a question to ask the user). The reason is the point: a reviewer can argue with it.

`ant record lint` fails a lesson without one; whether the named check really sees the rule is review, never lint. The lessons written before the rule are listed by id in `.ant/lessons-unenforced` (`lessons_unenforced=`; `ant record grandfather` writes it once, and `ant init` does when there is none); against HEAD's copy the list only shrinks, and a listed lesson that gains a check has to leave it.

## The failure ledger

What could not be done is a record of its own, not a lesson (how to work) or a backlog entry (what is left): `ant record new failure "<title>"` writes the next `I-<n>` to `failures=` (default `docs/failures.md`) with five fields to fill before the commit -- the task, the prompt and context, the exact check, its observed output, and the condition that would make a rerun worth it (a new model, a new input or fixture, a better check). When that condition changes, someone approves a rerun by name; after running it, `ant record rerun I-<n> --by "<their words>" --outcome still-failing|evolved|now-possible --note "<what ran, what it showed>"` appends a dated outcome (`evolved` adds `--check "<new check>"` beside the original). Nothing reruns an entry by itself. `ant record lint` fails an empty field and, against HEAD, any entry that no longer starts with what HEAD holds: the original failure stays readable after a later success.

## Where the evidence goes

`evidence=trailer` (default) keeps the report in `.ant/work/` and puts the verdict in the commit. `evidence=commit` (`ant evidence-mode commit`) also writes `specs/evidence/<date>-<change>.md`, which must be committed with the change. Its source tree is the working state it ran on, without the evidence directory. That equals the commit's tree only when the commit holds everything the working tree had; in a tree shared with another session it does not, and commit.sh checks the named paths instead.

## Trade-offs: two tracks, with units

When there are two or more defensible approaches, give **Fastest** (smallest change, ships now) and **Optimal** (clean, resilient, long-term). Each cost is a **delta against today, with a unit and a per-what**: CPU ms per request, memory MB peak, storage KB per row and MB/day, network round trips, money. Label each number's source: `count` (read off the code), `derive` (known constants), `estimate`, `measure`. Measuring is off by default: write `—` and say what measuring would take. This covers cost numbers only: reproducing a defect, running tests and walking the UI are not measurement, do them. `0` means unchanged; `—` means not measured; never interchange them. Single right answer or plain bug fix: just answer.

