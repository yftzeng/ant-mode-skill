# Feature: lessons

The lessons file is loaded into every session, so it has a size cap. A repo that splits it keeps an index of every lesson in the loaded file and the full text of every lesson in an archive file; the full text of the lessons that bite in any task stays in the loaded file too. `ant record` keeps the three in step, so a new lesson, an edit to one, or moving one out never needs a hand-copied row or paragraph. A repo with no `lessons_archive=` in `.ant/config` keeps one file, as before.

```gherkin
Feature: lessons
  @S-lessons-001
  Scenario: a new lesson gets an index row and an archive copy
    Given lessons_archive=docs/lessons/_archive.md and lessons_labels=here archived
    When  ant record new lesson "Gates must be one command"
    Then  docs/LESSONS.md has the section "## L-<n> Gates must be one command", an index row "| **L-<n>** | Gates must be one command | here |" after the last index row, and the archive has the same section
  @S-lessons-002
  Scenario: an edited lesson is copied to the archive by sync
    Given L-7 in docs/LESSONS.md was edited after it was created
    When  ant record sync
    Then  the archive's L-7 section is replaced by the edited text, every other archive section is unchanged, and a lesson in the loaded file with no index row gets one
  @S-lessons-003
  Scenario: moving a lesson out of the loaded file
    When  ant record archive L-7
    Then  the section leaves docs/LESSONS.md, its index row says archived, and the archive holds its latest text
  @S-lessons-004
  Scenario: lint names every drift between index, loaded file and archive
    When  ant record lint
    Then  it fails, naming the id and saying "ant record sync", for: a section whose archive copy differs; a section with no index row; a row saying here with no section; a row saying archived whose section is still loaded or missing from the archive; and an index or archive it parses nothing from
  @S-lessons-005
  Scenario: relative links stay valid in the archive's directory
    Given L-7 links to "decisions/D-1.md" and "../README.md", and the archive is one directory deeper
    When  ant record sync
    Then  the archive copy links to "../decisions/D-1.md" and "../../README.md"; http, # and / links are unchanged
```

## Must NOT
- @N-lessons-001 without lessons_archive= no index row is written, no archive is created, and lint checks only ids and size
- @N-lessons-002 sync never removes an archive section: the archive is a superset

## Revisions
- 2026-10-21 · created · decision: none -- no feature covers the lessons record: reuse.md only covers refusing a new decision
- 2026-10-22 · +S-lessons-001 +S-lessons-002 +S-lessons-003 +S-lessons-004 +S-lessons-005 · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
