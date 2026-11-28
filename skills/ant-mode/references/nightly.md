# Nightly: an optional run of what no gate runs

`ant nightly` is a module a repo turns on; it is off by default, and an unconfigured repo runs nothing. It is **additive**: it runs only what no per-merge or per-deploy gate runs (whole-repo mutants, UI-walk replays, flaky-test detection, dependency drift, a stale-backlog check), and it never lowers, skips or replaces a gate. A lighter merge gate "because the night will catch it" was weighed and rejected: most merges are tier 3-4 and need their full verdict anyway.

## First use: ask, then write

When the user asks for a nightly run, or `ant nightly status` says `unconfigured`, ask with **AskUserQuestion**, one question each, before writing anything:

1. **Enable it?** Default no. No means `ant nightly set nightly=off` and nothing more.
2. **When, and what skips a night?** A start time (`nightly_time=HH:MM`, default 02:30). Skip rules are the project's `conflict` entries in `.ant/nightly.conf`: a command that exits 0 while a conflicting job runs -- an evidence run, a deploy, an eval freeze, a lock file. A checkout with uncommitted changes to tracked files is always a skip.
3. **What runs?** The layers (`nightly_layers=`, default all of `.ant/nightly.conf`'s `layer` entries; every `replay` runs every night); the UI walks and how many agent walks a night (`nightly_walk_max=`, default 3).
4. **Where should a red or skipped night go?** Multi-select: none / session-start line / phone push / Slack / Telegram / Discord / Email / other (`nightly_notify=`, comma-separated; `nightly_notify_on=red` or `always`). Each channel's secret goes in **the user's** `~/.claude/ant-mode/secrets` (mode 600), never in the repo; tell the user which key to add and let them add it.
5. **A bisect+fix agent on a red night?** Default no. Yes needs a per-night cap (`nightly_fix_cap_tokens=` and/or `nightly_fix_cap_usd=`) and a `fix` entry in `.ant/nightly.conf`.
6. **Who merges a fix?** Nobody automatic -- the only answer (`nightly_merge=nobody`): the agent leaves a branch `nightly-fix/<date>` and a report, a person merges.

Then `ant nightly set <key>=<value> ...` (validated, all or none), `ant nightly status` to show them back, and `ant nightly schedule` for the crontab line, which the user installs.

| Channel | Key(s) in ~/.claude/ant-mode/secrets |
|---|---|
| session-start | none -- the SessionStart hook prints the latest night when it is not green |
| push | `NTFY_URL` (an ntfy topic URL, or any https URL that takes a text POST) |
| slack | `SLACK_WEBHOOK_URL` |
| telegram | `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` |
| discord | `DISCORD_WEBHOOK_URL` |
| email | `EMAIL_TO` (sent with `mail` or `sendmail`) |
| other | `OTHER_NOTIFY_CMD` (gets the message on stdin) |

## The project's part: `.ant/nightly.conf`

```
layer | mutants | kit/scripts/mutants.sh -f .ant/mutants -- make test
layer | flaky | make test-random-order REPEAT=5
replay | login | npx playwright test e2e/walks/login.spec.ts
walk | settlement | <the agent walk of one journey, e.g. an ant claude-batch call>
walk-paths | settlement | ^(app/billing|frontend/app/platform/settlement)/
conflict | deploy | test -e logs/deploy-chain/lock && echo deploy chain running
fix | agent | <a command that reads $ANT_NIGHTLY_BRIEF and works on $ANT_NIGHTLY_BRANCH>
```

## What it always does

- Writes `<logs_dir>/nightly/<date>/REPORT.md` and a one-line `VERDICT` every night it runs: `GREEN`, `RED` or `SKIPPED (<reason>)`. A night that ran nothing is red.
- Writes a night no run recorded as `SKIPPED (no run recorded)` the next time it runs; two skipped nights in a row add `ESCALATED` and go to every chosen channel.
- **UI walks.** Every `replay` (a deterministic script, no tokens) runs every night. An agent `walk` runs when its `walk-paths` changed since the last green night (every walk when there is none yet), or on its seventh of the week, so each journey is walked at least weekly; at most `nightly_walk_max=` a night, the rest listed as left out. A passing agent walk is proposed for conversion into a replay.
- **The fix agent** (when on, on a red night): one run, in a worktree the runner adds on `nightly-fix/<date>` (the branch is kept, the worktree removed), with `ANT_NIGHTLY_BRIEF` (the red layers, the last green commit to bisect from, the rules), `ANT_NIGHTLY_BRANCH`, `ANT_NIGHTLY_CAP_TOKENS`, `ANT_NIGHTLY_CAP_USD`, under `nightly_fix_timeout_min=` (60). It merges nothing; if any ref other than `nightly-fix/*` (tags and remote-tracking refs too), a remote's branch or tag, the checkout's HEAD or tracked files, or `.ant/config` / `.ant/nightly.conf` changed, the night is red and says which. That is detection after the fact: the agent runs as the user, so give it a checkout whose remote has no push access if pushing must be impossible.
- **What the checks are, and are not.** The fix agent runs as the same OS user as the runner, the user's shell and every repo on the machine. Everything above **detects** what it changed -- refs, remotes, the checkout's files (only the logs left out), git hooks and config, the runner's own snapshot and marker -- after it ran; none of it **contains** the agent. An agent that wants to can read the secrets file, write outside the checkout, or undo its traces in ways a same-user check cannot see. Real containment is a separate OS user or a container with only its worktree mounted and no push credentials; ant-mode does not build that. Concretely: the checkout check compares change times against a start time the runner holds in memory, and anything the agent leaves running in its process group is reported and stopped -- but a child that calls `setsid` or forks twice leaves that group, and an agent can always write outside the checkout. Turn the fix agent on only for an agent you would let work in your account unwatched for an hour.
- The session-start line carries only a date, an outcome word and a count -- never a reason text the project's commands wrote -- and reports are read only when they are this user's, not symlinks, not tracked by git, and not dated after today.
