# Feature: evidence per old-coder's report

`ant evidence <change> --tier N` writes the report from one fresh run: layers, scenario to test mapping, the three kinds of layer not run, honest notes.

```gherkin
Feature: evidence per old-coder's report
  @S-evidence-001
  Scenario: scenarios map to tests
    Then  every scenario added or changed since base is listed with the test files naming it; UNMAPPED fails the run; the ids added, changed and removed are listed
  @S-evidence-002
  Scenario: a layer not run says which kind
    Given skip lines "<layer> n-a|unavailable|substituted <reason>"
    Then  they are listed under N-A, UNAVAILABLE and SUBSTITUTED; any other kind or no reason fails
  @S-evidence-003
  Scenario: notes the script cannot know
    Then  .ant/work/<change>/notes.md is the Honest notes section, or it says none written
  @S-evidence-004
  Scenario: where the report goes is a switch, trailer by default
    Given ant evidence-mode commit
    Then  the report is also written to specs/evidence/<date>-<change>.md and is not part of the source state it describes
  @S-evidence-005
  Scenario: a moved or renamed feature keeps its scenarios
    Given a feature moved to another features directory, its scenarios unchanged
    When  ant evidence
    Then  "- scenarios: none": ids are compared across every changed feature, not file by file
  @S-evidence-006
  Scenario: a tier 3 run needs a reviewer other than the author
    Given --tier 3
    Then  .ant/work/<change>/review.md must name the author in "- author: <model>" and list "- reviewer: <model>" lines naming at least one model other than the author (keys and models case-insensitive, CR stripped), and the five buckets Act on, Consider, Noted, Dismissed, Dropped; no author, no reviewer but the author, or a missing bucket fails the run
    And   the review is a row of the layer table naming its reviewers and the author ("reviewed: fable, sonnet (author opus)"), and the file is quoted ("> ") under "## Review", so no line of it reads as part of the report
    And   tier 1 and 2 runs need no review, and their reports carry none
  @S-evidence-007
  Scenario: a review not done says which kind
    Given a skip line "review n-a|unavailable|substituted <reason>"
    Then  it is a row of the layer table with its kind and reason, counted as not run, listed under that kind, and review.md is not copied; no reason fails
  @S-evidence-008
  Scenario: a tier 4 run needs a reviewer, from another vendor if it can
    Given --tier 4, for a change across a trust boundary (authentication, authorisation, money, tenant isolation, secrets, audit integrity, personal data)
    Then  review.md must list at least one model other than the author, as at tier 3; one from a vendor other than the author's is recommended, and without one the run passes with a warning (families match by prefix -- Claude: fable*, opus*, sonnet*, haiku*, claude*; OpenAI: sol*, astra*, luna*, gpt*; Google: gemini*; any other name is its own vendor)
    And   every layer of tier 4 or below runs, and the review row reads "| review | 4 |"
  @S-evidence-009
  Scenario: no other vendor at hand says so
    Given --tier 4 with no reviewer from another vendor -- a same-vendor reviewer other than the author, or the author's self review when no other model can be reached
    Then  the run passes with a warning; "- cross-vendor: unavailable <reason>", when given, is counted as not run and listed under UNAVAILABLE, and the line without a reason fails
  @S-evidence-010
  Scenario: the review's usage is reported, never required
    Given reviewer lines in review.md that may end in "· usage: <text>" (what ant review usage prints)
    Then  the run prints and the report carries "- review usage: astra US$0.82; fable 232,289 tok", each reviewer's usage up to its first " (", "unknown" for a reviewer without one
    And   a missing usage never fails the run: it is visibility, not a gate
  @S-evidence-011
  Scenario: a tier below what the changed files demand is refused
    Given .ant/config has tier4_paths=<ERE> and tier3_paths=<ERE>, and a file not yet committed (changed against HEAD, either end of a rename, or untracked) matches tier4_paths; the floor is computed under the working .ant/config and under HEAD's, each whole (its own keys and content_scope), and the higher one counts
    When  ant evidence <name> --tier 2
    Then  nothing runs and it fails: "tier 2 is below the floor 4 set by <file> (tier4_paths) -- run --tier 4, or --because \"<why>\""
    And   with --because "<why>" (one line, not empty) it runs; the report says "- tier override: 2 below floor 4 (<file>): <why>", the verdict says "tier override 2<4", and scripts/commit.sh --change carries "Evidence-tier-override: 2 below floor 4 (<file>): <why>"
    And   the report and the output name the floor and the file that set it ("- tier floor: 4 by <file>"); with neither key there is no floor
    And   tier4_content=<ERE> / tier3_content=<ERE> set the floor by what a changed file holds -- its working copy or HEAD's, so removing a guard call keeps the floor -- for files matching content_scope=<ERE> when it is set, so prose and tests that name a guard set none
    And   paths are read unquoted and NUL-separated: a non-ASCII name, a space or a newline in a path is matched like any other
    And   an ERE that does not compile, content_scope included, fails the run instead of matching nothing
  @S-evidence-012
  Scenario: a layer the repo marks unskippable cannot be skipped
    Given .ant/config has unskippable=<layer>... (separated by spaces, tabs or commas) and .ant/work/<change>/skip has a line for one of them (n-a, unavailable or substituted), "review" included
    When  ant evidence runs at a tier where that layer is required
    Then  it fails naming the layer as unskippable; at a tier where the layer is not required it reads "not required" as before
    And   the names come from the working .ant/config and HEAD's both, so deleting the line before committing does not lift it; only the working names are checked against the working gauntlet, so renaming a layer is not refused for HEAD's old name
    And   a name in unskippable that is not literally a layer of .ant/gauntlet.conf or "review" fails the run (names are compared as strings, not patterns)
  @S-evidence-013
  Scenario: with no model besides the author, the author reviews in a fresh context, once
    Given review.md's header (the lines before its first "## ") has "- reviewer: <author> (self, fresh context)" -- the author's model run as a new agent that sees only the diff and the prompt
    Then  it counts as one reviewer, never more than one and never another vendor; the row reads "reviewed: astra, opus (self) (author opus)" and its usage is reported like any reviewer's
    And   a tier 3 run passes with it alone; a tier 4 run with it alone passes with a warning too (S-evidence-009)
    And   a reviewer line naming the author without "(self, fresh context)" is not counted, as before; a "(self" line naming a model other than the author fails
  @S-evidence-014
  Scenario: a tier 3-4 review says which security lens it used
    Given --tier 3 or 4
    Then  review.md's header has "- security: <tool>[, <tool>] -- classes: <what was checked>" naming security-audit (the Cloudflare skill) and/or security-review (Claude Code's /security-review checklist, which any reviewer can apply), and "- security: unavailable security-audit <reason>" when that skill is not installed
    And   the lens is run by the author's model in a fresh context: the header says "- security by: <author> (fresh context)" -- "(fresh context" directly after the model -- and a lens run by any other model, or not said, fails
    And   tier 3 needs security-audit named, or security-review named and security-audit unavailable; tier 4 needs both named, or security-review named and security-audit unavailable; security-review cannot be unavailable; a tool both named and unavailable, a line without at least one substantive class (not none, n/a, -), an unknown tool, or an unavailable line without a reason fails; keys, words and tool names are read case-insensitively and never expanded as patterns
    And   a repo may name its own lens in .ant/config, security_lens_names=<name>[,<name>] (ASCII letters, digits, ".", "_", "-"; read case-insensitively; never a name that, once ".", "_" and "-" are dropped, starts "securityaudit" or "securityreview" (so security-auditor is refused too), a word that means none, or a name starting "unavailable"): a name counts only when the working .ant/config and HEAD's list it, and on a branch with a recorded base the base's too: there a change cannot add the lens it is judged under; elsewhere (the trunk, a detached HEAD, no usable base) this guards against an accident only, and scripts/commit.sh and ant push-scope flag the line change (S-commit-015) (a name not yet counted is an unknown tool, said to take effect once committed); a named lens is accepted on a "- security:" line, alone meets tier 3 and tier 4 (the repo runs it in place of both tools), cannot be unavailable, and its real name reaches the row and the Evidence-security trailer; a value that is not such a list fails and names the key; unset, only security-audit and security-review are known, as before
    And   the row reads "| security | <tier> | review.md | checked: <tools> (classes: ...) |", an unavailable security-audit is a not-run row, and scripts/commit.sh --change carries "Evidence-security: <tools> (classes: ...)"; backslashes and "|" in classes or a reason are removed before they reach the table, so no text in review.md can add or end a row
    And   reviewer, author, cross-vendor and security lines are read from the header only: text under the four buckets -- quoted findings, examples -- declares nothing, and a declaration found only there is named as such in the failure
    And   every class listed must name something checked ("none, n/a" or "none -- see above" fail); a reviewer line is a self line only when "(self" follows the model directly; a failure message never carries review.md text into a row
    And   when the review itself is skipped (review n-a|unavailable|substituted), the security lens is a not-run row too, "security | <tier> | review.md | <kind>: review not run"
  @S-evidence-016
  Scenario: a review has a round floor, not a cap
    Given --tier 3 or 4
    Then  review.md's header says "- rounds: <n>" (1 to 999); a missing, non-numeric or out-of-range count fails, and so does a count followed by anything, such as the retired "-- over the cap: <reason>"; there is no cap: the token budget is the ceiling
    And   the tier's minimum (review_rounds_min_tier<N>=, default two at tier 3 and three at tier 4) binds only while the last round led to a fix: a round that led to no behavioural fix ends the review early (converged), judged by the unverified-fixes line, not by severity, so fewer rounds with "- unverified fixes: none" pass quietly
    And   fewer rounds than the minimum with an unverified fix passes with a warning, a row "| rounds | <tier> | review.md | under the minimum (<n> < <min>): fixes after the last round were not re-reviewed |" and an Evidence-rounds trailer
  @S-evidence-017
  Scenario: a fix made after the last round is declared unverified
    Given --tier 3 or 4
    Then  review.md's header says "- unverified fixes: none" or "- unverified fixes: <what>": the behavioural fixes made after the last review round, which no reviewer saw (old-coder's rule; a fix to a description or a mapping is not one)
    And   anything but none is a row "| unverified fixes | <tier> | review.md | unverified: <what> |", printed as a warning, and leaves as an Evidence-unverified trailer that ant push-scope names; a missing line fails
  @S-evidence-015
  Scenario: a layer runs in an allow-listed environment
    When  ant evidence runs a layer (and scripts/commit.sh its gate, ant hotfix clear its full gate)
    Then  the command sees only PATH, HOME, USER, LOGNAME, LANG, LC_ALL, TERM, TMPDIR (and, for ant evidence and ant hotfix clear, ANT_HEAVY_HELD and ANT_HEAVY_DIR: the heavy slot, S-evidence-039) and the names .ant/config's gate_env= lists, never MAKEFLAGS, GNUMAKEFLAGS, MFLAGS, MAKEFILES, MAKELEVEL, BASH_ENV or ENV whatever gate_env= says
    And   so no variable exported in the caller's shell changes what a layer or the gate checks: MAKEFLAGS=i made a failing make layer pass, and commit.sh --change then reused that evidence instead of running its gate
    And   ANT_GATE_ENV_PASS=VAR1,VAR2 (commas or spaces) passes those variables to ant evidence's layers for that run, on the caller's word: each must be a plain name that is set (else the run is refused before anything runs), never one of the names above nor LD_*, DYLD_*, BASHOPTS, SHELLOPTS, PS4, IFS, PROMPT_COMMAND or a git variable that points git elsewhere (GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE, GIT_OBJECT_DIRECTORY, GIT_ALTERNATE_OBJECT_DIRECTORIES, GIT_COMMON_DIR, GIT_CONFIG*, GIT_EXEC_PATH, GIT_NAMESPACE); the list is one line (a newline in it is refused), an empty name between commas is skipped; the run prints "gate env passed on your word (ANT_GATE_ENV_PASS): <names>", the report says "- gate env passed: <names> (ANT_GATE_ENV_PASS)" (names, never values) and scripts/commit.sh --change carries "Evidence-env-pass: <names>"; no other command (verdict, hotfix, nightly, commit.sh's gate) reads it
  @S-evidence-022
  Scenario: a bad review fails before any layer runs
    Given --tier 3 or 4 and a review.md (or review skip line) that the review checks refuse
    Then  ant evidence fails with "ant evidence: FAILED (<reason>; nothing ran)" before it runs any layer of .ant/gauntlet.conf, so a record that needs no layer's result never costs a make ci run to find
    And   a review the checks accept changes nothing: the layers run and the report's rows are the same as before
  @S-evidence-023
  Scenario: the spec index is written before the source state is read
    Given a feature file changed and the spec index was not regenerated
    When  ant evidence runs
    Then  it writes the index first, so the specs layer does not fail on a generated file
    And   the source tree it records holds the regenerated index
  @S-evidence-024
  Scenario: earlier runs on the same source tree are counted
    Given ant evidence ran before on this change and the source tree is the same (the operator reran it after a red layer judged flaky, or stopped it)
    When  ant evidence runs again
    Then  the report's header says "- reruns: <n> earlier run(s) on this source tree, <s>s in all: <time> <s>s <layer> red (<k> red lines); <time> <s>s <layer> interrupted; <time> <s>s pass", and the run prints it: counts, layer names, results and times only, cut to 500 characters ("…" when cut)
    And   the red lines themselves are listed only under "## Earlier runs on this source tree" in the report ("- <time> <layer> red: <lines>"): the first three distinct lines of the red layer's log that start (after leading space and terminal escape sequences) with ✗, FAIL, ERROR or "not ok", each cut to 120 characters (characters, not bytes, whatever the locale; "…" when cut), "+<k> more" when there were more
    And   scripts/commit.sh --change carries the header's line as "Evidence-reruns: <same text>", so no log text -- a password in a DSN, a key in a failure summary -- leaves in a commit message, which no secret scan reads; a "- reruns:" line in the notes below the header leaves no trailer
    And   no control character (tab and CR become a space; BEL, BS, \v, \f, ESC and so OSC 52 and cursor sequences are removed), no C1 control (U+0080-009F) and no character that reorders, hides or breaks a line (U+061C, U+200B-200F, U+2028-202E, U+2066-2069, U+FEFF) reaches the report or the terminal from a log, review.md or a skip line
    And   with ant evidence-mode commit the committed copy (specs/evidence/<date>-<change>.md) keeps the "- reruns:" line and leaves out the red lines' section, saying where they stay
    And   a layer stopped by Ctrl-C, or a HUP, QUIT or TERM sent to the run alone (a closed terminal, a dropped ssh, kill, timeout), is stopped at once with its whole process group (TERM, then KILL after 5 s) and recorded as interrupted, with its seconds so far; the run exits 129, 130, 131 or 143
    And   a run on another source tree reports no reruns; the first run on a tree has no "- reruns:" line; only the latest five runs are listed, the older ones counted
    And   every layer that ran is appended to .ant/work/<change>/runs.tsv (tree, run, layer, pass, FAIL or interrupted, rc, seconds, red line count, red lines), which no later report overwrites; it is read back cleaned again (any character of a layer name outside [A-Za-z0-9._-] becomes "_", so "make ci" reads "make_ci" and a CJK name a run of "_"; times and numbers to digits), because a layer can write to it: the line is advisory, reported by the layers themselves, not a vouched record
    And   known limits: the tier is not part of the rerun key (a tier 2 and a tier 4 run on one tree count as reruns of each other); two runs of one change at once count each other as reruns; runs.tsv is never pruned (one short row per layer run); a row written before the red-line count column (7 columns) reads as no red lines; cut() counts characters by skipping UTF-8 continuation bytes in an awk run under LC_ALL=C, checked with gawk only (BSD and one-true-awk untested); a layer runs in a background process group, so one that opens /dev/tty can stop on SIGTTIN or SIGTTOU (its stdin is /dev/null); a layer child that starts its own session or process group, or a container started through docker exec or docker run, survives the group kill; a signal that lands between starting a layer and recording its pid finds no pid and leaves that layer running (one statement wide)
  @S-evidence-025
  Scenario: a finding blocks only with what it blocks and what shows it; a dismissal carries its disproof
    Given a tier 3-4 review.md (one item per "- " line; an indented line continues it)
    Then  each Act on item says "blocks: user-hit bug", "blocks: failed gate" or "blocks: wrong shipped doc", and carries "shown by: <the run and what it printed>" or, for a race or a design flaw, "trace: <file:line> ..."; one without either fails the run before anything runs (it belongs under Consider)
    And   each Dismissed item carries "disproof: <the run or the file:line>"; one whose finding text (before its first " -- ") names security, authorisation, tenant isolation, billing or money, data loss or deletion, privacy, secrets or an injection class -- or a word review_never_dismiss= adds -- also carries the user's words, dismissed by user: "<words>"
    And   the Dropped bucket lists, per reviewer, the findings dropped for want of a run or a trace and why ("none" when there were none)
  @S-evidence-026
  Scenario: tier 3-4 names the one fact the change is safe because of
    Given --tier 3 or 4
    Then  .ant/work/<change>/failure-model.md says "- safe because: <the fact>", "- certainty: said | read | traced | tested | reproduced", "- proved by: <command>" (or "none -- <why>" below tested), and lists under "## Modes" each failure mode as "<how it can hurt> -- <its layer, or known limit: why>"
    And   a missing file, an empty fact, a certainty off the ladder, tested or reproduced with no command, an unproven fact with no reason, a mode with no layer or limit, or no mode fails the run before anything runs, the no-mode message naming the modes to consider (race, partial write, hostile input, overflow, unbounded growth, failed rollback, an illegal state, duplicate delivery, a burst on recovery); an unproven fact passes with a warning
    And   the report has the row "| failure model | N | failure-model.md | safe because: <fact> (certainty: <c>; proved by: <cmd>; <n> mode(s)) |" and quotes the file under "## Failure model"; scripts/commit.sh --change carries it as "Evidence-safe-because: <the same text>"
  @S-evidence-027
  Scenario: a UI walk's outcome is one of three words, and what is not verified is listed debt
    Given .ant/work/<change>/walk, one journey per line: "VERIFIED <journey> -- <what was seen>", "NOT VERIFIED <journey> -- needs: <the concrete prerequisite>", "INCONCLUSIVE <journey> -- needs: <what would decide it>"
    Then  each is a row "| walk | N | walk | <outcome>: <journey> -- <text> |" and the run still passes; a line outside the three, a NOT VERIFIED or INCONCLUSIVE without "needs:", or a vague one (none, tbd, unknown, later) fails before anything runs, and so does "FAILED <journey> -- ..." (a walk that ran and failed, S-evidence-035)
    And   scripts/commit.sh --change carries "Evidence-walk: <v> verified, <n> not verified, <i> inconclusive" and one "Evidence-walk-debt: <journey> -- needs: ... (<outcome>)" per journey not verified, from the layer table only; ant push-scope names and counts every commit carrying UI walk debt, without changing its verdict
  @S-evidence-028
  Scenario: the report names the ant that judged it
    Then  the report's header says "- ant: <VERSION> (code <12 hex>)", the hash of its bin, libexec and kit files whatever the install path, and scripts/commit.sh --change carries it as "Evidence-ant: <the same text>"
  @S-evidence-029
  Scenario: a rebased change counts only its own work
    Given a change started with ant change new on a branch that is not the mainline (mainline= in .ant/config, default main, else master), and the branch was rebased onto a mainline that other changes landed on
    Then  its base is HEAD's merge-base with the mainline when that descends from the recorded base and the branch took it from the mainline (a rebase onto it, a merge of it), else the recorded base; on the mainline itself, or with no mainline, the recorded base
    And   the branch took the merge-base from the mainline only when the merge-base and the recorded base are both on the mainline's first-parent line and no commit HEAD reaches through any parent since the recorded base, without entering that line, is in the merge-base: when the mainline took the branch (git-flow's develop merged into main by a release, then main merged back with or without a fast-forward; a topic branch or a pulled part merged into both) the recorded base stands and the change's own commits stay its own, and so does a change started on a branch the mainline later merged (a stacked branch: fail-closed, the mainline's commits since count as its own until it lands); a mainline fast-forwarded to the branch, or a branch that equalled the mainline when the change started, cannot be told from a rebase, so mainline= names the branch sessions commit on (git-flow: develop), and a part landed by content (a squash or rebase-merge) leaves no ancestry, so its scenarios drop out once the branch takes the mainline
    And   the scenarios (+ ~ -), the scenario-to-test map, the changed dependency manifests and the approval state (ant change approve and status) are computed from that base, so another change's feature or manifest is not this change's
    And   the mainline is a branch found by its exact ref (mainline= names main, origin/main, refs/heads/main or refs/remotes/origin/main), never a tag, HEAD, @{u} or a revision (a symbolic ref such as origin/HEAD, or a branch main kept as an alias of master, is the branch it points at, with or without mainline=), and mainline= counts only when the working .ant/config and HEAD's say the same; otherwise the recorded base stands
    And   HEAD's branch is the trunk when it is the mainline or the mainline is a remote's copy of it (main with mainline=origin/main), and a detached HEAD (a CI checkout, a bisect) is the trunk: a change's own commits there stay its own
    And   a change whose recorded base a rebase rewrote (it started on WIP commits of its branch) keeps the recorded base: it is no ancestor of the merge-base
    And   the report says "- base: <sha> (<how>; <branch|trunk>)", how being "recorded", "merge-base with <mainline>; recorded <12 hex>", or "recorded; <why>" (detached HEAD; mainline= differs between the working and HEAD's .ant/config; mainline= does not name one branch; the branch main is a symbolic ref to no branch; the merge-base is off the mainline's first-parent line; the recorded base is off the mainline's first-parent line; the mainline took this branch's commits), and the run prints the line when how is not "recorded"
  @S-evidence-030
  Scenario: on a branch of its own the tier floor reads the change's commits too
    Given a change on a branch that is not the mainline, with WIP commits since its base
    Then  the tier floor is computed over every file changed from the base to the working tree (committed, uncommitted, untracked; both ends of a rename) -- the whole diff, as scripts/commit.sh sees it when the change lands -- and a content key also reads the base's copy, so a guard call a WIP commit removed keeps its floor; the floor keys of the base's .ant/config count as the working and HEAD's do, so a WIP commit that drops a key keeps its floor; and what is not committed against HEAD counts too (a WIP-committed file the working tree takes back is in the commit that lands); the base's policy can ask more than scripts/commit.sh will at land time, which reads the working and HEAD's -- a change that narrows a key states the override (--because)
    And   on the mainline (or with no mainline) the floor reads only what is not committed against HEAD, as before: other sessions' commits on a shared trunk are not this change's
  @S-evidence-031
  Scenario: a property layer reports what it generated, and generating nothing fails
    Given a gauntlet layer whose command carries "# property"
    When  ant evidence runs it and it passes
    Then  every "property: <name> examples=<n> [max_len=<m>] seed=<s>" line of its log is listed in the report under "## Property runs" as "- <layer>: <name> examples=<n> ... seed=<s>", cleaned as any log text is
    And   the layer fails when its log has no such line, when a line says examples=0, or when a line lacks examples= or seed= (it cannot be reproduced)
    And   a layer without "# property" is not held to it
  @S-evidence-032
  Scenario: a change to user-visible paths is walked, or says why not
    Given .ant/config has ui_paths=<glob>... (space separated; ** for any depth, * within one directory) and a file changed since the base, or untracked, matches one
    When  ant evidence <name> runs
    Then  it needs .ant/work/<name>/walk (S-evidence-027) and every VERIFIED line in it to cite the walk that shows it, a directory .ant/work/<name>/ui/<dir>/ written by scripts/ui-walk.sh; without either it fails before any layer runs: "UI unverified: <n> changed UI file(s) (<first>) ..." naming scripts/ui-walk.sh and the NOT VERIFIED line
    And   a NOT VERIFIED or INCONCLUSIVE line is the recorded waiver: the run may pass, and the journey leaves as walk debt the commit carries and ant push-scope names
    And   with no ui_paths= or no matching file nothing is required and nothing is said
  @S-evidence-033
  Scenario: a VERIFIED journey that cites a ui-walk directory is checked against it
    Given a VERIFIED line in .ant/work/<name>/walk that names .ant/work/<name>/ui/<dir>/
    Then  the directory must hold walk.md whose first "- journey:" line is the VERIFIED line's journey and whose last "- result:" line is "pass" and at least one screenshot (.png .jpg .jpeg .webp) or video (.webm .mp4); under ui_paths= no changed UI file may be newer than that walk.md
    And   a missing directory, another journey's walk, a failed walk, a walk with nothing seen, or a walk older than the UI it claims fails the run before any layer runs, naming the journey
  @S-evidence-034
  Scenario: the kit runs a UI walk and records what it saw
    When  scripts/ui-walk.sh --change <name> --journey <journey> --base-url <url> --role <role> -- <command> runs
    Then  it creates .ant/work/<name>/ui/<UTC stamp>-<journey>/, runs the command there from the repository root with UI_WALK_BASE_URL, UI_WALK_DIR, UI_WALK_ROLE and UI_WALK_JOURNEY set and stdin closed, and writes walk.md from the "route: <path>" and "step: <text>" lines it printed (control characters removed), the role, the base URL, the times and "- result: pass" or "- result: fail (<why>)"
    And   a pass (exit 0, a screenshot or video saved into UI_WALK_DIR, a route and a step printed) writes "VERIFIED <journey> -- <n> step(s) on <routes> as <role>: <dir>/ (...)" into .ant/work/<name>/walk, replacing that journey's earlier line
    And   a walk that ran and did not pass writes "FAILED <journey> -- <why>: <dir>/ (run.log)" and "- result: fail (<why>)" and exits 1; a walk that could not run writes "INCONCLUSIVE <journey> -- needs: a walk that runs (<why>; <dir>/run.log)" and "- result: not run (<why>)" and exits 2 (S-evidence-035)
    And   --out <dir> in place of --change keeps the walk under <dir> and writes no walk file (a nightly replay); bad usage or an unknown change exits 2 and creates nothing; the last line is the verdict
  @S-evidence-035
  Scenario: a walk that ran and failed fails the change; a walk that could not run is debt
    Given scripts/ui-walk.sh ran a walk command
    Then  the walk could not run when the command exited 77 (the walk's own "cannot start": no browser, the app not up, no account), 126 or 127 (not executable, not found), or exited non-zero before printing its first "step:" line; otherwise it ran -- told from the exit status and the walk's own step lines, never from the wording of its output
    And   a walk that ran and did not pass (a non-zero exit after a step began; exit 0 without a screenshot or video, a route or a step) is FAILED: the journey is broken, and ant evidence fails before any layer runs with "UI walk failed: <journey> ..." when the walk file has a FAILED line, or when the newest walk of a journey under .ant/work/<name>/ui/ says "- result: fail", whatever the walk file says of it
    And   a walk that could not run is INCONCLUSIVE walk debt: the run may pass, as S-evidence-027 says of the non-VERIFIED words
  @S-evidence-036
  Scenario: a tier 3-4 review states its assumed load, and every finding has four parts
    Given a tier 3-4 review.md
    Then  its header (the lines before the first "## ") says "- load: <the load the reviewers assumed, and where it came from>" before any scale is judged; a missing line, an empty one or one that says only none, n/a, tbd, unknown, "?" or "-" fails the run before anything runs, naming the line to add
    And   each Act on and each Consider item carries the four parts, by their labels: "does: <what the code does>", "goes wrong: <a concrete case>", "fix: <the smallest fix>", "if skipped: <what happens>"; an item missing one fails before anything runs, naming the missing part(s) and the item; labels are read case-insensitively at the start of the item or after " -- " or "; "
    And   prose under Consider that is not a list item fails, as under Act on; an item that ant review decide stop wrote ("known limit (budget stop): ...") is a known limit, not a finding, and needs no parts
    And   a review.md written before this rule (no load line, findings without the four parts) fails the same way: it is read, and the message names what to add; it is not accepted with a warning, because a check that only warns is never red
  @S-evidence-037
  Scenario: a task reply ends with what was not done, not checked, or at risk
    Then  SKILL.md's Definition of Done says each task reply ends with "not done / not checked / risk: <each>", or "none", and the rule table has the row, enforced by judgment (a Stop hook would read every reply; not added until measured)
  @S-evidence-038
  Scenario: a change with an outcome walks it
    Given .ant/work/<name>/outcome holds an Outcome line
    Then  .ant/work/<name>/walk holds one line "Outcome: VERIFIED|NOT VERIFIED|INCONCLUSIVE <how> [outcome <hash>]", <hash> at least 7 leading lowercase hex digits of the outcome file's git hash (ant change outcome prints it), <how> saying how the outcome was walked through its real entry point (a page, a CLI, an API, a job) or why it was not; a change with no user-visible surface walks its outcome the same way
    And   no such line, a second one, or a <how> that says only none, n/a, tbd or unknown, or is the unfilled <how> slot, fails the run before any layer runs, naming the line to add; the report has an "outcome" row with the verdict and the how, and NOT VERIFIED and INCONCLUSIVE are debt, as for a journey (S-evidence-027)
    And   the Outcome line is not a journey: a walk file that holds only it names no UI journey (S-evidence-032)
    And   a line with no [outcome <hash>], or one whose hash is not the current outcome's, fails before any layer runs: a walk of an earlier outcome is stale, whether or not an EVIDENCE.md from an earlier run is there
  @S-evidence-039
  Scenario: a run that executes layers holds the host's one heavy slot
    Given heavy_slot is on (the default) and a layer of this run is to execute
    When  ant evidence reaches its first layer that runs
    Then  it first takes the slot: a mkdir lock in ${ANT_HEAVY_DIR:-${XDG_RUNTIME_DIR:-/tmp}/ant-heavy-<uid>} (a directory of this user's that no group or other user can write in, itself not a link, a trailing "/" ignored; a link in a parent path is not checked, the owner and mode checks apply to what the path resolves to), with an owner file naming the pid, its process start time, the time taken, the repository and the change
    And   it gives the slot back on every way out: a pass, a failure, an exit, and INT, TERM, HUP and QUIT, while waiting or while a layer runs
    And   a run that executes no layer (refused before the layers, every layer skipped or not required) never takes it
    And   the slot is not taken again by a run started from inside a layer of the run that holds it (the holder names itself to its layers in ANT_HEAVY_HELD, "<lock> <pid> <start>", and a run with no ANT_HEAVY_DIR looks for the slot in that lock's directory, since a layer has no XDG_RUNTIME_DIR), so a gauntlet that runs ant evidence does not wait on itself
  @S-evidence-040
  Scenario: a busy slot is waited for in silence, or refused with --no-wait
    Given another live run holds the slot
    Then  ant evidence prints one line, "ant evidence: waiting for the heavy slot held by <change> in <repo> since <time> (pid <n>)", and nothing while it polls; it takes the slot when that run gives it back and no better waiter is queued (S-evidence-044)
    And   with --no-wait it runs no layer and its last line is "ant evidence: BUSY (the heavy slot is held by <change> in <repo> since <time> (pid <n>); --no-wait)", exit 75
    And   a free slot with a better waiter queued is busy too: the wait line is "ant evidence: waiting for the heavy slot: next is <change> in <repo> (rank <r>, pid <n>)", and with --no-wait the last line is "ant evidence: BUSY (the heavy slot is next for <change> in <repo> (rank <r>, pid <n>); --no-wait)", exit 75
  @S-evidence-041
  Scenario: a dead holder's slot is taken over, saying so
    Given the owner file names a pid that is gone, or a live pid whose process start time is not the one recorded (a reused pid), or the lock has had no owner file for over a minute
    Then  the run takes the slot over in one line naming the holder and why it is stale, and goes on (the owner file's pid and start are read as numbers or not at all); the liveness check is kill -0 plus /proc/<pid>/stat's start time where /proc exists, kill -0 alone elsewhere, never a process listing
    And   takers of one stale lock take it over one at a time (a takeover lock, re-reading the owner under it), so two of them never both hold the slot
  @S-evidence-042
  Scenario: time spent waiting for the slot is no layer's time
    Then  no layer's time in runs.tsv or the layer table includes the wait, and EVIDENCE.md says "- heavy slot: waited <n>s" with whom it waited for, or that it was taken at once, taken over, off, not needed or held by the run this one is a layer of; the slot directory it used is named on that line ("-- slot <dir>"): the slot keeps runs from overlapping by accident, it is not a gate, and a directory of one's own is a queue of one
    And   a run that took the slot (at once, after waiting, or by takeover) names its rank on that line before the directory: "; rank <r> (<source>)", <r> a number or "last", <source> one of --rank, plan <name>, .ant/work/<name>/plan, or "none declared"
  @S-evidence-043
  Scenario: heavy_slot=off is read from the commit only
    Given heavy_slot=off in HEAD's .ant/config
    Then  the run takes no slot and the report says "- heavy slot: off (heavy_slot=off at HEAD)"
    And   heavy_slot=off in the working .ant/config alone does not turn it off: the run says the committed value counts and takes the slot, as mainline= and the tier floor read the committed policy
  @S-evidence-044
  Scenario: the heavy slot goes by plan rank, then by arrival
    Given runs wait for the heavy slot
    When  a run reaches the slot (S-evidence-039)
    Then  it first writes a ticket in <slot dir>/queue (a directory of this user's, not a link, that no group or other user can write in, else the run fails before any layer; the ticket written whole, by a rename) naming its rank, its arrival time, pid, process start time, repository and change, refreshes it on every poll, and removes it when it takes the slot or leaves
    And   it tries the lock only while no live ticket is better than its own: a lower rank, or an equal rank and an earlier arrival (equal arrival second: the lower pid), so when the holder gives the slot back a later arrival with a better rank goes before an earlier one, and equal ranks go by arrival
    And   its rank is, first found: ant evidence --rank <n|plan>, else the first line of .ant/work/<name>/plan (a number, or a plan name; it is not read when it is a link, when .ant, .ant/work or the change's directory is a link, or when git tracks any file under .ant/work, in any letter case: that is repository content); a plan name is looked up in this repository's ant backlog show --plans, only in a repository you trusted (ant status --help), by a python that imports nothing from the repository; a rank is a whole number 1-9999; none declared, a plan not found there, not looked up, or a value that is neither is the default rank, last (after every number), and each of the last three, and a plan file not read, says so in one line
    And   rank and arrival order the runs only: the lock still admits one holder, and two runs that write their tickets in the same instant may go in either order
  @S-evidence-045
  Scenario: a dead waiter's ticket holds no one up
    Given a ticket whose pid is gone, whose live pid has another process start time (a reused pid), that is not refreshed for over a minute, or that does not parse (a pid or rank that is not a number, a link, not named after its pid)
    Then  it is skipped when the best ticket is chosen, and a well-named dead or unrefreshed one is removed; a live waiter whose own ticket was removed writes it again with its first arrival time
    And   the liveness check is the lock's (S-evidence-041), and the minute without a refresh bounds a waiter that looks alive (kill -0 alone where there is no /proc, a stopped process) to a minute's hold-up
  @S-evidence-046
  Scenario: a batch member's run checks everything but the layers
    Given a change stacked under others, every file of it committed
    When  ant evidence <member> --tier N --batch-member
    Then  its records, scenario map, approval, tier floor and outcome walk are checked as in any run; no layer runs and the heavy slot is not taken; each layer that would run reads "batch: runs in the batch top's run" in its row
    And   the report names the member's source tree, which must be its HEAD's tree (uncommitted work fails: "a batch member's tree is a commit's tree"), and "- batch member digest <sha>": a hash of its change records (base, approval, outcome, walk, review.md, failure-model.md, notes.md)
    And   it ends "verdict: BATCH-READY (<n> layer(s) wait for the batch top)", which is not PASS: scripts/commit.sh refuses it as it refuses any report without a PASS
  @S-evidence-047
  Scenario: the batch top runs the layers once for the members under it
    Given the top change of a stack, every file of it committed
    When  ant evidence <top> --tier N --batch <member dir>[,<member dir>...] names 1 to 3 member change directories (.ant/work/<name>, in any worktree of this repository), bottom of the stack first
    Then  before any layer runs, each member is checked: its directory is not a link and belongs to a worktree of this repository, its name is not the top's nor another member's, its EVIDENCE.md is BATCH-READY at a tier no higher than N with this run's gauntlet hash, its records still hash to its digest, and its source tree is the tree of a commit in HEAD's history, the members in the given order and each below HEAD; the first failure names the member, fails the run and runs nothing
    And   evidence=commit and a batch together are refused (the committed copy of a member's report would be another worktree's file)
    And   the layers run once, on the top's tree, which must be HEAD's tree; the top's report names each member and its tree in "- batch member: <name> tree <sha>" lines and "- batch: top of <n> (<names, bottom first>)"
  @S-evidence-048
  Scenario: a passing batch gives each member a PASS bound to its own tree and the top's
    When  the batch top's run passes
    Then  each member's records and EVIDENCE.md are checked again, unchanged since the start of the run (else the run fails, naming the member, and no member is rewritten)
    And   each member's EVIDENCE.md keeps its own source tree, scenarios, records and non-layer rows; its layer rows and its Layers not run section become the top's; it gains "- batch: member <k> of <n> (<names, bottom first>) -- layers ran on tree <top tree> in the run of <top> at <time>" and ends "verdict: PASS (batch <top>: <ran> run, <skipped> not run)"; each is written whole, by a rename
    And   the tree a member names is its own, not the top's: what the layers ran on is the top's tree, and a member landed without the members above it is a tree no layer ran on -- the land of a batch carries the whole stack (scripts/commit.sh says so in its trailer, S-commit-017)
  @S-evidence-049
  Scenario: a red batch passes no member
    When  the batch top's run fails, for any reason
    Then  no member's EVIDENCE.md changes: each stays BATCH-READY, which commits nothing
    And   finding the culprit is the caller's: drop the member stacked last (the lowest plan rank goes on top) and run the top again, or run members on their own; nothing is bisected automatically, since each probe is a full run
```

## Revisions
- 2026-10-18 · created from the approved bdd-workflow SPEC (folding gauntlet-hardening and spec-lifecycle) · decision: none -- recorded before ant-mode-skill
- 2026-10-18 · +S-evidence-005 · decision: none -- recorded before ant-mode-skill
- 2026-10-21 · +S-evidence-006 +S-evidence-007 · decision: none -- recorded before ant-mode-skill
- 2026-10-21 · ~S-evidence-006 ~S-evidence-007 · decision: none -- recorded before ant-mode-skill
- 2026-10-23 · ~S-evidence-006 +S-evidence-008 +S-evidence-009 · decision: none -- the author no longer counts as its own reviewer; tier 4 for trust boundaries, per the reviewer-by-tier design the user approved
- 2026-10-23 · ~S-evidence-008 · tier 3 review (fable, sonnet) · decision: none -- vendor families match by prefix (sonnet-4.5 is Claude)
- 2026-10-23 · +S-evidence-010 · decision: none -- each reviewer's usage per tier task, reported with the evidence
- 2026-10-24 · ~S-evidence-008 · decision: none -- gemini and gemini-3.1-pro were two vendors; Gemini joins review setup as Google
- 2026-10-26 · +S-evidence-011 +S-evidence-012 · decision: none -- the tier was the author's word alone: a change to an authorisation file could run at tier 2, and a tier 3 run substituted make ci with a narrower check and passed (agent-principal-active, 2026-10-24); the operator asked that a wrong tier be corrected (2026-10-26)
- 2026-10-26 · ~S-evidence-011 ~S-evidence-012 · decision: none -- tier 4 review (astra, fable): the floor read only the working .ant/config, so a change could empty it; base..worktree counted other sessions' commits on a shared trunk; a rename hid the protected path; a bad ERE matched nothing; unskippable missed tabs, commas, misspellings and the review skip
- 2026-10-26 · ~S-evidence-011 · decision: none -- the operator chose two levels (callers of a guard at tier 3, deciding files at tier 4); about 108 files call a guard, and a typed list of them misses the next one (L-067), so the floor can also be set by content
- 2026-10-26 · ~S-evidence-011 ~S-evidence-012 · decision: none -- tier 4 review round 2 (astra, fable): removing a guard call removed the floor; content keys matched lessons, the backlog and test strings; quoted non-ASCII paths and SIGPIPE on HEAD copies escaped the check; an unskippable name was read as a pattern
- 2026-10-26 · ~S-evidence-011 · decision: none -- tier 4 review round 3 (astra, fable): a working content_scope narrowed HEAD's unset (all-files) scope in the union; each config is now evaluated whole; a scope that does not compile failed open
- 2026-10-26 · ~S-evidence-012 · decision: none -- tier 4 review round 4 (fable): unskippable was read from the working config only
- 2026-10-26 · ~S-evidence-012 · decision: none -- tier 4 review round 5 (fable): HEAD's names were checked against the working gauntlet, so renaming an unskippable layer could never produce EVIDENCE
- 2026-10-26 · +S-evidence-013 +S-evidence-014 · decision: none -- operator (2026-10-26): reviewers besides the author by default, the author in a fresh context when none is available; security-audit (Cloudflare) and /security-review used by tier (3: one, 4: both)
- 2026-10-26 · ~S-evidence-013 ~S-evidence-014 · decision: none -- tier 4 review (astra, fable): a quoted self line or security example in the findings counted; a self line could name another model; classes: none passed; review.md text reached the table through printf %b; both lenses could be unavailable although security-review is a checklist any reviewer applies
- 2026-10-26 · ~S-evidence-013 ~S-evidence-014 · decision: none -- tier 4 review round 2 (astra, fable): failure text reached a row; several none-words passed as classes; any "(self" substring made a self line; a skipped review left no security accounting
- 2026-10-27 · +S-evidence-015 · decision: none -- retroactive security review round 3 (fable, opus): layers and gates ran in the caller's environment; MAKEFLAGS / GNUMAKEFLAGS / a `?=` make variable / BASH_ENV changed what they checked; an allow-list replaces naming variables one round at a time
- 2026-10-27 · ~S-evidence-014 +S-evidence-016 · decision: none -- operator (2026-10-27): the security lens is one author-model pass, tier 3 security-audit first; round caps (B1 ran five tier-4 rounds, the last two mostly low and nit)
- 2026-10-27 · ~S-evidence-013 · decision: none -- operator (2026-10-27): tier 4 with no model besides the author passes like tier 3, warned, instead of failing
- 2026-10-27 · ~S-evidence-008 ~S-evidence-009 ~S-evidence-013 ~S-evidence-014 ~S-evidence-016 +S-evidence-017 · decision: none -- operator (2026-10-27), after comparing pstack's interrogate (four reviewers, no round cap, a review gate that stays closed) and old-coder (no second model, a two-round cap, a fix after the last round declared unverified): tier 3 one reviewer besides the author (any model), tier 4 one from another vendor, each with one author-run security lens; one round by default (tier 3 up to 2, tier 4 up to 3 recommended); old-coder's unverified-fix rule; review_off removed
- 2026-10-27 · ~S-evidence-008 ~S-evidence-009 ~S-evidence-013 · decision: none -- operator (2026-10-27): at tier 4 a reviewer from another vendor is a recommendation, not a requirement; the default is as tier 3 (author opus: sonnet will do)
- 2026-10-27 · ~S-evidence-016 · decision: none -- operator (2026-10-27): a recommended maximum of rounds became a minimum (tier 3 two, tier 4 three), because with one round every fix is unverified; it binds only while a round led to a fix, under it is a warning, and the cap is gone (the token budget is the ceiling)
- 2026-10-27 · ~S-evidence-016 · decision: none -- tier 4 review round 1 (fable): the retired "-- over the cap:" suffix was accepted silently; convergence is what the unverified-fixes line says, which the plan and reference worded as severity
- 2026-11-19 · +S-evidence-022 · decision: none -- operator (2026-11-19): a review.md missing two lines was found only after a green make ci (631 s), then the whole run went again; the review is checked first, the verdict unchanged. Reusing layer results across runs (option B) deliberately not done
- 2026-11-19 · +S-evidence-023 · decision: none -- an operator: three evidence runs in one day failed their specs layer on a stale index (a generated file), each restarting a 15-minute make ci; the index is now written before the source state is read instead of checked after
- 2026-11-24 · +S-evidence-024 · decision: none -- an operator (backlog P1, 2026-11-19): a flaky test in the ci layer cost an extra make ci (about 12 minutes) each time evidence was rerun on the same source state, and nothing recorded how many reruns, which test was red or how long each took; 2026-11-24 two flakes cost two extra runs. Recorded per change in runs.tsv and reported with the trailer; reusing layer results across runs (S-evidence-022 option B) still deliberately not done
- 2026-11-24 · ~S-evidence-024 · decision: none -- tier 4 review round 1 (sonnet; opus security lens): red log lines went into the commit trailer, which no secret scan reads (a DSN password and an AWS key in a pytest summary would have been committed) -- they now stay in the local report; control characters, OSC sequences and bidi overrides reached the report and the terminal; runs.tsv was read back raw and unbounded; a Ctrl-C mid-layer left the run looking like a fast pass; 120 was cut in bytes under LC_ALL=C
- 2026-11-24 · ~S-evidence-024 · decision: none -- tier 4 review round 2 (sonnet; opus security lens): round 1 made TERM wait for the running layer (kill and timeout no longer stopped a make ci); the evidence=commit copy committed the red lines; C1, LRM/RLM, ALM, zero-width and line-separator characters passed cell; layer names are mapped to "_", not dropped
- 2026-11-24 · ~S-evidence-024 · decision: none -- tier 4 review round 3 (sonnet; opus security lens): HUP and QUIT ended the run and left the layer, now in its own process group, running; a signal in the fork window could stop a stale group
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-11-28 · ~S-evidence-006 +S-evidence-025 +S-evidence-026 +S-evidence-027 +S-evidence-028 · decision: none -- operator (2026-11-27, QA uplift from pstack): a review blocks only on a user-hit bug, a failed gate or a wrong shipped doc, shown by a run or a file:line trace (pstack's interrogate keeps only findings a run proves), else Consider; a Dropped list; a dismissal needs a disproof and trust-boundary findings are never dismissed by the author; the tier 3-4 failure model names its one safety fact with a certainty ladder and the proving command (pstack's blast-radius); walk outcomes VERIFIED / NOT VERIFIED / INCONCLUSIVE with "UI unverified" turned into listed debt; reports record which ant ran (the move-out review found they did not)
- 2026-11-30 · +S-evidence-029 +S-evidence-030 ~S-evidence-015 · decision: none -- the recorded base was not moved by a rebase, so a land picked up the scenarios and decisions of changes that landed meanwhile, and the tier floor read only uncommitted files, so a WIP commit in a worktree hid a tier 3 file that commit.sh saw at land time (a generic kit gap seen in a consuming repo, 2026-11-29/30); merge-base with the mainline chosen over a step that rewrites the base file on rebase, because nothing guarantees that step runs. A test shim reading its target from the environment silently ran against its default: ANT_GATE_ENV_PASS added as a named, reported pass-through for one run, not a change to the allow-list
- 2026-12-01 · ~S-evidence-029 ~S-evidence-030 ~S-evidence-015 · decision: none -- review A round 1 (opus security lens, sonnet): the mainline was any rev, so a tag named main, mainline=origin/main on main or mainline=HEAD/@{u} moved the base of work on the trunk to HEAD and the change's own scenarios dropped out (UNMAPPED passed), as did a detached HEAD on the mainline; mainline= was read from the working config only. On a branch the floor ignored the base's policy and what the working tree took back; the env pass-through let LD_PRELOAD, GIT_DIR and the shell's option variables through and dropped a second line of names silently
- 2026-12-01 · ~S-evidence-029 ~S-evidence-030 · decision: none -- review A round 2 (sonnet, opus security lens): mainline=origin/HEAD, or with no mainline= a branch main kept as a symbolic ref to master, was compared by spelling, so the trunk read as a branch and the change's own commits dropped out again; and any branch the mainline merged (git-flow's develop after a release, a feature whose first part was merged) moved its base past its own commits -- the base now moves only past what the branch took from the mainline (first-parent lines), chosen over the reviewer's first-parent-only check, which a merge of main back into develop defeats; the evidence floor can ask more than commit.sh at land time
- 2026-12-01 · ~S-evidence-029 · decision: none -- review A round 3 (opus security lens): the round-2 check read only HEAD's first-parent line, so a change's commit that came in through a second parent (a topic branch, a pull merge) and that main also took dropped out once the branch merged main; and git-flow's back-merge done with a plain git merge fast-forwarded develop to the release, past the change's commits. The walk now follows every parent, and the recorded base must be on the mainline's first-parent line -- chosen fail-closed over moving a stacked branch's base, which the same check now holds; each hold says which check held it
- 2026-12-01 · +S-evidence-031 · decision: none -- a property test that ran zero examples is green and checked nothing; the seed makes a failure reproducible, and the max sequence length says how deep a stateful test went (salvaged from an earlier in-repo branch)
- 2026-12-01 · +S-evidence-032 +S-evidence-033 +S-evidence-034 · decision: none -- "done" for a UI change meant the gate was green, never that anyone used the page; the walk outcomes of S-evidence-027 had no runner and nothing asked for them. Under ui_paths= a change is walked by a script that keeps screenshots or a video, or the walk file says why not (NOT VERIFIED / INCONCLUSIVE: the recorded waiver, carried as walk debt); a failed walk verifies nothing and is recorded INCONCLUSIVE (salvaged from an earlier in-repo branch)
- 2026-12-01 · ~S-evidence-027 ~S-evidence-034 +S-evidence-035 · decision: none -- operator (2026-12-01, "two cases"): a UI walk that ran and failed a step was recorded INCONCLUSIVE and the change passed with debt, so a broken journey could ship; a walk that ran and failed now fails ant evidence, and only a walk that could not run (no browser, the app not up, a runner error before the first step) stays debt -- the runner tells the two apart from the exit status and the step lines, not from log text
- 2026-12-01 · ~S-evidence-033 · review C+D round 1 (sonnet, opus security lens) · decision: none -- OCD1-M5 (a VERIFIED journey could cite another journey's passing walk)
- 2026-12-06 · +S-evidence-036 +S-evidence-037 · decision: none -- backlog P0 parts 3 and 4 (from ponytail-review, MIT): a finding without its concrete case, its smallest fix and its cost if skipped could not be weighed by the user, and the reviewer judged scale with no stated load; review files from before the rule fail with a message naming what to add rather than pass with a warning, because a warning-only check is never red (the losing alternative). Every reply ends with what was skipped; judgment, a Stop-hook lint deliberately not added
- 2026-12-07 · +S-evidence-038 · decision: none -- operator (2026-12-07, Optimal): the target user's outcome, stated before approval (S-change-005), is walked at evidence, so Done (the target user can use it end to end) is checked against the outcome named at the start rather than judged at the end; under-reach (the literal task done, the page gave up before the user saw the result) is what the walk catches
- 2026-12-07 · ~S-evidence-038 · decision: none -- review round 2 (MEDIUM): a walk of outcome A passed after the outcome became B and was approved again; the Outcome line now names the hash of the outcome it walked, so the walk itself goes stale. The losers: comparing with the previous EVIDENCE.md row (deleting the file bypassed it) and comparing mtimes (any edit to the walk refreshed it)
- 2026-12-07 · ~S-change-005 ~S-evidence-038 · decision: none -- review round 3 (MEDIUM, opus security lens): the template slot "<how>", pasted with the hash ant change outcome prints, passed evidence and reached the Outcome-walk trailer; a value that is wholly one <...> now reads as none for both commands
- 2026-12-07 · ~S-evidence-026 · decision: none -- operator (2026-12-07, Optimal): the failure modes to consider gain duplicate delivery (a message or a retried write applied twice) and a burst on recovery (a consumer restarted under a large backlog overloads its downstream); the no-mode hint names them so a tier 3 change with a queue or a writing step has to answer both
- 2026-12-20 · ~S-evidence-014 · decision: none -- a consuming repo ran its own fresh-context security lens (an opus pass with its own classes) and had to record it under security-review or security-audit, so the Evidence-security trailer named a tool that never ran; security_lens_names= lets the repo name its lens, which then stands in for both tools. The loser: accepting any tool name, which would let a typo or an invented name pass as a lens the repo never declared
- 2026-12-20 · ~S-evidence-014 · decision: none -- review r1 (opus M1, sonnet L2): security_lens_names= loosens the gate, so, as the tier floor keys, a name counts only when the working .ant/config and HEAD's (on a branch, the base's too) list it; (opus L1, sonnet L1) the name is matched in the C locale and look-alikes of the built-in tools, none-words and names starting "unavailable" are refused. The loser: reading HEAD's config alone, which would keep a lens the working tree has just removed
- 2026-12-20 · ~S-evidence-014 · decision: none -- review r2 (opus security lens M1, sonnet M1): "a change cannot add the lens it is judged under" held only on a branch with a recorded base; on the trunk, a detached HEAD or with no base a WIP commit of the key let a change judge itself, so the text now says where it holds and points at the commit and push flag (S-commit-015, operator 2026-12-20). (sonnet L2) the look-alike rule is a prefix match and is now stated as one; kept rather than narrowed to exact names, because a narrowed rule would accept security-audit-v2 or security-review-lite, which read as the built-in tools in a trailer, and a repo can pick any other name
- 2026-12-25 · +S-evidence-039 +S-evidence-040 +S-evidence-041 +S-evidence-042 +S-evidence-043 · decision: none -- operator (2026-12-24/25, ant-mode 改進 item 1): two ant evidence runs of about 15 minutes each started at once on one host from two worktrees, both crawled and one was killed by hand; a hand-written queue script enforced "one heavy run per host" from pid and rc files. ant evidence now takes a host-wide slot (the mkdir lock of ant nightly, plus a takeover lock and a start-time check against pid reuse) before its first layer. The losers: flock(1), which macOS lacks; a queue with an order, which no one asked for (the first to retry after a release wins); waiting before the review checks, which would make a run that fails in seconds wait for 15 minutes first
- 2026-12-25 · ~S-evidence-015 ~S-evidence-039 ~S-evidence-041 ~S-evidence-042 · decision: none -- review r1 (sonnet M1, L2, L4; opus security lens L1-L4): the suites that run ant evidence waited on the real host slot when run alone (each now has a slot directory of its own); a slot directory others can write in, or one named with a trailing "/" past the link test, is refused; the owner file's pid and start are numbers or nothing; a no-owner lock is judged by its age again under the takeover lock; ANT_HEAVY_DIR reaches the layers and a non-default one is named in the report, since it is a load lock against accidents, not a gate (a private directory skips the queue); the test seam touches only the slot directory
- 2026-12-25 · ~S-evidence-039 ~S-evidence-042 · decision: none -- review r2 (opus security lens L1-L3, sonnet L1): with the default directory a run started from a layer (no XDG_RUNTIME_DIR there) took a second slot under /tmp, so it now looks in the directory ANT_HEAVY_HELD names; the report names the slot directory always, since XDG_RUNTIME_DIR chooses it as well as ANT_HEAVY_DIR; the link check is on the directory itself (a link in a parent is not checked; resolving the path was the loser, because /tmp is a link on macOS); the directory is made with mode 700 at once
- 2026-12-26 · ~S-evidence-040 ~S-evidence-042 +S-evidence-044 +S-evidence-045 · decision: none -- operator (2026-12-26): the run of the rank-1 plan had waited 70 minutes for the heavy slot while later arrivals took it first, since the first to retry after a release won; the operator reverses the 12-25 loser "a queue with an order, which no one asked for" and asks for plan rank first, then arrival. Waiters write tickets beside the lock and only the best live one tries it. The losers: a queue file edited under its own lock (a second lock, and a holder killed mid-edit loses the queue), and faster polling for better ranks (no order, only odds)
- 2026-12-26 · ~S-evidence-044 · decision: none -- review r1 (opus security lens M1, L2, L3; sonnet L4): the plan lookup's python3 -c imported a json.py from the repository root (now python3 -I, stdin closed); a queue directory others can write in let another user reorder the queue (refused, as the slot directory is); an untrusted repository's backlog set its own rank (plan names are looked up only in a trusted one); a plan not found or not looked up went last in silence (one line now). The loser for trust: reading the rank from the untrusted backlog with a warning, which still lets repository content jump the queue
- 2026-12-26 · ~S-evidence-044 · decision: none -- review r2 (opus security lens L1): a numeric .ant/work/<name>/plan committed in a cloned repository still set its rank, which the r1 line said no repository content could; a plan file git tracks is now not read. The loser: honouring the plan file only in a trusted repository, which would ignore the local declaration in the repositories that are not trusted (ant-mode-skill itself), where --rank would then be the only way
- 2026-12-26 · ~S-evidence-044 · decision: none -- review r3 (opus security lens L1, N2): the one-path git check was bypassed by a tracked .ant/work link, a submodule or another letter case on macOS, since a git error read as untracked; the plan file is now read only when no part of its path is a link and git tracks nothing under .ant/work (case-insensitive), failing closed, and a linked plan file says so. No repository the operator runs tracks anything under .ant/work
- 2026-12-26 · +S-evidence-046 +S-evidence-047 +S-evidence-048 +S-evidence-049 · decision: none -- operator (2026-12-26, plan antmode rank 1): batches of up to 4 changes land after one evidence run, only once ant supports batch evidence. Members run every check but the layers (BATCH-READY, a digest of their records, their own commit tree); the top runs the layers once on the stacked tree and, on a pass, rewrites each member's report to PASS naming both trees. The losers: one squashed commit for the whole batch (one tree, no unevidenced intermediate commit, but a member can no longer be reverted or traced alone, and every per-change trailer would need a member label), and running the per-member checks from the top on git objects alone (ant evidence reads the working tree throughout; a rewrite of every check for ranges). Intermediate member commits carry a tree no layer ran on; the land must carry the whole stack (docubank wt.sh, next step)
