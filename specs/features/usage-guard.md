# Feature: usage guard

A long job that burns through the plan's quota should be noticed while it runs, not after the weekly limit has been hit. On 2026-11-09 one long interactive Claude Code session carried 410-590k tokens of context per call and was 77.9% of an account's weekly usage (weighted); a batch of 316 `claude -p` calls started inside a repo loaded ~136k tokens of project context each (6.4%, a same-day spike) and tipped the weekly limit. Nothing warned. Who relies on it: the operator, who wants every task to watch for usage spikes, warn, and pause with the evidence and the remedies, as part of the process rather than a lesson.

Two layers and a human stop (the user's decision, 2026-11-09: false denies are hard to avoid; warn, and give the human a pause). By default (usage_mode=warn) no rule denies: each fires a prominent "⚠ USAGE ALERT" with its evidence and remedies and tells the agent to stop at the next safe point and report it; the statusline shows a red marker while a rule fires; an optional usage_notify_cmd (user file only) runs once per episode. usage_mode=block (opt-in; a repo may tighten to it, never loosen) keeps the pause-by-deny behaviour below. The human stop is `ant usage pause`: every tool call of the session, or of all sessions, is denied until `ant usage resume`, in any mode. The agent may run none of ack, pause and resume.

What the guard is for: it catches accidental usage blowups -- a context left to grow, a batch started without measuring one call. It cannot stop an agent running as the same user that is trying to defeat it, so it does not chase every shell spelling: false denies come first (a false deny pauses every session), then the cheap structural doors. Out of its reach by design: a command hidden in a variable ($c -p), base64, an alias or a function, a python/perl one-liner, a file written and then run; scripts that call claude internally are covered by ant claude-batch and the repo's own scan of its call sites.

A fork (`Agent` with `subagent_type: "fork"`) inherits the parent's whole context on every one of its calls. On 2026-11-25 one session's forks re-sent ~300k tokens per call over 4,440 calls (168M weighted units in a day) for implementation, evidence, mutants and reports -- work that needs only a written brief. The operator wants that routed to fresh agents by code, in every repo that installs ant-mode: the fork rule denies a fork once the session's context per call is over usage_fork_ctx, in both usage modes, and `ant brief` prints the brief a fresh agent starts from. Assumptions: a sub-agent cannot start agents in Claude Code, so a fork is always started by the session whose transcript the rule reads; the ant-fork-ok line is a recorded speed bump, not a lock -- any 20-character reason passes, and `ant usage report` counts its uses after the fact; (the ant path, the mechanics, the red rule, the report format, then the repo's `.ant/brief.md`).

Units are input-token equivalents, an estimate from API list-price ratios (input 1, cache write 1.25, cache read 0.1, output 5), not the plan's accounting. Transcripts are `<claude dir>/projects/<project>/<session>.jsonl` (subagents under `<session>/subagents/`); the account's seven-day and five-hour % exist only in the statusline's input, which `ant usage statusline-tap` records to `<claude dir>/ant-usage/statusline.jsonl`. Thresholds come from the user's own `<claude dir>/ant-usage/config` (the only place a threshold may be loosened or `usage_guard=off` set) and the nearest repo `.ant/config`, which may only make a threshold stricter. Defaults: usage_ctx_warn=250000 (a warning band before the hand-over at usage_ctx_handoff=300000, S-usage-guard-043), usage_warn_every=20, usage_burn_pause=10000000 (the session behind the 77.9% peaked at 13M units in an hour, median 1.9M), usage_week_pct_per_hour=5, usage_project_hours=5, usage_batch_pause=5000000 (units of every `ant claude-batch` call in an hour; a lean call measured ~4-6k, one of the 316 repo-context calls ~186k), usage_fork_ctx=100000 and usage_fork=deny (below), usage_guard=on. Scripted calls go through `ant claude-batch`, which logs each call to `<claude dir>/ant-usage/batch.jsonl` and keeps a ledger per job.

```gherkin
Feature: usage guard
  @S-usage-guard-001
  Scenario: the report says which day and which session used what
    Given transcripts under <claude dir>/projects, one API message written as two lines with the same message id, a subagent transcript under its session, and a record older than --days
    When  ant usage report [--days N] [--session <id prefix>]
    Then  it prints units, calls, context per call and sessions per local day, and the top sessions by share as "<project> / <session id prefix>", the subagent counted with its session, the repeated message once and the old record not at all
    And   with a snapshot log it prints the seven-day and five-hour % per hour; without one it says the tap records them
    And   its last line is "ant usage report: <calls> calls, <units> units in <N> days; top session <id> (<project>) <share>%"

  @S-usage-guard-002
  Scenario: the statusline tap records the account and hands on the same input
    Given the statusline's JSON on stdin with rate_limits.seven_day / five_hour used_percentage and resets_at
    When  ant usage statusline-tap --then '<command>'
    Then  it appends one line {ts, sid, w, wr, h, hr, c} to statusline.jsonl and runs <command> with the identical stdin; without --then it prints "7d <w>% · 5h <h>%"
    And   an unchanged reading within a minute is not written again, input without rate limits writes nothing, and the log is trimmed to half once it passes its cap (1 MB)

  @S-usage-guard-003
  Scenario: a large context per call is a warning, rate-limited
    Given this session's latest usage record carries more than usage_ctx_warn tokens of context (input + cache write + cache read)
    When  the PreToolUse hook runs ant usage check
    Then  it prints a systemMessage naming the session, the tokens per call and the threshold, and suggesting to finish the current item and then hand over (`ant brief --status`), or /compact or a new session, and does not deny
    And   it says it again only after usage_warn_every more calls (state in <claude dir>/ant-usage/state/<session>.json); under the threshold it prints nothing

  @S-usage-guard-004
  Scenario: a session that burns too fast is paused (usage_mode=block; in warn mode an alert, S-024)
    Given the units of this session's records in the last 60 min exceed usage_burn_pause
    When  ant usage check
    Then  the tool call is denied (permissionDecision deny, the same text as systemMessage) with the rule, "session <id>, last 60 min: <units> units over <calls> calls (pause above <limit>); context <n> per call", the remedies (compact or a new session; lean claude -p flags and measure one call first; an API key for batch work; a smaller batch) and how the user resumes
    And   a record older than 60 min does not count, and each check reads only the bytes appended since the last one
    And   a transcript larger than 2 MB is read only in its last 2 MB, and the figure then says "since <time>, the start of the last 2 MB read: at least <units>"

  @S-usage-guard-005
  Scenario: the account's seven-day usage climbing is a pause (usage_mode=block; in warn mode an alert, S-024)
    Given a statusline snapshot under 30 min old, and the earliest snapshot of the last hour with the same reset
    When  the seven-day % rose more than usage_week_pct_per_hour points since it, or at that pace reaches 100% sooner than usage_project_hours and sooner than its reset
    Then  ant usage check denies with "account seven-day <now>% (was <then>% at <time>, <+d> points in <m> min); resets <time>" and which of the two it was
    And   a smaller rise far from 100%, or a reset that comes first, passes

  @S-usage-guard-006
  Scenario: without the statusline the account rule is unavailable and the others still work
    Given a latest snapshot older than 30 min
    When  ant usage check
    Then  the account rule reports "unavailable" and is skipped, never an error and never a pause, and the context, burn and lean rules decide as they would with it
    And   ant usage check --explain prints one line per rule (context, burn, account, lean) with its level and numbers, writes no state, and ends "ant usage check: ok|warn|pause (<rules>)"

  @S-usage-guard-046
  Scenario: the account rule is there for who set it up
    Given no snapshot log (the statusline tap was never set up), or usage_account=off in the user's own <dir>/config
    When  ant usage check
    Then  the account rule is "off": skipped, never a pause, and not one word about it in a systemMessage; --explain says which of the two it is
    And   the other rules decide as they would with it
    And   a repository's .ant/config cannot switch it off

  @S-usage-guard-047
  Scenario: the guard is a plugin of its own
    Given the marketplace lists ant-mode and ant-usage
    Then  only ant-usage registers the PreToolUse hook, so who installs ant-mode alone has nothing running on every tool call
    And   ant usage report, check, ack, pause, resume, statusline-tap and ant claude-batch work from ant-mode without it

  @S-usage-guard-048
  Scenario: the guard works installed alone
    Given ant-usage copied to the plugin cache, its own directory and nothing above it
    When  its hook command runs
    Then  the same rules fire, and the messages name only commands that are there: ant-usage.sh in place of ant usage, a status or brief file written by hand in place of ant brief, the lean flags in place of ant claude-batch
    And   its installed files are guarded like the state

  @S-usage-guard-049
  Scenario: who had the guard is told that it moved
    Given the guard's state directory exists, ant-usage is not among the installed plugins, and the user's config does not say usage_guard=off
    When  a session starts with ant-mode
    Then  one line says the guard does not watch this session, how to install it and how to end the line
    And   who never ran it, installed it or switched it off gets no line

  @S-usage-guard-007
  Scenario: a claude -p without the lean flags is denied (usage_mode=block; in warn mode an alert, S-024)
    Given a Bash tool call whose command runs claude with -p or --print, directly or in a script given to bash -c or eval
    When  it lacks any of --setting-sources, --strict-mcp-config, --tools
    Then  ant usage check denies it, naming the missing flags and the lean set (--setting-sources user --strict-mcp-config --tools "<only the tools it needs>", run outside the repo)
    And   with all three, as quoted text (grep "claude -p"), or an interactive claude it passes

  @S-usage-guard-008
  Scenario: the guard and the tap never break what they watch
    Given unreadable hook input, a transcript that does not exist, no python3, usage_guard=off, or an unreadable state directory
    When  ant usage check or ant usage statusline-tap runs
    Then  check exits 0 and prints nothing (the call goes ahead), and the tap exits 0 and still runs --then, even when --then fails

  @S-usage-guard-009
  Scenario: the user resumes after a pause
    Given a pause by the burn, account or batch rule
    When  the user runs ant usage ack [--minutes M] [--rule burn,account,batch,context,lean|all] (default 60 minutes, burn, account, batch and context)
    Then  it writes <claude dir>/ant-usage/state/ack.json with the expiry and ends "ant usage ack: <rules> acknowledged until <time>"; until then a pause for those rules is a warning saying it would have paused, and afterwards it pauses again
    And   lean stays a deny unless named; a Bash call by the agent that runs ant usage ack is denied as the user's step

  @S-usage-guard-010
  Scenario: ant claude-batch is a lean claude -p that a script can call in its place
    Given ant claude-batch --name <job> --budget-calls N --budget-tokens T [--tools X] [--add-dir D] [--system-prompt S] [--model M] [--json-out F] -- <prompt> (no prompt: stdin)
    Then  it runs claude -p from a fresh temp directory (removed after) with --setting-sources user --strict-mcp-config --disable-slash-commands --no-session-persistence --output-format json --permission-mode dontAsk --tools X (default empty), the prompt on stdin
    And   the given tools are pre-allowed, Read / Glob / Grep only under each --add-dir (Read(/<abs dir>/**)); with dontAsk a Read outside them is denied
    And   stdout is the result text alone; a failed call prints no result and exits nonzero; without both budgets it refuses to start
    And   every call appends one line to batch.jsonl: ts, job, pid, the calling session (CLAUDE_CODE_SESSION_ID), the models, input / cache write / cache read / output from modelUsage, their weighted units, cost and ok

  @S-usage-guard-011
  Scenario: a job stops at its budget
    Given a job whose ledger has started N calls, or whose units passed T
    When  ant claude-batch --name <job> --budget-calls N --budget-tokens T runs again
    Then  it does not run claude, exits 3, and says which budget is spent with the calls started and finished, the units, the units per finished call and the budget
    And   parallel workers of one job share the ledger under a lock, so no more than N calls ever start; --reset-ledger clears it

  @S-usage-guard-012
  Scenario: the first call is the measurement
    Given a call whose weighted units exceed --max-call-tokens (default 20000)
    Then  it prints its result and warns on stderr with the call's units and their parts
    And   when it was the job's first finished call the job halts: the next call is refused, naming the first call's units and the line, until the ledger is reset; a later heavy call only warns

  @S-usage-guard-013
  Scenario: scripted calls burning fast pause the session (usage_mode=block; in warn mode an alert, S-024)
    Given batch.jsonl lines from the last 60 min, every job together, whose units exceed usage_batch_pause
    When  ant usage check
    Then  it pauses with "ant claude-batch, last 60 min, all jobs: <units> units over <calls> calls (pause above <limit>); top jobs: <job> <units>, ..." and the remedies
    And   lines older than 60 min do not count, no batch log is 0 units, and ant usage ack (rule batch, in the default set) turns the pause into a warning

  @S-usage-guard-014
  Scenario: the report lists every batch job
    Given batch.jsonl lines within --days
    When  ant usage report
    Then  it prints per job its units, calls, units per call and last call time

  @S-usage-guard-015
  Scenario: a pause has no exemption (usage_mode=block, and the user's pause, S-028)
    Given a pause by the burn, account or batch rule
    When  any tool call comes, ant usage report and check included
    Then  it is denied; the user runs ant usage report from a terminal or with !, where no hook runs
    And   so no command can be shaped (a lone report, a spoofed /tmp/x/ant, PATH or BASH_ENV) to slip through a pause

  @S-usage-guard-016
  Scenario: the agent cannot ack, pause or resume, or write the guard's state
    Given a Bash command running ack, pause or resume on an entry point (ant usage <sub>, $VAR usage <sub>, ant-usage.sh <sub>, through bash or python), quotes removed, case-insensitive
    Then  it is denied as the user's step, in every mode and whatever the pause state
    And   so is a write (redirect, rm, cp, mv, tee, rsync, chmod, sed -i, ...) whose target resolves to the usage directory itself or anything under its state (ack.json, pause-*), and an Edit / Write / MultiEdit / NotebookEdit there; reading those files and editing other files pass

  @S-usage-guard-017
  Scenario: the lean rule reads commands, not text
    Given a Bash command
    Then  claude counts only in command position: after env assignments, keywords (do, then, ...) and wrappers (timeout, nohup, xargs, env, ...), in every segment and line, inside $( ), backticks, bash -c / sh -c / eval scripts and heredocs read by a shell
    And   a heredoc read by anything else (a commit message), an echo argument or a quoted string is not a call
    And   a call is lean only with --setting-sources user exactly, --strict-mcp-config, and --tools with a value other than default; every call in the command is checked
    And   the deny names the unmet conditions, not the command text

  @S-usage-guard-018
  Scenario: a repo config only tightens the guard
    Given usage_guard=off or a looser threshold in the nearest .ant/config
    Then  it is ignored; a stricter value there wins over the user's file; usage_guard=off and looser values are read only from <claude dir>/ant-usage/config

  @S-usage-guard-019
  Scenario: a bad record never opens the guard
    Given a batch line with a non-numeric units or ts, a ts more than 5 min ahead, a job that is not a plain name, an ack.json whose rules are not a list, or a threshold like "²"
    Then  that record or value is skipped (a job shows as "?"), the others count, and the default threshold applies
    And   a rule that raises is reported "unavailable", its error appended to <dir>/errors.log (capped), and the other rules still decide

  @S-usage-guard-020
  Scenario: the ledger holds under parallel workers, failures and hangs
    Given workers of one job started together
    Then  each reserves --max-call-tokens units before its call and settles the difference after, and the token budget is spent at >=, so no more calls start than the budget allows
    And   the first-call stop keys on the first call that used any units, so a failed empty call does not use it up
    And   a call past --timeout (default 600 s) is killed, exits 124, is logged as failed and frees its reservation
    And   the usage directory is 0700, temp and lock files are opened without following symlinks (a planted symlink is refused), appends and trims of a log happen under its lock, and state files untouched for 7 days are pruned on write

  @S-usage-guard-021
  Scenario: message text and read-only commands are never ack or a guard write
    Given a heredoc body not read by a shell, a quoted -m message, or a read-only command (grep, rg, sed -n, git log, cat, less) that names ack, ack.json, ant-usage or usage_ keys
    Then  it is allowed: ack counts only in the subcommand position (ant usage ack, ant-usage.sh ack, $VAR usage ack), and a guard write only in command words, assignments, redirect targets, write commands' arguments (rm, cp, mv, tee, rsync, chmod, sed -i, ...) and cd targets
    And   a script fed to a shell on stdin (curl ... | sh, source /dev/stdin) that names none of claude, ack or ant-usage is allowed

  @S-usage-guard-022
  Scenario: the cheap structural doors are closed
    Given a Bash write whose target resolves (after $VAR from earlier assignments, ~, cd and the hook's cwd) to the user config, the installed plugin copy (under .claude/plugins) or ~/.claude/settings*.json; or a write to a .ant/config file whose words name a usage_ key; or an Edit / Write / MultiEdit / NotebookEdit there (for .ant/config: whose new text names a usage_ key)
    Then  it is denied in usage_mode=block and an alert in warn mode, without echoing the agent's path; files are matched by resolved path, never by spelling (pack.json, usage_report.csv, a project's own .claude/settings*.json are ordinary files) -- the copy of the plugin inside a repo stays editable, it is the one being developed
    And   an opaque script (fed to a shell on stdin, bash -c --, coproc, nested deeper than 3) whose text names claude, ack or ant-usage is denied in block mode and an alert in warn mode
    And   a here-string (<<<) or arithmetic ($(( 1<<2 ))) does not swallow the lines after it; every --setting-sources and --tools before a -- must be lean; wrappers with option arguments (sudo -u X, timeout -s SIG N, env -S "...", exec -a N, xargs -I {}, find -exec) do not hide the command word
    And   the account or batch rule, when unavailable (set up, and not working), is said in the systemMessage once every usage_warn_every calls; a seven-day rise under 1 point is not projected; the tap's --then is stopped after 10 s; an existing usage dir is made 0700

  @S-usage-guard-023
  Scenario: claude-batch settles every reservation and scopes its tools
    Given a call reserved in a job's ledger, stamped to expire at its --timeout + 60 s
    When  the wrapper is stopped by SIGTERM or SIGINT, times out, or fails
    Then  the call's process group is killed, its reservation settled in a finally, and the batch log line says killed / timeout with units null and unknown when claude never reported usage
    And   a reservation past its expiry (a process that died without settling) is ignored; one still live is counted
    And   --add-dir is passed as an absolute path; Read / Glob / Grep are pre-allowed only under each --add-dir, and not at all without one
    And   --reset-ledger on a halted job prints the halt's evidence and needs --confirm-halt

  @S-usage-guard-024
  Scenario: warn mode, the default, alerts instead of denying
    Given usage_mode=warn (the default; the user's file may set block, a repo may only tighten to block)
    When  the context, burn, account, batch or lean rule fires
    Then  nothing is denied; the systemMessage starts "⚠ USAGE ALERT -- <what>", carries the evidence numbers and the root-cause remedies, and tells the agent to stop at the next safe point and report the alert to the user before it continues, and the user how to ack or pause
    And   the guard's own doors (ack, pause, resume, its files) still deny in every mode

  @S-usage-guard-025
  Scenario: a persisting condition repeats, faster when it is twice over
    Given a rule that keeps firing in one session
    Then  its first trigger always shows; then every usage_warn_every calls, every 5 calls (at most usage_warn_every) while its value is at least twice its threshold
    And   when the condition clears the episode ends, and the next trigger shows at once; ant usage ack silences the alerts for its window

  @S-usage-guard-026
  Scenario: the statusline shows a firing rule
    Given ant usage check found a rule firing; it keeps <dir>/alert.json with rule, value, threshold, a short label, session and ts
    When  ant usage statusline-tap --then '<command>'
    Then  the output starts with a red "⚠ usage: <label>, ..." (e.g. "burn 1.2M/h") before the chained statusline
    And   an entry older than 15 minutes is ignored, an entry is removed when its rule stops firing, and a missing or corrupt alert.json leaves the statusline as it was, exit 0

  @S-usage-guard-027
  Scenario: an optional notification, once per episode
    Given usage_notify_cmd=<command> in the user's own file (a repo's value is ignored: it executes)
    When  a rule first fires in an episode (not acked)
    Then  the command runs detached with the alert text on stdin, killed after 10 s, never waited for by the hook
    And   it does not run again for that rule until the episode ends (the rule clears, or 15 minutes without it)

  @S-usage-guard-028
  Scenario: the human pauses and resumes
    Given ant usage pause --all | --session <id> [--reason "..."], run by the user from a terminal or with ! (a bare pause or resume does nothing and prints its usage)
    Then  every tool call of that session (the id prefixes it) or of every session is denied, in any mode and with usage_guard=off, saying "Paused by the user: <reason>. Run `ant usage resume` from a terminal or with `!`."
    And   ant usage resume [--all | --session <id>] lifts it, and says when an --all pause still stands; a pause file is never pruned
    And   ant usage report lists the sessions, latest activity first, with their full ids and last activity, the paused ones marked; the agent may not run pause or resume

  @S-usage-guard-029
  Scenario: an --all pause stops batch calls
    Given an --all pause
    When  ant claude-batch is about to start a call
    Then  it refuses before claude runs, exits 3, and logs the refusal in batch.jsonl ("refused":"paused"); a session pause does not stop batch calls

  @S-usage-guard-030
  Scenario: in warn mode the only denies are the user's pause and the agent's ack, pause, resume or state writes
    Given usage_mode=warn and ~30 everyday commands and edits: git, grep, rg, sed -i, touch usage_report.csv, cp package.json pack.json, feedback.json, a heredoc commit naming ack.json, `cat ~/.claude/x | sh`, edits to package.json and a project's .claude/settings.json
    Then  none is denied; a write to the guard's config or an opaque script naming claude is an alert; ack, pause, resume and writes into the state stay denied, and so does a fork over usage_fork_ctx (S-usage-guard-036), which is not a Bash command

  @S-usage-guard-031
  Scenario: a hostile repo config cannot crash the guard or get in front of the pause
    Given a .ant/config with a 5000-digit value, 4 GB of text, or a symlink
    Then  the user's pause is checked before any config is read; a value longer than 12 digits is ignored; at most 64 KB is read, never through a symlink; a config that cannot be read leaves the defaults
    And   an Edit / Write that puts a usage_ key into a .ant/config is handled like the shell rule

  @S-usage-guard-032
  Scenario: the user's config cannot be relocated
    Given $ANT_USAGE_DIR outside <claude dir> (and no ANT_USAGE_TEST=1)
    Then  it is ignored; usage_notify_cmd and every loosening key are read only from <claude dir>/ant-usage/config, and the notify command runs only when that file is this user's, not group- or world-writable and not a symlink (else a line in errors.log)

  @S-usage-guard-033
  Scenario: the statusline prints only what is printable
    Given an alert.json whose label holds escape or control characters
    Then  the tap keeps printable ASCII and ⚠ only: no escape sequence of its own reaches the terminal

  @S-usage-guard-034
  Scenario: one notification per episode, a pause hint for this session, a marker that follows acks and sessions
    Given parallel hooks on a rule's first trigger
    Then  usage_notify_cmd runs once (the decision is under a lock); an acked rule keeps its episode alive, so the end of the ack window does not notify again; notify.json keys older than a day are pruned
    And   the alert's hint names `ant usage pause --session <this session>` and `--all` separately
    And   an acked rule leaves the statusline; a session's own rules show only on its statusline (all of them when the statusline input has no session id), account-wide rules everywhere

  @S-usage-guard-035
  Scenario: the small things stay bounded
    Then  a refused batch call is not counted as a call; an unavailable rule ends its episode like a clear one; without python3 the tap's --then is stopped after 10 s (timeout, when present); a notify command past 10 s is killed with its whole process group
  @S-usage-guard-036
  Scenario: a fork on a large context is denied, with the way out
    Given an Agent (or legacy Task) call whose tool_input.subagent_type is "fork" in any case, and this session's latest context per call -- the measure the context rule reads -- over usage_fork_ctx (default 100000)
    When  ant usage check runs, in usage_mode warn or block
    Then  it is denied; the reason is one paragraph: the tokens of context per call, that a fork re-sends them on every call, and what to do -- a fresh agent (a named non-fork type such as general-purpose; omitting subagent_type is not advised, as some Claude Code versions fork by default) whose prompt points at a brief file made with `ant brief`
    And   at or under usage_fork_ctx, with any other subagent_type, or another tool, the call is allowed

  @S-usage-guard-037
  Scenario: a short context-heavy task says why it forks
    Given a fork over usage_fork_ctx whose prompt holds a line `ant-fork-ok: <reason>`
    Then  a reason of at least 20 characters allows it, and appends {ts, session, context, reason} to <dir>/fork.jsonl (trimmed at its cap); ant usage report counts those lines in its window and shows the latest reason
    And   a shorter reason is denied, and the reason says the line was too short
    And   ant usage ack --rule fork silences the rule for the ack's window; a bare ack does not cover it

  @S-usage-guard-038
  Scenario: usage_fork and usage_fork_ctx, loosened only by the user
    Given usage_fork=deny (default) | warn | off and usage_fork_ctx=<tokens>, in the user's <claude dir>/ant-usage/config and in the nearest .ant/config
    Then  warn turns the deny into a "⚠ USAGE ALERT" systemMessage and off allows the fork; the user's file may set any of them, a repo may only tighten (off < warn < deny; a smaller usage_fork_ctx), and an unknown value is ignored
    And   ant usage check --explain prints the fork rule's line: ok, n/a, deny, alert, allowed (ant-fork-ok) or acked

  @S-usage-guard-039
  Scenario: ant brief prints what a fresh sub-agent needs before it acts
    When  ant brief runs in a repo
    Then  stdout names the ant command by absolute path and says to invoke the ant-mode skill before acting (a sub-agent gets no SessionStart hook)
    And   the mechanics: long jobs through scripts/detach.sh, gates through scripts/logged.sh, never a command piped into tail or head when acting on its exit code, commit only through scripts/commit.sh and only when the task brief says so, never push
    And   the reviewers .ant/config names for tier 3 and 4, which a sub-agent cannot spawn: the parent runs reviews; the red rule (fix only mechanical lint or format failures; logic, money, authorization: stop and report the exact message and file:line); the report format (one line per change: verdict, layer numbers, exact red messages, no log dumps)
    And   then the repo's .ant/brief.md verbatim when it exists; the last line is "ant brief: OK (<lines> lines, <.ant/brief.md appended | no .ant/brief.md>)"
    And   ant init writes a short .ant/brief.md template only when the repo has none
  @S-usage-guard-040
  Scenario: the report attributes the cost: by role, by step, by context, memory loaded twice, waiting, compactions
    Given transcripts under <claude dir>/projects: a session and its subagents, each subagent's first prompt saying what it was started for, tool calls of several kinds, calls at several context sizes, a memory file attached from two checkouts of one repository, and a compaction
    When  ant usage report --attribute [--days N] [--session <id prefix>]
    Then  it prints the units, calls and share by role (the session itself is "main session"; a subagent's role is read from its first prompt: reviewer, evidence, mutants, land, implement, research, else other), by step (the tool each call issued: read, edit, test, wait/poll, git, dispatch, other shell, final/report), and by the context at the call (<100k, 100-300k, 300-500k, >500k)
    And   "memory loaded twice": each agent that loaded one repository-relative memory file from two checkouts (main and a worktree), the file and its units carried from the second load on; and "compactions": each compaction with its trigger and the context before it
    And   with usage_price_<model family>=<input>,<output>,<cache read>,<cache write> (US$ per million tokens) and usage_price_source=<where and when read> in the user's usage config, each row also shows US$; a price without its source line is not used, and the report says so; nothing is priced from a built-in table
    And   its last line is "ant usage report --attribute: <calls> calls, <units> units[ (US$<n>)] in <N> days; wait/poll <p>%; above 500k context <q>%; <d> memory load(s) from a second checkout; <c> compaction(s)"

  @S-usage-guard-041
  Scenario: the same wait or check, again and again on a large context, is polling
    Given this session's context per call is above usage_ctx_warn
    When  a call is a wait or a check (sleep, until, scripts/detach.sh wait|status, a tail or cat of a log, a lock or .rc check, ps or pgrep; or a wait tool: TaskOutput, TaskGet, TaskList, BashOutput, Monitor, ScheduleWakeup) and the same one is already in the session's last 10 calls usage_poll_repeat - 1 times (default 3 in all)
    Then  the poll rule names it, in both usage modes and never as a deny: each poll re-reads the whole context; launch the job in the background and end the run, or make it one long blocking wait
    And   a single long blocking wait, a different wait, a repeat below usage_ctx_warn, and a command that is neither a wait nor a check are not polling

  @S-usage-guard-042
  Scenario: a memory file loaded again from a second checkout is named
    Given this session's transcript attaches a nested memory file, and later the same repository-relative file from another checkout of the repository (a main checkout and a worktree: the nearest directory above the file with a .git)
    When  the PreToolUse hook runs ant usage check
    Then  the dupmem rule names the second path and the first checkout, once per load and never as a deny: start the agent with its working directory in the worktree and do not read the main checkout's files
    And   two memory files of one checkout are not a second load; a file no longer on disk is known by its name and content

  @S-usage-guard-043
  Scenario: past usage_ctx_handoff the agent hands over: it writes its status file and ends
    Given this session's context per call is above usage_ctx_handoff (default 300000; the user's config may move it, a repo's only lower it)
    When  the PreToolUse hook runs ant usage check
    Then  in warn mode an alert, repeated as S-usage-guard-025 says: write the status file (`ant brief --status > <scratchpad>/status-<task>.md`: goal, decisions, files touched, open items, the exact next step), end the run and report its path -- the orchestrator resumes with a fresh agent from it, never with this one; the context rule says nothing more past this point
    And   between usage_ctx_warn (default 250000) and usage_ctx_handoff the context rule warns first: finish the current item, then hand over -- so the hand-over comes at a clean stopping point, not mid-item
    And   in block mode every other call is denied, naming what is allowed: writing or reading a status*.md file, `ant brief --status` alone, SubagentHandback or SendMessage, and one wait or check for a running job: a call made only of waits and checks (a wait inside another command is not one), once per hand-over -- a second is denied; the user (not the agent) may `ant usage ack --rule handoff` (a bare ack does not cover it)
    And   ant brief --status prints the template with the verdict on stderr, and ant brief says how to hand over

  @S-usage-guard-044
  Scenario: the plugin's agents compact at the hand-over point, not at the model's window
    Then  the plugin ships agents/ant-worker.md (one phase of a change: implement, evidence or land, from a brief file, ending with a status file) and agents/ant-reviewer.md (one review round), each with frontmatter autoCompactWindow equal to usage_ctx_handoff's default, so a 1M-window model does not run to its own window (about 967K) before compacting
    And   references/orchestration.md says: one fresh agent per phase with a status file, never resume a multi-day agent; a lock or queue wait ends the run and the orchestrator starts a fresh lander; resume is a fresh agent from the status file; a lower usage_ctx_handoff is matched with CLAUDE_CODE_AUTO_COMPACT_WINDOW (the lowest wins)

  @S-usage-guard-050
  Scenario: the plugin ships a cheap read-only finder whose hits the caller re-checks
    Then  the plugin ships agents/ant-finder.md: frontmatter name ant-finder, a description that limits it to where-is-X questions answered as path:line hits and never to a question whose answer is "no" or "none", model haiku, tools exactly Read, Grep and Glob (no Bash: read-only by its tools, not by its instructions), and autoCompactWindow equal to usage_ctx_handoff's default, and no other frontmatter key (memory: would add Read, Write and Edit)
    And   its body says: list every query with its hit count (zeros too), never state a negative as a fact ("not found by the queries above"), run a positive control before reporting 0 hits, say what was not searched (ignored, hidden, generated, binary, runtime-only), and that it has no shell: what needs one (a file's age, git history, the process table, a test, a build, a database, the network) it names for the caller to run; the body names no shell command

  @S-usage-guard-045
  Scenario: ant doctor names a rules file that is only @imports
    Given a .claude/rules/<name>.md (any depth) whose body after its frontmatter is only @<path> lines
    When  ant doctor runs
    Then  it prints a notice naming the file (printed cleaned: no control, C1, bidi or zero-width character from the name reaches the terminal): a path-scoped rule loads its own text and does not expand an @import -- put the rules in the file; it is not a problem (the exit status does not change)
    And   a rules file with text of its own, or with no frontmatter and only text, is not named
```

## Must NOT
- @N-usage-guard-001 the guard never reads a whole transcript: at most 2 MB per check
- @N-usage-guard-002 the account rule never pauses on a missing or stale snapshot
- @N-usage-guard-003 ant claude-batch never starts a call past its job's budget, and never runs claude from the caller's directory
- @N-usage-guard-004 the fork rule never denies what it cannot read: input that is not JSON, a tool_input that is not an object, a subagent_type that is not a string, a session without a transcript, or an error inside the rule, allow the call (an error is logged)

## Revisions
- 2026-11-09 · created · decision: none -- no feature covers token usage; review-setup's usage lines price one reviewer run, not a session or the account
- 2026-11-09 · +S-usage-guard-010 +S-usage-guard-011 +S-usage-guard-012 +S-usage-guard-013 +S-usage-guard-014 +N-usage-guard-003 · decision: none -- the operator approved a budgeted lean wrapper for scripted claude -p (L-130 rule 2 made automatic) and an account-wide batch rule
- 2026-11-09 · ~S-usage-guard-010 +S-usage-guard-015 +S-usage-guard-016 +S-usage-guard-017 +S-usage-guard-018 +S-usage-guard-019 +S-usage-guard-020 · decision: none -- round-1 review (sonnet + security lens): the exemption, self-ack, lean parsing, config loosening, fail-open records, ledger races and permission scoping
- 2026-11-09 · ~S-usage-guard-009 ~S-usage-guard-015 +S-usage-guard-021 +S-usage-guard-022 +S-usage-guard-023 · decision: none -- round-2 review (sonnet + security lens): the guard is for accidents, not a same-user adversary; false denies first (message text, read-only commands), no exemption during a pause, installed plugin and settings files guarded, reservations settled on signals and expired
- 2026-11-09 · ~S-usage-guard-004 ~S-usage-guard-005 ~S-usage-guard-007 ~S-usage-guard-009 ~S-usage-guard-013 ~S-usage-guard-015 +S-usage-guard-024 +S-usage-guard-025 +S-usage-guard-026 +S-usage-guard-027 +S-usage-guard-028 +S-usage-guard-029 · decision: none -- the user's decision (2026-11-09): "false denies are hard to avoid; warn, and give the human a pause" -- warn by default (block opt-in), statusline marker, optional notify, ant usage pause/resume; the lean scan and claude-batch budgets stay hard
- 2026-11-09 · ~S-usage-guard-016 ~S-usage-guard-022 ~S-usage-guard-028 +S-usage-guard-030 +S-usage-guard-031 +S-usage-guard-032 +S-usage-guard-033 +S-usage-guard-034 +S-usage-guard-035 · decision: none -- round-3 review (sonnet + security lens): in warn mode the only denies are the user's pause and the agent acking, pausing, resuming or writing the state (the user's 2026-11-09 decision); guard files by resolved path; hostile config; relocation; terminal injection; notify races
- 2026-11-25 · +S-usage-guard-036 +S-usage-guard-037 +S-usage-guard-038 +S-usage-guard-039 ~S-usage-guard-030 +N-usage-guard-004 · decision: none -- operator 2026-11-25: forks re-sent ~300k tokens of context per call over 4,440 calls in one day (168M weighted units); call-heavy delegation goes to a fresh agent with an `ant brief` file, enforced in ant-mode's guard rather than prose or memory; deny in both modes because the cost is per call and certain, with ant-fork-ok and usage_fork for the exceptions
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-12-01 · +S-usage-guard-040 +S-usage-guard-041 +S-usage-guard-042 +S-usage-guard-043 ~S-usage-guard-003 · decision: none -- measured over one week of a heavy multi-agent session: calls at more than 500k context were about half the cost, waiting and polling about a quarter, a memory file loaded from two checkouts a few percent; the context rule only warned and agents carried on, so the hand-over point is now a rule, polling and second loads are named, and the report attributes the cost; coordinator 2026-12-01: usage_ctx_warn 250000 below usage_ctx_handoff 300000, because agents told to hand over at about 300k overshot to 333-375k while mid-item, and a warning at 250k ("finish the current item, then hand over") gives a clean stopping point; one wait is never polling, and past the hand-over point the first wait for a job already running is still allowed (the same one again is not)
- 2026-12-01 · +S-usage-guard-044 +S-usage-guard-045 · decision: none -- long agents ran to the 1M window's auto-compact (about 967K) and were resumed for days; the plugin's agents now compact at the hand-over point, the orchestration reference says one fresh agent per phase, and a rules file that is only @imports (which a path-scoped rule does not expand) is named; coordinator 2026-12-01: the agent definitions keep autoCompactWindow 300000 fixed (usage_ctx_handoff's default), a lower usage_ctx_handoff is matched with CLAUDE_CODE_AUTO_COMPACT_WINDOW, and no agent file is generated per repository
- 2026-12-01 · ~S-usage-guard-043 ~S-usage-guard-045 · review C+D round 1 (sonnet, opus security lens) · decision: none -- OCD1-M4 (any call that held a wait, or a new wait each time, passed the hand-over block), OCD1-M6 (the rules-file name reached the terminal uncleaned)
- 2026-12-04 · +S-usage-guard-046 ~S-usage-guard-006 ~S-usage-guard-022 · decision: none -- the operator (2026-12-04): the guard must not depend on one person's statusline. A plugin cannot ship a statusline and only subscribers' carry the %, so for most users the rule can never work, and it said "unavailable" every 20 calls. A tap that was set up and stopped is still said. A rule relative to the account's own past lost: backtested on 50 days it fired on 17 at x1.5 and missed the 2026-11-09 incident at x2
- 2026-12-04 · +S-usage-guard-047 +S-usage-guard-048 +S-usage-guard-049 · decision: none -- the operator (2026-12-04): the hook on every tool call (about 63 ms measured) is a cost who installs ant-mode for its method did not ask for. The code moved to plugins/ant-usage, which ant-mode's root contains, so ant-mode reaches down to it and the plugin never reaches up: Claude Code copies only a plugin's own directory. Lost: a third plugin for the scripts (they already run without Claude Code, from a clone), a symlink to shared code (the documentation contradicts itself on what the cache keeps), a copy of the code in both, and a plugin dependency (it would install the guard for everyone again)
- 2026-12-30 · +S-usage-guard-050 · decision: none -- docubank adoption inventory P2 (plan antmode): a location search run by the author's model costs that model's price per call, and a cheap model's empty result read as "none"; docubank's finder agent (haiku, read-only, negatives never facts, a positive control) goes back as the plugin's generic one. Lost: a finder per repository (each would restate the same rules), and letting the finder answer audits (an empty search is two answers)
- 2026-12-30 · ~S-usage-guard-050 · decision: none -- review M1 of 0.20.9 (Opus lens): ant-finder was read-only only by instruction, its tools held unrestricted Bash and its allowed list named `find -exec` and `git log --output=`, which write. The tools are now Read, Grep and Glob. Lost: Bash restricted by pattern (an allow list must exclude every writing form of every command it admits, and one missed form writes), and the finder reading file ages and git history itself (the caller runs those)
