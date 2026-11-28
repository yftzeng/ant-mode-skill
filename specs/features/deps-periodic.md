# Feature: deps-periodic

A dependency set that does not change still gains advisories. A repo that only audits when a manifest changes, or only at deploy, can go weeks between deploys with a known CVE in production. So a periodic audit runs, sends its result where a person reads it, and leaves proof that it ran and was delivered; `ant doctor` reads the proof. Who relies on it: the operator, who learns of a new advisory without deploying.

The proof is a JSON file at `<logs_dir>/deps-periodic.json`, written by the repo's periodic job:
`{"ran_at": ISO-8601, "rc": int, "blocking": int, "reported": int, "delivered_at": ISO-8601|null, "channel": str, "message_id": str|null}`

```gherkin
Feature: deps-periodic
  @S-deps-periodic-001
  Scenario: a fresh, delivered audit is green
    Given checks.tsv declares deps-audit on periodic:<days> and the proof file has ran_at within <days> and a delivered_at and message_id
    Then  ant doctor prints "✓ deps audit <age> ago, <blocking> blocking, delivered via <channel>"

  @S-deps-periodic-002
  Scenario: a stale or undelivered audit is a warning, not a problem
    Given the proof is older than <days> x 2, or delivered_at or message_id is null, or the file is missing
    Then  ant doctor prints a warning naming which; doctor's verdict stays green
    And   a blocking count above zero is also a warning, with the count: the finding is the operator's to schedule, not the doctor's to fail

  @S-deps-periodic-003
  Scenario: a clean run is delivered too
    Given an audit with no findings
    Then  it is still sent (a short "clean" line) and recorded: silence must mean the job did not run, never that it ran clean

  @S-deps-periodic-004
  Scenario: an unreadable proof is not a clean one
    Given the proof file is not valid JSON or lacks a field
    Then  ant doctor warns naming the file and the field
```

## Must NOT
- @N-deps-periodic-001 doctor never reports the periodic audit as healthy from the schedule's existence alone

## Revisions
- 2026-10-23 · created · decision: none -- the operator chose a periodic audit with delivery proof, read by doctor, warning (not red) when stale or undelivered (2026-10-23)
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
