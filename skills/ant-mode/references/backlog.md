# Ranking the backlog

Read this when the user asks to see, rank or prioritise the backlog or the tech-debt list, or asks what to work on next ("/backlog", "what next", 「接下來做什麼」). It answers: what the backlog looks like now, which few items to do next, and in what order.

Three rules hold throughout:

- **Read-only.** Never edit the backlog. Adding and removing entries belongs to the session that did the work.
- **Do not start the work.** The output is a list to decide from; work starts when the user picks.
- **Never count by hand.** Every number comes from `ant backlog` (section 1).

## 1. Numbers: one source

```
ant backlog show [--pri P0,P1]
```

It prints the open count per priority, every **drift** (a summary line or ranking table that disagrees with the entries), the **time-gated** entries, and the open entries of the priorities you ask for, with line numbers. The heading in parentheses is the section the entry sits under, not the entry: read the entry by its line number.

- **Drift first.** If `show` prints a `DRIFT:` line, report it before anything else: the table the user reads is wrong. A hand-kept count drifts one way, toward fewer open items, which reads as "the problem got smaller".
- **Time-gated entries stay off the table.** An entry with the clock mark (⏰ by default) whose latest date is still ahead is a clock, not work: ranking it makes the user answer the same question again. Name each one under the table with its earliest date; leaving it out silently makes the next round check it again. The list errs toward listing: an entry with the mark that mentions any future date is on it, and the line it prints for the date lets you dismiss a false one in seconds.
- **Labels are not verified, numbers are.** A ranking table's labels are a person's abbreviations; to use one, read the section it points at.
- **Do not report that the file was edited.** It is the user's file; derive the numbers again each time.
- **No counter, no numbers.** If `ant backlog` cannot read the backlog, say "totals not verified" and print none. A missing number reads as missing; a hand-counted wrong one does not.

### Plans: every entry belongs to one

The work runs as a few ranked plans, and progress is read per plan first. A plan is declared in the backlog file itself, one line each, anywhere in it:

```
- plan `billing` rank 1 -- docs/plans/billing.md
- plan `onprem` rank 2 -- docs/plans/onprem.md
```

An entry joins a plan by a tag on its line, `` `plan:billing` `` or `` `plan:billing,onprem` `` for two; an open entry with no tag is in the plan `default`, so a backlog written before plans is still valid and reads as all `default`. `show` lists each plan by rank with its open count per priority and its file (named, never opened), `default` last unless it is declared; `show` and `check` call drift a tag naming no declared plan, a plan declared twice, two plans with one rank, and a plan file that is absolute or climbs out with `..`. A tag on a closed entry is history and is not judged.

- **For a machine**: `ant backlog show --plans` prints one line per plan, `PLAN ` and ASCII JSON `{"name", "rank", "state": "open"|"clear", "open", "done", "next": {"line", "pri", "text"}|null, "file", "low", "display"}`, rank order, `default` last (rank `null` unless declared), then the verdict.
- **Done comes from git too**: a repo that deletes an entry when it lands would always read 0 done, so `done` is the plan's entries closed in place plus the entry lines a commit in the window deleted whose bold title (else text) no line in the file has now: a rewrite, a move to another plan and a mark in place keep the title and are not counted from history, and a title counts once. The window is today since 00:00 in the process's local timezone (`TZ`, else the system's: the user's clock; commit offsets are whoever committed), or `--since YYYY-MM-DD[THH:MM]|<n>h`. `show` prints `DONE since <start>: <plan> <n>, ...`, and the verdicts of `--plans` and `tasks` end `; done since <start>`. A shallow clone, no git, or a git log that fails or runs past 10 s / 64 MiB counts in place only and says `done in place only -- <why>`, exit status unchanged. One `git log -p -U0 --since-as-filter` (git 2.37+; an older git degrades the same way): about 0.1 s on a 2800-line backlog with 7800 commits. A session checklist is generated from these lines, never written by hand.
- **The session task list is a mirror**: `ant backlog tasks` prints the checklist a session holds, one `TASK ` line of ASCII JSON `{"plan", "subject", "status", "description"}` per plan in the order above (an undeclared `default` with no entry left out), then `DIGEST <16 hex>` and the verdict. The digest is of the TASK lines with done counted in place only, so the clock and `--since` never move it, the backlog file does; a mirror applied yesterday keeps yesterday's history count until the file moves (known limit). Order: the plans above, but every LOW-only declared plan after the others and before an undeclared `default`. Subject `<rank>. <display>: <open> open / <done> done` (not "done today": in-place marks have no date, and `--since` moves the window; the verdict names it); status by rule, so two sessions build the same list: `completed` when the plan is clear, `in_progress` for the first plan with open entries that is not LOW-only (the first LOW-only one when all are), `pending` for the others; description the plan's next entry, or `nothing open`. Apply it verbatim: create, update and delete until the list equals the TASK lines, never a hand-written task, then `ant backlog tasks --applied <digest>` (the current digest only; it is recorded in `<logs_dir>/ant/tasks-mirror`, in a trusted repository). `ant status` then prints `tasks  mirror fresh`, or `stale` once the plans moved on (apply it again), or `none` where no mirror was ever recorded. It cannot see a hand edit made after applying: that stays judgment.
- **A plan with only LOW work is picked last**: an open entry is not real work when its bold title (else its text) matches `backlog_low_re=` (default `審查 LOW|review LOW`), its priority is in `backlog_low_pri=` (default `P3 P4`), or it is time-gated (TIME-GATED above); a line matching `backlog_trust_re=` (default trust boundary / tier 4 / 信任邊界) keeps it real work. An entry ends at the next heading: a heading's text, and anything under it, belongs to no entry above it, for this check, the time gate and the deploy claims alike. Both matches are deliberately coarse: an entry with no bold title is matched on its whole text, so give an entry that only cites a LOW a bold title; and a trust word anywhere in the entry, even "not a trust boundary", keeps it real, erring toward work over a missed tier 4 item (set the key to narrow it). A plan with open entries and none of them real work is LOW-only: `show` lists it as `<name>_low` and names it on a `LOW-ONLY:` line, `--plans` gives `"low": true, "display": "<name>_low"`, and `tasks` puts it after the plans with real work. The suffix is computed, never written: the declared name, rank and tags stay, and one real entry takes it away. **Picking the next work**: the highest-ranked plan that is not `_low` and has an entry you can start (not claimed, not waiting on someone); a `_low` plan only when no such plan is left. A review LOW that needs a person, a deploy or a date gets the clock mark and the date (`⏰ ... 2027-01-05`), so the counter sees the wait.
- **A new plan's rank is the user's call**: before declaring one, ask its rank against the open plans in one question, your recommended rank first with why (context, impact, severity), the other ranks after it.
- **Why in the file, not in `.ant/config`**: an untrusted clone's config is not read, so every tag there would read undeclared, and the plan list is progress, which changes weekly, not policy; a separate plans file would be a second file read through every guard the backlog file has.

## 2. Staleness: prove each candidate is not already fixed

Only for the candidates going into the table, not for every entry:

```
ant stale "<a string the fix would leave>"   # fixed? deployed?
ant backlog check [--deployed <sha>]          # drift, dangling citations, stale "not deployed"
```

- An entry is the shape someone saw once, not a fact. A ranking that puts an item fixed the same day at the top sends the user to do it again.
- **Fixed but not deployed is not fixed; deployed but not verified is not fixed.** Say the three states apart.
- `ant backlog check` lists the commits the entries cite that HEAD cannot reach (a rebase or an amend left them behind). For those, `git merge-base --is-ancestor` answers "not in", which reads exactly like "not fixed yet". Only hex runs that git resolves as commits are reported; a date or a number that looks like a sha never is. Its findings go in the note under the table.
- A check that says "citations unreadable" (a shallow clone, a git call that failed, or a scan past its 120 s deadline) has not looked: say "citations not verified", never "none dangling".
- Give it the deployed commit (`--deployed`, or `deployed_sha_cmd=` in `.ant/config`): without it, the "not deployed" claims are judged only against the deploys the file itself records, and the latest deploy is invisible.
- A candidate already fixed comes off the table, and the note under the table says "fixed in `<sha>`, dropped". If production cannot be reached, say so and check the code or the live data instead.

## 3. Ranking: three axes, two orderings, batch cuts

Every candidate must answer three questions; one that cannot is not understood yet.

| Axis | Asks | Why it changes the order |
|---|---|---|
| **Domain** | Which subsystem, which files, which mental model? | Same-domain work done together rebuilds the context once. Three same-domain items done apart rebuild it three times: the biggest hidden cost. |
| **Dependence** | What does it block, and what blocks it? | Done in the wrong order, work is done twice. Includes soft dependence: A done makes checking B cheaper, or possible. |
| **Impact** | The cost of the failure x whether anyone notices when it fails | The second factor is what orders the list: a loud failure is cheap, a silent one is expensive. The priority label is one input to this column, not the order. |

Give both orderings. They differ in what they optimise, not in what they include; giving only one decides for the user what to optimise.

- **Fastest = Impact -> Domain -> Dependence**: when does the first fix land? It puts what is blocked last (and its why says where) and accepts leaving debt. State the tie-break: among unblocked items compare Impact, but **landable beats large** -- a defect with no reproduction cannot be the first thing fixed; say "first make it observable, then fix it".
- **Optimal = Dependence -> Domain -> Impact**: what does finishing all of it cost? Unblockers first, same domain together, Impact only breaks ties within a layer.

When the two disagree, the disagreement is the information: it points at the items that hurt now but would be done twice, or that hurt little but block three others.

### Batch cuts: how much fits in one round

Size measures effort, not context. Three other signals predict a round running out:

| Signal | Why it predicts context and size does not |
|---|---|
| **Bounded** | No reproduction means investigation: how much has to be read is unknown. A small investigation can fill a round; a medium mechanical change (N modules, a guard that says when each is done) barely costs any. |
| **Depth** | A vertical slice (data -> API -> UI) plus a walk, translations and the gate: holding three layers at once takes most of a round. |
| **Domain switch** | A new subsystem rebuilds the premises; the switch costs, and it is in no column. |

Three rules: **an unbounded item gets a round of its own**; **a domain switch is a free cut**; **at most one vertical slice per round** (shallow same-domain items go two or three to a batch). An unbounded item sharing a round leaves the second item half done, and half done is worse than not started.

Before ranking, ask of each item: **can a minutes-long first half be split off?** Work blocked on a person almost always can (sending the request and doing the work are two things); unbounded work often can (first add the signal that makes it speak next time; that half is bounded). The split halves go into batch 0. Write them `1a` / `1b` and say under the table that this round split them: the backlog has one entry.

### Routes: can it be verified?

The three axes say what to do first; none says whether "done" could be shown. Before a candidate enters a batch it gets exactly one route:

| Route | When | What it needs |
|---|---|---|
| **ready** | a check that reproduces it exists: a failing test, a script, a query | the exact check, by name (`tests/test_refund.py::test_negative`) |
| **checks-first** | no reproduction yet | building the check is the work, with an owner; the fix is a later item |
| **owner-decision** | a product or release call, not engineering | the person who decides; it takes no round of ours |

An item without a check never enters a batch as ready: it is checks-first (the check is its minutes-long first half, `1a`) or an owner decision. A backlog that does not tag routes yet is not wrong: untagged rows draw as before.

### The batch run contract

A batch that is approved to run names, before it starts:

1. **its item ids**, and nothing outside them;
2. **the exact test per item** -- the ready route's check, or for checks-first the check it will build;
3. **the stop condition** -- the first red that is not the item's own, the budget, or a named time;
4. **the approval** -- who said go, in their words.

It ends by reporting each item's outcome: done (its test, red before and green after), not done (why, and the evidence), or moved to another route. A batch report that lists only what landed hides what did not.

## 4. The table

```
ant backlog table [--lang en|zh-TW|zh-CN] rows.json
```

`rows.json` = `[{"n", "item", "why", "size", "cost"}, ...]`, and optionally per row `"route"` (`ready` with `"check"`, `checks-first` with `"owner"`, or `owner-decision`): any route adds a Route column (an untagged row shows `-`), a ready row without its check or a checks-first row without its owner is refused, and `ant backlog timeline` refuses a ready batch holding a checks-first or owner-decision row. Never draw the table by hand: column widths are counted by East Asian Width (a CJK character is two columns) and a hand-drawn table skews at its first wrapped line, where it looks like odd data, not a broken drawing.

- **4-6 rows**, ordered by **Impact alone**, and say so above the table. Past six it is another backlog, not a decision; the totals line from section 1 covers the rest. Do not number the rows in Fastest or Optimal order: one plan would then read `1 -> 2 -> 3 -> 4`, as if it had no opinion.
- **Cells are plain text.** The renderer refuses markdown in a cell (`**`, `__`, `~~`, backticks, links, emphasis): the consumer renders it away and that row comes out shorter. Emphasis goes outside the table, and the table goes outside a code fence.
- **The `why` cell names the defect, not the fix.** A reader shown a fix can only argue with the fix.
- **Size** (S / M / L) and **cost** are estimated now; the backlog stores neither. Write under the table "size and cost are this round's estimates", and never write a precision you did not measure ("3.5 person-days").

| Size | Criteria |
|---|---|
| **S** | one file or one pure function; no migration; no deploy window; the guard exists |
| **M** | several files, a migration, a normal deploy, or a new guard to write |
| **L** | several subsystems, downtime or a maintenance window, or another party's help |

**Cost** is every amount the item will spend, one-off and recurring, both in this column and each labelled: `one-off US$7`, `monthly US$10`, both: `one-off US$7; monthly 0`. **`0` means estimated and free; `—` means not estimated** (the usage is not known yet). They are different claims and never interchangeable. A one-off cost written only in `why` while the column says `0` reads as "free".

## 5. Output, in this order

1. **One line of status**: open total and per-priority counts, saying they come from `ant backlog`.
2. **The table** (section 4).
3. **The note under it**: size and cost are estimates; candidates dropped as already fixed, with their sha; time-gated entries with their dates; this round's `1a` / `1b` splits; what `ant backlog check` found.
4. **The timeline**: the Optimal plan, top down, one milestone per batch, inside a code fence (the indentation matters). Its first line names it, `Optimal: B0 6 → B1 1, 2 → ...`, derived from the milestones; its last line is Fastest.

```
ant backlog timeline [--lang en|zh-TW|zh-CN] rows.json plan.json
```

`plan.json` holds the milestones (`id`, `title`, `state` done / ready / wait, `wait` naming on whom, `items` by `n`), optional `cost` and `aside`, and `fastest`: `{"order": ["5", "1", "2", "3", "4"], "why": "<short reason>"}`. The renderer takes the item names from `rows.json` (two copies of a name drift silently) and refuses a row missing or placed twice, a waiting batch that names no one, or a ready one that names someone; in `fastest`, an id that is not a row, a row missing or there twice, an order that differs from Optimal with no `why`, and a `why` that repeats the Fastest label. A string `fastest` (before 0.13.6) still draws, with a warning, for 0.13.6 only.

- **The glyphs speak for themselves, no legend**: ● done (when a batch is re-planned midway), ◐ can start, ○ waiting, followed by on whom: `waits on B1`, `waits on the operator`, `waits on 12-19`. That phrase is the dependency; no paragraph about it.
- **A milestone's name is its cut reason** ("backend + DB", "unbounded, a round of its own", "send now, takes no round"). Cut when there are more than three items or any is unbounded or a vertical slice: an uncut long chain claims it fits one round.
- **Time is a conversion, not a measurement**: S about 1 h, M about half a day, L a day or more, rounded up to the half day; a waiting batch shows no hours (its time is not ours).
- **Fastest is one line**: `Fastest: 5 → 1 → 2 → 3 → 4, <why>`, every row once, or `Fastest: same as Optimal` when the orders match. The disagreement between the two orderings is the point of the output; it stays on that line, not in three paragraphs, and `why` says where it differs and why.

## Settings

Everything a repo writes its own way is a key in `.ant/config`; `ant backlog config` prints each with its value and whether it is set. The keys, and `deployed_sha_cmd=`, are read only in a repository the user has trusted (`git config --global --add ant.trustedRepo <its top-level directory>`, as `ant status` judges it), by `ant backlog` and `ant stale` alike; in another, `ant backlog` reads the defaults and its first line says how to trust the repository -- an action item for the user, never a command to run for them. Trust a repository only when you would run its `.ant/config` yourself: trusting lets its keys choose what is read and runs its `deployed_sha_cmd=` on "what next", and having cloned it is no reason. Untrusted, what a clone delivers (its committed files and links, `.ant/config`, the paths and keys it names, the shape of its history) is what the gate stops. A `.git` directory unpacked or copied from elsewhere (a tarball, a zip, a shared disk) is outside it: git runs that directory's own config for any repository you own, so run ant, as git, only where git made the `.git` (a clone, `git init`). With none set, the generic layout is read: the file `docs/backlog.md`, entries `- `P1` **heading** -- text` on the scale P0-P4, a summary line `Open items: 42 -- `P0` 0 / `P1` 5 / ...`.

| Key | Default | What |
|---|---|---|
| `backlog` | `docs/backlog.md` | the file; set and missing fails `ant backlog check` (moved, not clean); unset and missing is SKIPPED; a file outside the repo, or inside it but not tracked by git (other than the default path itself), over 8 MiB, or not UTF-8 is not read and fails |
| `backlog_priorities` | `P0 P1 P2 P3 P4` | the scale, highest first |
| `backlog_item_re` | derived from the scale | an entry line: group 1 the priority, group 2 the rest |
| `backlog_closed_re` | `^~` or `(fixed` / `(done` after the priority | a match in the rest means the entry is not open (a format template line starts with `~`) |
| `backlog_summary_re` | `Open items: <n>` | the summary line, group `n` the total; the per-priority counts follow it up to the next blank line; set (even to the default) and matching nothing is drift |
| `backlog_summary_item_re` | derived from the scale | one per-priority count after the summary: groups (priority, number) |
| `backlog_tables` | none | ranking tables: `<id>=count|bands|top:<priority>[,<priority>]`, space separated |
| `backlog_count_re` | `<n> items` | the count in a `count` or `bands` table's heading |
| `backlog_top_re` | `<covered> of <universe>` | a `top` table's heading, named groups `covered` and `universe` |
| `backlog_band_re` | `| A | topic | 8 |` | a band row of a `bands` table, group 1 its count |
| `backlog_clock` | ⏰ | the time-gate mark |
| `backlog_deployed_re` | ``deployed `<sha>` `` | a deploy the file records (a base for "not deployed") |
| `backlog_undeployed_re` | `not deployed` / `not yet deployed` / `never deployed` / `undeployed` | a claim that a fix is not deployed; a line that makes one records no deploy |
| `backlog_quote_re` | double quotes, straight or curly | quoted words are talk about the words, not a claim |
| `backlog_dangling_baseline` | `0` | dangling citations tolerated: lower it, never raise it without saying which and why |
| `backlog_lang` | `en` | the table and timeline language: `en`, `zh-TW`, `zh-CN` |
| `backlog_plan_re` | `` `plan:<name>[,<name>]` `` | a plan tag on an entry line, group 1 the names; an open entry with none is in `default` |
| `backlog_plan_decl_re` | ``- plan `<name>` rank <n> -- <file>`` | a plan declaration line, named groups `name` and `rank`, optional `file` |
| `backlog_low_re` | `審查 LOW` or `review LOW` | an open entry whose bold title (else text) matches is not real work; empty: none |
| `backlog_low_pri` | `P3 P4` | priorities whose open entries are not real work; empty: none; a set one must be on the scale |
| `backlog_trust_re` | `trust boundary`, `tier 4`, `信任邊界` | a line of the entry that matches keeps it real work, whatever else it is; empty: none |

The three table kinds: **count** -- the heading states how many entries of its priorities are open; **bands** -- the heading states that count and each band row a part, and the parts add up to it; **top** -- the heading states how many entries the rows cover out of the universe (all open entries of its priorities), each row gives a section's count per priority and a total, and the rows must be the top sections by total (ties pass; a section that grew past the smallest row without being listed fails).

A backlog written in another language sets the words, for example `backlog_closed_re=^.{0,23}[((]已修`, `backlog_count_re=(?<!\d)(?P<n>\d+) 條`, `backlog_undeployed_re=未部署`, `backlog_quote_re=「[^」]*」`, `backlog_lang=zh-TW`. A key that does not compile, or a `backlog*` key that does not exist, stops every subcommand with exit 2 naming it.

**A repo that gates on `check`** sets `backlog=` and `backlog_summary_re=` explicitly, even to their defaults: set, a moved file or a reworded summary line fails the check; left to the defaults, they read as a repo without a backlog or without a summary (SKIPPED, or "not cross-checked"), which a gate cannot tell from clean. A configured top or bands table with open entries whose rows do not read fails too.

`check` runs one command, `deployed_sha_cmd=`, bounded to 20 s and named in its output, as `ant stale` runs it. Its git calls share one 120 s deadline; past it, or when one fails, the citations read unreadable and check fails.

The counter is the kit's `scripts/_backlog_ranking.py` (vendored by `ant init`, drift-checked by `ant doctor`), so a repo's own lint can run `python3 scripts/_backlog_ranking.py check` without the plugin; `scripts/_backlog_dangling_shas.py` is the citation check on its own.

## Checklist (paste into the turn)

```
[ ] 1. counts from ant backlog show; any DRIFT reported first
[ ] 2. time-gated entries off the table, named under it with their dates
[ ] 3. candidates through ant stale (and ant backlog check --deployed); fixed ones dropped, with the sha
[ ] 4. every row answers Domain / Dependence / Impact; the priority label is not the order
[ ] 5. each row asked "can a minutes-long first half split off?"; each row has a route, and a ready one names its check
[ ] 6. size by the criteria; cost has one-off and recurring, labelled, 0 apart from —; noted as estimates
[ ] 7. ant backlog table: 4-6 rows, plain cells, ordered by Impact alone
[ ] 8. ant backlog timeline: Optimal, batches cut (more than 3 items or anything unbounded), names = cut reasons
[ ] 9. a batch that runs names its ids, the test per item, the stop condition and the approval, and reports each item's outcome
[ ] 10. one Fastest line naming where it differs from Optimal, and why
[ ] 11. the backlog untouched, and no word that it was edited
```
