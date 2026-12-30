# Feature: routing

Installing ant-mode must not change how every repository on the machine is worked on: a repository has its own CLAUDE.md, and a method it never chose argues with it. So a repository opts in with the file it already has for ant-mode, `.ant/config`, and everywhere else the plugin waits to be asked. Who relies on it: anyone who installs the plugin next to other people's repositories, and the operator who wants it everywhere and says so once.

```gherkin
Feature: routing
  @S-routing-001
  Scenario: a repository with .ant/config is routed to the skill
    Given a session started anywhere inside a repository whose top has .ant/config
    When  the SessionStart hook runs (startup, resume, clear or compact)
    Then  it prints the routing instruction (hooks/routing.md) and the path of the ant command

  @S-routing-002
  Scenario: anywhere else the plugin waits to be asked
    Given a repository without .ant/config, or a directory in no repository
    When  the SessionStart hook runs
    Then  it prints one line: ant-mode is installed and not in use here, the repository's own instructions rule, /ant-mode uses it for a task, ant init opts the repository in
    And   no routing instruction, no EXTREMELY_IMPORTANT block and no line about missing tools; it exits 0

  @S-routing-003
  Scenario: the user can have it everywhere
    Given routing=always in <claude dir>/ant-mode/config, the user's own file
    When  the SessionStart hook runs in a repository without .ant/config
    Then  it prints what a repository that opted in gets
    And   any other value, or no such file, changes nothing

  @S-routing-004
  Scenario: without git the opt-in is still found
    Given git is missing and .ant/config is in the directory or one above it
    When  the SessionStart hook runs
    Then  it prints the routing instruction

  @S-routing-005
  Scenario: the skill's description says the same
    Given an agent that picks skills by their description
    Then  the ant-mode skill's description limits its own use to a repository with .ant/config, and names the words that ask for it anywhere

  @S-routing-006
  Scenario: after a compaction the agent re-reads the guides it had opened
    Given an agent that opened a reference or a project guide for its task, and its context is compacted
    Then  the skill's Compaction section keeps, with the goal and the plan, which references and guides the task opened, and says to read them again before going on: a summary of a rule is not the rule
```

## Must NOT
- @N-routing-001 a file of the repository other than .ant/config, or its content, never turns the routing on or off

## Revisions
- 2026-12-04 · created · decision: none -- no feature says when a session is sent to the skill: review-setup and capabilities only say what else the same hook prints
- 2026-12-04 · +S-routing-001..005 +N-routing-001 · decision: none -- the operator (2026-12-04): ant-mode should be usable by people who did not write it, and the clash with a repository's CLAUDE.md was the first cost. Until now the hook told every session in every directory to invoke the skill. A routing=off key for a repository lost: it makes everyone else's repository carry a file about a plugin it does not use. Skills only by explicit call (pstack's way) lost: in a repository that chose ant-mode the routing is what makes the loop happen
- 2026-12-30 · +S-routing-006 · decision: none -- docubank adoption inventory R5 (plan antmode): its CLAUDE.md compact instructions keep which guides a task opened and re-read them, the skill's section did not; after a compaction an agent acted on its summary of a guide instead of the guide. A hook that re-prints opened guides lost: the hook cannot know which files a task opened
