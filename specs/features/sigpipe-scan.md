# Feature: sigpipe scan

`scripts/sigpipe-scan.sh` finds, in shell test suites run under `set -o pipefail`, a pipe into a reader that stops early (`head`, or `grep` with `-q`, `-m`, `-l` or `-L`). When the reader exits at its first match, a writer that still has output gets SIGPIPE, the pipeline ends 141, and pipefail turns a passing check red -- or, under `!`, a failing one green. It shows up only under load, as a flake. Who relies on it: whoever reruns a red suite and has to know whether the red was the code or the harness.

```gherkin
Feature: sigpipe scan
  @S-sigpipe-scan-001
  Scenario: a pipe into a reader that stops early is named
    Given a file that sets pipefail, with `printf 'a\nb\n' | grep -q a` on line 3 and `"$ANT" status | head -1` on line 4
    When  scripts/sigpipe-scan.sh <file> runs
    Then  it prints "<file>:3: ..." and "<file>:4: ...", each with the fix (read the whole output: `grep -q PAT <<<"$(cmd)"`, `sed -n 1p`), and the last line is "sigpipe-scan: FAILED (2 pipes ...)", exit 1
    And   a reader on the line after a trailing |, a | inside grep's quoted pattern, a reader in ( ) or { } or named by its path, a reader after "| \" or after blank and comment lines, a single-quoted pattern before an option, a << in a comment (a trailing one too) or in arithmetic ((( )), nested $(( )), $[ ]), and a file named like an awk assignment hide no pipe; a here-document that never ends is an error (exit 2), not a clean file
  @S-sigpipe-scan-002
  Scenario: what cannot be cut short is not named
    Then  a writer of one line (`last f |`, `tail -n 1 f |`, `tail -1 f |`), `||`, `set +o pipefail`, a here-string, a grep without -q/-m/-l/-L, a file without pipefail and a line marked "sigpipe-ok: <why>" pass: "sigpipe-scan: OK (<n> files, 0 pipes)", exit 0
  @S-sigpipe-scan-003
  Scenario: an allowance counts the pipes a file already has, and only goes down
    Given --allow <file> with "<path> <count>" lines
    Then  a file with exactly its count passes, with more fails naming the new ones, with fewer fails asking to lower the count, and a path no longer present in the scan fails as stale
    And   an allowance line that is not "<path> <count>" is refused, exit 2; no file to scan is refused, exit 2
```

## Must NOT
- @N-sigpipe-scan-001 the scan never edits a file it reads

## Revisions
- 2026-12-08 · created · decision: none -- no feature covers the test suites' own shell hygiene; check-governance is about wiring a repo's scanners, not a kit lint
- 2026-12-08 · +S-sigpipe-scan-001 +S-sigpipe-scan-002 +S-sigpipe-scan-003 +N-sigpipe-scan-001 · decision: none -- a consuming repo saw this false red twice (a printf piped into grep -q, a printf piped into head -1), each costing a rerun of its ci layer; a scan, chosen over a rewrite of the 300 existing pipes in this repo's suites in the same change, with a per-file allowance that can only go down
- 2026-12-08 · ~S-sigpipe-scan-001 ~S-sigpipe-scan-002 · decision: none -- review round 1 (sonnet; opus security lens): a << in a comment or in arithmetic hid the rest of a file (and the ratchet would have recorded it as a fix), a reader on the next line, a quoted | in grep's pattern, a group or a path hid a pipe, set +o pipefail read as pipefail, and a name with = was read by awk as an assignment
- 2026-12-08 · ~S-sigpipe-scan-001 · decision: none -- review round 2 (sonnet): a << in (( )), a nested $(( )), $[ ] or a trailing comment read as a here-document that never ends (a false exit 2 nothing could silence), and a \ continuation, a comment or blank line before the reader, or a single-quoted pattern before an option hid a pipe
