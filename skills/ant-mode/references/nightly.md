# Nightly: an optional run of what no gate runs

`ant nightly` is a module a repo turns on; it is off by default, and an unconfigured repo runs nothing. It is **additive**: it runs only what no per-merge or per-deploy gate runs (whole-repo mutants, UI-walk replays, flaky-test detection, dependency drift, a stale-backlog check), and it never lowers, skips or replaces a gate. A lighter merge gate "because the night will catch it" was weighed and rejected: most merges are tier 3-4 and need their full verdict anyway.

## First use: ask, then write

When the user asks for a nightly run, or `ant nightly status` says `unconfigured`, ask with **AskUserQuestion**, one question each, before writing anything:

1. **Enable it?** Default no. No means `ant nightly set nightly=off` and nothing more.
2. **When, and what skips a night?** A start time (`nightly_time=HH:MM`, default 02:30). Skip rules are the project's `conflict` entries in `.ant/nightly.conf`: a command that exits 0 while a conflicting job runs -- an evidence run, a deploy, an eval freeze, a lock file. A checkout with uncommitted changes to tracked files is always a skip.
3. **What runs?** The layers (`nightly_layers=`, default all of `.ant/nightly.conf`'s `layer` entries; every `replay` runs every night); the UI walks and how many agent walks a night (`nightly_walk_max=`, default 3).
4. **Where should a red or skipped night go?** Multi-select: none / session-start line / phone push / Slack / Telegram / Discord / Email / other (`nightly_notify=`, comma-separated; `nightly_notify_on=red` or `always`). Each channel's secret goes in **the user's** `~/.claude/ant-mode/secrets` (mode 600), never in the repo; tell the user which key to add and let them add it.
5. **A bisect+fix agent on a red night?** Default no. **Only offered when question 4 chose a channel that cannot be retracted: Slack, Discord or email** (or `other`, on the user's word that its command delivers off this machine before it exits). Tonight's RED is sent there before the agent starts, and a message that left through one of those cannot be taken back with what the secrets file holds. Telegram and ntfy may be added and get everything, but alone they do not qualify: the bot token or the topic URL in the secrets file can delete what was sent. With only Telegram, ntfy, the session-start line or none, say so plainly and keep the fix agent off -- the replays, the report and the notifications stay available. Yes needs a per-night cap (`nightly_fix_cap_tokens=` and/or `nightly_fix_cap_usd=`) and a `fix` entry in `.ant/nightly.conf`. `ant nightly set` refuses `nightly_fix=on` without such a channel, refuses a channel whose key is not in the secrets file, and refuses to take the last qualifying channel away while the agent is on; turning things off (`nightly=off`, `nightly_fix=off`) is always accepted. Recommend `nightly_notify_on=always` with a fix agent: a green message every night makes a missing one the alarm.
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
| other | `OTHER_NOTIFY_CMD` (gets the message on stdin). It counts as external, for the fix agent too, only on your word: a local log, a desktop notification or a queue in your home directory is not off this machine |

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
- Writes a night no run recorded as `SKIPPED (no run recorded)` the next time it runs (a night that started and did not finish is RED instead); two skipped nights in a row add `ESCALATED` and go to every chosen channel.
- **UI walks.** Every `replay` (a deterministic script, no tokens) runs every night. An agent `walk` runs when its `walk-paths` changed since the last green night (every walk when there is none yet), or on its seventh of the week, so each journey is walked at least weekly; at most `nightly_walk_max=` a night, the rest listed as left out. A passing agent walk is proposed for conversion into a replay.
- **The fix agent** (when on, on a red night): one run, in a worktree the runner adds on `nightly-fix/<date>` (the branch is kept, the worktree removed), with `ANT_NIGHTLY_BRIEF` (the red layers, the last green commit to bisect from, the rules), `ANT_NIGHTLY_BRANCH`, `ANT_NIGHTLY_CAP_TOKENS`, `ANT_NIGHTLY_CAP_USD`, under `nightly_fix_timeout_min=` (60). It merges nothing; if any ref other than `nightly-fix/*` (tags and remote-tracking refs too), a remote's branch or tag, the checkout's HEAD or tracked files, or `.ant/config` / `.ant/nightly.conf` changed, the night is red and says which. That is detection after the fact: the agent runs as the user, so give it a checkout whose remote has no push access if pushing must be impossible.
- **The guarantee: tonight's RED leaves the machine before the fix agent starts.** It goes to every external channel: "nightly D: RED (...) at C -- its layers failed and the fix agent is starting; this night stays RED: this runner never sends GREEN for a night the fix agent ran -- a GREEN for D at C is not from it". The agent starts only if Slack, Discord or email (or `other`) took it. A message that left through one of those cannot be taken back with the secrets file's credentials; a Telegram or ntfy copy can be deleted by the bot or topic URL that sent it. The runner never sends GREEN for a date a fix agent ran for (its brief or its `nightly-fix/<date>` branch is there), so a GREEN for that date is not the runner's. The secrets file is read once, at the start of the run, and that copy is used for every message of the night; a change to it, or to `~/.curlrc`, while the agent ran is named and red. Everything below runs on this machine as the same user as the agent, and is a second line it can reach.
- **Second line: a red night does not turn green by itself at the same commit.** A night whose layers pass at the commit the last night that ran was red at (tonight's own earlier run included) is reported RED: "unchanged commit, red before -- a flake, or something outside the tree changed". The commit is read from the VERDICT line, which the runner writes from memory, and COMMIT is written again after the agent. It holds only while no commit is made: any commit clears it -- yours, or one a child the agent left behind makes -- and it reads files on disk, which a same-user agent can rewrite.
- **Second line: the night's own record is written first.** Before the fix agent starts, tonight's VERDICT and REPORT.md are written as they stand (RED, "the run did not finish"); after it, tonight's directory is repaired and named if it was removed, made read-only or had VERDICT replaced, and VERDICT and REPORT.md are removed and written again. A night that started (its directory, or its `nightly-fix/<date>` branch) and wrote no verdict is RED "started and did not finish", never "no run recorded". An agent that kills the runner and writes the record itself can still make the disk read green; the session-start line shows what the disk says.
- **Second line: what the file checks are, and are not.** The fix agent runs as the same OS user as the runner, the user's shell and every repo on the machine. The checks **detect** what it changed after it ran -- refs and remotes, the checkout's files (untracked, ignored, `.ant/work` and the logs included; only tonight's FIX-REPORT.md, the fix log and tonight's directory entry left out), git hooks and config, the runner's temp directory -- by comparing change times against a start time the runner holds in memory, and anything left running in the agent's process group is named and stopped. None of it **contains** the agent: a child that calls `setsid` or `setpgid` (`set -m` in its command is enough) leaves the group, the agent can stop the runner itself, read the secrets file, or write outside the checkout. A find without `-cnewer` (BusyBox) is detected and the night is red rather than silently unchecked. Real containment is a separate OS user or a container with only its worktree mounted and no push credentials; ant-mode does not build that. Turn the fix agent on only for an agent you would let work in your account unwatched for an hour.
- The session-start line carries only a date, an outcome word and a count -- never a reason text the project's commands wrote -- and reports are read only when they are this user's, not symlinks, not tracked by git, and not dated after today.

## What no check here closes

These are documented residuals, LOW by the rule set on 2026-11-29: a same-user agent that **actively uses the notification credentials** -- reads the secrets file and sends, edits or deletes messages with the webhook, bot token or mail account, or rewrites the channel configuration -- is out of reach of anything the runner can do, because the runner and the agent are the same OS user. Only an OS-level sandbox, in which the agent cannot read the secrets file or reach the webhooks, would close this class; ant-mode does not build one.

- **Kill, then edit.** An agent that kills the runner after the provisional RED left, and then rewrites the secrets file or `~/.curlrc`, changes where the *next* night's messages go; no check of tonight's run sees it, because tonight's run is gone. The RED for tonight has left. `nightly_notify_on=always` makes a missing message the alarm; a heartbeat sent by something else (a monitor that expects one message a night) does the same from outside.
- **A later message in the runner's voice.** The agent can send "GREEN" for the night through the same webhook; the provisional says the night stays RED and that such a GREEN is not the runner's.
- **Telegram and ntfy.** Their copies can be deleted with the same token or topic URL; that is why they do not qualify alone.
- **`other` and local mail queues.** "Sent" means the next hop accepted it; when that hop is this machine (a log file, `msmtpq`, a command that backgrounds its sender), the agent can empty it.
- **What curl and mail find on PATH, and other dotfiles.** `curl -q` keeps `~/.curlrc` out; a shim earlier on cron's PATH, `~/.mailrc` or ant-mode's own files are the user's and the agent's alike.
- **The nightly-fix branch is a hint, not a record.** The gap filler takes a `nightly-fix/<date>` branch as "it ran"; the agent can delete it, and a user who wipes the reports (`git clean -xdf`) gets those nights announced as "it ran: its record is gone".
- **Recovering from a real flake needs a commit.** A re-run of a red date at the same commit stays RED, and so does a date a fix agent ran for; an empty commit saying why clears the next date.
