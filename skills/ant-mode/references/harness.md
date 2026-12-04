# Outside Claude Code, or with a tool missing

The skill uses Claude Code's names. In another agent, or where a tool is missing, map each name with the table below. `ant capabilities` says which layers work here; it never fails. The table's shape (a name on the left, its stand-in on the right, one line for a step that has none) follows pstack's Claude Code adapter.

When a step has no stand-in, put one line in your reply and go on to the next step. Do not stop, ask, or retry:

`Skipped here: <step>. <reason>.`

A skipped step is reported as not run. It is never reported as passed.

## Names

| Claude Code | Elsewhere |
|---|---|
| The `SessionStart` routing (which tasks load the skill, where `ant` is) | Nothing runs at session start. In a repository with `.ant/config`, read `SKILL.md` when the task matches its description; elsewhere when asked; `ant` is `<this plugin>/bin/ant`. |
| The `PreToolUse` usage guard (the `ant-usage` plugin) | Nothing watches the session. Before a batch or a long job, measure one call and multiply. `ant usage report` reads Claude Code transcripts only. |
| The `Stop` reminder | Run `ant pending` before you end, where a review budget is set. |
| The `Agent` tool with `ant-worker` or `ant-reviewer` | The agent's own sub-agent, started from the same brief (`ant brief`). No sub-agents: a fresh session per phase, with the brief as its first message. |
| A fork (`subagent_type: "fork"`) | Do not copy the context into a helper. Write the brief instead. |
| Reviewers `ant review plan` names | Start the ones this agent can reach. One it cannot reach is a known limit in the report, with its name; do not replace it silently with the author. |
| `AskUserQuestion` | Ask in plain text, one question, and wait. |
| `/compact`, the hand-over point | The agent's own way to shorten its context; with none, hand over: `ant brief --status`, then a fresh session. |
| `ant claude-batch` | Needs the claude CLI. Without it: the agent's own headless mode, one measured call first, a stated cap on calls. There is no ledger, so say so. |
| `CLAUDE.md`, `.claude/` | The agent's own instruction file (`AGENTS.md`) and settings folder. User instructions there win over the skill, as in Claude Code. |
| `/ant-mode`, `/antchup` | Read `skills/ant-mode/SKILL.md` or `skills/antchup/SKILL.md` and follow it. |

## Tools

| Missing | What refuses | In its place |
|---|---|---|
| git, or no repository here | `ant spec`, `change`, `evidence`, `record`, `doctor`, `status`, `scripts/commit.sh` | The skill's loop by judgment: spec the behaviour in the reply, test first, run the project's own checks. Each step whose command could not run is listed as not run. |
| python3 | `ant usage`, `ant backlog`, `ant pending`, `ant claude-batch`, a review budget | The hooks let the session through. Rank the backlog by hand with `references/backlog.md`. |
| `timeout` and `gtimeout` | nothing | Commands a repository configures run with no time limit. |
| bash | every `ant` command | Only the method is left: every "Enforced by" row in the skill is judgment here. Say that once, at the top of the report. |
