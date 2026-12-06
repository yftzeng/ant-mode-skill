# Feature: failures

The failure ledger keeps what could not be done, with enough to try it again: the task, the prompt and context it was tried in, the exact check and the output it gave, and the condition that would make a rerun worth it (a new model, a new input or fixture, a better check). Lessons are how the agent should work and the backlog is what is not done yet; neither keeps an attempt. The ledger is append-only, so the original failure stays readable after a later success. Who relies on it: whoever decides whether a new model or fixture is worth a rerun, and the agent that would otherwise repeat an attempt already known to fail.

```gherkin
Feature: failures
  @S-failures-001
  Scenario: a new entry gets the next id and the five fields
    Given failures= in .ant/config (default docs/failures.md)
    When  ant record new failure "OCR of rotated scans"
    Then  the file gains "## I-<n> OCR of rotated scans (<today>)" with the empty fields "- Task:", "- Prompt and context:", "- Check:", "- Observed:", "- Rerun when:", and the id is one past the highest ever used in the file or its history (four digits when there is none)
  @S-failures-002
  Scenario: lint refuses an entry with a field left empty
    Given an entry whose "- Check:" or any other of the five fields is empty or missing
    When  ant record lint
    Then  it fails naming the id and the field; an id used twice fails; a file over failures_max_kb= (default 64) fails naming its size and cap
  @S-failures-003
  Scenario: a rerun is named and approved, and appends a dated outcome
    When  ant record rerun I-<n> --by "<the approver's words>" --outcome still-failing|evolved|now-possible --note "<what ran and what it showed>" [--check "<new check>"]
    Then  the entry gains, after its last line, "- Rerun <today> (approved: <words>): <outcome> -- <note>", and for evolved "  - New check: <check>" under it, the original check left as it was
    And   it is refused (exit 2) without --by, without a known outcome, without --note, for evolved without --check, and for an id with no entry; no rerun is ever recorded without one of these commands
  @S-failures-004
  Scenario: lint refuses an edit that rewrites or deletes an earlier entry or outcome
    Given HEAD holds the ledger with entries and outcomes
    When  an entry in the working file no longer starts with every line HEAD's copy of it has (a field reworded, an outcome removed or changed), or an entry HEAD has is gone
    Then  ant record lint fails naming the id: "rewrites or deletes what HEAD holds -- the ledger is append-only: ant record rerun appends an outcome"
    And   lines appended after an entry's last line, and new entries, pass; an outcome line not in the form ant record rerun writes (no date, no approval, an unknown outcome, evolved with no new check) fails
```

## Must NOT
- @N-failures-001 no ant command runs an entry's check or reruns it by itself: a rerun is something a person approved, and ant record rerun only records its outcome

## Revisions
- 2026-12-06 · created · decision: none -- lessons is how the agent works and the backlog is what is not done; neither keeps an attempt that could not be done with the check, its output and the condition for a rerun, append-only
- 2026-12-06 · +S-failures-001 +S-failures-002 +S-failures-003 +S-failures-004 +N-failures-001 · decision: none -- the failure ledger as a record kind of ant record, append-only against HEAD, a rerun only by a named, approved command (P0 batch part 6)
