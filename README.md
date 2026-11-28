# ant-mode

A Claude Code plugin for evidence-first engineering. A SessionStart hook routes
every multi-file, design or unknown-cause task to the `ant-mode` skill; the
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

Start a new session. The hook prints the routing instruction and the path of
the `ant` command. Then, inside the repo you want to work on:

```sh
<plugin>/bin/ant init      # vendor the kit into scripts/, write .ant/config, install the hook
<plugin>/bin/ant doctor    # check the copy, the hook and this machine
```

Your own `CLAUDE.md` keeps precedence: put language, project facts and team
conventions there (`skills/ant-mode/templates/CLAUDE.project.md` is a starting
point).

## What is where

| Path | What |
|---|---|
| `hooks/` | SessionStart: `routing.md` + the `ant` path, under 2 KB; PreToolUse: `ant usage check` on every tool call |
| `skills/ant-mode/SKILL.md` | the loop, tiers, rules and what enforces each, under 11.5 KB |
| `skills/ant-mode/templates/` | a feature spec, gauntlet.conf, a project CLAUDE.md |
| `skills/ant-mode/references/workflow.md` | the loop in detail: layout, one change from find to commit, a bug whose cause is unknown, the two switches |
| `bin/ant`, `libexec/` | init, doctor, spec, change, evidence, gauntlet (lint, suggest), review (setup, plan, usage), stale, post-deploy, push-scope, record, usage (report, check, ack, statusline-tap), claude-batch, brief |
| `.ant/work/` (in your repo) | ignores itself (`ant init` writes its `.gitignore`; yours is never edited). A change's base, approval, skips, notes and EVIDENCE, and every log the kit writes (`.ant/work/logs/`, or `logs_dir=` in `.ant/config`). The feature specs and decisions are versioned; `scripts/commit.sh --change <name>` appends the approval, scenarios, verdict and decisions as trailers |
| `specs/features/*.md` | ant-mode's own Gherkin feature specs; the tests name their scenarios in `# @S-<feature>-NNN` comment tags. Revisions lines up to 0.9.3 were written before ant-mode moved here; the decision records they relied on were not carried over. This repo has no `.ant/config` yet, so nothing lints these specs here |
| `test/mutants/*.list` | the guards' own mutants: `kit/scripts/mutants.sh -f test/mutants/libexec.list -- bash test/ant.test.sh` (run a copy for `mutants-sh.list`; minutes, so not in `ci.sh`) |
| `skills/ant-mode/references/gauntlet.md` | layers per ecosystem (Rust includes miri), and what enforces each gauntlet rule |
| `skills/ant-mode/references/measure.md` | seven questions a measured number answers before it is evidence; one metric over many rounds |
| `skills/ant-mode/references/review.md` | the tier 3-4 review: models other than the author on one diff, the lead's four buckets, `review.md`; `ant review setup|plan`; `ant setup` for every setting a person decides |
| `kit/scripts/` | vendored into a repo by `ant init`: commit.sh + hook, logged.sh, detach.sh, mutate-check.sh, mutants.sh, probe.sh, a minimal precommit.sh, and their tests |
| `ci.sh` | every check this plugin must pass; last line `ant-mode ci: ALL PASS` |

The kit is copied into the repo rather than run from the plugin: the repo's
gate and CI call those scripts, and a script that lives in a plugin breaks
every caller the day the plugin is removed.

## Usage guard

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
| context | `usage_ctx_warn=300000` | the latest call carries more tokens of context than this |
| burn | `usage_burn_pause=10000000` | the session's last 60 min used more units |
| account | `usage_week_pct_per_hour=5` | the seven-day % rose more points in the last hour, or reaches 100% within `usage_project_hours=5` at that pace and before the reset; needs the statusline tap, else "unavailable" |
| lean | -- | a Bash `claude -p` lacks `--setting-sources user`, `--strict-mcp-config` or `--tools` (`ant claude-batch` is the preferred form) |
| batch | `usage_batch_pause=5000000` | every `ant claude-batch` call of the last 60 min, all jobs, used more units |
| fork | `usage_fork_ctx=100000`, `usage_fork=deny` | an `Agent` call with `subagent_type: "fork"` while the latest call carries more context than this: denied in both modes (`warn` alerts, `off` allows), unless its prompt has a line `ant-fork-ok: <reason, 20+ characters>` (recorded in `~/.claude/ant-usage/fork.jsonl`); the way out is a fresh agent whose prompt points at `ant brief`'s output |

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
statusline. Without it the other rules work as before.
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
