# Feature: nightly

An optional nightly run of what no per-merge or per-deploy gate runs -- whole-repo mutants, UI-walk replays, flaky-test detection, dependency drift, stale backlog checks -- with a report every night, green, red or skipped, and nothing silent. It is off unless the repo turns it on; the first time, the skill asks the user how (references/nightly.md). It is additive: no gate is lowered because a night runs. Who relies on it: the operator, reading in the morning what the night found, and whoever is told on the channel they chose.

The project supplies `.ant/nightly.conf` (its layer commands, its UI walks, its conflict list, its fix agent); ant-mode supplies the runner, the settings in `.ant/config` and the report at `<logs_dir>/nightly/<date>/REPORT.md` with a one-line `VERDICT`.

```gherkin
Feature: nightly
  @S-nightly-001
  Scenario: off until the repo turns it on, and asked first
    Given no nightly= key in .ant/config
    Then  ant nightly status says "unconfigured" and points at references/nightly.md, and ant nightly run exits 2 and writes nothing
    And   with nightly=off, run does nothing and exits 0
    And   ant nightly set writes only known nightly keys with valid values, all or none: an unknown key, a channel outside none / session-start / push / slack / telegram / discord / email / other, none with another channel, nightly_merge= other than nobody, and nightly_fix=on without a per-night cap are refused
    And   status lists every setting with its value; ant nightly schedule prints a crontab line for nightly_time= and installs nothing

  @S-nightly-002
  Scenario: every night writes its report and a one-line verdict
    Given nightly=on and .ant/nightly.conf naming layer and replay entries
    When  ant nightly run --date D runs
    Then  <logs_dir>/nightly/D/REPORT.md lists each layer with kind, result, seconds and log, its last line is the verdict, and VERDICT holds that one line
    And   "nightly D: GREEN (<n> layers, <m> walks) at <commit>" exits 0; a red layer makes "nightly D: RED (<k> red: <names>)" and exits 1
    And   a night that ran nothing is red, a nightly_layers= name the conf lacks is red, and a .ant/nightly.conf it cannot read is red with nothing run
    And   nightly_layers= chooses among layers only: every replay runs every night; no command reads the entries' stdin, so a layer that reads stdin cannot eat the ones after it
    And   the settings are read once, from a copy taken before any project command ran

  @S-nightly-003
  Scenario: a skipped night is reported, never silent
    Given a conflict entry whose command exits 0 (a deploy, an eval freeze, a lock file), or uncommitted changes to tracked files
    Then  the night is "nightly D: SKIPPED (<reason>)", exits 3, runs no layer, and is sent on the channels
    And   a night no run wrote (between the last report and D, up to seven) is written as "SKIPPED (no run recorded)" by the next run
    And   two skipped nights in a row add "ESCALATED: <n> nights skipped in a row"; nights written as not run before a night that did run are sent with it ("no run recorded on <dates>"), escalated when two or more
    And   an outcome is read at its fixed place ("nightly D: GREEN "), never anywhere in the line: a skip whose reason says GREEN is a skip
    And   a live run holding the lock makes another write nothing; a dead holder's lock is taken over

  @S-nightly-004
  Scenario: notifications go where the user chose, secrets stay in the user's file
    Given nightly_notify= channels and ~/.claude/ant-mode/secrets (key=value: SLACK_WEBHOOK_URL, DISCORD_WEBHOOK_URL, TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID, NTFY_URL, EMAIL_TO, OTHER_NOTIFY_CMD)
    Then  a red or skipped night (a green one with nightly_notify_on=always) is sent to each channel, and the report says per channel sent, failed or not sent and why
    And   a secrets file that is missing, a symlink, another user's or readable by others sends nothing; a URL goes to curl on stdin, never on its command line, and no secret is written to the report or logs
    And   OTHER_NOTIFY_CMD runs from a mode-600 file with the message on stdin, never on a command line
    And   the session-start channel is one line from the SessionStart hook, in a fixed shape -- "nightly: D RED <n> red -- ant nightly status", "nightly: D SKIPPED -- ...", or "no report since <date> -- last: <outcome>" when the latest is older than yesterday -- never a reason text a repo's command wrote
    And   a VERDICT or a night directory that is a symlink or another user's, a report directory git tracks, and a night dated after today are not read

  @S-nightly-005
  Scenario: UI-walk replays run every night, agent walks where pages changed and on rotation
    Given replay entries (deterministic scripts) and walk entries with walk-paths EREs
    Then  every replay runs every night as a layer
    And   an agent walk runs when its paths changed since the last green night (all of them when there is none), or on its seventh of the week, at most nightly_walk_max= (3) a night
    And   the journeys left out by the cap are listed, and a passing agent walk is proposed for conversion into a replay script

  @S-nightly-006
  Scenario: the fix agent works on a branch, under a cap, and merges nothing
    Given nightly_fix=on, a per-night cap and a fix entry
    When  a night is red
    Then  the fix command runs once with ANT_NIGHTLY_BRIEF (FIX-BRIEF.md: the red layers, the last green commit to bisect from, the rules), ANT_NIGHTLY_BRANCH=nightly-fix/D, ANT_NIGHTLY_CAP_TOKENS and ANT_NIGHTLY_CAP_USD
    And   the report names its branch for a human to merge; any ref other than nightly-fix/* it changed (branches, tags, remote-tracking refs), a remote's branch or tag it pushed, HEAD, the tracked files or .ant/config and .ant/nightly.conf makes the night red, named -- detected after the fact, not prevented
    And   a nightly_merge= other than nobody refuses to run
  @S-nightly-007
  Scenario: the fix agent works in a worktree of its own, and the checkout is out of bounds
    When  a red night starts the fix agent
    Then  the runner adds a worktree on nightly-fix/D (the branch kept for a person, the worktree removed after) and runs the fix command there
    And   a file it writes into the checkout -- tracked, untracked or ignored (a .env, a conftest.py) -- or into the checkout's git hooks or config makes the night red, named; a fix written in its own worktree leaves the checkout's next night as red as it was
  @S-nightly-008
  Scenario: the remotes are checked on every host, and an unchecked remote is said
    Then  ls-remote runs under timeout(1) or gtimeout when one is there and unbounded otherwise, with no terminal prompt, so a push by URL is seen on a host without timeout(1)
    And   a remote that cannot be read before or after the agent ran makes the night red: "remote <r> could not be read ... went unchecked"
    And   its own nightly-fix/* branch, pushed to the remote and fetched back, is allowed; anything else that moved is "changed while it ran (by it, or by someone else)"
  @S-nightly-009
  Scenario: the runner's own files are out of the agent's reach, and the checkout is watched whole
    Then  the agent's worktree is in a temp directory of its own, not beside the runner's settings snapshot and mtime marker; a snapshot it rewrote is put back before anything reads it, and a marker moved to the future or removed is red
    And   the logs path and the settings are fixed before the agent starts; only the logs directory is left out of the checkout check, so a verdict record or a walk file it plants under .ant/work is red, as are the repository's git hooks and its git config read as keys
    And   a file copied in with its old mtime kept shows as the checkout itself changing; a logs_dir with glob characters is matched literally
    And   its own branch only: push -u of it (the upstream git records) is allowed; another night's nightly-fix/* is not its own; a worktree left registered by a killed night is pruned before the next
  @S-nightly-010
  Scenario: nothing the runner reads after the agent is a file the agent could reach, and what it leaves running is stopped
    Then  the checkout check compares change times (ctime) against a start time held in memory, not a marker file: touching any file of the runner's after a write hides nothing, and a hook rewritten in place with its old mtime put back is red
    And   the agent runs in a process group of its own under the runner's own time limit; anything of that group still running when it returns is red ("processes it left running") and stopped, so a delayed write cannot turn the next night green; a child that calls setsid or setpgid leaves the group (detection, not containment)
    And   the settings are held in memory, and the report body is held in memory while the agent runs and written back after
    And   in the logs only tonight's directory entry, FIX-REPORT.md and the fix log are left out: a planted ant/last-gate or hotfix row is red
    And   a removed runner temp directory is red and made again; a logs_dir with a trailing slash or "//" gives no false red; only the runner's own stale worktree registration is removed, never the user's
  @S-nightly-011
  Scenario: a red night does not turn green at the same commit, and the night's own record survives the agent
    Given a night that was RED at commit C
    When  the next night that runs is at C and its layers pass
    Then  it is RED: "unchanged commit C, red on <date> -- a flake, or something outside the tree changed; a new commit clears it", and it stays red until HEAD moves (any commit clears it); the fix agent does not run for it
    And   before the fix agent starts, tonight's VERDICT and REPORT.md are written as RED ("the run did not finish"); a runner the agent killed leaves that red night unless the agent writes the record itself (S-nightly-012: only what was sent is beyond its reach); one that removes tonight's directory, makes it read-only or puts a directory where VERDICT goes is named and the night still written
    And   a night that started (its directory holds what a run writes) and wrote no verdict is RED "the run started and did not finish", its REPORT.md kept and sent with the next night; only a night with nothing is "no run recorded"
    And   a find without -cnewer makes the night red ("this find has no -cnewer"); logs_dir spelled with ./, .. or // is compared physically, no false red; a TERM, INT, HUP or QUIT to the runner stops the agent's group; zombies do not count as left running, and what is left is named
  @S-nightly-012
  Scenario: the fix agent runs only with a channel that cannot be retracted, and tonight's RED is sent before it starts
    Given nightly_fix=on
    Then  ant nightly set refuses it unless nightly_notify= names a channel that cannot be retracted (S-nightly-013), and refuses to remove the last one while it is on; a hand-written config without one starts no agent ("not started: ... cannot be retracted")
    And   before the agent starts, the provisional RED (wording in S-nightly-013) is sent to every external channel; when no qualifying channel takes it, the agent does not start ("not started: the RED could not be sent")
    And   this is the guarantee for slack and email (S-nightly-013): an agent that forges a GREEN record and kills the runner cannot unsend it; a Telegram, ntfy or Discord copy can be deleted with its own credentials; the local same-commit rule and the file checks are second lines a same-user agent can reach
    And   the same-commit rule reads the commit from the VERDICT line ("at <hex>"), COMMIT is written again from memory after the agent, VERDICT and REPORT.md are removed before the final write, and a re-run of tonight's date at the same commit counts tonight's earlier record
    And   a night whose directory is gone but whose nightly-fix/<date> branch exists started: RED, at the branch's fork point (wording in S-nightly-013)
  @S-nightly-013
  Scenario: only a channel that cannot be retracted qualifies, the night's channels are fixed at its start, and a skip hides no red
    Given nightly_fix=on
    Then  the agent needs slack or email (or other, on the user's word): ant nightly set refuses telegram, push or discord alone, refuses a channel whose key is not in the secrets file, never refuses a call that turns nightly off (its last nightly= is off) or leaves nightly_fix off, nor a key unrelated to the fix agent; a hand-written telegram/push/discord-only config starts no agent, and the agent starts only when a qualifying channel took the provisional RED
    And   the provisional says "this night stays RED: this runner never sends GREEN for a night the fix agent ran -- a GREEN for D at C is not from it", and the runner never sends GREEN for a date whose fix brief or nightly-fix branch exists
    And   the secrets file is read once at the start of the run and used for every message of the night; a change to it or to ~/.curlrc while the agent ran is red, named; curl is called with -q
    And   night_commit reads a commit only from RED and GREEN lines, the rule passes over SKIPPED nights, and a SKIPPED re-run of a red date keeps it RED
    And   reds that only say how the night is kept (no-history, nothing) start no fix agent; a night known only by its nightly-fix branch is "RED (it ran: its nightly-fix branch exists, its record is gone)"
  @S-nightly-014
  Scenario: Discord does not qualify, set judges the final values, and what the runner reads cannot block or mislabel it
    Given nightly=on
    Then  Discord receives every message but does not qualify for the fix agent (operator 2026-11-30: a webhook can delete a message whose id it guesses); ant nightly set refuses discord alone, a hand-written discord-only config starts no agent
    And   ant nightly set judges the values the call leaves (a repeated key's last value, else the stored one): a call whose last nightly= is off, or that leaves nightly_fix off, is taken, and a channel's key is not asked for when the call turns nightly off (a module merely stored off is still checked, so the refusal comes at once), nightly=on counts as touching the fix agent and the channels, so a stored telegram-only agent is not turned back on; a key that is blank or only a comment is no key, at set time and at run time (EMAIL_TO and OTHER_NOTIFY_CMD alike: nothing is handed to mail or the command)
    And   the secrets file and ~/.curlrc are hashed by mode, links, owner, size and content (no date column) or a link's target and, when it is a regular file, what it points at; only a regular file is read -- a FIFO already there, at tonight's COMMIT or at the lock's pid blocks nothing and counts as changed
    And   a change to the secrets file or ~/.curlrc while the agent ran adds the red fix-agent-changed-notify, so the channel says it; it comes from the comparison, never from the names of processes the agent left running
    And   a night with no verdict of its own is announced with how it is known ("<date> (the run started and did not finish)" or "<date> (it ran: its nightly-fix branch exists, its record is gone)")
    And   a re-run of a date whose RED names no commit looks back to the nights before for the same-commit rule; a skipped re-run of a date already RED sends nothing new
    And   every git the runner itself calls runs with core.fsmonitor=false (status and ls-files would run the checkout's hook)
  @S-nightly-015
  Scenario: a replay can keep its walk with the night's report
    Given a replay entry whose command is scripts/ui-walk.sh --out "$ANT_NIGHTLY_DIR/ui" ...
    When  the night runs it
    Then  layer and replay commands see ANT_NIGHTLY_DIR, the night's own directory (<logs_dir>/nightly/<date>), so the walk's screenshots, video and walk.md sit beside REPORT.md
```

## Must NOT
- @N-nightly-001 the nightly module lowers, skips or replaces any per-merge or per-deploy gate

## Revisions
- 2026-11-28 · created · decision: none -- every feature runs inside one change; nothing schedules checks that no change's gate runs, nor reports a night that did not run
- 2026-11-28 · +S-nightly-001..006 +N-nightly-001 · decision: none -- operator (2026-11-27): optional, default off, first-use interview, a report every night; the additive shape (nightly runs only what no gate runs) chosen over a lighter merge gate for tier 1-2, because most merges are tier 3-4 and need the full verdict anyway; nobody merges a nightly fix automatically
- 2026-11-28 · ~S-nightly-002 ~S-nightly-003 ~S-nightly-004 ~S-nightly-006 · decision: none -- tier 4 review round 1 (sonnet, opus security lens): a layer reading stdin ate the entries after it; outcomes matched anywhere in the line; nights not run before a green one were never sent; a symlinked or committed VERDICT put a secret or repo text into the session; OTHER_NOTIFY_CMD was on argv; the fix agent could push, tag, or turn its own notification off unseen
- 2026-11-28 · +S-nightly-007 +S-nightly-008 · decision: none -- tier 4 review round 2 (opus security lens, sonnet): without timeout(1) ls-remote never ran and a push went unseen, and a remote that failed to read was silent; the agent worked in the checkout, where an ignored .env turned the next night green; its own pushed branch read as a violation; a colleague's push in the window read as the agent's. A worktree of its own was chosen over checking `git status --ignored` alone: the check still runs (by mtime, untracked and ignored files included), but only a separate worktree keeps a well-meant fix out of the checkout the next night runs
- 2026-11-28 · +S-nightly-009 · decision: none -- tier 4 review round 3 (opus security lens, sonnet): the worktree sat beside the runner's snapshot and marker, so the agent could silence its night and blind the check; .ant/work was left out of the check, so a planted verdict record went unseen; the hooks/config check had no test; push -u and a stale worktree gave false reds or none at all; a top-level cp -p and logs_dir=* hid writes. Detection, not containment: the agent runs as the same user (references/nightly.md)
- 2026-11-28 · +S-nightly-010 · decision: none -- tier 4 review round 4 (opus security lens, sonnet): touching the mtime marker to now hid every write; a child the agent left running wrote after the checks; the logs were left out whole, so a forged last-gate went unseen and the report body could be rewritten; a removed temp dir fell back to defaults; a trailing slash gave a false red; worktree prune dropped the user's own registrations. ctime against a start time in memory chosen over a second marker, which an agent can touch as well
- 2026-11-28 · +S-nightly-011 · decision: none -- tier 4 review round 5 (opus security lens, sonnet): an agent that killed the runner, or removed or locked tonight's directory, left no record and the next night was green; BusyBox find turned the check off silently; ./ and .. in logs_dir gave a permanent false red; a TERM to the runner's group left the agent unbounded. The operator chose the structural rule -- green at the same commit as the last red is red -- as the primary guard, over chasing each same-user route with another file check
- 2026-11-28 · +S-nightly-012 ~S-nightly-011 · decision: none -- operator (2026-11-28): the fix agent only with an external notification channel, because a RED sent before it starts is the one record a same-user agent cannot take back; tier 4 review round 6 (opus security lens, sonnet): removing COMMIT or tonight's directory, a mode on VERDICT, a forged record with the runner killed, or a re-run of the date turned the next night green; S-nightly-011 and nightly.md had claimed the local rule closes that class
- 2026-11-29 · +S-nightly-013 ~S-nightly-012 · decision: none -- operator (2026-11-29): the fix agent needs a channel that cannot be retracted (slack, discord, email; other on the user's word), Telegram and ntfy alone do not qualify; anything that needs the agent to use the notification credentials is a documented residual. Tier 4 review round 7 (sonnet, opus security lens): the secrets file was read live, so an agent could redirect later messages unseen; the provisional invited a later GREEN to override it; SKIPPED lines lent their "at <hex>" to the rule; a SKIPPED re-run stopped the same-date rule; set refused unrelated keys under a stored combination and took a channel with no key
- 2026-11-30 · +S-nightly-014 ~S-nightly-012 ~S-nightly-013 · decision: none -- operator (2026-11-30): Discord classed with Telegram and ntfy -- it receives everything and does not qualify alone, because a webhook can delete a message whose id it guesses; review round 8 LOWs (opus security lens, sonnet): set decided "off" from any nightly=off in the call and never counted nightly=on, so a Telegram-only agent could be stored and turned back on; fhash read the ls date column (a false red at six months) and blocked on a FIFO; a branch-only night was announced as "started and did not finish"; a RED with no commit stopped the look-back; a blank OTHER_NOTIFY_CMD counted as a channel; each skipped re-run of a red date sent another RED; git status ran the checkout's fsmonitor
- 2026-12-01 · ~S-nightly-014 · decision: none -- review A round 1 (sonnet, opus security lens): at run time a blank or comment-only EMAIL_TO was still handed to mail, so a permissive MTA made it "sent" and qualifying; a linked ~/.curlrc was hashed by its target name only; fix-agent-changed-notify also matched a left process named like curlrc; "never blocks" claimed more than a check-then-read gives
- 2026-12-01 · +S-nightly-015 · decision: none -- a replay is a UI walk script; scripts/ui-walk.sh --out "$ANT_NIGHTLY_DIR/ui" keeps its screenshots beside the night's report instead of in a directory no report names
