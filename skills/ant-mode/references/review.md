# Review: models other than the author on one diff

Tier 3 and 4 end with an adversarial review of your own change. One model reviewing its own code shares the blind spots it wrote them with; the signal comes from model diversity, not from assigned personas. Adapted from pstack's `interrogate` (MIT, (c) 2026 Lauren Tan and Cursor), first in its Claude Code version and, for the blocking rule and the Dropped list, in its current one; the failure model's safety fact and certainty ladder are adapted from pstack's `blast-radius`.

`ant evidence <name> --tier 3|4` reads `.ant/work/<name>/review.md`. It names the author (`- author: <model>`, the model that wrote the change, which never counts) and needs one reviewer besides it at tier 3 and 4 -- at tier 4 one from another vendor counts when `.ant/config` names one (Claude: fable, opus, sonnet, haiku; OpenAI: sol, astra, luna, gpt-*; Google: gemini*; any other name is its own vendor), and without one the run passes with a warning -- and the five buckets below. `- cross-vendor: unavailable <reason>`, when given, is counted as not run. A passing review is a row of the report's layer table (`reviewed: fable, sonnet (author opus)`), the file is quoted under `## Review`, and the commit carries `Evidence-review: fable, sonnet (author opus)`. The file is your record: the check proves it was written in full, not that the reviewers ran. When a second model cannot be had, write a skip line instead: `review unavailable <why>` or `review substituted <what ran, and what it cannot see>`; it is counted as not run and leaves an `Evidence-not-run` trailer. `review` is therefore not a layer name.

## When no model besides the author is at hand

The author's own model reviews in a **fresh context**: a new agent that sees only the diff, the intent and the prompt below, never the conversation that wrote the change (that conversation is the author reading its own reasons). Write it as `- reviewer: <author> (self, fresh context)`. It counts as one reviewer, never more than one and never as another vendor; the report and the commit mark it `(self)` (`ant review plan` prints the line when nothing else is available). A tier 4 run still needs one more reviewer besides the author.

## Security lens

Tier 3 and 4 also look through a security lens: **one pass by the author's model in a fresh context**, not carried by the reviewers (operator, 2026-10-27; measured at one model, the two tools found mostly different things). Record it as `- security: <tool>[, <tool>] -- classes: <what was checked>` and `- security by: <author> (fresh context)`:

- **security-audit** -- Cloudflare's skill (`npx skills add https://github.com/cloudflare/security-audit-skill --skill security-audit`), in its guidance mode: read its `ATTACK-CLASSES.md`, follow its routing to the class files that fit
- **security-review** -- Claude Code's `/security-review` checklist on the diff: injection, authz, data exposure, crypto. It skips denial of service and resource exhaustion.

Tier 3 uses security-audit (security-review only when it is not installed: `- security: unavailable security-audit <reason>`). Tier 4 uses security-audit with security-review's checklist in the same prompt -- one context, one exploration. A repo that runs its own lens names it in `.ant/config` (`security_lens_names=opus-lens`, a comma list of ASCII letters, digits, `.`, `_`, `-`; refused: a name that, with `.`, `_` and `-` dropped, starts `securityaudit` or `securityreview` (so `security-auditor` too), a word for none, a name starting `unavailable`). A name counts once the working `.ant/config` and HEAD's list it, and on a branch with a recorded base the base's too: there a change cannot add the lens it is judged under. Elsewhere (the trunk, a detached HEAD, no base) that is a guard against accident, not against intent: `scripts/commit.sh` refuses a commit that changes the `security_lens_names=` line unless `--lens-because "<why>"` (trailer `Lens-override`), and `ant push-scope` lists every such commit, and one whose `Evidence-security` names a lens its parent did not list, failing without `Lens-override`. `ant review plan --change <name>` reads the base as `ant evidence` does and says "takes effect once committed" (or "once the change's base lists it") until then. `- security: opus-lens -- classes: ...` then meets tier 3 and 4 alone, and the row and the `Evidence-security` trailer carry that name rather than a tool that did not run. A hotfix runs neither before it ships; its review is owed at `ant hotfix clear`.

A push carries no tier 3-4 commit without one: `ant push-scope` fails on a commit whose `Evidence: PASS tier` is 3-4, or whose files have a floor of 3 or more, and that has no `Evidence-security` trailer, unless `.ant/security-reviewed.tsv` lists it (work from before the rule) or it is a `--red --change <name>` commit whose change's evidence commit carries one.

```
Security lens (<tool>): <for security-audit: read <skill dir>/ATTACK-CLASSES.md, follow its
routing to the class files this change touches, and check each> <for security-review: apply
the /security-review checklist to the diff>. Source review only; run no target code. End with
"classes: <the classes you checked>".
```

## The failure model (tier 3-4)

Written before the review, by the author, in `.ant/work/<name>/failure-model.md`; `ant evidence` refuses a tier 3-4 run until it is filled in. Most changes that look risky are safe because of one fact ("this call only drops cache entries that are already dead"); find it and prove it, rather than list maybes. Its certainty is how far down this ladder it got, and where it stopped:

1. **said** -- you said so; worth nothing on its own
2. **read** -- you pointed at the line (`file:line`, or the library's own source)
3. **traced** -- you walked the bad case step by step and it does not reach
4. **tested** -- a script or test calls the real code and fails loud if you are wrong
5. **reproduced** -- seen in the running system

```markdown
- safe because: the reset runs under the bucket's row lock, so two resets serialise
- certainty: tested
- proved by: bash tests/race_reset.sh (two resets 1 ms apart; the counter ends at 0)

## Modes
- two resets interleave -- race layer (tests/race_reset.sh)
- a reset during a deploy hits the old schema -- known limit: the migration is additive
```

Work that goes through a queue, a retry or a writing step also answers two modes: duplicate delivery -- a test that delivers every message twice and sees one effect; a burst on recovery -- a restart-under-backlog test whose downstream stays under its limit.

`proved by: none -- <why>` is allowed below tested, and the report warns that the fact is unproven. The reviewers get the file with the diff: the fact is the first thing to attack.

## What blocks, and what is dropped

A finding is **Act on** (it blocks the change) only when it is a bug a user can hit, a gate that fails, or a shipped document that is wrong, **and** a run shows it: a failing test, a repro script, a command and its output. A race or a design flaw that no cheap run can show needs a `file:line` trace instead. Without either it is **Consider**, for the user or the backlog -- however severe it sounds. `ant evidence` checks each Act on item for `blocks:` and `shown by:` or `trace:`.

**Dismissed** carries the disproof: the run, or the `file:line`, that shows it is not a problem. A finding about security, authorisation, tenant isolation, billing or money, data loss, privacy or secrets is never dismissed by the author alone: it goes to Consider, or carries the user's words (`dismissed by user: "<words>"`). `ant evidence` reads the class from the finding's text (a keyword floor; `review_never_dismiss=` adds words), so name the class plainly.

**Dropped** lists, per reviewer, how many findings were dropped for want of a run or a trace and why ("sonnet: 3 -- style; one needs a future change"). It is how the next reader sees what the review did not keep.

## How a finding is written

The reviewer states the load it assumed (from the README or the deploy config: users, requests, rows, how often it runs) before judging scale; without it a scale finding is a guess. Each finding has four parts: what the code does, what goes wrong, with a concrete case, the smallest fix, and what happens if skipped. Findings are numbered once across the severity groups, never restarting per group, so the user can say "fix 2 and 5". The review reads the callers of every changed signature, not only the diff, and names the existing path when new code repeats one (the reuse lens).

`ant evidence` checks review.md's header for `- load: <the assumed load> (<source>)` and each Act on and Consider item for the labels `does:`, `goes wrong:`, `fix:` and `if skipped:` (at the item's start or after ` -- ` or `; `). A known limit a budget stop wrote needs none. A review.md from before the rule fails with the line or part to add.

Adapted from ponytail's `ponytail-review` (MIT, DietrichGebert/ponytail): the load line, the four parts and one numbering. The reuse lens, and the reuse ladder under Surgical in SKILL.md, are adapted from ponytail's `ponytail` skill and pstack's `principle-laziness-protocol` (MIT); pstack's `principle-subtract-before-you-add` was read and deliberately not adopted (it contradicts "remove only what your change orphaned").

## Comments in the diff

Not pstack's no-comments: a comment that states a constraint stays, but it is not where the constraint is enforced. Review checks:

- a **constraint comment** ("do not remove", "keep this order", "talk to X first") is offered as a test, type or lint, and once encoded keeps a one-line pointer to that guard;
- a changed line under a **load-bearing comment** ("safe because", "deliberately not", "do not remove") still makes the comment true -- the comment is a claim, and the diff may have broken it;
- **narration** ("increment the counter"), **commented-out code** and **banners** are LOW findings, never blocking.

## What a review may cost

`ant review plan` prints the round minimum and the budget. A round costs a reviewer about 200-350k tokens; there is no round cap, and no token ceiling unless the repo sets one (`review_budget_tier<N>=` or `review_budget_tier<N>_base=`, below) -- the review ends when a round leads to no behavioural fix.

- **Reviewers**: one besides the author at tier 3 and 4 (any model; author opus, sonnet will do). The reviewers are `.ant/config`'s `review_tierN`, none added; another vendor counts at tier 4 only when the config names one, and without it evidence passes with a warning that the choice is the operator's.
- **Round minimum**: default two at tier 3, three at tier 4; `.ant/config` `review_rounds_min_tier<N>=` overrides it. It binds only while a round led to a fix. review.md says `- rounds: <n>`; under the minimum with an unverified fix is a warning and an `Evidence-rounds` trailer.
- **Unverified fixes** (old-coder): a behavioural fix made after the last round was seen by no reviewer. review.md says `- unverified fixes: none` or what it was; anything but none is a warning and an `Evidence-unverified` trailer that push-scope names. A fix to a description or a mapping is not one and buys no round.
- **Converged**: a round that led to no behavioural fix ends the review early, under the minimum too -- judged by the unverified-fixes line, not by severity; leave its low and nit findings to Consider or the backlog.
- **Delta rounds**: after the first, send only the change since the last round and the list of findings it fixed.
- **Finding floor**: medium or higher carries a reproduction; a low or nit is one line, not explored.
- **One pass when the reviewer is the author**: with no other model, the self review and the security lens are the same model in the same round, so run them as one agent in a fresh context: one prompt, the review section first, then the lens section with its checklists and `classes:`. The diff is read once; review.md keeps both lines (`- reviewer: <author> (self, fresh context)`, `- security by: <author> (fresh context, same pass)`). With another reviewer they stay apart: the lens is the author's model.
- **A budget, where the repo sets one** (feature review-budget; none by default, operator 2026-11-20): `review_budget_tier<N>=` is a fixed ceiling; `review_budget_tier<N>_base=` grows with the change, plus `review_budget_per_kloc=` (default 100000) per 1000 changed lines. Then, before each round, run `ant review plan --tier N --author <you> --change <name>`: it prints the budget with its arithmetic, the usage so far and the next round's estimate. Each round writes to review.md's header one `- round <n>: <who> <tokens> tok` per reviewer and lens, and `- findings round <n>: critical=.. high=.. medium=.. low=.. nit=.. [classes=money,authz]`; open findings are `- open: <severity>: <one line>`. `ant evidence` fails a round without a usage line, and a review over budget without `- budget override: <the operator's words> (<date>)`. A raise counts only in the form `ant review decide` / `plan` write it (`- budget raise: +<n> tok by "<words>" (<date>)`, `- autocontinue: +<n> tok (...) (<date>)`) and is named like an override: the report's header, an Evidence-budget-raise trailer, `ant push-scope`.
- **Over budget, before a round**: plan names a rule (CONTINUE: critical/high in the last round, at tier 4 a medium+ in money/authz/audit/data-loss/tenant-isolation, or unverified fixes; STOP: only low/nit left and the totals fell two rounds in a row; else one more round). STOP does not ask: the open findings go to the backlog (`backlog=` in a repo you trusted, else docs/backlog.md), review.md gets `- budget stop: auto (...)`, the work carries on. Otherwise the review parks: `.ant/work/<name>/review-pending.md`, plan exits 3, `ant evidence` says PAUSED, commit.sh holds the change's green commit (not its red one), and you carry on with other work. The operator answers through you: `ant review decide <name> continue [--rounds N] [--budget +N] --by "<their words>"`, `stop --by "<words>"` (open findings become known limits) or `skip` (no answer is skip). An approved round is taken with `ant review resume <name>` after the current task, from the delta. `review_autocontinue_tier<N>=<rounds>:<critical|high|medium|any>` pre-authorises rounds. `ant pending`, the lines before `ant evidence`'s verdict and commit.sh remind; with `review_stop_hook=on` the Stop hook asks once per decision state before the session ends.

### The three messages (render them in the user's language; keep the fields)

At an automatic stop, one line:

```
Review budget used up: <change> has N low-risk finding(s) left, added to the backlog (<file> L<line>); carrying on.
審查預算已用完：〈改動〉剩 N 個低風險問題，已記入 backlog（〈檔案〉 L<行號>），照常繼續。
```

When a review parks:

```
⏸ Review budget used up: <change>
Used Xk tok (US$a) / cap Yk; next round ~Zk (US$b)
This round: high 1 · medium 2 · low 3   trend 7→4→3
Most severe: <one line>
Recommend 1 more round: <the rule that fired>
Reply "continue", "continue until converged, cap N k" or "stop"; no reply = keep working on other tasks, asked again at the end.
```

```
⏸ 審查預算已用完：〈改動〉
已用 X 萬 token（US$a）／上限 Y 萬；下一輪約 Z 萬（US$b）
本輪：高 1・中 2・低 3　趨勢 7→4→3
最嚴重：〈一行〉
建議繼續 1 輪：〈觸發的規則〉
回覆「繼續」「繼續到收斂，上限 N 萬」或「停止」；不回覆就先做其他工作，最後再問。
```

At the end of the work (backlog additions first, then the reviews waiting; nothing when both are empty):

```
Pending
Added to the backlog (N)
  1. <change>: <finding> (low)
Reviews recommended to continue (M)
  1. <change>: this round high 1 · medium 2, next round ~Zk tok (US$b)
Reply "continue 1" or "continue all"; if not needed, reply "skip".
```

```
待辦一覽
已記入 backlog（N）
  1. 〈改動〉：〈問題一行〉（低）
建議繼續審查（M）
  1. 〈改動〉：本輪 高1・中2，下一輪約 Z 萬 token（US$b）
回覆「繼續 1」或「全部繼續」；不需要就回「略過」。
```


## Steps

1. **Scope**: the diff since the change's base (`git diff <base>` -- `.ant/work/<name>/base`), plus the files a reviewer needs to read it.
2. **Intent**: one paragraph from the request, the spec diff and the failure model. Unsure of the intent: ask before spawning.
3. **Spawn** the reviewers `ant review plan --tier N --author <your model>` names, read-only, in one message (Claude Code: the Agent tool's `model`; OpenAI models through a CLI that can read the repo and run its tests, such as Codex in a read-only sandbox, not the diff alone; Gemini through the Gemini CLI with a Gemini API key: `gemini -m gemini-3.1-pro-preview --approval-mode plan -o json -p "<prompt>" > <file>`, where plan mode reads the repo but cannot run its tests, so say so in the review; its Login with Google for individual accounts was ended). Same prompt for all, from the template below. `ant review setup` (or the reviewer step of `ant setup`) chooses them per tier, starting from the current choice; its defaults spread over vendors: reviewers are ranked the strongest of each other vendor (Claude, OpenAI, Google), then the strongest of the author's own, then the rest; tier 1-2 take none, tier 3 and tier 4 the first. Setup also shows one optional reviewer per tier 2-4, the next in that ranking (`tier N nice to have: ...`), for the operator choosing the config; plan, which you follow, names only the configured ones. Spawn exactly those: a reviewer the config does not name, another vendor included, is the operator's to add to `.ant/config`, not yours to add to a run (operator, 2026-11-01). Google counts as available with `GEMINI_API_KEY` or `GOOGLE_API_KEY`. Sending code to another vendor is the repo owner's decision.
4. **Synthesize**: merge findings that describe one issue, and note which models raised each. Two models raising it independently is the strongest signal; a lone finding is read, and weighted accordingly. Note where one model contradicts another.
5. **Judge** as lead, not as an aggregator (the blocking rule above decides Act on), and re-check every finding in the current code before acting on it: trace the call site of a "what if null", read the caller of a "no guard".
   - Nitpick gravity: reviewers fill their review. All nits means the code is probably fine; say so.
   - "I would have done it differently" is not a finding without a concrete failure.
   - Findings about code the change did not touch, or patterns the codebase uses everywhere, are missing context.
   - Do not dismiss a security or correctness finding because one model raised it.
6. **Act**: fix "Act on" items under the loop (a RED test first when it is a defect), then rerun `ant evidence`. Do not auto-apply "Consider" items: they go to the user.

## Reviewer prompt

```
You are an adversarial code reviewer. Find real problems in the change below:
bugs, security issues, design flaws, maintainability risks. Do not praise.

Intent (assume it is right; challenge the execution): <INTENT>
Failure model (tier 3-4): <failure-model.md: the fact it is safe because of,
its certainty, the command that proves it, the modes> -- attack the fact first.

<DIFF AND CONTEXT FILES>

Implicit state machines: if this diff adds or changes state that is implied
rather than declared -- a status column or enum value, a boolean flag, a
nullable timestamp read as "done", a row whose presence means "in progress" --
treat it as an implicit state machine. Name its states and the transitions this
diff touches, then report as findings:
  - a combination the schema allows but no state means (impossible-but-storable);
  - a state with no way out, or a way in no code path reaches;
  - a transition written in more than one place, or by a writer the others
    do not know about;
  - a reader that infers the state from a different field than the writer sets.
For each, say what making it explicit would do for UX (what the user sees in
every state, including the stuck and the impossible ones), DX (one place that
changes the state) and AX (an agent can read the states and transitions from
one place instead of reconstructing them). Prefer the fix that improves all
three; name the trade-off when one would get worse.
Only state this diff touches; say "no implicit state" if it touches none.

Load: before judging scale, state the load you assumed and where it came
from (README, deploy config) as "Load: <load> (<source>)".

Read the callers of every changed signature, not only the diff.

Reuse: where new code repeats what this codebase, the standard library or an
installed dependency already does, say "reuse: name the existing path".

Comments: a constraint comment that could be a test or lint; a changed line
under a load-bearing comment ("safe because", "deliberately not", "do not
remove") that makes the comment false; narration, commented-out code and
banners (LOW).

Number the findings once across the severity groups (1, 2, 3 ..., never
restarting per group). For each finding: severity (critical | warning | nit),
location (file:line), four parts -- does: <what the code does> -- goes wrong:
<a concrete case> -- fix: <the smallest fix> -- if skipped: <what happens> --
and the evidence: the command you ran and what it printed, or
for a race or a design flaw a file:line trace. A finding you did not run or
trace is at most a warning, listed as such. Optionally what to do instead.
Report what this diff breaks, not everything wrong in the files it touches.
No findings is a valid answer: say "no findings".
```

## review.md

```markdown
- author: opus
- load: one operator, about 20 runs a day (README)
- reviewer: astra · 1 finding · usage: US$0.82 (est. at 2026-10-23 prices; 168,284 in, 118,706 cached, 49,563 cache-write, 1,637 out)
- security: security-audit, security-review -- classes: data isolation, web and auth, resource exhaustion
- security by: opus (fresh context)
- rounds: 1
- unverified fixes: none

## Act on
1. <finding> -- raised by fable, astra -- blocks: user-hit bug -- shown by: <command, and what it printed> -- does: <what the code does> -- goes wrong: <a concrete case> -- fix: <the smallest fix> -- if skipped: <what happens> -- <the commit>

## Consider
2. <finding> -- <model> -- does: <...> -- goes wrong: <...> -- fix: <...> -- if skipped: <...> -- <the trade-off, for the user>

## Noted
none

## Dismissed
3. <finding> -- <model> -- disproof: <the run or the file:line that shows it is not a problem>

## Dropped
- astra: 2 -- one style preference, one needs a future change to matter
```

**Usage.** End each reviewer line with `· usage: <text>`, the line `ant review usage <model> --codex-json <file>` (a Codex `exec --json` run), `--gemini-json <file>` (a `gemini -o json` run: tokens by kind) or `--tokens <n>` (a Claude Code subagent's total) prints: a cost when `.ant/config` has `review_price_<model>=in,cached,cache_write,out,<date>` (US$ per 1M tokens, read from the vendor's price page on that date) or `blended:<US$>,<date>`, else tokens, else unknown. The cost is an estimate at flat list price: Codex sums every call in a turn, so a per-request long-context tier cannot be recovered; the bill is the authority. A plan's quota percentage is not readable from here; the vendor's console or `/usage` holds it. `ant evidence` reports the usage and commits it as `Evidence-review-usage`; a missing one never fails.

Each `- author:` and `- reviewer:` line names the model first; models are compared case-insensitively, and a reviewer equal to the author is not counted. An empty bucket says `none`.
