# Orchestration: fresh agents, status files, hand-overs

An agent pays for its whole context on every call. Cost therefore grows with the square of an agent's life: a change agent that lives for days, at a median context of hundreds of thousands of tokens, spends most of its budget re-reading what it already read. Waiting is the same cost with no work in it: every poll re-reads the whole context. This file is how the work is split so that no agent lives long.

## One fresh agent per phase

- A change runs as phases -- **implement**, **evidence**, **land** -- and each phase is one fresh agent (`ant-worker`), started from a brief file (`ant brief > <scratchpad>/brief-<task>.md`, plus the task's own lines) and ended with a status file. Reviews are fresh agents too (`ant-reviewer`), one per round.
- The orchestrator (the session that starts agents) keeps the plan and the status files, not the work: it reads a status file and starts the next phase.
- **A worker that ends unfinished is sent back** where `.ant/config` says `stuck_hook=on` (feature stuck-hook): the SubagentStop hook, from files alone, sends it back at most `stuck_hook_max=` (3) times while its own `detach.sh` job has a `.pid` and no `.rc`, or its status file's first line is not `LANDED <sha>`, `BLOCKED <why>`, `READY` or an `ant brief --status` hand-over -- never while a background task of its own will wake it. The orchestrator runs `ant workers` (read-only) to see which worker went quiet or ended with its job still running.
- **Never resume a multi-day agent.** Resume means a fresh agent started from the last status file. The old agent's context is the cost, not an asset.
- **A lock or a queue wait ends the run.** A phase that must wait for a shared resource (the mainline, a test slot, a deploy) writes its status file and ends; the orchestrator starts a fresh lander when the resource is free. Never poll a lock from inside a large context.
- Long jobs run in the background with a completion notification, or as one long blocking wait (`scripts/detach.sh wait <name> <secs>`, a loop that ends on the condition) -- never a check every few calls. The usage guard's poll rule names the same wait or check repeated on a large context.

## Landing several changes in a row

On one host, with several changes ready, the lander works a queue:

1. **One heavy job at a time** -- evidence, mutants, ci, e2e, deploy. Two at once slow each other, and a timing layer goes red on load alone.
2. **Per change, in order:** rebase onto the mainline only if the merge-base moved. If the change's EVIDENCE.md names this exact source tree with a PASS, reuse it (`ant verdict`); do not rerun. Else run `ant review lint <name> --tier N` until it is clean (it lists every record error at once, in under a second), then `ant evidence`.
3. **Claim the mainline, land, release the claim.** Remove the worktree as a separate step, after the land has succeeded: a removal chained after a land that was refused deleted the worktree and its evidence with it.
4. **Anything that edits a tracked file after evidence goes in before it** -- a registration stamp, a count in a shared file. Edited after, the land refuses the changed tree and the evidence runs again.
5. **No hand-merged counts in a shared file.** A summary line that every change edits conflicts on every rebase; generate it, and let a check (`ant backlog check`) say when it is stale.

## The hand-over

Past `usage_ctx_handoff` tokens of context per call (default 300000) the usage guard's handoff rule tells the agent to hand over; in `usage_mode=block` it denies every other call. Before it, past `usage_ctx_warn` (default 250000), the context rule warns: finish the current item, then hand over -- an agent told to stop only at the hand-over point is usually mid-item there and overshoots it. Handing over is:

1. `ant brief --status > <scratchpad>/status-<task>.md` -- the template: goal, decisions, files touched, open items, the exact next step;
2. fill it in, so that a fresh agent can act on it without this context;
3. end the run and report the status file's path.

What stays allowed past the point: writing or reading a `status*.md` file, `ant brief --status`, SubagentHandback or SendMessage to report, and one wait or check for a job already running (its result goes into the status file; the same one again is denied). One long blocking wait is never polling.

## Compaction: the plugin's agents

A 1M-window model auto-compacts only near its window (about 967K): every long agent runs that far first. The plugin's agents -- `agents/ant-worker.md` and `agents/ant-reviewer.md` -- set `autoCompactWindow: 300000` in their frontmatter (Claude Code 2.1.296 and later), the default of `usage_ctx_handoff`, so a compaction, if it comes before the hand-over, comes at the same point. A lower `usage_ctx_handoff` is matched by setting `CLAUDE_CODE_AUTO_COMPACT_WINDOW` to the same number: the lowest of the two wins. The agent files are not generated per repository: their 300000 stays fixed. `ant usage report --attribute` lists each compaction with the context before it.

## Seeing where it went: `ant usage report --attribute`

By role (a subagent's role read from its first prompt), by step (the tool each call issued), by the context at the call, memory loaded twice from two checkouts, the wait/poll share and compactions. Prices are the user's: `usage_price_<family>=<input>,<output>,<cache read>,<cache write>` (US$ per million tokens) with `usage_price_source=<where and when read>` in `<claude dir>/ant-usage/config`; without a source line no price is used.

## Two checkouts, one memory

An agent that touches a main checkout and a worktree of the same repository loads each memory file (CLAUDE.md, nested rules) once per checkout, and both copies stay in its context for every later call; skill listings can be duplicated per sibling checkout too. Start the agent with its working directory in the worktree and keep it out of the main checkout. The usage guard's dupmem rule names a second load. A path-scoped `.claude/rules` file whose body is only `@imports` loads only those lines -- the import is not expanded; `ant doctor` names such a file.

A worktree's gate can be green on another tree's code: a gate that runs through a shared container (`docker compose exec`), a service or a fixed path checks what that sees, often the main checkout. Declare a canary in the committed `.ant/config`, `gate_canary=<path>|<line>` (a new file the gate checks and one line it must reject, e.g. `gate_canary=backend/_ant_gate_canary.py|import os  # unused: F401`), and run `ant doctor --gate-canary` once in a new worktree, before its first evidence: doctor runs the gate once as `scripts/commit.sh` does and requires it green (a gate red on any tree would prove nothing), then plants the file, runs the gate again, removes the file on every exit path, and names a gate that stayed green as a problem. It runs the whole gate, so plain `ant doctor` only says whether one is declared; it runs only in a linked worktree of a trusted repository. The line is inline, never a committed file: a committed bad file would be checked by the same gate and turn every commit red.
