English | [繁體中文](README.zh-TW.md) | [简体中文](README.zh-CN.md)

# ant-mode

A Claude Code plugin for evidence-first engineering. In a repository that opted
in (it has `.ant/config`), a SessionStart hook routes every multi-file, design or
unknown-cause task to the `ant-mode` skill; elsewhere it waits for `/ant-mode`. The
skill sets a tier, revises a versioned Gherkin feature spec, and reports EVIDENCE from one fresh
run of the repo's gauntlet. Where a rule can be a script it is one: the skill's
rule table names, for every rule, the command that enforces it or the word
"judgment".

Inspired by [old-coder](https://github.com/AmazingAng/old-coder) (SPEC ->
GAUNTLET -> EVIDENCE) and grown from the `lastline` kit (the last line is the
verdict, the verdict is a file). The measurement checklist, the one-metric loop, the bug procedure and the multi-model review are adapted from
[pstack](https://github.com/michael-denyer/pstack-claude) (MIT).
The upstream commit each adapted text was read at is in `UPSTREAM.tsv`;
`ant upstream status` says which upstreams have moved since, with a compare link.

## Compared with pstack and old-coder

| Aspect | **ant-mode** | pstack | old-coder |
|---|---|---|---|
| Form | A Claude Code plugin: SessionStart routing + a skill + the `ant` command + a kit vendored into your repo | Many skills, playbooks, principles and subagents (about 34 skills, 24 principles, 22 playbooks) | A single skill (plain markdown), plus an API-design skill |
| Works with | Claude Code (needs bash, git) | Cursor first, Claude Code too | Claude Code, Codex CLI, Cursor, Aider and any other agent |
| Core idea | **Prove it**: every "done / passes / fine" names the check that sees it, and says whether that check goes red when it breaks | "To go fast, go deep first"; no up-front planning | Don't read the code, make it pass the gauntlet; trust moves from inspection to constraints |
| Risk tiers | 4 tiers; tier 4 is a trust boundary (authentication, authorisation, payments, tenant isolation, secrets, audit) | Not mentioned | 3 tiers (tier 3: payments, auth, data loss, concurrency, public API) |
| Spec (BDD) | Gherkin feature specs, versioned, with scenario IDs and an append-only revisions log; revise an existing spec first, a new one needs a reason; checked by `ant spec lint` | No up-front spec ("the best spec is the code") | A Gherkin spec or a test list, approved by a human before code is written |
| TDD red-green | One test per scenario, first seen to fail for the right reason; one that passes from the start is shown by mutation to be either empty or already implemented | A failing test first when fixing a bug (`/tdd`) | Red → green → refactor; a new test must fail first |
| Gauntlet | `ant gauntlet suggest` proposes gates for the project; `ant gauntlet lint` blocks gates that swallow failures or can never go red | No fixed gauntlet mentioned | One fixed gauntlet (coverage, types, lint, complexity, random order, etc.) |
| Mutation testing | `mutants.sh` proves each mutant really ran and was restored; a new check counts only after a mutant has turned it red once | Not mentioned | Yes, existing tools first, manual as a fallback |
| Property-based testing | Optional | Not mentioned | Yes |
| Multi-model review | The reviewers are decided per tier by the project's `.ant/config` (`ant review plan`), not chosen by the author; tiers 3 and 4 add a security review the author runs in a fresh context (security-audit and security-review, or the repo's own lens named by `security_lens_names=`, which counts once committed; a commit that changes that line needs `--lens-because` and `ant push-scope` lists it for a human); a minimum number of rounds and a "fixed but not verified" record | Yes, `/interrogate` has different models attack the diff | Tier 3 self-adversarial; an independent verification in a fresh context (experimental, at most two rounds) |
| Evidence report | `ant evidence`: the same source, one fresh run; every scenario must map to a test; a gate not run states its kind | No fixed format (principle: verify against the real artifact) | Yes: one fresh run, all numbers pasted, skipped gates with reasons |
| **How rules are enforced** | **The rule table names, for every rule, the command that enforces it, or "judgment" where none can; the second time the same mistake happens, it becomes a script or a gate** | Mostly prose; a principle of encoding lessons into structure, and `/correct` keeps a table of rules and how each is enforced | Mostly prose; gauntlet scripts must fail closed and include counterexamples known to fail |
| Commit gate | `commit.sh`: commits only when the gate is green, and only the listed paths; a pre-commit hook blocks a bare commit; a red commit must be marked `(red)` | Not mentioned | Not mentioned |
| Long jobs and verdicts | `detach.sh`, `logged.sh`: a long job outlives the command timeout and its verdict is written to a file; piping the gate into `tail` is forbidden | Not mentioned | Not mentioned |
| Several sessions, a shared branch | `ant push-scope` lists the commits on the branch that are not yours or did not pass the gate; a commit includes only your own paths | Yes: playbooks for parallel agents, session handoff, worktree cleanup and more | The spec declares the isolation (worktree or branch) |
| Post-deploy verification | `ant post-deploy`: what runs live is the commit that shipped, and the post-deploy checks pass; `ant stale` separates "fixed, not deployed" from "deployed"; an emergency fix goes through `ant hotfix`, recorded and caught up afterwards | Yes: drive a PR to mergeable (`babysit`), auto-merge | Not mentioned |
| Records | 5 kinds, none standing in for another: feature specs, glossary, lessons, decision records, backlog; IDs assigned by a command, with size limits and lint | Decisions recorded as TSV (`/show-me-your-work`); the rule table | The spec and the evidence report |
| Verifying numbers | A measured number first states its limiting factor, the number of runs and the range, or it is marked "inconclusive" | Yes: an "explain the number" principle, a benchmark checklist | Not mentioned |
| Definition of done | A vertical slice data → API → UI, the target role can find the way in, the screen shows only what the backend really allows, every locale, the UI actually walked through (otherwise "UI not verified" and why) | Principle: prove it works against the real artifact | Not done until the gauntlet passes |
| Interaction states | A user-visible change covers the ideal, empty, error, partial, loading, limit, role-switch and interrupted states, among others | Not mentioned | A UI gate when the UI is touched (axe, screenshot diff, Lighthouse) |
| Token usage | `ant usage` detects spikes and can pause; `ant claude-batch` is a lean `claude -p` with a budget cap | The user sets a reasoning budget; models assigned by role | Effort scaled to risk |
| Upstream credit | `UPSTREAM.tsv` records, for each adapted passage, the upstream and the commit it was read at; `ant upstream status` checks whether an upstream has moved | — | — |
| Install | `/plugin marketplace add yftzeng/ant-mode-skill` | `/plugin marketplace add cursor/plugins` | `npx skills add …` or copy into `.claude/skills/` |
| License | MIT | MIT | MIT |

The pstack column follows the README on the main branch of [cursor/plugins](https://github.com/cursor/plugins/tree/main/pstack); ant-mode's adaptations were read from the Claude Code version, [michael-denyer/pstack-claude](https://github.com/michael-denyer/pstack-claude), and since 0.10.0 also from cursor/plugins itself (the commits are recorded in `UPSTREAM.tsv`). The old-coder column follows the README, SKILL.md and references/gauntlet.md of [AmazingAng/old-coder](https://github.com/AmazingAng/old-coder). "Not mentioned" means the project's documents do not say so, not that it cannot be done. Compared on 2026-11-28.

## Install

No listing in an official directory is needed: this repo is its own plugin
marketplace (`.claude-plugin/marketplace.json`), so any of these works as soon
as it is public. Needs bash 3.2+ and git.

**In Claude Code**

```text
/plugin marketplace add yftzeng/ant-mode-skill
/plugin install ant-mode@ant-mode
```

**From a terminal** (`--scope user`, the default, is every project on this
machine; `--scope project` records it in the repo's `.claude/settings.json`;
`--scope local` in your untracked `.claude/settings.local.json`)

```sh
claude plugin marketplace add yftzeng/ant-mode-skill
claude plugin install ant-mode@ant-mode --scope user
```

**From a clone**, e.g. to pin a commit or work offline

```sh
git clone https://github.com/yftzeng/ant-mode-skill.git
claude plugin marketplace add ./ant-mode-skill
claude plugin install ant-mode@ant-mode
```

**The usage guard is optional.** A second plugin from the same marketplace warns
when a session, a fork or a scripted batch burns tokens fast. It runs a hook on
every tool call, so it is installed on its own, and works without ant-mode too:

```sh
claude plugin install ant-usage@ant-mode
```

**Try it for one session, without installing**

```sh
git clone https://github.com/yftzeng/ant-mode-skill.git
claude --plugin-dir ./ant-mode-skill
```

Update with `claude plugin marketplace update ant-mode` then
`claude plugin update ant-mode@ant-mode`; remove with
`claude plugin uninstall ant-mode@ant-mode`. The kit vendored into a repo by
`ant init` stays there until you delete it (`ant doctor` reports a copy that
is behind the plugin).

A repository opts in with its `.ant/config`, which `ant init` writes. Sessions there
get the routing instruction and the path of the `ant` command; in any other
repository the hook prints one line and that repository's own instructions rule. To have it everywhere,
put `routing=always` in `~/.claude/ant-mode/config`. Inside the repo you want to work on:

```sh
<plugin>/bin/ant init      # vendor the kit into scripts/, write .ant/config, install the hook
<plugin>/bin/ant doctor    # check the copy, the hook and this machine
```

**Pinning the ant a repository runs** (optional). `ant init` also vendors
`scripts/ant`, a launcher that runs ant-mode only when it is the one
`.ant/config` pins: `ant_mode_version=` must equal its `VERSION` and
`ant_mode_tree=` the hash of its payload, the files ant loads (`bin/`,
`libexec/`, `kit/`, `skills/`, `hooks/`, `agents/`, `plugins/`,
`.claude-plugin/`, `VERSION`), so a docs-only commit to ant-mode moves no pin.
It tries `$ANT_HOME`, the installed plugin, then `~/ant-mode-skill`; it exits
127 when none is found and 126 when none is the pinned one, an added, edited or
unreadable payload file, a link, a FIFO, a `.git`, a `.gitattributes` or a stray `.pyc` in it, or a `.gitattributes` at its root, included, and never
passes silently. Pin with
`scripts/ant --tree-hash <ant-mode dir>` (it names the set it hashed on
stderr) and call `scripts/ant <cmd>` from your gate and docs. A repository that
wrote its own launcher replaces it with the vendored one (`ant init` leaves a
file it did not write and names it; `ant doctor` reports it as drift until you
delete it and rerun `ant init`) and moves `ant_mode_tree=` once: the old
whole-tree hash and the payload hash differ.

To move the pin to a new ant-mode, run `ant pin` in the consumer repository,
in this order. Suites that scrub their environment reach `scripts/ant` with no
`ANT_MODE_HOME`, so the pin commit's gate needs the default tree (e.g.
`~/ant-mode-skill`) at the new release, while the mainline, still on the old
pin, needs the old tree. `ant pin keep-old <dir>` copies the pinned tree and
prints the `ANT_MODE_HOME=<dir>` the mainline uses until the pin lands. Then
move the default tree to the new release and run `ant pin set <it>`, which
writes `ant_mode_version=` and `ant_mode_tree=` and refuses while the default
search would not find the new release. Commit `.ant/config`, land it with
`ANT_MODE_HOME=<dir>`, then `rm -r <dir>`. `ant pin show` prints the pin and
the tree the default search runs.

Your own `CLAUDE.md` keeps precedence: put language, project facts and team
conventions there (`skills/ant-mode/templates/CLAUDE.project.md` is a starting
point).

## What is where

| Path | What |
|---|---|
| `hooks/` | SessionStart: where the repo opted in, `routing.md` + the `ant` path, under 2 KB, elsewhere one line; Stop: parked reviews, off unless `review_stop_hook=on` |
| `skills/ant-mode/SKILL.md` | the loop, tiers, rules and what enforces each, under 12.5 KB |
| `skills/ant-mode/templates/` | a feature spec, gauntlet.conf, a project CLAUDE.md |
| `skills/ant-mode/references/workflow.md` | the loop in detail: layout, one change from find to commit, a bug whose cause is unknown, UI walk outcomes, reusing a verdict, comments, the two switches |
| `skills/ant-mode/references/orchestration.md` | long work as fresh agents: one per phase with a status file, the hand-over past `usage_ctx_handoff`, the plugin's agents and their compaction window, two checkouts and one memory |
| `agents/` | the plugin's `ant-worker` and `ant-reviewer` agents, compacting at the hand-over point, and `ant-finder`, a cheap read-only location search whose hits the caller re-checks |
| `bin/ant`, `libexec/` | init, doctor, spec, change, evidence, gauntlet (lint, suggest), review (setup, plan, usage, decide, resume), stale, post-deploy, push-scope, record, usage (report, check, ack, statusline-tap), claude-batch, brief, verdict (tree, record, check, prune), nightly (status, set, run, schedule, line), backlog (show, table, timeline, check, config), status, metrics, pending |
| `.ant/work/` (in your repo) | ignores itself (`ant init` writes its `.gitignore`; yours is never edited). A change's base, approval, skips, notes and EVIDENCE, and every log the kit writes (`.ant/work/logs/`, or `logs_dir=` in `.ant/config`). The feature specs and decisions are versioned; `scripts/commit.sh --change <name>` appends the approval, scenarios, verdict and decisions as trailers |
| `specs/features/*.md` | ant-mode's own Gherkin feature specs; the tests name their scenarios in `# @S-<feature>-NNN` comment tags. Revisions lines up to 0.9.3 were written before ant-mode moved here; the decision records they relied on were not carried over. Its own `.ant/config` lets `ant spec lint` check them, and `ci.sh` runs it |
| `docs/backlog.md` | ant-mode's own backlog, in the generic layout `ant backlog` reads |
| `test/mutants/*.list` | the guards' own mutants: `kit/scripts/mutants.sh -f test/mutants/libexec.list -- bash test/ant.test.sh` (run a copy for `mutants-sh.list`; minutes, so not in `ci.sh`) |
| `skills/ant-mode/references/gauntlet.md` | layers per ecosystem (Rust includes miri), and what enforces each gauntlet rule |
| `skills/ant-mode/references/measure.md` | seven questions a measured number answers before it is evidence; one metric over many rounds |
| `skills/ant-mode/references/review.md` | the tier 3-4 review: models other than the author on one diff, the failure model, what blocks and what is dropped, comments, the lead's five buckets, `review.md`; `ant review setup|plan`; `ant setup` for every setting a person decides |
| `skills/ant-mode/references/nightly.md` | the optional nightly module: the first-use questions, `.ant/nightly.conf`, channels and their secrets |
| `skills/ant-mode/references/backlog.md` | ranking the backlog: Domain / Dependence / Impact, Fastest and Optimal, batch cuts, the table and its cost column, the timeline; every repo-specific word a `backlog*` key in `.ant/config` (`ant backlog`) |
| `skills/antchup/` | the catch-up skill (`/antchup`, "done?"): first a per-plan table (open, done today, status; its numbers from `ant backlog show --plans-md`) and what happens next, then what waits on you, what came of each request, the schedule as a timeline, the calls only you can make; its facts from `ant status`. Adapted from pstack's ketchup, MIT notice in its `NOTICE` |
| `skills/backlog/` | the backlog skill (`/backlog`, "what next"): runs `references/backlog.md` as a command; the method stays in that one file |
| `kit/scripts/` | vendored into a repo by `ant init`: commit.sh + hook, logged.sh, detach.sh, mutate-check.sh, mutants.sh, sigpipe-scan.sh, gate-stdout.sh, modelcheck.sh, ui-walk.sh, probe.sh, a minimal precommit.sh, and their tests; _backlog_ranking.py and _backlog_dangling_shas.py, the backlog counter and citation check a repo's own lint can run |
| `ci.sh` | every check this plugin must pass; last line `ant-mode ci: ALL PASS` |

The kit is copied into the repo rather than run from the plugin: the repo's
gate and CI call those scripts, and a script that lives in a plugin breaks
every caller the day the plugin is removed.

## Changes in 0.20.17

- `ant push-scope` takes another checkout's last-gate record only when its commit is in this checkout's history (an ancestor of HEAD), so the gate it ran, with the files behind it, is in what is pushed; a worktree branch that weakened its gate and never reached HEAD clears nothing (feature commit, S-commit-020). A commit another checkout's record clears says `-- cleared by <checkout>'s record`. This checkout's own record is unchanged.
- No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.16

- `ant push-scope` reads the last-gate record of every checkout of the clone (feature commit, S-commit-020): a gate run green in another worktree, or in the main checkout, now clears the commits it covered wherever push-scope runs. Each other record is read the way this checkout's is (a regular file inside that worktree, not tracked by git there, at most 4096 bytes) and only by a full commit id; a git older than 2.36 reads no other checkout and says so.
- With no upstream, no `origin/<branch>` and no base named, `ant push-scope` compares with origin's default branch (`origin/HEAD`, else `origin/main`, else `origin/master`, as remote-tracking refs, never a tag), named on its own line. A named base that does not resolve still stops.
- No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.15

- A SubagentStop hook sends a stuck worker back (feature stuck-hook, S-stuck-hook-001..006): with `stuck_hook=on` in `.ant/config`, a sub-agent that ends its run while its own detach job (a "detach: started" line in its own transcript) has a `.pid` and no `.rc`, or while the status file its first prompt names does not start with LANDED, BLOCKED or READY, is sent back with the reason. A worker the harness will wake for a background task of its own is let through. At most `stuck_hook_max` sends per agent (3, capped at 10); it reads files only, runs no command and no test, and lets the stop through on any error. With the key unset nothing changes.
- `ant workers` reports, read-only, each recent worker that ended unfinished: its status, log age and whether its job still runs (`--hours`, `--dir`).
- No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.14

- `ant wt land` takes a repository's whole land through `wt_land_cmd=` (feature wt, S-wt-009): read from the main checkout's `.ant/config` only (a worktree's branch cannot name its own land), run only in a repository you trusted, split into words with no shell, and exec'd in place of `ant` from the main checkout, so its pid, signals, output and exit status are the land's. The words after `land` pass unchanged, except that a relative path after `-F` is made absolute against your directory. The kit's own checks, claim, apply and commit do not run. With the key unset nothing changes.
- No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.13

- `ant wt` takes a repository's own judgment through two more keys, run only in a repository you trusted, split into words with no shell (feature wt, S-wt-007, S-wt-008): `wt_check_cmd=` replaces `ant wt check` whole (its output and exit status are check's); `wt_landed_cmd=` replaces `rm`'s own dirt and in-mainline checks: it runs with `<name> <path>` (and `--force`) after the name and worktree checks and before anything is removed; exit 0 means the work is landed (or its discard accepted) and the worktree prepared (an archive, caches git cannot delete), and rm removes it as `--force` does; 1 removes nothing, even with `--force`; any other status is exit 2. With the keys unset nothing changes.
- The rules table asks at least one property test of a change to a pure parser, ordering or money function (judgment; S-gauntlet-028).
- No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.12

- `ant wt new|check|test|land|rm <name>` (feature wt, the generic part of docubank's `scripts/wt.sh`): a change's short-lived worktree at `<parent>/<repo>-wt-<name>` on branch `<name>`. `new` makes it from the mainline and runs `wt_setup_cmd=`; `test` runs `wt_test_cmd=` there; `check` lists every worktree that is older than `wt_max_age_hours=` (default 24), dirty, behind the mainline, or landed and ready for rm (warn-only); `land` puts the branch on the mainline as one commit through `scripts/commit.sh --change <name>` under the `wt_claim=` claim (default `main-busy`), refuses a branch not based on the mainline's HEAD (it never rebases for you), a dirty worktree or main checkout, and a branch that changes `scripts/commit.sh` or the pre-commit hook, and puts the main checkout back when commit.sh commits nothing; `rm` removes the worktree and its branch, then runs `wt_teardown_cmd=`, and refuses (nothing removed) while the worktree is dirty or holds a commit, on its branch or a detached HEAD, whose content is not in the mainline or in a land of it (`--force` discards, and says what). Submodule `ignore=`, diff drivers and textconv never hide work; when git cannot read the history, rm and check say so (exit 2). Keys run only in a repository you trusted, split into words with no shell. No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.11

- `ant batch changes | bisect -- <check...>` (feature batch, moved from docubank's `scripts/batch.sh`): when the full gate on the mainline is red, the batch is the first-parent commits since the newest one whose tree has a passing `ant verdict` of `batch_layer=` (default `ci`). `changes` lists them with the trailers `batch_trailers=` names (default `Change`); `bisect` runs the check you name on them, binary search, in the scratch worktree `<parent>/<repo>-wt-bisect` (made and removed, or an existing clean one of this repository used and put back), and names the first commit it fails on with the revert to run. A check that passes on HEAD or fails on the green base is refused with its last lines; a probe that leaves the worktree dirty, exits 124 or more (timed out, cannot test, not run, killed) or fails with a line matching `batch_noverdict=` stops it with no culprit. One bisect per repository (a lock in the git common directory, refused, never waited on); an exported `GIT_DIR` is dropped. Only in a repository you trusted; it runs no command from `.ant/config`. No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.10

- `agents/ant-finder.md`: read-only by its tools, not by its instructions. Its tools are Read, Grep and Glob; Bash is gone (0.20.9 allowed `find` and `git log`, whose `-exec` and `--output=` write). It has no shell: a file's age, git history, the process table, tests, builds, databases and the network it names for the caller to run. `test/context-diet.test.sh` holds its frontmatter to exactly name, description, model, tools and autoCompactWindow (no `memory:`, which adds Write and Edit), one `key: value` per line and no `---` inside a value. No kit script changed: pinned repositories re-pin, nothing to re-vendor.

## Changes in 0.20.9

- `agents/ant-finder.md`: a cheap read-only location search (haiku; Read, Grep, Glob and Bash only) for where-is-X questions answered as `path:line` hits. It lists every query with its count, never states a negative as a fact ("not found by the queries above"), runs a positive control before reporting 0 hits, and names what it did not search; the caller re-checks its hits. Not for audits or any question whose answer is "no" or "none".
- `SKILL.md` section 9 (Compaction): keep which references and guides the task opened, and read them again before going on.

## Changes in 0.20.8

- `scripts/ui-walk.sh`: with no `--base-url` and `walk_up_cmd=` in `.ant/config`, the runner starts the walk's app with the repository's own command (`<walk_up_cmd> <app>`, its last stdout line the base URL, `http(s)://<host>[:<port>]` only), runs `walk_seed_cmd=` if set (`<role>=<file>` lines, exposed as `UI_WALK_SEED` and, for `--role`, `UI_WALK_CREDENTIALS`), walks, and runs `walk_down_cmd=` once on every exit after an up that did not fail, INT and TERM included. A failed up or seed is a walk that could not run (INCONCLUSIVE); a failed down is a failed cleanup (exit 1). `<app>` is `--app <name>`, else the change; `--seed <flag>` passes seed flags. The keys run only in a repository you trusted (`ant.trustedRepo`, as `ant status` reads it); elsewhere the run is refused before anything runs. With `--base-url`, or without the keys, nothing changes. Pinned repositories re-vendor `scripts/ui-walk.sh`.

## Changes in 0.20.7

- `scripts/commit.sh`: with `gate_refuse_pipe=on` in `.ant/config`, a commit whose stdout is a pipe (`| tail`, `| cat`, a command substitution) exits 2 before it reads `-F -` or runs the gate, so a `--red` or covered commit, which runs no gate, cannot hand back the pipe's status as its verdict. A file redirect, a terminal, `scripts/logged.sh` and `scripts/detach.sh` commit as before; stdin is not looked at. Any other value of the key is refused, naming it. Off by default.

## Changes in 0.20.6

- `scripts/detach.sh`: a HUP, INT or TERM sent to a detached job's pid file now stops the whole job, its children included. The job starts as the leader of its own process group and the supervisor forwards the signal to that group (the pid as a fallback), so a wrapper that dies without forwarding (such as `logged.sh`) no longer leaves its child running. After a forwarded signal `.rc` is written only once the group is empty; a member still alive after `DETACH_TERM_GRACE` seconds (default 10) is named in the job log, and a second signal forwards again. A job that exits by itself has `.rc` at once, as before.

## Changes in 0.20.5

- `ant evidence --batch` lets the generated spec index through the moved check: when `index=` in the working `.ant/config` and in the member's from-point config name the same path, and it is a regular text file in the member's tree and in HEAD's, members that each add a scenario (and so rewrite the index) batch instead of refusing "changed above it in the stack". Any other path, a link, or an `index=` the top moved is refused as before. `ant spec index` exits 1 when it cannot write the index, and a batch top refuses an index its run could not write or had to rewrite.
- `ant backlog`: a declared plan whose open entries are all review LOWs, a low priority (`backlog_low_pri=`, default `P3 P4`) or time-gated reads `<name>_low` in `show`, `--plans-md` and the task subject (`--plans` adds `low` and `display`), and `ant backlog tasks` orders it after the plans with real work, keeping its declared rank. `backlog_low_re=` and `backlog_trust_re=` tune the match; a trust-boundary entry keeps a plan real. An entry now ends at the next heading for every reader, so a clock line under a later heading no longer time-gates the entry above it.

## Changes in 0.20.4

- `scripts/commit.sh` takes a batch land's gate cover only when the `batch_land_env=` marker equals the first line of the `main-busy.d/owner` claim in the main checkout's `<logs_dir>/detach`, that line has the land wrapper's shape `wt-land-batch pid <pid> ...`, and `<pid>` is a running ancestor of the commit. A claim taken by hand, one left by a killed land, a linked `main-busy.d` or owner file, or an uncommitted `logs_dir=` (it is read from HEAD's `.ant/config`) no longer covers the gate; the gate runs instead. A refused uncommitted config key prints its values without control or bidi characters.
- `ci.sh` unsets `LOGGED_DIR` and `DETACH_DIR` before the probe and suites, so it gives the same verdict under `logged.sh` or `detach.sh` as a plain run.

## Changes in 0.20.3

- The kit's `scripts/ant` launcher no longer stops every consumer when `~/ant-mode-skill` moves past the pinned release: with `ANT_MODE_HOME` unset and no default candidate pinned, it also tries the clone's registered git worktrees (from the clone's own `git worktree list`, with no global or system git config), and runs the first one whose VERSION and payload hash match the pin. A worktree is passed over when its root or payload is owned by another user or group- or world-writable, when any parent up to `/` is owned by a user other than you or root or is group- or world-writable without the sticky bit, or when its path holds a newline; worktrees at another VERSION are counted in one line. A clone with no or a broken `.git` never lists a parent repository's worktrees. The exit 126 refusal ends with the command that makes one: `git -C <clone> worktree add --detach <dir> <commit of the pinned release>`, then `chmod -R go-w <dir>`. Note: on a host with umask 0002, `git worktree add` leaves group-writable files and parents, which are refused until `chmod go-w`.

## Changes in 0.20.2

- The kit's `gate-stdout.test.sh` no longer needs `scripts/precommit.sh`: `ant doctor` asks every repository to vendor the test but asks for `precommit.sh` only where it is the gate, and 0.20.1's test copied it unconditionally, so a repository whose gate is another command (`gate=make precommit`) went red with "cp: cannot stat .../scripts/precommit.sh" and 5 failed cases. The test now runs its S-gate-stdout-003 cases only beside a `precommit.sh` and otherwise prints one line, `SKIP @S-gate-stdout-003 (5 cases): ...`; the S-gate-stdout-001/-002 checks of `gate-stdout.sh` run everywhere.

## Changes in 0.20.1

- `ant evidence <name> --tier N --hold-to-land` (off by default): a pass of a run that took the heavy slot keeps it as a land hold until the land script calls `ant slot release <name>` (after a land, a failed land or a land given up) or the deadline passes: `land_hold_minutes=` in HEAD's `.ant/config`, 1-240, default 30. Another change waits for the hold as for a live run (`--no-wait`: BUSY, exit 75); a rerun of the holding change from any worktree of the same repository takes its own hold over at once, so a land that moved main reruns without waiting behind the queue. A batch holds once, by its top. `ant slot show` prints the slot's state; `ant slot release <name> --force "<why>"` releases another change's land hold, never a live run's lock. A hold past its deadline, with no readable deadline, or more than 240 minutes ahead is taken over by the next run. An older ant on the host ignores holds (known limit).
- A batch member may now share a feature spec with a change above it when the member's range and everything above it to HEAD only append lines to that spec's Revisions section, read from the real diffs (plain 100644 text files on both sides, no NUL bytes, under `features=` of both HEAD and the member's base). Any other edit to a shared spec still refuses the batch, so changes that each append one Revisions line to the same spec get one evidence run instead of one each.

## Changes in 0.20.0

- `ant claim take|release|show <name>` writes the claim `ant status` already reads: the directory `<detach dir>/<name>.d` (DETACH_DIR, else `<logs_dir>/detach` of the main checkout, so every worktree sees one claim) with a one-line owner file. `mkdir` is the atomic test-and-set: of twelve takers at once exactly one wins. `release` needs `--owner` with the same line and removes only a claim holding nothing but its owner file (rmdir, never rm -r); `show` adds "owner process gone: ..." for a `--pid` owner on this host whose process has ended. It never waits, queues or breaks a stale claim. Links in the detach path, a relative DETACH_DIR or `logs_dir=` that leaves the repository, and a bad name or owner are refused, exit 2, before anything is made or read.
- `.ant/config` `commit_msg_conventional=on` (default off) makes `scripts/commit.sh` refuse, before the gate, a message whose subject is not `<type>[(<scope>)][!]: <description>` with a Conventional Commits type (build chore ci docs feat fix perf refactor revert style test); a scope may hold blanks ("fix(a, b): ..."). `commit_msg_subject_allow=<ERE>` lets a repository's own subject shapes (its merge commits) through. Both keys are committed like `secret_scan=`. Pinned repositories re-vendor the kit (commit.sh).
- `scripts/gate-stdout.sh <name>` (kit) exits 2 when a gate's stdout is a pipe, so `gate | tail` can no longer read green; `scripts/precommit.sh` calls it first when `.ant/config` has `gate_refuse_pipe=on` (default off), and with the same key `scripts/commit.sh` refuses its own piped stdout before it reads or commits anything, so `commit.sh --red ... | tail` cannot read green either. A file, a terminal, `scripts/logged.sh` and `scripts/detach.sh` pass. Pinned repositories re-vendor the kit (gate-stdout.sh, precommit.sh).
- `kit/scripts/logged.test.sh`: logged.sh's exit status, full log, digest, `--progress` lines and bounded sink are each a test now (specs/features/logged.md).

## Changes in 0.19.0

- A red batch says which change its red points at, at no extra run: `ant evidence <top> --batch ...` prints `! batch attribution: <layer>: <hint>` for each red layer, and the top's report gains `## Batch attribution`. The hint is `likely <change> (<path>)` when the layer's red lines (or, failing that, its `<path>:<line>` / `File "<path>", line <n>` location lines) name a path that change of the batch changed over its stack range, the top included; `likely one of ...` for more than one; `flaky-or-unattributed` when a red line was seen red, then green, on one tree in an earlier run (`runs.tsv` of the top or a member); else `unattributed`. Only git's paths are shown. It is a hint, never a verdict: no member's report, the verdict or the exit status changes. Nothing is bisected.
- `ant evidence`'s red lines (S-evidence-024) read each log line cut to 4096 characters and drop trailing spaces by a scan: a long run of spaces made the old trim quadratic (about 80 ms per 4 KB line of spaces, so minutes per MB, with the heavy slot held).
- antchup starts its reply with a per-plan table: `ant backlog show --plans-md [--lang en|zh-TW|zh-CN] [--since D]` prints a Markdown table, one row per declared plan by rank plus `default` (#, plan, open, done today, an empty status cell the agent fills), its numbers the ones `--plans` and the DONE line give; pipes and backslashes in a cell are escaped. The reply then lists what happens next, then antchup's earlier sections in their order; "since your last message" no longer repeats the per-plan lines. With `--since`, the done column names the window. No plan declared: one notice line, no table.

## Changes in 0.18.1

- `scripts/commit.sh --change <member>` skips the gate for a batch member only on its top's report: the top tree must be a tree in this repository, and a worktree of this repository must hold the top's PASS report on that tree, of the same run and batch, naming the member on its own tree with each covering layer passed; "member k of n" must match the names listed. Otherwise it prints `batch cover not taken -- <why>; running the gate` and runs the gate. A new `.ant/config` key, `batch_land_env=<VAR>`, makes the cover also need that variable set (a land wrapper's marker; committed like `gate=`). In 0.18.0 the member's own line was enough, so a direct commit of a member skipped the gate on a tree no layer ran on. Pinned repositories re-vendor the kit (commit.sh).

## Changes in 0.18.0

- Batch evidence: up to 4 stacked changes land after one evidence run. Each member runs `ant evidence <member> --tier N --batch-member`: every check but the layers, ending `verdict: BATCH-READY`, which commits nothing. The top of the stack then runs `ant evidence <top> --tier N --batch <a>,<b>,<c>` (member change directories, bottom first) once; on a pass each member's report becomes PASS with a `- batch: member k of n (...) -- layers ran on tree <top tree> ...` line, and a red batch passes no member. `scripts/commit.sh --change` adds an `Evidence-batch:` trailer from that line. A member's own tree ran no layer, so the land must carry the whole stack. Pinned repositories re-vendor the kit (commit.sh).
- ant's own suite: the review-lint speed check measures the lint's CPU time instead of the wall clock, so a busy host no longer turns it red.

## Changes in 0.17.1

- With `commit_msg_ascii=on`, `scripts/commit.sh` reads each `--trailer <value>` (or `--trailer=<value>`) as message text and commits when it is ASCII, instead of refusing every `--trailer`; a non-ASCII value still commits nothing. Pinned repositories re-vendor the kit (commit.sh).

## Changes in 0.17.0

- `commit_msg_ascii=on` in `.ant/config` makes `scripts/commit.sh` refuse a commit message with any non-ASCII byte (default off). Pinned repositories re-vendor the kit (commit.sh).
- The rules table: stop and offer options only when two defensible designs differ in something hard to undo; otherwise take the usual default and say so.
- `ant backlog show` and `tasks` count as done the entries deleted in git history within a window (today, or `--since`).
- The heavy slot goes by plan rank, then arrival: a change declares its rank in `.ant/work/<name>/plan` or with `ant evidence --rank`.

## Changes in 0.16.0

- `ant evidence` takes one host-wide heavy slot before its first layer; a second run waits with one line (`--no-wait` exits 75), and a stale holder is taken over.
- `scripts/mutants.sh --copy` first runs a canary that breaks the copy; a suite still green reads the checkout instead, and the run stops (exit 3). A canary ended by a signal proves nothing and exits 2. Pinned repositories re-vendor the kit.
- A backlog can declare plans (`- plan \`name\` rank N -- <file>`) and tag entries `plan:<name>`; `ant backlog show` and `check` count per plan, `show --plans` prints one PLAN json line per plan, and antchup reports plans first.
- `ant doctor --gate-canary` proves, in a linked worktree, that the commit gate checks this worktree (`gate_canary=` in `.ant/config`).
- `ant review lint <name> [--tier N]` lists every record error at once, with file:line and its fix, without running a layer.
- `ant pin show | keep-old <dir> | set <dir>` moves a consumer repo's pin without a red gate; `ant change new <name> --base <rev>` on an unapproved change moves only its base.
- `ant backlog tasks` prints a task-list mirror generated from the plans with a digest; `ant status` says whether the applied mirror is fresh or stale.

## Changes in 0.15.1

- `ant change new <name> --base <rev>` starts a change from a revision other than HEAD (an ancestor of HEAD, resolved to a full sha). Without `--base`, when HEAD already has commits the mainline lacks, `change new` says so and prints the one command that restarts the change from the merge-base.

## Changes in 0.15.0

- `security_lens_names=` in `.ant/config` names a repository's own security lens for the tier 3-4 security review; it counts only once committed, and look-alike or empty names are refused. A commit that changes that line needs `scripts/commit.sh --lens-because "<why>"`, which writes a `Lens-override` trailer, and `ant push-scope` lists such a commit for a human (FAILED without the trailer). A repository that leaves the key out keeps today's lenses. Pinned repositories re-pin and re-vendor `scripts/commit.sh`.

## Changes in 0.14.1

- The kit's `mutants.test.sh` holds only the kit's own suites (line 2 `# Part of the ant-mode kit`) to the fail-fast rule. In 0.14.0 it held every `*.test.sh` beside it, so a repository that vendors the kit failed on its own suites. Pinned repositories re-pin and re-vendor `scripts/mutants.test.sh`.

## Changes in 0.14.0

- `scripts/mutants.sh --case '<command>'` (repeated): a suite of several files runs as cases. Each case is traced once during the baseline (bash `set -x` through `BASH_ENV`); a mutant runs the case nearest its line first and stops at the first kill, and a survivor has run every case, so the score is the whole suite's. A line before the verdict counts the case runs. Measured on `test/mutants/review-usage.list` (14 mutants, three suites): see the commit body.
- Under a mutant, and only then, the test command sees `MUTANTS_FAIL_FAST=1`; the kit's bash suites (and this repository's) exit 1 from their first failing check.
- `scripts/mutants.sh --copy`: the run mutates a copy of the checkout taken at its start (HEAD plus every tracked and untracked, not ignored file), so review fixes land meanwhile and nothing reads a mutated file; the last line names the tree it ran on and says when the checkout has moved since. Before any mutant a canary replaces the first listed file in the copy and runs the suite once: a suite still green there does not read the copy (a container mounting the checkout, an absolute path), and the run stops with exit 3.
- `scripts/sigpipe-scan.sh [--allow <file>] <file>...`: a pipe into `head` or `grep -q/-m/-l/-L` in a suite under pipefail (SIGPIPE 141 reads a passing check as red, or a failing one as green under `!`). `ci.sh` runs it on this repository's suites with `test/sigpipe.allow`, the 170 pipes they had, whose counts only go down.
- Pinned repositories re-pin (`scripts/ant --tree-hash`) and re-vendor the kit (`ant init --force` for `scripts/mutants.sh`, new `scripts/sigpipe-scan.sh`).

## Changes in 0.13.7

- The tier 3 failure model names two more modes to consider, duplicate delivery and a burst on recovery: SKILL.md lists them, the hint `ant evidence` prints for an empty `## Modes` names them, `references/review.md` says which layer covers each and `references/gauntlet.md` has a row for each (a test that delivers every message twice; a restart-under-backlog test). Pinned repositories re-pin (`scripts/ant --tree-hash`); the kit is unchanged.

## Changes in 0.13.6

- `ant backlog timeline` names the Optimal plan: its first line is `Optimal: B0 6 → B1 1, 2 → ...`, derived from the milestones in order and never written in the plan (the header with the hours and count follows it). Fastest becomes structured, `"fastest": {"order": ["5", "1", "2", "3", "4"], "why": "<short reason>"}`, drawn as `Fastest: 5 → 1 → 2 → 3 → 4, <why>` or `Fastest: same as Optimal`; the renderer refuses an id that is not a row, a row missing or there twice, an order that differs with no why, and a why that repeats the Fastest label. The string form still draws, with a warning on stderr, for 0.13.6 only. Schedule timelines are unchanged. Pinned repositories re-pin (`scripts/ant --tree-hash`).

## Changes in 0.13.5

- A change states its outcome before approval: `ant change new <name> --outcome "<who can do or see what>" --not "<what it will not do>"` (or `ant change outcome <name>`). From tier 2 up `ant change approve`, and the auto approval in `ant evidence`, refuse without it (`--tier 1` waives it); approvals recorded before 0.13.5 are not re-checked. An edit to the outcome after approval is drift. `ant evidence` needs one walk line `Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <how> [outcome <hash>]` (the hash `ant change outcome` prints; a walk of another outcome fails); `scripts/commit.sh --change` adds `Outcome`, `Outcome-not` and `Outcome-walk` trailers. Why and how to use it: `references/workflow.md`, "The outcome". Pinned repositories re-pin (`scripts/ant --tree-hash`) and copy the kit again (`ant init`).
- A key in `.ant/config` is found however long the file: `review_tier<N>=` and other keys were piped into `grep -q`, whose early exit killed the reader with SIGPIPE under `pipefail`, so a 16 KB config read as "tier 4 was never set up" and `ant review plan` named the default reviewer, another vendor. The same fix in `ant nightly` and the session-start and stop hooks; `test/raw-read.test.sh` bans the form.
- `ant record lint`: each part of the lesson count (loaded headings, index rows, archive headings) has a test of its own. Behaviour unchanged.

## Changes in 0.13.4

- `ant record lint` reads each lessons file in its own statement, so every raw read has its own `test/raw-read.allow` entry: one entry used to cover the loaded file's and the archive's reads, and a new read added to the archive line went unflagged. Behaviour unchanged. Pinned repositories re-pin (`scripts/ant --tree-hash`).

## Changes in 0.13.3

- `ant record lint` counts the lessons the record holds: the distinct ids in the loaded file's headings, its index rows and the archive's headings. Under `lessons_loaded=index` it used to count only full texts in the loaded file, which holds none, and said `0 lessons`. Pinned repositories re-pin (`scripts/ant --tree-hash`).

## Changes in 0.13.2

- **`ant record sync` no longer blanks the archive.** With no full text in the loaded lessons file (an index-only file under `lessons_loaded=index`), sync turned every line of the archive into a blank line and printed OK: an awk `FNR == NR` test read the empty list of loaded ids as the archive. Sync now rewrites nothing when there is nothing to copy, and refuses, writing nothing, when a section it has no loaded text for would lose a line. A repo that ran sync in that shape restores its archive from git.
- Every `ant record` subcommand refuses an argument it does not take (exit 2, usage); `ant record sync --check` used to run a real sync.
- Under `lessons_loaded=index` the index takes the plain form `| L-<n> | <title> |`: the third column could only say archived. An old-form index is still read and written in its own form, but `ant record lint` fails it until `ant record migrate-index` (a dry run that prints each line it would change) and then `ant record migrate-index --apply`. Pinned repositories re-pin (`scripts/ant --tree-hash`).

## Changes in 0.13.1

- `/backlog` runs the backlog ranking method as a command, as `/antchup` does; the method stays in `references/backlog.md`. Pinned repositories re-pin (`scripts/ant --tree-hash`).

## Changes in 0.13.0

- **Every pinned repository re-pins once.** `ant init` vendors the pin launcher, `scripts/ant`, and `ant doctor` checks it like the rest of the kit. It hashes only the payload ant loads (`bin/`, `libexec/`, `kit/`, `skills/`, `hooks/`, `agents/`, `plugins/`, `.claude-plugin/`, `VERSION`) and names that set, so from now on a docs-only commit moves no pin; the hashed set changed with this release, so run `scripts/ant --tree-hash <ant-mode dir>` and update `ant_mode_version=` and `ant_mode_tree=`. A hand-written launcher is replaced by the vendored one.
- **Tier 3-4 review files need more.** `ant evidence` fails a review.md without a `- load: <assumed load> (<source>)` line, and an Act on or Consider item without its four parts (`does:`, `goes wrong:`, `fix:`, `if skipped:`); older files fail too, naming the line or part to add. Findings are numbered once across groups, and the reviewer reads the callers of every changed signature.
- Surgical has a reuse ladder: the first rung that holds (not needed, already here, standard library, an installed dependency, one line, the minimum), never cutting validation, data-loss handling, security or accessibility. A task reply ends with "not done / not checked / risk", or "none".
- A failure ledger: `ant record new failure` writes an `I-<n>` entry (task, prompt, check, observed output, rerun condition) to `failures=` (default `docs/failures.md`), append-only; `ant record rerun` appends a dated outcome and never runs the check.
- Backlog routes: a rows.json item may carry `route` (ready with its `check`, checks-first with its `owner`, owner decision); the table shows a Route column and the timeline refuses a ready milestone that holds a checks-first or owner-decision item.
- `ant metrics revert-rate`: reverted in-scope originals over in-scope originals in two adjacent windows, the change in percentage points, "unavailable" instead of 0; scope from `--scope` or `metrics_scope=`.

## Changes in 0.12.1

- An `ANT_HOME` in the environment, as Apache Ant's users and GitHub's runners have, no longer breaks the session-start and Stop hooks: the plugin finds its directory from its own files.

## Changes in 0.12.0

- ant-mode waits to be asked: a session is routed to the skill only in a repository with `.ant/config`, or everywhere with `routing=always` in `~/.claude/ant-mode/config`. Elsewhere the hook prints one line.
- The usage guard is a plugin of its own, `ant-usage`. **Who updates has no guard until it is installed** (`claude plugin install ant-usage@ant-mode`); the session start says so. `ant usage` and `ant claude-batch` work without it.
- The account's weekly rule is optional: off until the statusline tap is set up, or with `usage_account=off`.
- It runs on a stock macOS (bash 3.2, no GNU tools), and steps down instead of failing where a tool is missing: `ant capabilities` says what works here, `references/harness.md` what to do in another agent.

## Changes in 0.11.0

- Evidence counts only the change's own work. After a rebase the change's base moves forward to its merge-base with the mainline (`mainline=`, default `main`, else `master`; an exact branch, a symbolic ref read as the branch it points at), and only past commits the branch took from the mainline's first-parent line; the EVIDENCE header says which base and why, and `scripts/commit.sh --change` uses that base at land time.
- On a change's own branch the tier floor reads its whole diff from the base, WIP commits included, and the base's policy too; on the trunk it still reads only uncommitted files.
- `ANT_GATE_ENV_PASS=VAR1,VAR2` passes named caller variables to the gauntlet layers for one `ant evidence` run; loader, shell-option and git-relocating variables are refused, and the names are reported and carried by the commit.
- `ant nightly`: the fix agent runs only with a channel the agent cannot retract (Slack, email or a command; Discord is classed with Telegram); `ant nightly set` judges the values a call leaves; the secrets check hashes mode, owner, size and content and never blocks on a FIFO; a changed notification file is a red of its own; a skipped re-run of a red night sends nothing new.
- `ant backlog` and `references/backlog.md`: ranking the backlog by Domain, Dependence and Impact, Fastest and Optimal, batch cuts, a 4-6 row table and a timeline drawn by display width; the counts, drift, time-gated entries and dangling commit citations come from the kit's `scripts/_backlog_ranking.py` and `_backlog_dangling_shas.py`, which a repo's own lint can run without the plugin; every repo-specific word is a `backlog*` key in `.ant/config`. A repo that already keeps its own `scripts/_backlog_ranking.py` removes it before `ant init`, which otherwise reports it as differing from the kit.
- The `antchup` skill (adapted from pstack's ketchup, MIT) catches the user up from `ant status`: claims held, detached jobs from their own files, the queue, the deploy stage (a command from your own git config, set per repository; never from `.ant/config` or another file a clone brings), and what a person owes, one fact a line, read-only; repo text is printed without control or bidi characters.
- `ant status`, `ant backlog` and `ant stale` read a repository's own config and files, and run its configured command, only in a repository you have trusted, in the manner of git's safe.directory: `git config --global --add ant.trustedRepo <its top-level directory>` (the real path, matched exactly; a linked worktree is trusted through its main checkout). Elsewhere `ant status` prints only git's branch and HEAD and `ant backlog` reads the defaults, each with one line saying how to trust the repository; no clone or tarball can set it. Trust a repository only when you would run its `.ant/config` yourself: trusted, its keys choose what is read and its `deployed_sha_cmd=` runs on "what next"; having cloned it is no reason. Untrusted, what a clone delivers (its files, links, `.ant/config`, its history's shape) is what the gate stops. A `.git` directory unpacked from elsewhere (a tarball, a zip, a shared disk) is out of scope, as in git's own model: git runs its config for any repository you own, so run ant, as git, only where git made the `.git`.
- Property layers say what they generated: a layer marked `# property` prints `property: <name> examples=<n> [max_len=<m>] seed=<s>` per property, listed under Property runs; none, `examples=0` or no seed fails it. A scenario tagged `@property` needs a test that calls a property-based library, or `# no-property: <reason>` (`ant spec lint`).
- Formal verification only where its artefacts are: `ant gauntlet suggest` offers TLC, Quint, Lean, Dafny, Kani, CBMC, JBMC, CrossHair and Gobra, Bombadil, Schemathesis, Porcupine and Elle each only where its spec, harness or dependency exists. `scripts/modelcheck.sh` runs TLC in a digest-pinned container (sha256-pinned jar) and tells PASS, VIOLATION, DEADLOCK, TOO SMALL and BROKEN apart; `ant gauntlet lint` wants a state floor and a negative control on the same spec, and the spec states its abstraction. references/gauntlet.md has a Formal verification section.
- UI walks have a runner: `scripts/ui-walk.sh` runs a walk script with the base URL, role and journey, keeps its screenshots or video, and writes the journey's VERIFIED, FAILED or INCONCLUSIVE line: a walk that ran and failed fails `ant evidence` (the journey is broken); one that could not run (exit 77, not found, or stopped before its first step) is INCONCLUSIVE debt. With `ui_paths=` a change to user-visible files needs a walk that cites its directory, or a NOT VERIFIED line (the recorded waiver, carried as walk debt). Nightly replays see `ANT_NIGHTLY_DIR`.
- `ant metrics`: reverts (by trailer and by subject), fixups of the week's commits (an estimate) and hotfixes in a window; read-only, never a gate.
- A review budget a repository opts into (none by default): `review_budget_tier<N>=`, or `review_budget_tier<N>_base=` that grows per 1000 changed lines. `ant review plan --change <name>` checks it before each round; over it, a review with only low findings left and falling stops and adds them to the backlog, any other parks for the operator (`ant evidence` says PAUSED, commit.sh holds the green commit) until `ant review decide continue|stop|skip`. `ant pending` lists what waits; a Stop hook, off unless `review_stop_hook=on`, asks once per decision state.
- A lesson names the check that enforces it from the first correction: `Enforced by: <path>` or `judgment: <why>` (`ant record lint`); `ant record grandfather` lists the lessons written before the rule, and that list only shrinks.
- Long agents hand over: past `usage_ctx_handoff` (default 300k tokens of context per call) the usage guard tells the agent to write its status file (`ant brief --status`) and end; `usage_mode=block` denies every other call. From `usage_ctx_warn` (default 250k) the context rule warns first: finish the current item, then hand over. The poll rule names the same wait or check repeated on a large context, the dupmem rule a memory file loaded again from a second checkout; one long blocking wait trips neither.
- `ant usage report --attribute`: where the units went -- by role, by step, by the context at the call -- memory loaded twice, the wait/poll share and compactions; US$ only from prices you write down with their source.
- The plugin ships `ant-worker` and `ant-reviewer` agents that compact at 300k (`autoCompactWindow`), and `references/orchestration.md`: one fresh agent per phase with a status file, never resume a multi-day agent; a lock or queue wait ends the run.
- `ant doctor` names a `.claude/rules` file whose body is only `@imports` (a path-scoped rule does not expand them). `lessons_loaded=index`: `ant record new lesson` writes the full text to the archive and only an index row to the loaded file.
- Hardening from the 0.11.0 review: the review budget, `ant pending` and the Stop hook read a file under `.ant/work` only as a regular file of the repository (never through a link, at most 1 MiB) and refuse a linked `.ant` or `.ant/work`; a recorded base reaches git only as a commit id; a budget raise counts only in the form ant writes it and is named in the report, the commit (`Evidence-budget-raise`) and `ant push-scope`; `modelcheck.sh` refuses a floor or a state count the shell cannot compare; past the hand-over point the one wait is a call made only of waits and checks; a VERIFIED journey cites its own journey's walk; `ant metrics` reads the hotfix ledger only in a repository you trusted; `ant doctor` and `ant init` run the kit's own `probe.sh` and `install-hook.sh`, never a repository's copy, doctor runs `allow_list_cmd=` only in a trusted repository, and every file a clone delivers that `ant doctor`, `init`, `status`, `push-scope`, `hotfix` or `brief` and the session hooks read goes through one reader (a regular file, never through a link, capped, inside the repository); a `.ant/config` that is there and not read (a link, not a regular file, over 1 MiB, outside the repository) is never taken as empty: every command that takes policy from it, and the kit's `scripts/commit.sh`, stops and names why and the fix; `ant init` (its `ant record grandfather` included) and `ant hotfix start` never write through a link and make directories only inside the checkout, and the kit's `install-hook.sh` never reads or writes a hook that is a link or not a regular file, nor a relative hooks directory that leaves the work tree; a hotfix ledger or last-gate record git tracks (in this work tree's index or HEAD, in any letter case, or in another work tree such as a submodule) is not taken as this machine's; `test/raw-read.test.sh`, a tripwire for the plausible forms rather than a proof, fails on a new raw read of a repository path in `libexec/` or `hooks/`, and lists each existing one with its reason.

## Changes in 0.10.0

- `ant verdict tree|record|check|prune`: a layer's verdict on an exact tree, reused by a later step only when nothing is in doubt (rc 0, the same tree or an equivalent one with the same build, younger than 24 h, one line per field).
- Review: a finding blocks only as a user-hit bug, a failed gate or a wrong shipped doc, shown by a run or a file:line trace; Dismissed needs a disproof and trust-boundary findings are never dismissed by the author; a Dropped bucket. Tier 3-4 writes `failure-model.md`: the one fact the change is safe because of, its certainty, the command that proves it.
- UI walks end VERIFIED, NOT VERIFIED or INCONCLUSIVE; the last two leave as listed debt that `ant push-scope` names. Reports and commits name the ant that judged them.
- `ant nightly`: an optional, additive nightly run with a report every night (off by default; the skill asks first).
- `scripts/mutants.sh --kill-rc / --kill-match`: only the runner's "tests failed" is a kill (default rc 1).
- The bug procedure reproduces the symptom twice through the real path, never injected; a plan traces every system the change touches first.

## Usage guard

The hook comes with the `ant-usage` plugin (see Install). The commands below are ant-mode's
`ant usage ...`; with `ant-usage` alone they are `bash <plugin>/libexec/ant-usage.sh ...`.

Usage: a batch or long job states tokens per call x calls before it starts
(measure one call); the usage guard warns on spikes, and the user can pause.
Nothing else warns: one long interactive session carrying 410-590k tokens of
context per call was 77.9% of an account's weekly usage, and a batch of 316
`claude -p` calls started inside a repo, each loading ~136k tokens of project
context, added 6.4% in a day and tipped the weekly limit.

Three layers. False denies are hard to avoid, so by default the guard warns and
the human decides (2026-11-09):

1. **Alerts** (`usage_mode=warn`, the default). A PreToolUse hook runs
   `ant usage check` before every tool call. It reads only what the session's
   transcript gained since its last call (never more than its last 2 MB; about
   50 ms per call here on a 577 MB transcript). A firing rule adds a systemMessage that
   starts `⚠ USAGE ALERT`, gives the numbers and the remedies, and tells the
   agent to stop at the next safe point and report it. It shows on the first
   trigger, then every `usage_warn_every` (20) calls while the condition lasts,
   every 5 when it is twice over. `ant usage ack` silences it for an hour.
2. **Outside the conversation.** While a rule fires the statusline tap prefixes
   your statusline with a red `⚠ usage: burn 12.3M/h`; `usage_notify_cmd` (your
   own config only) runs once per episode with the alert on stdin, detached,
   10 s at most.
3. **The human's stop.** `ant usage pause --all | --session <id> [--reason
   "..."]` denies every tool call of that session (or all of them, and every
   `ant claude-batch` call) until `ant usage resume --all | --session <id>`. Run both, and `ack`, from a
   terminal or with `!`: the agent may run none of them. `ant usage report`
   lists the session ids.

`usage_mode=block` brings back pause-by-deny: the burn, account and batch rules
deny every call until `ant usage ack`, and a raw `claude -p` is denied. A repo
may tighten to block; loosening comes only from your own file.

Thresholds come from your own `~/.claude/ant-usage/config` (`key=value`; the
only place a threshold may be loosened, `usage_mode=warn` or `usage_guard=off`
set, or `usage_notify_cmd` given) and from the repo's `.ant/config`, which may
only make one stricter:

| Rule | Default | Fires when |
|---|---|---|
| context | `usage_ctx_warn=250000` | the latest call carries more tokens of context than this: finish the current item, then hand over |
| burn | `usage_burn_pause=10000000` | the session's last 60 min used more units |
| account | `usage_week_pct_per_hour=5` | the seven-day % rose more points in the last hour, or reaches 100% within `usage_project_hours=5` at that pace and before the reset; optional: off until you set up the statusline tap, or with `usage_account=off` in your own config; a tap that stopped is said |
| lean | -- | a Bash `claude -p` lacks `--setting-sources user`, `--strict-mcp-config` or `--tools` (`ant claude-batch` is the preferred form) |
| batch | `usage_batch_pause=5000000` | every `ant claude-batch` call of the last 60 min, all jobs, used more units |
| fork | `usage_fork_ctx=100000`, `usage_fork=deny` | an `Agent` call with `subagent_type: "fork"` while the latest call carries more context than this: denied in both modes (`warn` alerts, `off` allows), unless its prompt has a line `ant-fork-ok: <reason, 20+ characters>` (recorded in `~/.claude/ant-usage/fork.jsonl`); the way out is a fresh agent whose prompt points at `ant brief`'s output |
| handoff | `usage_ctx_handoff=300000` | the latest call carries more context than this: write the status file (`ant brief --status`) and end; block mode denies every other call (a status*.md file, `ant brief --status`, reporting and one wait stay allowed); past it the context rule says nothing more |
| poll | `usage_poll_repeat=3` | the same wait or check this often in the last 10 calls on a context above `usage_ctx_warn`: an alert in both modes |
| dupmem | -- | a memory file loaded again from a second checkout of the repository: an alert in both modes |

Units are input-token equivalents, an estimate from API list-price ratios
(input 1, cache write 1.25, cache read 0.1, output 5), not the plan's own
accounting.

The guard catches accidental usage blowups. It cannot stop an agent running as
the same user that is trying to defeat it. In warn mode the only denies are
the user's pause, the agent acking, pausing, resuming or writing the
guard's state (`~/.claude/ant-usage/state`), and the fork rule. Writing the user config, the
installed plugin copy (under `~/.claude/plugins`) or `~/.claude/settings*.json`
is an alert in warn mode and denied in block mode. Files are matched by their
resolved path, never by spelling, and message text, heredoc bodies and
read-only commands are never read: a repo's own `.claude/settings.json`,
`package.json` or `usage_report.csv` are ordinary files. The plugin's copy
inside a repo stays editable, it is the one being developed. A repo's
`.ant/config` is read at most 64 KB, never through a symlink, and never before
the user's pause; `usage_notify_cmd` runs only from your own config file, when
it is yours and not group- or world-writable. Out of reach:
a command hidden in a variable, base64, an alias or a function, a python/perl
one-liner, a script that calls `claude` internally -- those are covered by
`ant claude-batch` and by a repo's own scan of its call sites, which stay hard.

The account's seven-day and five-hour % reach a hook only through the
statusline's input. To record them, wrap your statusline command:
`"command": "<plugin>/bin/ant usage statusline-tap --then '<your command>'"`.
The tap appends one snapshot line to `~/.claude/ant-usage/statusline.jsonl`
(trimmed at 1 MB), hands the same input to your command, and never fails the
statusline. Without it the account rule is off and the other rules work as before.
`ant usage report [--days N] [--session ID]` prints units, calls and context
per call by day and by session, per batch job, and the account series when
snapshots exist.

A scripted call goes through `ant claude-batch --name <job> --budget-calls N
--budget-tokens T [--tools X] -- <prompt>` instead of `claude -p`: it always runs
lean from a fresh temp directory with `--permission-mode dontAsk` (the given
tools pre-allowed, Read / Glob / Grep only under each `--add-dir`), stops a
call past `--timeout` (600 s), prints only the result text, logs each call's
usage to `~/.claude/ant-usage/batch.jsonl`, refuses the next call once the job's
budget is spent (exit 3, with the numbers), and halts the job when its first
call is over 20k units (`--max-call-tokens`): that call is the measurement, and
a lean call is a few thousand; resetting a halted job needs `--confirm-halt`.
A signal or a timeout kills the call's process group and settles its
reservation. Its overhead is about 50 ms per call.

## Requirements

bash 3.2+, git, POSIX awk/sed/grep/find. No jq or node. `ant usage` needs
python3 (standard library); without it the guard and the tap step aside. `detach.sh`
additionally needs a session of its own for the job (`setsid`) and default
signal dispositions (`env --default-signal` or perl); `scripts/probe.sh` asks
the machine end to end and `ant doctor` reports the answer.

A missing tool is never an error in a hook: without python3, without git, outside a
repository or outside Claude Code, the layer that needs it steps aside and the rest
goes on. `ant capabilities` lists which layers work here and what is done in place
of each one that does not; it always exits 0. For an agent other than Claude Code,
`skills/ant-mode/references/harness.md` maps the Claude Code names the skill uses.
