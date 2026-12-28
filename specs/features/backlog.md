# Feature: backlog

`ant backlog` shows a repo's backlog the way a ranking needs it: the open count per priority, every place where the summary line or a ranking table disagrees with the entries, the entries deferred to a date, and the commits the entries cite that HEAD can no longer reach; it draws the ranked table and the Optimal timeline from the rows the ranking chose. The numbers come from the kit's `scripts/_backlog_ranking.py`, which a repo's own gate can run without the plugin; the method (three axes, Fastest and Optimal, batch cuts, the table's columns) is `skills/ant-mode/references/backlog.md`. Everything a repo writes its own way -- the file, the priority scale, the summary line, the ranking tables, the words for "not deployed" -- is a `backlog*` key in `.ant/config`, and a repo with none of them gets a working generic layout. Who relies on it: whoever decides what to work on next from a ranking, and the agent that would otherwise count entries by hand or rank an item that is already fixed.

Its threat boundary is the one the antchup feature states (git's): what a clone delivers -- its committed backlog, links, `.ant/config`, cited ids and the shape of its history (shallow, partial, empty, odd refs) -- is in scope, and in an untrusted clone none of it makes `ant backlog` or `ant stale` read a file of the user's, run a program, fetch, block or allocate without bound: no time that grows faster than the file, git asked once per kind of question, not once per id or per pair. ant stale's history search runs no textconv, no signature check and no mailmap: a committed .gitattributes, signed commits or a committed .mailmap would otherwise reach the user's own textconv driver, gpg and memory, so those are promises; only -O/dev/null (no order file, which nothing committed can name) is cheap defence against an out-of-scope config. Known exceptions, each a docs/backlog.md entry: ant stale's pickaxe holds a whole blob in memory and runs rename detection per commit ("ant stale's search cost": memory and time); a git that ignores GIT_NO_LAZY_FETCH fetches; a committed link at the default backlog path is looked up (an automounter); a python without the int-digit limit converts a summary number of millions of digits slowly. A `.git` directory the user unpacked or copied from elsewhere is out of scope, because git runs its config for any repository the user owns. The rules for the user are the antchup feature's: trust a repository only when you would run its `.ant/config` yourself (trusted, its deployed_sha_cmd= runs on "what next"); run ant, as git, only where git made the `.git`.

```gherkin
Feature: backlog
  @S-backlog-001
  Scenario: the open count per priority comes from the entries
    Given a backlog whose entries start "- `P<n>`", some struck through, some carrying a closed marker such as "(fixed", and a format template line
    When  ant backlog show runs
    Then  its first line gives the open count per priority of the scale, counting only open entries, and its last line repeats it
    And   it lists the open entries of --pri (default the top two priorities) with their line numbers and the heading above each

  @S-backlog-002
  Scenario: the summary line drifted
    Given a summary line whose per-priority count, or whose total, differs from the entries, or whose total is not the sum of its own parts
    When  ant backlog show or ant backlog check runs
    Then  each disagreement is named with both numbers, show ends "<n> drift(s) -- report them before ranking" and exits 1, check ends FAILED and exits 1
    And   a number in bold counts the same as a plain one

  @S-backlog-003
  Scenario: a ranking table drifted
    Given backlog_tables= names a count table, a bands table and a top table
    Then  a count heading that differs from the open count of its priorities, band rows that do not add up to their heading, a top row whose parts are not its total, a covered count that is not the rows' sum, a universe that is not the open count, or rows that are not really the top sections by count are each named
    And   ties among the top sections pass, and a section that grew past the smallest listed row without being listed fails

  @S-backlog-004
  Scenario: a ranking block that is gone is drift, a backlog without one is not
    Given backlog_tables= is set and the backlog has neither the summary nor any of those tables, or one configured table is missing
    Then  check names it as drift
    And   with no table configured and no summary line, the counts print with a notice that nothing cross-checks them, and that is not a failure
    And   a summary line backlog_summary_re= is set for (even to its default) that matches nothing is drift, and so is a configured top or bands table with open entries whose rows do not read (an extra column, another row shape): rows that were not read never agree
    And   a check that read only the tables never says the summary matched, and one that read only the summary's total says so
    And   where backlog_summary_re= or backlog_summary_item_re= is set, a summary whose per-priority counts do not read, with entries open, is drift

  @S-backlog-005
  Scenario: a repo's own layout is keys, not code
    Given backlog=, backlog_priorities=, backlog_closed_re=, backlog_summary_re=, backlog_count_re=, backlog_top_re=, backlog_undeployed_re=, backlog_deployed_re= and backlog_quote_re= describe a backlog written in another language and on another scale
    Then  the counts, drift, deploy claims and time gate read it as they read the default layout
    And   a key that does not compile, a backlog* key that does not exist, or a malformed backlog_tables= fails with exit 2 naming the key, and a .ant/config that is not UTF-8, or is over 1 MiB, fails with exit 2 saying which (only a regular file is read); ant backlog config prints every key with its value and whether it is set or the default
    And   a backlog that resolves outside the repository (an absolute or ../ backlog=, a committed link) is not read: check fails naming it, and nothing of the file is printed
    And   so is one inside it that git does not track -- the user's ignored .env, the git directory's config, the default path committed as a link to either -- unless it is the default path itself, reached through no link; a tree with no git above it was not cloned and is read; git is never started in a directory backlog= names (a committed bare-repository layout there runs nothing), and a git that cannot answer fails, said as such

  @S-backlog-006
  Scenario: an entry deferred to a date stays off the ranking
    Given an open entry with the clock mark whose latest ISO date anywhere in the entry is after today
    Then  ant backlog show lists it under TIME-GATED with that date and the line it is on
    And   an entry whose date has passed, an entry with a future date but no clock mark, and a closed entry are not listed
    And   a date that does not exist ("2026-02-30") is no date: it gates nothing and stops nothing

  @S-backlog-007
  Scenario: a cited commit HEAD cannot reach
    Given an entry citing in backticks a commit that exists in the clone and is not an ancestor of HEAD
    When  ant backlog check runs
    Then  it fails naming the commit when their number exceeds backlog_dangling_baseline= (default 0), and says how to find the replacement
    And   a backticked hex run git does not resolve as a commit (a date, a file magic, a number) is never reported; a backlog that cites none says there is nothing to check
    And   in a shallow clone, or where git cannot resolve HEAD, a backlog that cites commits fails as unreadable rather than passing

  @S-backlog-008
  Scenario: "not deployed" is a claim with an expiry date
    Given open entries whose lines say "not deployed" and name commits
    When  ant backlog check runs with --deployed <sha>, or with deployed_sha_cmd= set, or with deploys recorded in the file ("deployed `<sha>`")
    Then  a line whose every named commit is an ancestor of a base is listed as stale with the base it was judged against, as a warning that does not fail the check
    And   a line with a commit not yet deployed, a quoted "not deployed", and a line between two entries are not listed; a claim that names no commit is listed apart as one git cannot judge
    And   a deploy record that a "not deployed", "not yet deployed" or "never deployed" claim overlaps is no deploy ("never deployed `<sha>`"), one beside such a claim still is; a deploy record whose commit is not 7-40 hex is ignored
    And   deployed_sha_cmd= runs bounded to 20 s, and the output says which commit it gave, or that it did not finish

  @S-backlog-009
  Scenario: the table is drawn by display width
    Given rows mixing CJK and Latin text, long enough to wrap
    When  ant backlog table runs, in en, zh-TW or zh-CN
    Then  every line of the table has the same display width, a CJK character counting two columns and a combining mark none, with the headers of that language
    And   a cell carrying markdown (bold, code, a link, strikethrough, emphasis) is refused with exit 1, naming the row and the construct

  @S-backlog-010
  Scenario: the timeline is drawn from the table's rows
    Given rows.json and a plan of milestones done, ready or waiting
    When  ant backlog timeline runs
    Then  each milestone is one line with its glyph (● done, ◐ ready, ○ waiting) and its hours or "waits on <who>", each row appears under exactly one milestone with its size, the first line is the Optimal plan (S-backlog-016), the second gives the hours left and the next milestone, and the last line is the Fastest ordering
    And   a row missing or placed twice, a waiting milestone that names no one, a ready one that names someone, or a missing Fastest line is refused with exit 1
    And   a plan of kind schedule needs no Fastest and no sizes, and refuses an ETA that holds no range and is not "unknown" -- a single number, a date ("2026-12-01", "2026-12"), a "range" whose end is below its start with no unit on both sides ("12-01", "2026年12-01") -- while words around a range ("~20-40 min", "1-2 working days", "20 minutes - 40 minutes", "1 working day - 2 working days") and a range across units ("45 min - 1 h") are fine
    And   two rows with the same n, or rows, a plan, milestones or items of another shape, are refused with exit 1, not a traceback

  @S-backlog-012
  Scenario: an untrusted repository's .ant/config is not read
    Given a clone whose .ant/config sets backlog= to another tracked file, backlog_lang= and a deployed_sha_cmd= that writes a marker, and whose own git config names it under ant.trustedRepo, while the user's global and system git config do not (S-antchup-008)
    When  ant backlog check, show, config or table runs in it
    Then  no key of its .ant/config is read and no command runs: the default backlog path is counted, the table is drawn in English, config says ".ant/config not read -- every key is its default"
    And   show, check and config print one line saying the repository is not trusted and the command that trusts it; table and timeline print only the drawing
    And   once the user's global git config lists its real path, the keys apply and deployed_sha_cmd= runs as before; the kit's counter run by itself (a repo's own gate) reads .ant/config as always, and reads the defaults only when given --no-config, for that call only
    And   ant stale, which the method runs on "what next" too, runs deployed_sha_cmd= only in a trusted repository: elsewhere it does not open .ant/config, the deployed state is unknown (exit 4) and one line says how to trust it; its history search and its fix line run no textconv and no signature check and read no mailmap -- a committed .gitattributes choosing the user's own textconv driver, signed commits under the user's log.showSignature, a committed .mailmap of any size -- and read no order file (that one only a git config names: cheap defence, the boundary above), and an untrusted repository fetches nothing (no core.sshCommand runs); a search git could not finish (an untrusted partial clone) is unknown (exit 4), never "not fixed", a trusted partial clone fetches what the search needs and finds the fix; a repository with no commits is "not found" (exit 1), HEAD on no commit while other refs hold history is unknown (exit 4), and so is a string a shallow clone does not find; the commit subject is capped and filtered, and so is a deployed_sha_cmd's output
    And   a FIFO at the default backlog path is no backlog, never waited on, and a backlog over 8 MiB (a committed file that packs to a few KB, or a sparse one) fails by its size, never read, and one that is not UTF-8 fails saying so; under 8 MiB no shape of entries, quotes, cited ids, deploy records or claims takes time that grows faster than the file, nor memory that adds up over the ids (a cited id is looked up as an id among the objects the clone has -- no ref named like it, no object parsed, peeled or fetched, no ambiguity hint -- each is typed from its header, and one walk answers reachability), a cited annotated tag over 1 MiB, or more than 8 tags from what it names, is not followed (git reads a tag whole) and leaves the citations unreadable, FAILED, as does one whose header is not in the form git itself writes (object <full lower-case id>, type, tag, tagger, then a blank line or its end): never followed, never skipped, and a cited id of an object a partial or treeless clone lacks stops no other answer; a git call of the citation scan that fails, is cut short or runs past the scan's one deadline (120 s) leaves the citations unreadable -- FAILED, naming why -- never "none" or OK; an untrusted .ant/config is never opened, by the counter or by the citation module it imports: one committed as a link to /dev/zero, or not UTF-8, changes nothing; the backlog's own lines reach the output through the filter ant status uses (no control, C1, bidi or line-separator character)

  @S-backlog-011
  Scenario: the counter ships in the kit
    Given a repo where ant init ran
    Then  scripts/_backlog_ranking.py and scripts/_backlog_dangling_shas.py are vendored, ant doctor reports drift when the repo's copy differs from the plugin's, and python3 scripts/_backlog_ranking.py check runs without the plugin with the same verdict as ant backlog check

  @S-backlog-013
  Scenario: a route per row, optional
    Given rows.json rows that carry "route": ready, checks-first or owner-decision
    When  ant backlog table runs
    Then  the table gains a Route column in the table's language (ready / checks / owner; 就緒 / 先建檢查 / 待決定 and 就绪 / 先建检查 / 待决定), still every line one display width
    And   a row whose route is ready and that names no "check" (the exact test), a row whose route is checks-first and that names no "owner", and a route of another value are refused with exit 1 naming the row
    And   rows with no route draw the table as before (no Route column); a table mixing both shows "-" for the untagged rows

  @S-backlog-014
  Scenario: an item without a check never enters a batch as ready
    Given a plan milestone in state ready
    When  ant backlog timeline runs
    Then  a row in it whose route is checks-first or owner-decision is refused naming the row and the milestone; untagged rows pass

  @S-backlog-016
  Scenario: the timeline names Optimal and checks Fastest
    Given rows.json and a backlog plan whose fastest is {"order": [<n>, ...], "why": "<short reason>"}
    When  ant backlog timeline runs, in en, zh-TW or zh-CN
    Then  the first line is "Optimal: " followed by each milestone in plan order with its items ("B0 6 → B1 1, 2 → B2 3", the join and the label's colon in the language), derived from the milestones and never written in the plan, and the line after it keeps the hours left, the count and the next milestone
    And   the last line is "Fastest: " followed by the order as "5 → 1 → 2" and the why; an order equal to Optimal's reads "same as Optimal" (與 Optimal 相同, 与 Optimal 相同) instead of the ids
    And   an order id that is not a row, a row missing from the order or in it twice, an order that differs from Optimal with no why, a why (or a string fastest) that repeats the Fastest label ("Fastest:", or starting with "Fastest", fullwidth forms folded) or holds a control, format or line-separator character (a newline would add a line nobody checked; escape, zero-width, bidi, U+2028), and any printed line of a backlog timeline holding one (a title, item, aside, cost or wait), or an order or why of another shape is refused with exit 1 naming it, as is any line wider than the width limit (the refusal quotes the line clipped) and JSON nested too deep to read
    And   a string fastest, the form before 0.13.6, still draws as written for this one version, with a deprecation line on stderr naming the structured form; a plan of kind schedule draws neither line
  @S-backlog-015
  Scenario: the method runs as a slash command
    Given the plugin is installed
    When  the user types /backlog
    Then  the backlog skill loads and has the method followed from references/backlog.md, which stays the one copy of it: the skill names the commands it uses, each an existing ant subcommand, and restates none of the method's steps

  @S-backlog-017
  Scenario: every open entry belongs to a plan
    Given a backlog that declares plans in lines "- plan `<name>` rank <n> -- <file>" (backlog_plan_decl_re=) and whose entry lines carry tags "`plan:<name>[,<name>]`" (backlog_plan_re=), some entries untagged
    When  ant backlog show or ant backlog check runs
    Then  each declared plan is listed in rank order with its open count per priority and its file, an entry tagged with two plans counts in both, and every untagged open entry counts in the plan "default", listed after the declared ones unless it is declared itself
    And   a tag on an open entry naming no declared plan, a plan declared twice, two plans with one rank, and a plan file that is absolute or climbs out with ".." are each drift naming the line: show ends with the drift count and exits 1, check ends FAILED and exits 1; a tag on a closed entry is not judged and "default" never needs declaring
    And   a backlog with no declaration and no tag reads as before, every open entry in "default", with no drift; the plan file is named, never opened
    And   a backlog_plan_re= without a group, or a backlog_plan_decl_re= without the named groups name and rank, fails with exit 2 naming the key

  @S-backlog-018
  Scenario: one machine-readable line per plan
    Given the backlog of S-backlog-017, some tagged entries closed
    When  ant backlog show --plans runs
    Then  it prints, in rank order and default last, one line per plan "PLAN " followed by one JSON object in ASCII (name, rank or null for an undeclared default, state "open" when it has open entries else "clear", open, done = its closed entries still in the file plus its entries deleted in the window (S-backlog-022), next = its highest-priority open entry first in the file as line, pri and text, or null, file, low and display as S-backlog-024 gives them), and nothing else before the verdict line, so a session task list can be generated from it and never written by hand
    And   drift still ends it with exit 1, as show does

  @S-backlog-023
  Scenario: the per-plan table an antchup reply starts with
    Given a backlog that declares plans (S-backlog-017)
    When  ant backlog show --plans-md [--lang en|zh-TW|zh-CN] [--since D] runs
    Then  it prints a Markdown table and nothing else before the verdict line: a header in the language (--lang, else backlog_lang= in a trusted repository, else en; zh-TW "| # | 計畫 | 未完成 | 今天完成 | 現況 |"), a delimiter row, then one row per plan in the order of show --plans (rank order, an undeclared default last), its plan cell the display name (S-backlog-024), so declared plans + 1 rows when default is undeclared
    And   each row's # is the rank ("-" for an undeclared default), plan the name, open and done the same numbers show --plans gives (done from the same source as show's DONE since line, S-backlog-022), and its last cell empty for the agent to fill; with --since the done header names the window ("done since <YYYY-MM-DD HH:MM>") instead of today
    And   a "|" or "\" inside a cell is escaped ("\|", "\\") so no cell splits the row; the table is plain Markdown, never padded to a width, so the client renders it to the console
    And   a backlog with no plan declared prints one line "PLANS: none declared -- every open entry is in default (<n> open, <d> done); no table" instead of a table, then the verdict
    And   drift still ends it with exit 1, as show does

  @S-backlog-019
  Scenario: the session task list is generated from the plans, with a digest
    Given the backlog of S-backlog-017
    When  ant backlog tasks runs
    Then  it prints one line per plan, "TASK " followed by one JSON object in ASCII {"plan", "subject", "status", "description"}, in the order of show --plans but with every LOW-only declared plan (S-backlog-024) moved after the other declared plans and before an undeclared default, an undeclared default with no entry (0 open, 0 done) left out; subject is "<rank>. <display>: <open> open / <done> done" ("<display>: ..." for an undeclared default), the rank the declared one and display the S-backlog-024 display name; description is the next entry's text, or "nothing open"
    And   status needs no judgement: "completed" for a clear plan, "in_progress" for the first plan in that order with open entries that is not LOW-only (the first LOW-only one when every open plan is), "pending" for every other one with open entries
    And   then "DIGEST <16 hex>", the first 16 hex of the SHA-256 of the TASK lines (each with its newline), and the verdict "ant backlog tasks: <n> task(s), <k> open, digest <16 hex>; done since <window start>" (S-backlog-022); the same backlog gives the same digest, and an entry opened, closed, retagged or reworded as a plan's next entry gives another
    And   drift still ends it with exit 1, as show does

  @S-backlog-020
  Scenario: the digest a session applied is recorded where ant status reads it
    Given a session applied the TASK lines to its task list (created, updated and deleted until the list equals them)
    When  ant backlog tasks --applied <digest> runs in a repository the user trusted
    Then  when <digest> is the current digest it writes it, one line, to <logs_dir>/ant/tasks-mirror (an ignored local record, written through a temporary file and a rename, never through a link) and ends "ant backlog tasks: applied <digest>", exit 0
    And   a digest that is not the current one is refused, exit 1, naming the current digest and writing nothing; a value that is not 16 lower-case hex is a usage error, exit 2
    And   in a repository not trusted it writes nothing, exit 1, saying ant status would not read it there

  @S-backlog-022
  Scenario: done counts the entries deleted in git history within a window
    Given a backlog file in git whose landed entries are deleted, not marked, and a window: by default today since 00:00 in the local timezone of the process (TZ, else the system's), or --since YYYY-MM-DD, YYYY-MM-DDTHH:MM or <n>h
    When  ant backlog show, show --plans or tasks runs
    Then  a plan's done is its entries closed in place in the file, plus each entry line deleted from the backlog file by a commit in the window whose bold title (else its text) no entry line in the current file has, counted once per title, for the plans its last deleted line tagged (default when untagged, a plan no longer declared ignored)
    And   an entry rewritten (deleted and added again with the same title, in one commit or across the window), moved to another plan, or marked in place is not counted from history, and one deleted twice counts once
    And   show prints one line "  DONE since <window start>: <plan> <n>, ..." and the verdict of show --plans and tasks ends "; done since <window start>"
    And   when git cannot read the history (no git, not tracked, a shallow clone, git failed or ran past 10 s) done is the in-place count only, show prints "  DONE: closed in place only -- <why>" and the verdicts end "; done in place only -- <why>", exit status unchanged; it never crashes
    And   the DIGEST is computed from the TASK lines with done counted in place only, so the window (the clock, --since) never changes it: it changes when the backlog file does, or when a time gate of S-backlog-024 passes

  @S-backlog-024
  Scenario: a plan with only LOW or waiting work is shown as <name>_low and picked last
    Given a backlog that declares plans (S-backlog-017), and three keys in .ant/config (in a trusted repository; the defaults otherwise): backlog_low_re= (default "審查 LOW|\breview LOW\b"), backlog_low_pri= (default "P3 P4"; a default priority not on the scale is ignored, a set one must be on it; empty: none) and backlog_trust_re= (default "(?i)trust[ -]boundary|\btier[ -]?4\b|信任邊界")
    When  ant backlog show, show --plans, show --plans-md or tasks runs
    Then  an open entry is not real work when its bold title (else its text, plan tags removed) matches backlog_low_re=, or its priority is in backlog_low_pri=, or it is time-gated (the clock mark and a date after today, as show's TIME-GATED list), unless any line of the entry matches backlog_trust_re=, which keeps it real work
    And   a plan with open entries none of which is real work is LOW-only: show --plans gives it "low": true and "display": "<name>_low", every other plan "low": false and "display": "<name>"; show lists it by its display name and prints one "  LOW-ONLY: <names> -- ..." line naming them; show --plans-md and tasks use the display name
    And   the declared name, rank and file never change, no plan tag is read or written differently, and a plan gains real work back (its suffix goes) as soon as one open entry is real work
    And   a backlog_low_re= or backlog_trust_re= that does not compile, or a backlog_low_pri= naming a priority not on the scale, fails with exit 2 naming the key
```

## Must NOT
- @N-backlog-001 no ant backlog subcommand writes the backlog or any other file in the repo (but tasks --applied, which writes its one ignored local record, S-backlog-020), nor fetches anything (in a partial clone, a cited id the clone lacks is not fetched: GIT_NO_LAZY_FETCH, with a git that honours it); the one command any of them runs is deployed_sha_cmd=, by check, as ant stale runs it, and only in a repository the user has trusted (S-backlog-012)
- @N-backlog-002 a scan that read nothing never prints the words of a clean result: a configured backlog that is missing, a ranking block that is gone, unreadable citations each fail, and so does a citation scan with a git call that failed, was cut short or ran past the scan's deadline

## Revisions
- 2026-11-30 · created · +S-backlog-001..011 +N-backlog-001..002 · decision: none -- the backlog method and its counter lived in one repo's own skill and scripts; moved into ant-mode as a reference, a command and a kit file, with every repo-specific word a key in .ant/config
- 2026-12-01 · ~S-backlog-004 ~S-backlog-006 ~S-backlog-008 ~S-backlog-010 ~N-backlog-001 · decision: none -- review round 1 (sonnet, opus security lens): a configured summary line that was gone, and top or bands rows that did not read, passed check, and a tables-only check said "the summary and tables match"; "never deployed `<sha>`" counted as a deploy record; a date that does not exist stopped show with a traceback; a duplicate row and a date-shaped ETA passed the timeline; deployed_sha_cmd ran unbounded and unnamed
- 2026-12-01 · ~S-backlog-004 ~S-backlog-005 ~S-backlog-008 ~S-backlog-010 · decision: none -- review round 2 (opus security lens, sonnet): a summary whose per-priority counts did not read passed on its total; a backlog= or a committed link could make ant backlog print any file of the user's; a line with a deploy record and a later "not deployed" lost its record; the whole-value ETA rule refused real ranges and still took "2026-12"
- 2026-12-01 · ~S-backlog-005 ~S-backlog-010 · decision: none -- review round 3 (opus security lens, sonnet): inside the repository was not enough -- a backlog= naming the user's ignored .env or the git directory's config, or the default path committed as a link to one, printed it, so the file read must be one git tracks; the round-2 ETA rule refused a unit spelt out in full ("20 minutes - 40 minutes") and a range across units ("45 min - 1 h")
- 2026-12-01 · ~S-backlog-005 · decision: none -- review round 4 (opus security lens): the tracked check ran git in the directory backlog= named, where a committed bare-repository layout ran its own core.fsmonitor; it now runs from the checkout's top with fsmonitor off
- 2026-12-01 · ~N-backlog-001 · decision: none -- review round 5 (opus security lens): in a partial clone, each cited id the clone lacked made check fetch from the origin (a read command writing objects and waiting on the network); git now runs with GIT_NO_LAZY_FETCH=1
- 2026-12-01 · +S-backlog-012 ~N-backlog-001 · decision: none -- operator 2026-12-01 ("only in a trusted repo"): the method runs ant backlog on "what next" in whatever repository the session is in, so a clone's .ant/config chose which file was read, the patterns and the command check ran; ant backlog now reads .ant/config, and runs deployed_sha_cmd=, only where the user's global or system git config lists the repository under ant.trustedRepo, as ant status does, and says how to trust it otherwise; so does ant stale's deployed_sha_cmd= (the method's step 3 runs it). The counter's guards on the file it reads (outside the repository, not tracked, the default path through a link) stay: an untrusted repository's default backlog is still read through them, and the vendored counter has no trust gate of its own (it runs in the repository's own gate)
- 2026-12-01 · ~S-backlog-005 ~S-backlog-012 · decision: none -- review B round 7 (opus security lens, sonnet): the citation module loaded a config when imported, in a second copy of the counter that --no-config never reached, so an untrusted check still opened .ant/config -- a committed link to /dev/zero ran it out of memory, one not UTF-8 ended in a traceback; the counter now hands the module its running copy, reads a config only as a regular file and only its first MiB, and says when it is not UTF-8. ant stale no longer opens .ant/config before the trust check, and its history search runs no textconv; the backlog's lines are filtered as ant status's are
- 2026-12-01 · ~S-backlog-005 ~S-backlog-012 · decision: none -- review B round 8 (sonnet, opus security lens): round 7's no-fetch search made ant stale call a fixed and deployed item "not fixed" in a partial clone (git failed, its status unread) -- a failed search is unknown, and only an untrusted repository fetches nothing, for every git call (a --deployed lookup ran a tarball's core.sshCommand); ant stale's git log still ran a gpg.program a tarball's git config names, through log.showSignature on a signed commit -- no signature check now; its commit subject printed raw -- filtered; a config over 1 MiB read as "not UTF-8" when the cut split a character -- refused as over 1 MiB; --no-config stayed on after an in-process call -- it holds for that call only
- 2026-12-01 · ~S-backlog-012 · decision: none -- review B round 9 (opus security lens, sonnet): ant stale's git log still read files a tarball's git config names -- diff.orderFile and mailmap.file as /dev/zero filled memory, a FIFO there or at .mailmap held it forever -- no order file and no mailmap now; a FIFO at the default backlog path held ant backlog; a repository with no commits read "could not be searched" and a shallow clone "not fixed"; ant stale's fix line was uncapped and a deployed_sha_cmd's output printed raw
- 2026-12-01 · ~S-backlog-012 · decision: none -- review B round 10 (sonnet): round 9's "no commits" check read HEAD alone, so a clone whose HEAD names a missing branch, or an orphan branch in progress, said "not fixed" with history on other refs; that is unknown now, and only a repository with no ref at all is "not found"; (opus security lens) a sparse backlog a tarball carries passed the regular-file check and was read whole -- a backlog over 8 MiB fails by its size; --no-mailmap needs git 2.27 -- --no-use-mailmap; the shallow answer named a fetch in an untrusted repository
- 2026-12-01 · ~S-backlog-012 · decision: none -- coordinator 2026-12-01, after review B rounds 8-10: the threat boundary is written down, as git's (the antchup feature's Revisions say why): a clone's committed content is in scope, a .git directory unpacked from elsewhere is not; ant stale's guards against a tarball's git config stay, none is added
- 2026-12-01 · ~S-backlog-012 ~N-backlog-001 · decision: none -- review B round 11 (sonnet, opus security lens): under the 8 MiB bound a committed backlog still held "what next" for minutes to hours -- the entry bodies were found by a list search per entry, the default quote pattern rescanned a line of opening curly quotes from each one, check started one git process per cited id and per claim and deploy record pair; the bodies are indexed, the pattern stops at the next opening quote, git resolves every id in one process and one walk answers reachability. A backlog that is not UTF-8 fails saying so. The boundary text now names the history shapes in scope, calls ant stale's no-textconv, no-signature and no-mailmap flags promises (a committed .gitattributes, signed commits or .mailmap reach the user's own config), lists the known exceptions, and gives the trust rule as "only when you would run its .ant/config yourself"
- 2026-12-01 · ~S-backlog-012 · decision: none -- review B round 12 (opus security lens, sonnet): round 11's one git batch lost every answer after a cited full id of an object a partial clone lacks (a dangling citation read "0 dangling") -- a full id is asked as a prefix, which git looks up only in the objects the clone has, and a batch git stops anyway is asked again past that name; it peeled every cited id at once, keeping every cited commit in memory (275 MB from a 16 KB pack), and kept every ambiguity hint -- git now reads each id's type and parses nothing, a tag is followed through its own header, stderr is not kept; deploy records and "not deployed" spans on one line were compared each with each -- one pass. The citation script run by itself says a backlog that is not UTF-8
- 2026-12-01 · ~S-backlog-012 · decision: none -- review B round 13 (sonnet): git reads an annotated tag whole to say what it names, so a cited tag of any size a clone carries (1.5 GB from 1.5 MB packed) was held by git, and under a memory limit every other tag's answer was lost; a tag over 1 MiB is not followed now, and a tag header git would not parse (an abbreviated id, no tag line) names nothing -- its text was taken as the commit's id
- 2026-12-01 · ~S-backlog-012 ~N-backlog-002 · decision: none -- coordinator 2026-12-01 (fail closed; one deadline, no memory limit), after review B round 13 (opus security lens): an ambiguous short id still made git parse and keep every candidate to word a hint no one read (327 MB from a 16 KB pack); in a treeless clone a short id shared by a commit and a tag of a tree the clone lacks made git die, the batch asked again past it read that commit as none, and after 1000 such ids every later one ("OK" over a dangling citation); a tag named like a cited id hid it. A cited id is now looked up as an id only (git rev-parse --disambiguate lists the objects the clone has), typed from its header, and git's committish rule is applied here. Coordinator decision: the scan fails closed -- a git call that fails, is cut short or runs past one wall-clock deadline (120 s) leaves the citations unreadable, FAILED; no memory limit (one would break git's pack mapping on a large legitimate repository, a false red)
- 2026-12-01 · ~S-backlog-012 · decision: none -- review B round 14 (sonnet), under the coordinator's severity rule (fail-open is MEDIUM): a cited tag the scan does not follow -- over 1 MiB, more than 8 tags deep, or naming a tag over 1 MiB -- was left out of the citations, so a dangling commit at its end read "OK"; such a citation now leaves the citations unreadable, FAILED, as every other answer the scan cannot give
- 2026-12-01 · ~S-backlog-012 · decision: none -- review B round 14 (opus security lens), same rule: the tag header was read from a tag's first 256 bytes, so a tag git peels -- a name over about 190 bytes (plain git tag -a makes one), an id in upper-case hex -- named nothing and its dangling commit read "OK"; the header is now read as git's tag parser reads it, inside the tag's own bytes (each line ending in an LF of the tag, the id in either case), so one git would not parse still names nothing
- 2026-12-01 · ~S-backlog-012 · decision: none -- review B round 15 (opus security lens), same rule, the last round: git's tag parser ends the type at a NUL (a type line under 20 bytes) and refuses a tag shorter than the id length + 24 bytes; the reader compared the whole type line (a tag git peels to a dangling commit read "OK") and followed a tag git refuses. It now does both as git does
- 2026-12-01 · ~S-backlog-012 · decision: none -- coordinator 2026-12-01, after review B rounds 14 and 15: the same fail-open came back three times as a gap between the scan's tag reader and git's (a header window, a NUL in the type, a short tag), and copying git's lenient parser byte by byte has no end. The class is closed by shape: a cited tag is followed only when its header is the form git itself writes (git mktag, fsck --strict: object <full lower-case id>, type commit|tree|blob|tag, tag <name>, tagger, then a blank line or the tag's end), within the 1 MiB and 8-tag bounds; any other shape -- git peels some (NUL in the type, upper-case id, CR, no tagger, a header after the tagger) and refuses others -- leaves the citations unreadable, FAILED naming the tag. git writes no other shape, so a repository of git-written tags never sees it; a 200-byte name (plain git tag -a) is that form and is followed. Round 16 was one narrow check (one reviewer, a git differential), no full round
- 2026-12-06 · +S-backlog-013 +S-backlog-014 · decision: none -- the ranking never asked whether an item can be verified; a route per row (ready needs its check, checks-first its owner) and a ready batch that holds only ready or untagged rows; optional, so a backlog that does not tag yet draws as before (P0 batch part 7)
- 2026-12-06 · +S-backlog-015 · decision: none -- operator 2026-12-06 ("ant backlog should also run by typing / like antchup"): the method was reachable only through the routing hook's trigger words; a skill of its own makes /backlog a command, and it points at the reference instead of copying it, so the method stays one text
- 2026-12-07 · ~S-backlog-010 +S-backlog-016 · decision: none -- operator 2026-12-07: the method says the timeline is the Optimal plan, but only Fastest was labelled and the first line read "this batch ~N days", so readers took Optimal for missing; Fastest was free text checked only for being non-empty (a doubled "Fastest:" prefix drew fine). Optimal is now a first line derived from the milestones, and Fastest a structured order the renderer checks against the rows; the string form is accepted, with a warning, for 0.13.6 only
- 2026-12-07 · ~S-backlog-016 · decision: none -- review round 1 (sonnet, opus security lens): a newline in why drew a second, unchecked Fastest line with exit 0, and escape, zero-width and fullwidth forms passed the label check; why now refuses control and format characters and the label check folds NFKC; the width refusal quoted the whole line and deeply nested JSON gave a traceback
- 2026-12-07 · ~S-backlog-016 · decision: none -- review round 2 (sonnet, opus security lens): the round-1 refusal covered only fastest, so a newline in a title, item or aside still drew an unchecked Fastest line and an escape in cost reached the terminal, and U+2028 / U+2029 (Zl, Zp) passed; every printed line of a backlog timeline is now checked once, where the fields converge; schedule timelines are out of this change's scope
- 2026-12-25 · +S-backlog-017 · decision: none -- operator 2026-12-25 (docubank, plan-first progress): progress was read entry by entry, while the work runs as a few ranked plans; every entry now belongs to at least one plan (untagged = default, so old files stay valid), declared in the backlog file itself so no new file is read and an untrusted clone is counted the same way. Rejected: a plan list in .ant/config (not read in an untrusted repository, so every tag there would read undeclared, and it is policy, not progress) and a separate plans file (a second file read through the same guards: links, tracking, size, FIFO)
- 2026-12-25 · +S-backlog-018 · decision: none -- coordinator 2026-12-25: the operator's plan mirrors per-plan progress into the session's checklist later (generated, never hand-kept), so show gains one JSON line per plan to generate it from; JSON in ASCII so an entry's text cannot add a line or a terminal escape
- 2026-12-25 · +S-backlog-019 +S-backlog-020 ~N-backlog-001 · decision: none -- operator 2026-12-25 (docubank): the CLI checklist stays, but only as a mirror generated from the PLAN lines, so it cannot drift as the hand-kept one did (19 stale items); a digest of the generated set, recorded when applied, lets ant status say when the mirror is stale. The status rule is mechanical (clear = completed, first open by rank = in_progress, the rest pending) so two sessions build the same list. Rejected: a Claude Code hook on the task tools (a harness setting, one tool's, sees one call and not the list) and a stale mirror as backlog drift (a repo gate red over a session-local file CI never has)
- 2026-12-26 · +S-backlog-022 ~S-backlog-018 ~S-backlog-019 · decision: none -- operator 2026-12-26 (docubank): a repo that deletes an entry when it lands always read 0 done, so the mirror showed no progress; done now adds the entries git history deleted in a window (default today, the process's local timezone: the user's clock, while commit offsets vary by committer). The subject keeps "<open> open / <done> done": "done today" would be false for in-place marks of any age and for --since; the verdict names the window. The digest leaves the history part out, so a midnight rollover does not mark a mirror stale while the file is unchanged (a mirror keeps yesterday's count until the file moves: known limit). Rejected: counting per title net of additions (an entry added and landed the same day would read 0) and the repo's last commit offset as the timezone (it is whoever committed last)
- 2026-12-27 · +S-backlog-023 · decision: none -- operator 2026-12-27 (docubank): an antchup reply starts with a per-plan table (#, plan, open, done today, status), and the agent must never type its numbers, so show prints the table with every cell but status filled from the PLAN records. Plain Markdown rather than a drawn box (render_table.py): the client renders it to the console width, a fixed-width box wraps or truncates. Header "done today" names the default window only; --since names its window, as the S-backlog-022 revision rejected "done today" for it. Known limit, as for the PLAN done: entries closed in place count at any age. No plan declared: a one-line notice, a one-row table would read as a plan list
- 2026-12-29 · +S-backlog-024 ~S-backlog-018 ~S-backlog-019 ~S-backlog-022 ~S-backlog-023 · decision: none -- operator 2026-12-29 (docubank: 「挑工作時跳過，然後 plan 要改名，postfix 加上 _low」): plans whose open work is only review LOWs, P3/P4 or entries waiting on a date read like real work and were picked by rank; such a plan is now LOW-only, shown as <name>_low and ordered after the plans with real work in the task mirror, so the pick skips it while any real-work plan has open work. The suffix is computed, never written: the declared name, rank and tags stay (renaming the declaration would churn tags and history). The LOW test is the title (a body can cite a LOW without being one) or the priority; a time-gated entry is not free work; a trust-boundary mention anywhere in the entry keeps it real. Rejected: reusing the tier floor (path patterns in bash, while the counter is the vendored kit file and runs without lib.sh, and entries cite paths loosely), a new person-wait marker (no such marker in the data; the clock mark with a date is the existing wait), and reordering --plans (it is the rank list the heavy-slot queue reads)
