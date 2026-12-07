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
  @S-lessons-006
  Scenario: a lesson names the check that enforces it, from the first correction
    Given the enforcement list exists (lessons_unenforced=, default .ant/lessons-unenforced, in the working tree or HEAD) and lesson L-9 is not in it
    When  ant record lint
    Then  it fails naming L-9 unless its text has a line "Enforced by: <path>" (bold label and a leading "- " allowed) naming at least one file that exists in the repository (a "::<name>" or ":<line>" suffix and surrounding backticks ignored; an absolute path or one with ".." never counts), or "Enforced by: judgment: <why it cannot be mechanised>"
    And   a placeholder ("<...>"), a line naming no existing file, "judgment" without a reason, or no line at all fails, each named with the id
    And   ant record new lesson writes an empty "**Enforced by**:" line, so a new lesson fails lint until it names its check
  @S-lessons-007
  Scenario: the lessons written before the rule are listed by id, and the list only shrinks
    Given no enforcement list
    When  ant record grandfather
    Then  it writes the list: one id per line for every lesson that fails the Enforced-by rule now, and refuses (exit 1) when the list exists
    And   ant record lint fails for an id in the list that HEAD's committed list does not hold, for a list HEAD holds and the working tree deleted, for an id no lesson has, and for a listed lesson that now names its check ("remove it from the list")
    And   with no list in the working tree or HEAD, lint says Enforced-by is not checked and names ant record grandfather; ant init writes the list when there is none
  @S-lessons-008
  Scenario: a loaded file kept index-only gets only an index row from a new lesson
    Given lessons_archive=<path> and lessons_loaded=index (default full: the behaviour above)
    When  ant record new lesson "<title>"
    Then  the full text "## L-<n> <title> (<date>)" with its Cause, Rule and Enforced by lines is appended to the archive, and the loaded file gets only the index row "| L-<n> | <title> |" after the last row (a new table is headed "| ID | Rule |"): the plain two-column form, no bold id and no "where is the full text" column, which under index mode always says archived; it says "ant record: L-<n> -> <archive> (full text; index row in <lessons>)"
    And   ant record lint fails for a full text in the loaded file and for an index row that says here ("lessons_loaded=index ... -- ant record archive L-<n>"), for lessons_loaded=index without lessons_archive=, and for a value that is neither full nor index; new refuses without lessons_archive= and writes nothing
    And   an index still in the old form "| **L-<n>** | <title> | <label> |" is read (lint checks it against the archive as before) but lint fails naming "ant record migrate-index", and new, sync and archive write the row in the form the index already has, so a table never mixes the two
  @S-lessons-009
  Scenario: sync leaves every archive section it has no loaded text for untouched
    Given lessons_loaded=index, lessons_labels=<here> <archived>, an index of rows only and every full text in the archive
    When  ant record sync
    Then  the archive is byte for byte what it was, and so is the loaded file
    And   whenever the loaded file holds no full text at all (index or full mode), sync rewrites nothing in the archive
    And   before it writes, sync compares each archive section the loaded file holds no text for with what it would write, and refuses (exit 1, archive unchanged, naming the id) when one would lose a non-blank line
  @S-lessons-010
  Scenario: an argument a subcommand does not take is refused before anything runs
    When  ant record sync --check, ant record lint --fix, ant record grandfather x, ant record archive L-1 extra, ant record new lesson "t" extra, or ant record new decision "t" --because
    Then  it exits 2 naming the argument and the usage line, and no file changes
  @S-lessons-011
  Scenario: an old-form index is rewritten to the plain form in one command, dry run first
    Given lessons_loaded=index and an index "| ID | Rule | Full text |" with rows "| **L-<n>** | <title> | archived |"
    When  ant record migrate-index
    Then  it prints each line it would change as "- <old>" and "+ <new>", says "dry run: <k> line(s) would change -- ant record migrate-index --apply", and writes nothing
    And   with --apply the header becomes "| ID | Rule |", its separator "|---|---|", each row "| L-<n> | <title> |", every other line is unchanged, and lint is green
    And   it refuses (exit 1, nothing written) without lessons_loaded=index, and while a row says here (ant record archive L-<n> first); an index already plain is "nothing to migrate"
  @S-lessons-012
  Scenario: lint counts every lesson the record holds, whichever file holds its text
    Given lessons_loaded=index, an index of n rows "| L-<n> | <title> |" and their full texts in the archive
    When  ant record lint
    Then  its OK line says "(n lessons, ...)": the distinct L-<n> ids among the loaded file's headings, its index rows and the archive's headings, never only the loaded file's headings
    And   each part counts on its own: a lesson whose id is only an archive heading, only an index row (no lessons_archive=, so no row is checked against a full text), or only a loaded heading is counted
```

## Must NOT
- @N-lessons-001 without lessons_archive= no index row is written, no archive is created, and lint checks ids, size and Enforced-by lines
- @N-lessons-002 sync never removes an archive section or shortens one it has no loaded text for: the archive is a superset
- @N-lessons-003 lint never judges whether the named check sees the rule, and never edits a lesson's body: that is review

## Revisions
- 2026-10-21 · created · decision: none -- no feature covers the lessons record: reuse.md only covers refusing a new decision
- 2026-10-22 · +S-lessons-001 +S-lessons-002 +S-lessons-003 +S-lessons-004 +S-lessons-005 · decision: none -- recorded before ant-mode-skill
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
- 2026-12-01 · +S-lessons-006 +S-lessons-007 ~N-lessons-001 +N-lessons-003 · decision: none -- a correction becomes a check the first time it is made, not the second; a lessons file of prose loaded every session enforces nothing by itself, so each lesson names its check, and the lessons written before the rule are listed by id so the list can only shrink (salvaged from an earlier in-repo branch)
- 2026-12-01 · +S-lessons-008 · decision: none -- a repo that keeps its loaded lessons file index-only (a small lessons_max_kb) still got the full text of every new lesson in the loaded file from ant record new lesson, to be archived by hand; lessons_loaded=index writes it straight to the archive
- 2026-12-07 · ~S-lessons-008 +S-lessons-009 +S-lessons-010 +S-lessons-011 ~N-lessons-002 · decision: none -- sync with no full text in the loaded file turned every archive line blank (an awk FNR==NR test read an empty first file as the archive) and an unknown argument ran it; under index mode the third index column always said archived, so the index takes the plain two-column form, with a one-command migration for an index in the old form
- 2026-12-07 · +S-lessons-012 · decision: none -- under lessons_loaded=index the OK line counted only full-text headings in the loaded file, which holds none, so a record of 135 lessons reported 0 lessons
- 2026-12-07 · ~S-lessons-012 · decision: none -- operator (2026-12-07): removing the archive headings from the count union left the suite green, so nothing covered that part; each part of the union now has a fixture where only it holds the lesson
