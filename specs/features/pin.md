# Feature: pin

A consumer repository pins the ant-mode it runs: `.ant/config`'s `ant_mode_version=` and `ant_mode_tree=` name the version and the hash of the files ant loads, and the kit's launcher `scripts/ant` (vendored by `ant init`, compared by `ant doctor`) runs an ant only when both match, so the code that decides evidence changes only through a reviewed commit that moves the pin. The hash covers the payload only -- `bin/ libexec/ kit/ skills/ hooks/ agents/ plugins/ .claude-plugin/ VERSION`, one constant in the launcher -- so a commit to ant-mode that touches only docs/, README*, specs/ or test/ re-pins nobody. `.claude-plugin/` is in the set because Claude Code reads its manifest to load the plugin and the launcher requires `plugin.json` to call a tree an ant-mode tree; ci.sh, LICENSE, UPSTREAM.tsv, docs/, specs/ and test/ are not: no command a consumer runs reads them from the ant-mode tree; `ant upstream` does read ant-mode's own UPSTREAM.tsv and README credit lines, as ant-mode's maintainer check, and is not covered. A tree with a `.gitattributes` at its root is refused, since attributes rewrite the bytes git hashes (git before 2.40 ignores the empty attribute source the launcher sets), so ant-mode deliberately ships none: adding one would refuse every pinned tree. Known limits: the hooks Claude Code runs from the installed plugin do not pass through the launcher, so the pin does not govern them; `python3 -I` ignores the cache prefix the launcher sets, so a script run that way must import nothing from the payload's `__pycache__`. Who relies on it: a consumer's commit gate, evidence and post-deploy smoke, which must fail loudly rather than run an ant nobody reviewed.

```gherkin
Feature: pin
  @S-pin-001
  Scenario: the first pinned ant-mode tree runs
    Given .ant/config with ant_mode_version=<v> and ant_mode_tree=<hash of that tree's payload>
    When  scripts/ant <args> runs
    Then  it tries, in order, $ANT_HOME (the ant run that called it), the installed plugin ant-mode@ant-mode, ~/ant-mode-skill, takes the first that is an ant-mode tree (bin/ant, libexec/lib.sh, .claude-plugin/plugin.json) whose VERSION and payload hash match, and execs its bin/ant with <args>
    And   scripts/ant --which prints that ant, where it came from and its version
    And   $ANT_MODE_HOME overrides the search: it must be an ant-mode tree (else exit 127), and when it is not the pinned one stderr says so
  @S-pin-002
  Scenario: nothing found exits 127
    Given no candidate is an ant-mode tree
    When  scripts/ant runs
    Then  it exits 127, saying how to install ant-mode, and runs nothing
  @S-pin-003
  Scenario: found but not pinned exits 126
    Given a candidate whose VERSION or payload hash differs from the pin, or a .ant/config with no ant_mode_version= or ant_mode_tree=
    When  scripts/ant runs
    Then  it exits 126, naming each refused tree with why (its version, or its hash and the pinned one), and runs nothing
  @S-pin-004
  Scenario: the hash covers the payload only, and says which set it hashed
    Given an ant-mode tree
    When  scripts/ant --tree-hash <dir> runs
    Then  stdout is one git tree id of the payload's files with their modes (untracked and ignored included, Python caches excluded), and stderr names the set hashed
    And   adding, editing or deleting a file under docs/, specs/, test/ or a README* keeps the hash
    And   editing, adding or deleting a payload file, or setting its executable bit, moves it
    And   the caller's and the host's git config and attributes change nothing: the same bytes hash the same everywhere
  @S-pin-005
  Scenario: a payload the hash cannot vouch for is refused
    Given a payload file that cannot be read, a .pyc outside __pycache__ anywhere in the payload, anything under __pycache__ but a .pyc file, anything in the payload but a file or a directory (a symbolic link, a FIFO), a .git or a .gitattributes in the payload or at the tree's root, in any letter case (case-insensitive filesystems), or a VERSION that is not a regular file
    When  scripts/ant runs, or scripts/ant --tree-hash <dir>
    Then  the tree is refused with exit 126, naming why: git skips what it cannot read, a FIFO and a .git, Python imports a sourceless .pyc, a link is hashed as its target's name, not the bytes it reaches, and attributes rewrite what git hashes; a FIFO VERSION is refused, never waited on
    And   a relative entry in the caller's PATH is dropped while a tree is checked, so no file at the tree's root stands in for git, find or env; the pinned ant then runs with the caller's PATH as it was
  @S-pin-006
  Scenario: the launcher is a kit file
    When  ant init runs in a repository
    Then  scripts/ant lands beside the other kit scripts, and ant doctor names drift when scripts/ant differs from the kit's
    And   a hand-written scripts/ant without the kit's mark is left as it is and named, so its owner replaces it by hand
```

## Must NOT
- @N-pin-001 never a silent pass: when no pinned ant-mode is found the launcher exits non-zero and runs no ant
- @N-pin-002 a file outside the payload changes neither the hash nor whether a tree is accepted

## Revisions
- 2026-12-06 · created · decision: none -- no feature covers pinning: antchup's init and doctor scenarios are about what a clone may make them read or run, commit's N-commit-002 says the kit calls no plugin; the launcher that runs the pinned ant is a capability of its own
- 2026-12-06 · +S-pin-001 +S-pin-002 +S-pin-003 +S-pin-004 +S-pin-005 +S-pin-006 +N-pin-001 +N-pin-002 · decision: none -- consumers hand-wrote the launcher and hashed the whole tree, so a docs-only commit to ant-mode moved every pin to the same version; the kit now ships it and hashes only what runs (losing alternative: keep whole-tree hashing and land docs only with a version bump -- it couples every docs fix to a release)
- 2026-12-06 · ~S-pin-004 ~S-pin-005 · decision: none -- review round 1 (opus security lens: a root .gitattributes with working-tree-encoding=UTF-7 kept the pinned hash while the bytes run changed; FIFO, .git and non-bytecode under __pycache__ were skipped unhashed; sonnet: the caller's git attributes and core.fileMode=false changed or collapsed the hash, and `ant upstream` reads outside the payload); git now runs with no config or attributes but the launcher's, and those trees are refused
- 2026-12-06 · ~S-pin-005 · decision: none -- review round 2 (opus security lens: on a case-insensitive filesystem with git before 2.40 a .GITATTRIBUTES passed the case-sensitive refusal; a relative PATH entry let a root `git` in the candidate tree print the pinned hash; a FIFO VERSION hung the launcher; sonnet: say ant-mode must ship no root .gitattributes)
- 2026-12-06 · ~S-pin-005 · decision: none -- review round 3 (sonnet): the filtered PATH reached the pinned ant and so the consumer's gate, where node_modules/.bin and similar relative entries are normal; it now applies only while a tree is checked
