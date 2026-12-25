# Feature: review setup

`ant review setup` chooses, once per repo, which models review each tier; `ant review plan` tells the agent which reviewers to spawn for a change. The author is the model writing the code, passed in with `--author` because a shell cannot see it; it is never a reviewer. Who relies on it: the agent before an adversarial review, and the person deciding how much review each kind of change gets.

```gherkin
Feature: review setup
  @S-review-setup-001
  Scenario: each tier shows its scope, the current model and a checklist
    Given ant review setup --author opus on a terminal
    Then  for each of tier 1 to 4 it prints "current model: opus", the tier's scope and guidance, and a numbered checklist of fable, opus, sonnet, haiku, sol (gpt-6.1-sol), astra (gpt-6-astra), gemini (gemini-3.1-pro-preview)
    And   the author's line reads "opus (current model; you are choosing reviewers, skip it)"
    And   the checklist starts from the tier's current review_tier<N> in .ant/config, or the defaults when it is unset, so running it again and accepting changes nothing
    And   typing numbers toggles them, an empty line accepts, and the choice is written to .ant/config as review_tier<N>=<models, comma-separated>, or with --out <file> to that file as the same lines and not to .ant/config

  @S-review-setup-002
  Scenario: defaults follow the tier and the author's vendor
    Given --author opus with both vendors available
    Then  the defaults are tier 1 none, tier 2 none, tier 3 astra, tier 4 astra
    And   --author fable gives tier 3 astra and tier 4 astra; --author sol gives tier 3 fable and tier 4 fable; --author astra gives tier 4 fable
    And   reviewers are ranked for vendor spread: the strongest of each other vendor (Claude, OpenAI, Google), then the strongest of the author's own vendor, then the rest; tier 3 and tier 4 each take the first of that ranking -- one reviewer, from another vendor whenever one is here: --author opus with Claude, OpenAI and Google gives tier 4 astra

  @S-review-setup-003
  Scenario: a vendor not available here is not a default
    Given --author opus and only Claude available (no OPENAI_API_KEY and no codex that reports a login -- an installed but logged-out codex counts as not available -- or --available claude)
    Then  the defaults are tier 3 fable and tier 4 fable, and the checklist marks sol, astra and gemini "not available here"; tier 4 then notes that another vendor is recommended and not here

  @S-review-setup-006
  Scenario: a choice the evidence cannot pass is named
    Given a tier 3 or 4 choice with no reviewer besides the author, or a tier 4 choice with none from another vendor (--author sol with only OpenAI available: tier 4 is astra, the same vendor)
    Then  setup writes it and prints "tier 4 needs 1 reviewer besides the author", or notes that tier 4 has no reviewer from another vendor -- recommended, not required
    And   an author of neither vendor gets the strongest Claude model at tier 4 (fable)

  @S-review-setup-007
  Scenario: another vendor is the owner's decision
    Given a chosen or default reviewer from a vendor other than the author's
    Then  setup prints, per tier, that sending code to it is the repo owner's decision; --available is read case-insensitively

  @S-review-setup-004
  Scenario: no terminal is not a silent accept
    Given ant review setup with no terminal on stdin and no --yes
    Then  it fails and says to pass --yes to accept what it would show; with --yes it writes, without asking, each tier's current choice, or the defaults for a tier never set
    And   input that ends before the last tier fails and writes nothing past the tier it ended at; a number not on the list (0, 8, 2,3, $) is refused; a flag missing its value fails

  @S-review-setup-005
  Scenario: the plan names who to spawn
    Given review_tier4=fable,astra in .ant/config
    When  ant review plan --tier 4 --author opus
    Then  it lists fable and astra (gpt-6-astra) and its last line is "ant review plan: fable, astra"
    And   a listed reviewer equal to the author is dropped; a reviewer whose vendor is not available here is replaced by the default for that tier, and the plan says which
    And   tier 3-4 are topped up from the defaults to their count; a tier 4 with no reviewer from another vendor does not gain one and names no model outside .ant/config: it prints ".ant/config names no reviewer from another vendor for tier 4 -- the operator's choice; run the list below, do not add one" (and nothing when the config already has one); a tier 3-4 with no reviewer available fails
    And   tier 1 or 2 with nothing chosen ends "ant review plan: none (optional at tier <N>)"; a tier never set up uses the defaults
    And   review_tier<N> is found wherever it sits in .ant/config, however long the file: a key that is there is never read as never set up

  @S-review-setup-008
  Scenario: an OpenAI reviewer's usage is a cost when a price is set
    Given review_price_astra=10,1,12.5,50,2026-10-23 in .ant/config (US$ per 1M tokens: input, cached input, cache write, output; the date the price was read)
    When  ant review usage astra --codex-json <the codex exec --json output>
    Then  it prints "usage: US$0.82 (est. at 2026-10-23 prices; 168,284 in, 118,706 cached, 49,563 cache-write, 1,637 out)" from the turn.completed usage (every turn in the file summed), cached and cache-write billed at their own rates, at flat list price (a long-context tier cannot be recovered from the sums)
    And   with no price it prints "usage: 169,921 tok (no price for astra in .ant/config)"; a price of the wrong shape (not four numbers and a date, or blended: with --codex-json) says so; with no usage in the file, "usage: unknown (no turn.completed usage in <file>)"; a file that does not exist fails
    And   input smaller than cached + cache-write is "usage: unknown (input < cached + cache-write)", never a clamped cost; under a cent reads "<US$0.01"

  @S-review-setup-010
  Scenario: Google is available through a Gemini API key
    Given GEMINI_API_KEY or GOOGLE_API_KEY set -- or --available google
    Then  gemini is available and is the Google vendor (gemini* names); an installed gemini with no key is not available, and neither is one holding a "Login with Google" credential (${GEMINI_CLI_HOME:-$HOME}/.gemini/oauth_creds.json): that sign-in was ended for individual accounts and fails at the first request
    And   with OpenAI available tier 3 is unchanged (astra) and tier 4 is astra,gemini; for a Claude author with only Claude and Google, tier 3 is gemini and tier 4 fable,gemini
    And   --author gemini gives tier 3 fable and tier 4 fable,astra (one from each other vendor); with only Claude and Google it is tier 4 fable,opus

  @S-review-setup-011
  Scenario: a Gemini reviewer's usage is read from its JSON output
    Given the output of gemini -o json (stats.models.<id>.tokens: prompt, cached, candidates, thoughts)
    When  ant review usage gemini --gemini-json <file>
    Then  it prints "usage: 152,400 tok (no price for gemini in .ant/config; 150,000 in, 120,000 cached, 2,400 out)", every model in stats summed, thoughts counted as output
    And   with review_price_gemini=in,cached,cache_write,out,date it prints a cost the same way as --codex-json, cache write 0; a file with no tokens is "usage: unknown (no stats tokens in <file>)"; a file that does not exist fails

  @S-review-setup-012
  Scenario: one more reviewer is offered as a nice-to-have
    Given tier 2, 3 or 4
    Then  setup (one "tier <N> nice to have:" line per tier) names one optional reviewer after the tier's own, for the operator choosing the config: the next in the vendor-spread ranking not already chosen, "another vendor" when it adds one, else "another model"
    And   plan, which the agent follows, names none: no "optional:" line at any tier (2026-11-01)
    And   it is not written to review_tier<N>, not counted toward the tier's minimum, and the plan's last line names only the tier's own reviewers; tier 1 offers none
    And   --author opus with Claude, OpenAI and Google offers tier 2 astra, tier 3 gemini, tier 4 fable; with Claude and OpenAI only, tier 3 fable and tier 4 sol

  @S-review-setup-009
  Scenario: a reviewer that only reports a token total
    Given the total a Claude Code subagent reports (subagent_tokens)
    When  ant review usage fable --tokens 232289
    Then  it prints "usage: 232,289 tok"; with review_price_fable=blended:3,2026-10-23 it prints "usage: ~US$0.70 (rough: one blended rate, 2026-10-23; 232,289 tok)"
  @S-review-setup-013
  Scenario: the plan names the security lens and the self fallback
    When  ant review plan --tier 3|4 --author <model>
    Then  it prints which security tool each review uses: security-audit when the skill is found (.claude/skills, ~/.claude/skills, .agents/skills, ~/.claude/plugins; SKILL.md with "name: security-audit"), else "security-audit: not installed", and security-review (Claude Code's /security-review); the lens is one pass by the author's model in a fresh context, not carried by a reviewer: tier 3 security-audit (security-review when it is not installed), tier 4 security-audit with security-review's checklist in the same prompt; review.md says "- security by: <author> (fresh context)"
    And   with security_lens_names= set in .ant/config it prints "security: <name> (this repo's lens, security_lens_names=)" for each name the working and HEAD's .ant/config both list, the lens line names them as the lens to run, in place of security-audit and security-review, and the optional security-audit install line is left out; a name only in the working copy prints "security: <name> (security_lens_names=) takes effect once committed"; with --change <name> the plan reads the change's base the way ant evidence does (on a branch, a name the base does not list prints "takes effect once the change's base lists it" and is not the lens to run), and without --change it says that on a branch ant evidence also needs the base to list it
    And   with no reviewer other than the author available it prints "self: <author> in a fresh context (counts once, never cross-vendor)": at tier 3 instead of failing; at tier 4 too, with a warning that another vendor is recommended
    And   then the self review and the security lens are one pass: it prints "one pass: the self review and the security lens run as one agent" -- one fresh context of the author's model, one prompt with the review section first and the lens section second (its classes), so the diff is read once; review.md keeps both lines, "- security by: <author> (fresh context, same pass)"
    And   the skill counts only when its SKILL.md frontmatter says "name: security-audit" and its real path is under the root it was found in; every plugin candidate is checked, down to Claude Code's cache layout (plugins/cache/<marketplace>/<plugin>/<version>/skills/<skill>); an unset HOME skips the home and plugin roots; the plan says whether the copy is the repo's or the user's
  @S-review-setup-016
  Scenario: the plan says what a review may cost
    When  ant review plan --tier 3|4
    Then  it prints the round minimum (review_rounds_min_tier<N>=, default two at tier 3 and three at tier 4), that it binds only while a round led to a fix and a round that led to no behavioural fix ends the review (judged by the unverified-fixes line, not by severity), that a round after the first sends only the change since the last round with the findings it fixed, that a behavioural fix made after the last round is declared unverified, that a finding of medium or higher carries a reproduction and a low or nit is one line, and the token budget for the tier: none by default (no ceiling: the review ends when a round leads to no behavioural fix), or the ceiling review_budget_tier<N>= sets (an estimate), or review_budget_tier<N>_base= plus review_budget_per_kloc= per 1000 changed lines; a set budget names --change <name>, which computes it and checks it before a round (feature review-budget)
    And   ant doctor names a retired review_rounds_tier<N>= key in .ant/config and points to review_rounds_min_tier<N>=; its verdict is unchanged
  @S-review-setup-017
  Scenario: ant setup walks the settings a person decides, one question each
    Given ant setup --author <model> on a terminal
    Then  it asks, in order: spec approval (auto|human), where EVIDENCE goes (trailer|commit), the reviewers per tier (the review setup checklist, from the current choice), the minimum review rounds at tier 3 and 4 (1-999), and the review token budget at tier 3 and 4 (none, the default, or 1-9999999999)
    And   each question shows the current value -- .ant/config, else the default -- in brackets, and an empty answer keeps it; an answer outside the allowed form is refused with the form and the question is asked again
    And   at the end it lists each change as "<key>: <old> -> <new>" and writes .ant/config only after "y"; with no change it writes nothing and says so; input that ends early writes nothing
    And   repo wiring (gate, floors, paths, secret scan, records) is not asked: those keys stay in .ant/config under review

  @S-review-setup-018
  Scenario: ant setup can be read and set without a terminal
    Given no terminal on stdin
    Then  ant setup without --show or --set fails and names both
    And   ant setup --show prints each setting with its value and whether it comes from .ant/config or the default, and changes nothing; the reviewer defaults need --author and say so without it
    And   ant setup --set <key>=<value> [...] checks every value as the question would, writes them only when all pass, and refuses a key it does not ask about, naming the keys it does

  @S-review-setup-014
  Scenario: installing the security skill is suggested, never required
    Given no security-audit skill is found
    When  ant doctor or ant init runs
    Then  it prints "optional: npx skills add https://github.com/cloudflare/security-audit-skill --skill security-audit" and its verdict is unchanged

  @S-review-setup-019
  Scenario: every session start and every compaction names the configured reviewers
    Given review_tier3=sonnet and review_tier4=sonnet in the repo's .ant/config
    When  the SessionStart hook runs (startup, resume, clear or compact)
    Then  it prints "reviewers (.ant/config): tier 3 = sonnet; tier 4 = sonnet -- run exactly these (ant review plan); a skill text remembered from earlier in this session may be older"
    And   a tier left unset, or naming no model ant review knows, reads "defaults"; it parses the config with plan's own reader (the first key, lower-cased, known models only), so a duplicate key, an unknown name or free text in the value never reaches the line, and the output stays within the routing budget
    And   outside a repo with .ant/config it prints no reviewer line and still exits 0
  @S-review-setup-020
  Scenario: the reviewer prompt asks about implicit state machines, for UX, DX and AX
    Given a tier 3 or 4 change whose diff adds or changes state that is implied rather than declared
    When  the reviewers are spawned from the reviewer prompt in references/review.md
    Then  the prompt names "implicit state machines", asks for the states and the transitions the diff touches,
          and lists four findings: a storable combination no state means, a state with no way in or out, a
          transition written in more than one place, a reader inferring state from another field than the writer's
    And   each finding says what making it explicit does for UX, DX and AX, prefers the fix that improves all
          three, and names the trade-off when one gets worse
    And   it is scoped to the state this diff touches ("no implicit state" otherwise); the tier 3 failure model
          lists an implicit state machine's illegal or unreachable state
  @S-review-setup-021
  Scenario: the review reference states what blocks, what is dropped, and the comment checks
    Then  references/review.md says a finding blocks only as a user-hit bug, a failed gate or a wrong shipped doc shown by a run (or, for a race or a design, a file:line trace), else Consider; Dismissed carries a disproof and trust-boundary findings are never dismissed by the author alone; Dropped lists what was dropped and why
    And   it has the failure model's certainty ladder (said, read, traced, tested, reproduced) and a failure-model.md example
    And   the reviewer prompt asks for the command run or the trace as evidence, and checks comments: a constraint comment that could be a test or lint, a changed line under a load-bearing comment that makes it false, narration and dead code as LOW
  @S-review-setup-022
  Scenario: the review reference asks for the assumed load, four parts per finding, one numbering, the callers, and the existing path
    Then  references/review.md says the reviewer states the load it assumed (from the README or the deploy config) before judging scale, that each finding has four parts (what the code does, what goes wrong with a concrete case, the smallest fix, what happens if skipped), that findings are numbered once across the severity groups so the user can say "fix 2 and 5", and that the review reads the callers of every changed signature, not only the diff
    And   the reviewer prompt asks for the load line, the four parts, the callers of every changed signature, and a reuse lens: "reuse: name the existing path" the new code duplicates
    And   the review.md example carries "- load:" and one finding with the four labels
  @S-review-setup-023
  Scenario: ant review lint lists every record error at once, with the checks ant evidence runs
    Given a change whose records (.ant/work/<name>/review.md, failure-model.md, walk, outcome, skip) hold several errors, say an Act on item with no "blocks:", a Consider item missing its four parts, a "- rounds:" with extra text, a tier 4 security line naming one lens and a malformed Outcome line
    When  ant review lint <name> [--tier N] runs
    Then  it prints every error, one line each, "<file>[:<line>]: <the message ant evidence prints for it, fix hint included>", the line where the error names one, and ends "ant review lint: FAILED (<n> record error(s))", exit 1; with none it ends "ant review lint: OK (tier <N>)", exit 0; a bad name, tier or argument is exit 2
    And   it runs the same functions ant evidence runs (libexec/ant-records.sh, sourced by both), on the records as they are: no layer, no approval, no spec index, no file written, well under a second; with no --tier it takes tier 3 when review.md or failure-model.md exists, else 2, and says the tier was assumed
    And   ant evidence on the same records still stops at the first error with its message unchanged, "ant evidence: FAILED (<reason>; nothing ran)", and the line before it says "run: ant review lint <name> --tier <N> to see all record errors"
    And   once lint is clean, ant evidence passes its record stage
```

## Must NOT
- @N-review-setup-001 the author is never counted or planned as a reviewer of its own change

## Revisions
- 2026-10-23 · created · decision: none -- evidence.md checks the review a change carries; choosing which models review each tier, before any change exists, is a separate command with its own config
- 2026-10-23 · +S-review-setup-001..005 +N-review-setup-001 · decision: none -- per-tier reviewer choice the user specified (defaults, current-model label, cross-vendor first)
- 2026-10-23 · +S-review-setup-006 +S-review-setup-007 ~S-review-setup-004 ~S-review-setup-005 · tier 3 review (fable, sonnet) · decision: none -- review findings: unreachable tier 4 defaults, vendor consent, input edge cases, plan top-up
- 2026-10-23 · ~S-review-setup-003 · decision: none -- an installed codex that was not logged in counted as OpenAI available, so plan chose astra it could not reach
- 2026-10-23 · +S-review-setup-008 +S-review-setup-009 · decision: none -- the user asked for each reviewer's usage per tier task, as quota or money before tokens
- 2026-10-23 · ~S-review-setup-008 · tier 3 review (fable) · decision: none -- a clamped remainder printed a confident cost; a malformed price billed a kind at 0; a resumed run counted only its last turn
- 2026-10-24 · ~S-review-setup-001 ~S-review-setup-003 ~S-review-setup-004 +S-review-setup-010 +S-review-setup-011 · decision: none -- the user asked for Gemini, on its subscription quota, as a reviewer; Google is a third vendor and a fallback cross-vendor, not a new default where OpenAI is at hand
- 2026-10-24 · ~S-review-setup-010 ~S-review-setup-011 · decision: none -- Gemini CLI's Login with Google for individual accounts was ended ("This client is no longer supported for Gemini Code Assist for individuals", seen on this host with 0.65.0), so its credential file made plan choose a reviewer that cannot run; only a key counts
- 2026-10-24 · ~S-review-setup-002 ~S-review-setup-010 +S-review-setup-012 · decision: none -- the user asked for reviewers spread over as many vendors as possible at the same count per tier, with one more vendor or model as an optional nice-to-have
- 2026-10-26 · +S-review-setup-013 +S-review-setup-014 · decision: none -- operator (2026-10-26): use the Cloudflare skill when present, skip it when not, and suggest installing it
- 2026-10-26 · ~S-review-setup-013 · decision: none -- tier 4 review (astra, fable): the tier 4 self plan could not pass ant evidence; detection followed symlinks, read name: anywhere, stopped at the first plugin candidate, and crashed doctor with HOME unset
- 2026-10-26 · ~S-review-setup-013 · decision: none -- tier 4 review round 2 (astra, fable): the plugin search stopped one level above Claude Code's cache layout; a repo-supplied lens was not named as such
- 2026-10-27 · ~S-review-setup-013 +S-review-setup-015 +S-review-setup-016 · decision: none -- operator (2026-10-27): the security lens is one author-model pass (tier 4 with both checklists, over two passes or audit only), astra turned off as a reviewer, and the token Optimal track (round caps, delta rounds, a budget); lens measurement at one model: audit 4/7 known + 5 new, review 4/7 + 2 new
- 2026-10-27 · ~S-review-setup-013 · decision: none -- operator (2026-10-27): tier 4 with only the author's model plans the self review with a warning instead of failing
- 2026-10-27 · ~S-review-setup-002 ~S-review-setup-003 ~S-review-setup-006 ~S-review-setup-013 -S-review-setup-015 ~S-review-setup-016 · decision: none -- operator (2026-10-27), after comparing pstack's interrogate (four reviewers, no round cap, a review gate that stays closed) and old-coder (no second model, a two-round cap, a fix after the last round declared unverified): tier 3 one reviewer besides the author (any model), tier 4 one from another vendor, each with one author-run security lens; one round by default (tier 3 up to 2, tier 4 up to 3 recommended); old-coder's unverified-fix rule; review_off removed
- 2026-10-27 · ~S-review-setup-003 ~S-review-setup-006 ~S-review-setup-013 · decision: none -- operator (2026-10-27): another vendor at tier 4 is recommended, not required
- 2026-10-27 · ~S-review-setup-016 · decision: none -- operator (2026-10-27): the plan prints a round minimum (tier 3 two, tier 4 three) that binds only while a round led to a fix, instead of a cap; the budget is the ceiling
- 2026-10-27 · ~S-review-setup-016 · decision: none -- tier 4 review round 1 (fable): the plan worded convergence by severity while evidence judges it by the unverified-fixes line; a leftover cap key was ignored without a word
- 2026-10-27 · ~S-review-setup-013 · decision: none -- operator (2026-10-27): when the only reviewer is the author's model, the self review and the author-run lens are one agent in one pass (one model, one round: two passes read the same diff twice and add little independence); with another reviewer they stay apart, since the lens is the author's model
- 2026-10-27 · ~S-review-setup-001 ~S-review-setup-004 +S-review-setup-017 +S-review-setup-018 · decision: none -- operator (2026-10-27): an interactive ant setup like a first run, plus --show and --set; review setup now starts from the current choice (accepting it again used to reset it to the defaults)
- 2026-10-27 · ~S-review-setup-005 · decision: none -- operator (2026-10-27, option C after a scenario walk-through): another vendor at tier 4 is a recommendation, so plan no longer adds one to the required list; it is offered as optional (astra was blocked by the auto-mode classifier on this host on every tier 4 change, and elsewhere it doubled the review cost)
- 2026-11-01 · ~S-review-setup-005 ~S-review-setup-012 +S-review-setup-019 · decision: none -- operator: ant-mode follows .ant/config strictly. A long session acted on a skill text from before 47019a662 ("two reviewers, one cross-vendor") carried through compactions, and plan's "optional: astra -- nice to have" read as an invitation; an unconfigured astra review ran (~US$2.79). Plan now names no model outside the config; the hook restates the configured reviewers after every compaction
- 2026-11-01 · ~S-review-setup-019 · decision: none -- review r1 (sonnet; opus security lens): the hook read the last duplicate key raw while plan reads the first known model, so it could name what plan will not run and pass a repo's free text into the context; it now uses plan's reader
- 2026-11-10 · +S-review-setup-020 · decision: none -- operator 2026-11-10 asked for "implicit state machines" judged by UX, DX and AX in the review; kept scoped to the diff (a whole-app inventory is a separate one-off), the reviewer reports and does not decide, and the operator's words are kept in the prompt
- 2026-11-20 · ~S-review-setup-016 ~S-review-setup-017 · decision: none -- operator 2026-11-20: no token ceiling by default at any tier (600k / 650k stopped a tier 4 review at round 7 with medium findings still arriving); a repo that wants one sets review_budget_tier<N>=
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-28 · +S-review-setup-021 · decision: none -- operator (2026-11-27, QA uplift from pstack): the review standard follows pstack's current interrogate (only findings a run proves survive, a Dropped list) and blast-radius (the one safety fact); comments are kept but checked, not pstack's no-comments
- 2026-12-01 · ~S-review-setup-016 · decision: none -- coordinator 2026-12-01: a repo may set a budget that grows with the change (review_budget_tier<N>_base=), and a set budget is checked before each round by plan --change (feature review-budget); none stays the default
- 2026-12-06 · +S-review-setup-022 · decision: none -- backlog P0 parts 2 and 3 (ponytail-review, MIT): the reviewer states the load it assumed, every finding has four parts and one numbering across groups, the callers of a changed signature are read, and a reuse lens names the existing path the change duplicates
- 2026-12-07 · ~S-review-setup-005 · decision: none -- a 16 KB .ant/config read as "tier 4 was never set up" and the plan named the default reviewer, another vendor, in place of the configured one: the key test piped the file into grep -q, which exits at the first match, and under pipefail the writer's SIGPIPE (141) made a found key read as absent; the file is now read whole before it is matched, at every site that did this
- 2026-12-20 · ~S-review-setup-013 · decision: none -- with S-evidence-014: the plan names the repo's own lens (security_lens_names=) so the agent runs that lens and records it under its own name
- 2026-12-20 · ~S-review-setup-013 · decision: none -- review r1 (opus M1, sonnet L4): the plan names a repo lens only once committed, says when one is not yet, and drops the optional security-audit install line beside a repo lens
- 2026-12-20 · ~S-review-setup-013 · decision: none -- review r2 (opus security lens L1, sonnet L1): on a branch the plan named a lens that ant evidence then refused (the base did not list it), so a lens pass was run for nothing; with --change the plan now derives the base as ant evidence does
- 2026-12-25 · +S-review-setup-023 · decision: none -- ant evidence stopped at the first record error after its startup, so one change took 4-5 evidence starts to clear its records; the record checks moved out of ant-evidence.sh into libexec/ant-records.sh, which evidence (first error, as before) and ant review lint (every error) both run
