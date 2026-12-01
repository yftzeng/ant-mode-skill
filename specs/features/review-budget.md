# Feature: review-budget

A review ceiling a repository opts into. With none set there is no token ceiling (the operator, 2026-11-20: 600k / 650k stopped a tier 4 review at round 7 with medium findings still arriving), and nothing here runs. A repository that wants one sets `review_budget_tier<N>=` (a fixed ceiling) or `review_budget_tier<N>_base=` (a base that grows with the change); then each round's usage is recorded, a round that would cross the ceiling is decided before it starts -- stopped without asking when only low findings are left and they are falling, parked for the operator otherwise -- and the parked review is re-asked until the operator was asked once per decision state. Who relies on it: the operator, who pays for the rounds and decides whether one more is worth it; the agent, who must not spend past the ceiling on its own word nor stall the rest of the work waiting.

```gherkin
Feature: review-budget
  @S-review-budget-001
  Scenario: the budget, where a repository sets one, with its arithmetic
    Given .ant/config sets review_budget_tier<N>_base= (and review_budget_per_kloc=, default 100000), or review_budget_tier<N>= (1-9999999999), which wins
    When  ant review plan --tier N --author <model> --change <name> runs at tier 3 or 4
    Then  it prints "budget: <total> tok = <base> base + <k> kloc x <per> (<lines> changed lines)", the lines changed since the change's base with untracked files counted and k rounded up, or "budget: <n> tok (review_budget_tier<N>=)"; then the usage so far, what remains and the next round's estimate (the average of the recorded rounds, else review_round_tokens=, default 300000)
    And   the change's base is .ant/work/<name>/base when it holds a commit id (4-64 hex digits naming a commit); any other text is never handed to git -- HEAD is the base
    And   without --change a set budget is printed as before, with a line saying --change <name> computes it and checks it before a round
  @S-review-budget-002
  Scenario: each round's usage is recorded, and evidence holds the review to the budget
    Given a budget is set and review.md's header says "- rounds: <n>"
    Then  each round 1..n has at least one "- round <i>: <who> <tokens> tok" line, or ant evidence fails naming the round
    And   a raise counts only in the form ant writes it -- "- budget raise: +<n> tok by "<words>" (<date>)" or "- autocontinue: +<n> tok (review_autocontinue_tier<N>=...) (<date>)" -- and each counted raise is named: the report's header "- budget raise: ...", Evidence-budget-raise from scripts/commit.sh --change, "review budget raise:" in ant push-scope; a header with more than one "- rounds:" line fails; ant evidence reads review.md one way: a carriage return or a NUL byte counts for neither of its readers, and the override and the stop it counts are the first line of each, by its cleaned words, the key in ASCII -- exactly what the report, the trailer and ant push-scope name
    And   the usage summed over those lines above the budget (plus every counted raise) fails without "- budget override: <the operator's words> (<date>)" or a budget stop; with one it passes, the report's header keeps the override, the layer table has "| review budget | <tier> | review.md | used <u> of <b> tok |", scripts/commit.sh --change carries it as Evidence-budget-override and ant push-scope names it
  @S-review-budget-003
  Scenario: a round that would cross the budget parks before it starts
    Given a budget is set and the usage so far plus the next round's estimate is above it
    When  ant review plan ... --change <name> runs and the recommendation is CONTINUE or one more round
    Then  it writes .ant/work/<name>/review-pending.md -- status "awaiting decision", tier, rounds done, usage per round, used, budget, estimate, each "- open: <severity>: <finding>", the unverified fixes, the reviewed range (<base>..<tree of the working tree>), the recommendation and a one-line summary -- prints the short prompt, "over budget: operator approval needed", and ends on "review paused: operator decision pending" with exit 3
    And   review_autocontinue_tier<N>=<rounds>:<critical|high|medium|any> lets that many over-budget rounds run unasked while the last round has a finding of that severity or worse, each recorded in review.md as "- autocontinue: +<estimate> tok (...)"; the next one parks
  @S-review-budget-004
  Scenario: a parked review holds its change's green commit, and nothing else
    Given .ant/work/<name>/review-pending.md exists
    Then  ant evidence <name> runs no layer, writes an EVIDENCE.md whose verdict is "PAUSED (review budget: operator decision pending -- ant pending)" and exits 3
    And   scripts/commit.sh --change <name> refuses the green commit naming ant pending; a --red commit for the change goes through, and other changes are not held
  @S-review-budget-005
  Scenario: the operator decides: continue, stop or skip
    When  ant review decide <name> continue [--rounds N] [--budget +N] --by "<the operator's words>" | stop --by "<words>" | skip
    Then  continue adds "- budget raise: +<tokens> tok by \"<words>\" (<date>)" to review.md's header (N rounds at the estimate, or the --budget amount) and marks the checkpoint "resume at next safe point"
    And   stop adds "- budget stop: <words> (<date>)", writes each open finding under ## Consider as "- known limit (budget stop): <severity>: <finding>", prints a backlog line for each and removes the checkpoint, so ant evidence may pass, keeping the stop in its header; scripts/commit.sh --change carries it as Evidence-budget-stop and ant push-scope names it
    And   skip leaves the review parked, to be asked again; continue or stop without --by, a change with nothing parked, or a name that is not a change name is refused, and the words are kept on one line
  @S-review-budget-006
  Scenario: an approved round is taken after the current task, from the delta
    When  ant review resume <name> runs
    Then  a review still awaiting a decision is refused; an approved one is checked against the raised budget and, within it, its checkpoint is set aside and it names the delta to send ("git diff <tree> --", the tree the last round saw) with the open findings
  @S-review-budget-007
  Scenario: the pending block reminds, numbered, backlog additions first
    Given a review awaits a decision, or a stop without asking added findings to the backlog
    Then  ant pending, the lines just before ant evidence's verdict (for any change) and scripts/commit.sh print "Pending", then "Added to the backlog (<n>)" with "  <i>. <change>: <finding> (<severity>)", then "Reviews recommended to continue (<m>)" with "  <i>. <change>: <summary>", then the reply line; nothing when both are empty
    And   ant pending, ant evidence and the Stop hook count as asking: the backlog additions are shown once and the decision state is marked; scripts/commit.sh only reads
  @S-review-budget-008
  Scenario: ant pending counts what waits
    When  ant pending runs
    Then  its last line is "ant pending: <a> awaiting a decision, <b> approved to resume", each approved review not resumed yet is named with the command that resumes it, and with nothing pending that line is all it prints
  @S-review-budget-009
  Scenario: the Stop hook, off by default, asks once per decision state
    Given the plugin's hooks.json registers hooks/stop-pending.sh for Stop
    When  a session stops in a repository whose .ant/config says review_stop_hook=on and something is pending
    Then  it blocks once with the pending block as the reason (render it in the user's language; no answer means skip) and lets the next stop through while the decision state is the same; a changed state asks again
    And   with review_stop_hook unset or anything but on, when stop_hook_active is true, outside a repository or without python3, it lets the stop through without a word
  @S-review-budget-010
  Scenario: the recommendation is a rule, named
    Then  CONTINUE when the last round has a critical or high finding, at tier 4 a medium or worse in a risk class (money, authz, audit, data-loss, tenant-isolation; "- findings round <i>: critical=.. high=.. medium=.. low=.. nit=.. [classes=...]"), or when fixes are unverified; STOP when the last round has only low and nit findings and the totals fell two rounds in a row; else one more round, then reassess -- printed with the rule that fired
  @S-review-budget-011
  Scenario: the prompt is short, its fields in order
    Then  a parked review prints "⏸ Review budget used up: <change>", "Used <x>k tok (US$a) / cap <y>k; next round ~<z>k (US$b)" (US$ from review_price_<model>=, else unknown), "This round: <severity counts>   trend <totals>", "Most severe: <severity>: <finding>", "Recommend 1 more round[, then reassess]: <rule>" and the reply line, in that order
  @S-review-budget-012
  Scenario: STOP does not ask; the findings left go to the backlog
    When  the recommendation over the budget is STOP
    Then  plan writes no checkpoint and exits 0, review.md gets "- budget stop: auto (recommendation STOP, <rule>) <date>", each open finding is appended to the backlog as "- `<the scale's last priority>` **<finding>** (review of <change>, <severity>) -- known limit left by a review stopped at its budget (<rule>)" and one line says how many and at which line
    And   the backlog is backlog= in a repository you trusted (ant backlog's rule), else docs/backlog.md; a path that leaves the repository, a symbolic link followed, is refused and nothing is written; no configured command runs
```

## Must NOT
- @N-review-budget-001 with neither review_budget_tier<N>= nor review_budget_tier<N>_base= set (or set to none), there is no ceiling: plan never parks, ant evidence requires no usage line and adds no budget row, and neither needs python3 (the operator, 2026-11-20)
- @N-review-budget-002 no finding text or operator word reaches a terminal, a hook reason, a backlog line, a commit message or review.md's header with a control, C1, bidi or zero-width character or a line break; the Stop hook never blocks twice for one decision state
- @N-review-budget-003 no file under .ant/work is read or written through a link, and none is read past 1 MiB, nor all parked reviews together past 8 MiB -- the rest are named unreadable, and of each only its summary (cut) and a digest are kept (the backlog a STOP appends to: 8 MiB, opened at its real path, which must lie inside the repository); .ant/config is read only under a .ant that is a directory of this repository; a linked .ant or .ant/work is refused (ant pending FAILED, the Stop hook silent); a file that cannot be read so is named "unreadable (<why>)", never shown

## Revisions
- 2026-12-01 · created · decision: none -- salvaged from an earlier in-repo branch; reworded for the operator's 2026-11-20 decision (no token ceiling by default): the budget machinery exists only where a repository sets a budget, the Stop hook ships off, the stop's backlog lines go to backlog= and no configured command runs
- 2026-12-01 · +S-review-budget-001 +S-review-budget-002 +S-review-budget-003 +S-review-budget-004 +S-review-budget-005 +S-review-budget-006 +S-review-budget-007 +S-review-budget-008 +S-review-budget-009 +S-review-budget-010 +S-review-budget-011 +S-review-budget-012 +N-review-budget-001 +N-review-budget-002 · decision: none -- coordinator 2026-12-01 on the phase C question: active only where review_budget_tier<N>= or review_budget_tier<N>_base= is set; unset means no budget and no parking
- 2026-12-01 · ~S-review-budget-001 ~S-review-budget-002 +N-review-budget-003 · review C+D round 1 (sonnet, opus security lens) · decision: none -- SCD1-H1 (a recorded base reached git as an option), OCD1-H1 OCD1-M1 SCD1-M1 (links and unbounded reads under .ant/work), OCD1-M2 OCD1-M3 (any "- budget raise:" text counted, two "- rounds:" lines)
- 2026-12-01 · ~S-review-budget-002 ~N-review-budget-003 · review C+D round 2 (sonnet, opus security lens) · decision: none -- OCD2-M2 (the shell dropped a NUL byte that python kept: two readings of one header), OCD2-M1 (the 1 MiB cap was per file: many parked reviews still took gigabytes)
- 2026-12-01 · ~N-review-budget-003 · review C+D round 2 (opus security lens) · decision: none -- OCD2-N1 (wording: a backlog= link whose target lies inside the repository is opened at that target, as S-review-budget-012 says, not refused)
- 2026-12-01 · ~S-review-budget-002 · review C+D round 3 (sonnet, opus security lens), fixed after the last round · decision: none -- OCD3-M1 (an empty first override or stop line, a zero-width word or a look-alike key counted while the report named nothing); SCD3-M1 (scripts/commit.sh's reminder now reads under N-review-budget-003's total and cut, no text change)
