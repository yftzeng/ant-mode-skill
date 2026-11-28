# Feature: check-governance

Every safety check a repo relies on says when it runs and who hears it, and `ant doctor` proves both. A scanner that runs nowhere, or runs and tells nobody, is the same as no scanner -- and both look identical to one that is wired. Who relies on it: whoever reads a green doctor as "the checks are in place".

Checks are declared in `.ant/checks.tsv`, one row each:
`kind <TAB> trigger <TAB> anchor <TAB> pattern <TAB> route`
- kind: secret-scan | sast | deps-audit | image-scan | dockerfile-lint | <other>
- trigger: commit | push | deploy | periodic:<days>
- anchor + pattern: the file that runs it and a fixed string that must appear in it (the call site)
- route: gate (a red stops the commit / push / deploy) | notify:<channel> (a finding is sent somewhere a person reads)

```gherkin
Feature: check-governance
  @S-check-governance-001
  Scenario: every declared check is wired where it says
    Given a row in .ant/checks.tsv
    When  ant doctor runs
    Then  it confirms the anchor file exists and contains the pattern, and prints "✓ <kind> on <trigger> -> <route> (<anchor>)"
    And   a missing anchor or a pattern not found is a problem naming the row

  @S-check-governance-002
  Scenario: the kinds every repo must declare are present
    Given a repo with tracked code
    Then  ant doctor requires a secret-scan on commit, a sast and a deps-audit on push or deploy, and a deps-audit on periodic:<days>
    And   a repo that tracks a Dockerfile also requires an image-scan on deploy and a dockerfile-lint on commit or push
    And   each missing kind is a problem naming the kind and the trigger it needs

  @S-check-governance-003
  Scenario: a check reaches a gate or a person
    Given a row whose route is neither gate nor notify:<channel>
    Then  ant doctor names it as a problem: a finding nobody acts on is not a check

  @S-check-governance-004
  Scenario: every accepted finding has a reason and an expiry
    Given allow_list_cmd= in .ant/config prints one accepted finding per line as "<id> <TAB> <scope> <TAB> <reason> <TAB> <until YYYY-MM-DD>"
    Then  ant doctor lists the count, names every line missing a reason or a date as a problem, names every expired line as a problem, and names every line expiring within 14 days as a warning
    And   with no allow_list_cmd it prints a notice ("-"): a repo with no accepted findings has nothing to list

  @S-check-governance-005
  Scenario: a check file that cannot be read is not an empty one
    Given .ant/checks.tsv exists but is empty, or has a row with the wrong number of columns or an unknown trigger
    Then  ant doctor names the problem; zero rows never reads as "nothing required"
    And   with no .ant/checks.tsv at all it prints a notice ("- no .ant/checks.tsv: no check declares when it runs or who hears it"): a repo opts in by writing the file, as with deployed_sha_cmd
```

## Must NOT
- @N-check-governance-001 doctor never reports a check as wired from its declaration alone; the anchor is read every run
- @N-check-governance-002 an expired accepted finding never reads as accepted

## Revisions
- 2026-10-23 · created · decision: none -- the operator asked that every scanner declare its trigger and route, and that allowlists carry a reason and an expiry (2026-10-23)
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
