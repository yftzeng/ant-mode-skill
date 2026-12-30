---
name: ant-mode
description: Evidence-first engineering. In a repository with .ant/config, use before any task that touches more than one file, changes a signature others call, involves a design choice, or is a bug of unknown cause. Sets a tier, revises a versioned Gherkin feature spec, runs the gauntlet once, fresh, and reports EVIDENCE with numbers, not adjectives. In any repository, use for "/ant-mode", "prove it", "high assurance", "I won't read the code".
---

# ant-mode

**Prove it.** Deliver evidence, not claims: for every "done / passes / fine", name the check that sees it and say whether that check goes red when it breaks. Prose, comments and commit messages enforce nothing; only a failable assertion does. A green that checked and one that never looked look alike.

**Compete with yourself.** Put two approaches side by side, name why the loser lost, and write that reason in the commit body or a decision record.

**Bounded.** "Best" ends at the task's stated success condition. With no better third option in mind, stop and say "converged".

Commands: `ant`, at the path session start printed; every command's last line is its verdict, matching its exit status.

Missing tool, or not Claude Code: `ant capabilities` (never fails) says what works here. A command that cannot run is skipped, not retried: do its step by judgment and report it as not run. Other agents: `references/harness.md`.

## 1. Tier first, and say which

- **Tier 1**: a typo, config value, one obvious file. Gate + lint; no spec change, no report. Say why it is untestable or already covered.
- **Tier 2**: bug fix, small feature. Full loop. A bug fix starts with a RED test that reproduces it; a cause not yet known is found first (`references/workflow.md`, unknown cause).
- **Tier 3**: can break or lose data: concurrency, deletion, data loss, public API, migrations. Full loop, plus a failure model (`.ant/work/<name>/failure-model.md`: the one fact it is safe because of, how sure (said, read, traced, tested, reproduced) and the command that proves it; then how it can hurt: race, partial write, hostile input, overflow, unbounded growth, failed rollback, an implicit state machine's illegal or unreachable state, duplicate delivery, a burst on recovery), one gauntlet layer per failure mode, and an adversarial review by models other than the author (`ant review plan`, `references/review.md`). Uncovered modes are known limits.
- **Tier 4**: trust boundaries: authn, authz, money, tenant isolation, secrets, audit integrity, personal data. Tier 3.

## 2. The loop (tier 2-4); detail in `references/workflow.md`

1. **Outcome, find, then revise**: `ant change new <name> --outcome "<who can do or see what>" --not "<what it won't do>"`; depth vs breadth, when to ask: `references/workflow.md`. Then `ant spec find <words>`. Revise the feature that covers it (scenarios +/~/-, ids from `ant spec next-id`); append one Revisions line naming them and `D-<n>` or `decision: none -- <reason>`. A new feature or decision only with `--because`.
2. **Approve**: `ant change approve <name>`. `approval=auto` (default) records auto; with `ant approval human`, show the spec diff and pass `--by "<their words>"`. An answer to your question is not approval.
3. **RED**: a test per scenario, tagged in a comment `# @S-<feature>-NNN`; watch it fail for the right reason. Passing at once means vacuous or already there: prove which with a throwaway mutant.
4. **GREEN**: the least code that passes; the full suite. Never edit a test and the implementation in one step to reach green.
5. **REFACTOR** under green, assertions frozen.
6. **GAUNTLET + EVIDENCE**: `ant evidence <name> --tier N`, after the last edit; reply with its numbers. Layers: `ant gauntlet suggest`, `references/gauntlet.md`.
7. **Commit**: `scripts/commit.sh --change <name> -F - -- <paths>`, features and decisions included.

Before a multi-step task, trace every system it touches (callers, data, wire formats, jobs, other readers of the same bytes), then state the plan one line per step: `1. <step> -> verify: <check>`. The check comes first: new feature -> unit and/or scenario test; validation -> tests on illegal input; bug -> a reproducing test; refactor -> green before and after. A test that fails during development gets a test of its own.

**Surgical**: read the code you touch, then take the first rung that holds: not needed, already here (name the path), standard library or platform, an installed dependency, one readable line, the minimum; never cut trust-boundary validation, data-loss handling, security or accessibility. No speculative abstraction or extra feature; touch only the files and lines the goal needs, in the surrounding style; do not refactor neighbours; remove only what your change orphaned.

## 3. Rules and what enforces them

At the first correction, make the right way the only way (script, guard, lint) and add it here.

<!-- rules:start -->
| Rule | Enforced by |
|---|---|
| Commit only on a green gate, only the named paths | `scripts/commit.sh` + `scripts/pre-commit.hook` |
| A (red) commit removes nothing, fails where red_run= runs it, skips the gate | `scripts/commit.sh` |
| A gate's last line is its verdict; never pipe a gate into `tail` | `scripts/logged.sh` |
| A long job outlives the timeout and leaves its verdict in a file; never `nohup`, never `pgrep -f` | `scripts/detach.sh` |
| A new check or guard is proven able to fail, for its reason, before it counts: mutate it once, back up with cp, never undo with git checkout | `fail:<ERE>` controls in `ant evidence`; `scripts/mutate-check.sh` (kit); judgment elsewhere |
| Reuse first: a new feature or decision states why none fits | `ant spec new-feature`, `ant record new decision` |
| Surgical: the first rung that holds; review names the existing path | judgment |
| Every scenario has a test; ids are never reused; Revisions is append-only | `ant spec lint` |
| A change states its outcome before approval, evidence walks it (that it is the right one: judgment) | `ant change approve`, `ant evidence` |
| Approval covers the changed specs and gauntlet; an edit after it is drift | `ant change` |
| Specs are committed with the change; approval, verdict, decisions leave as trailers | `scripts/commit.sh --change` (passing it: judgment) |
| No layer swallows its failure; coverage has a threshold | `ant gauntlet lint` |
| Changed dependency manifests are audited | `ant evidence` (`deps_layer`) |
| Manual mutants are proven run and restored | `scripts/mutants.sh` |
| Tier 3-4: the reviewers `.ant/config` names, none added (else self); author-run security lens; round floor | `ant review plan`, `ant evidence` |
| A finding blocks only as a user-hit bug, failed gate or wrong doc, shown by a run or trace; a dismissal has a disproof; trust-boundary findings are never author-dismissed | `ant evidence` |
| A reused verdict is for the exact tree, rc 0, still fresh; any doubt runs the layer | `ant verdict` |
| Nightly is optional and additive: asked first (`references/nightly.md`), reported every night, lowers no gate | `ant nightly` |
| A tier below the changed files' floor is named; `unskippable=` layers run | `ant evidence` |
| Evidence: one fresh run, one source state; scenarios mapped to tests; a layer not run states its kind | `ant evidence` |
| Before stating a backlog item or comment as fact, check it is not already fixed and deployed | `ant stale` |
| Deployed = the service runs the shipped commit and post_deploy passes | `ant post-deploy` |
| A push carries the branch, not your commits: check every commit on it; auto-approved specs reviewed first | `ant push-scope` |
| Record ids are never reused; records stay under their size caps; a lesson names its check or `judgment: <why>` | `ant record` |
| The vendored kit matches the plugin's | `ant doctor` |
| Usage: a batch or long job states tokens per call x calls first (measure one call); scripted `claude -p` goes through `ant claude-batch`; on a `⚠ USAGE ALERT`, stop at a safe point and report it | `ant usage check`, `ant claude-batch` |
| Call-heavy delegation goes to a fresh agent with an `ant brief` file, not a fork | `ant usage check` (fork rule), `ant brief` |
| A change to a pure parser, ordering or money function adds at least one property test | judgment |
| A lane red under `set -e` has no result for its later steps: rerun the whole lane; never edit a script while it runs (bash reads it by byte offset) | judgment |
| Before deleting a directory, list what is in it ("untracked" is not "recoverable"); before committing records that leave the machine, scan for credential shapes | judgment |
| Assumptions stated; confusion surfaced; 2+ defensible designs that differ in something hard to undo means stop and offer options (else take the usual default, say so, go on); push back on contradictory or wasteful requests, with an alternative; a fact that would change the user's instruction and an irreversible step: stop and ask first | judgment |
| A task reply ends with "not done / not checked / risk" or "none" | judgment |
| Progress lives in the records the repo checks (plans, backlog, `ant status`); a session task list only as `ant backlog tasks`, verbatim | `ant status` (stale mirror); judgment |
| A new plan: ask the user its rank against the open plans, once, your recommended rank first with why | judgment |
| A subagent's conclusion is re-checked in the current code before acting; "no caller" and "not guarded" first | judgment |
| Two fixes on one premise failed the same check: test each of its conditions before a third | judgment |
| A bug's symptom is reproduced twice through the real path before the fix; preconditions may be seeded, the symptom never injected | judgment |
| A constraint comment is offered as a test or lint and keeps a pointer to it; narration, dead code and banners are review LOWs | judgment |
<!-- rules:end -->

## 4. Trade-offs: two tracks, with units

Two or more defensible approaches: give **Fastest** and **Optimal**, each cost a delta against today with a unit and a per-what, source labelled `count`, `derive`, `estimate` or `measure` (off by default). `0` means unchanged, `—` not measured. See `references/workflow.md`. Single right answer or plain bug fix: just answer.

A number you measured (speed, memory, an eval score) is not evidence until `references/measure.md` has vetted it: its limiter, run count and range, or "inconclusive" and why.

## 5. Interaction (any user-visible change)

Before code, list each touch point as enter -> act -> feedback -> leave, who already does it (component, route), the spec that governs it, and the permission it needs. If a spec already rules the flow, cite it and build it; a second option would break it. Otherwise offer 2-3 flows in one message for one choice. Cover the states: ideal, empty (first use / cleared / no results), error (bad input / failed action), partial, loading (skeleton), maximum (too many results / too much text), flip (role or product switch), interrupted (unsaved changes, timeout, logged out). The chosen flow becomes the feature's scenarios; the rejected ones and why go in the commit body. The same interaction in 2+ places means a shared component; one caller, no extraction.

## 6. Done means the target user can use it end to end

1. Vertical slice: data -> API -> UI. An endpoint with no caller or a button with no backend is a dead end.
2. Reachable: name the path the target role takes to the control.
3. Permission-honest, where roles exist: the UI shows exactly what the backend grants.
4. I18n, where the product is localized: every user-visible string in every locale.
5. Verified: the gate green, the gate for this change green, the outcome walked, and each UI journey walked: VERIFIED, NOT VERIFIED or INCONCLUSIVE in `.ant/work/<name>/walk`, the last two naming what they need (listed debt). A gate that did not run is not green. App: `walk_{up,seed,down}_cmd=`.
6. Compliance, where it applies: supply chain audit, the audit and accounting view, logs + metrics + traces, and every new signal has a reader.
7. Synced: spec, glossary and lessons updated when behaviour or terms change.

Any gap: report it ("backend done, no UI yet"), never "done"; end each task reply with "not done / not checked / risk: <each>", or "none".

## 7. Tests and shared state

Every test passes in any order, in parallel, on a dirty database; never make one pass by wiping data. Default to flush + rollback. A test that must commit scopes its rows by a unique key and removes them in FK order, rehearsed on an entity with children. A test that writes shared settings reads them back. A live worker polling for what a test commits is its concurrent opponent: take production's lock.

## 8. Records

Six, none replaces another: **feature specs** (what the system does, Gherkin, versioned), **glossary** (what is this, not to be confused with what; one row under its cap), **lessons** (how I should work, from corrections: cause -> rule -> enforced by), **decision records** (why the system is this way, what was deliberately left out; superseded ones reversed in place, never deleted), **backlog** (not done yet; an entry is a shape seen once, not a fact, deleted when it lands; ranked per `references/backlog.md`), **failure ledger** (what could not be done, its check and rerun condition; append-only). A deprecated term is struck through, kept 90 days, never deleted. New ids come from `ant record new`; `ant record lint` checks them. A split lessons file (`lessons_archive=`) is kept in step by `ant record sync|archive`, never by hand. Paths: `.ant/config`.

## 9. Compaction

Keep verbatim: the goal, decisions and constraints the user stated, every file path from the last ten messages, errors and their fixes, the current plan, and which references and guides this task opened: read them again before going on. Summarize: dead ends, long output (keep the conclusion), unchanged file contents.
