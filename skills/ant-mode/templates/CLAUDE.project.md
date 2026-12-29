# CLAUDE.md

The ant-mode plugin carries the workflow (tiers, feature specs, gauntlet, evidence,
Definition of Done, records). This file carries what only this project and
this team know. Where the two disagree, this file wins.

## Response

- Language: <e.g. reply in English / 繁體中文台灣用語; code identifiers stay as they are>
- Length and tone: <e.g. compact; no tutorials>

## Gates -- none covers everything; picking the wrong one is a meaningless green

| Command | Covers | When |
|---|---|---|
| `<gate>` (the `gate=` in .ant/config) | <...> | every commit, through `scripts/commit.sh` |
| `<full ci>` | <...> | before push / deploy |

## Repo facts that bite every day

- <a fact no one remembers and everyone trips on, with the command that avoids it>

## Commits and branches

- Commit messages: <language, Conventional Commits?> (ASCII only: `commit_msg_ascii=on`; Conventional Commits subjects: `commit_msg_conventional=on`, extra shapes in `commit_msg_subject_allow=<ERE>`; all in .ant/config)
- Gate output: never piped (`gate_refuse_pipe=on` in .ant/config makes `scripts/precommit.sh` and `scripts/commit.sh` refuse a pipe; a gate of your own calls `scripts/gate-stdout.sh <name>` first)
- Never push unless asked. "Commit" means commit only.
- Branching: <trunk-based on main / a branch and PR per task>
- <failing test committed first as `(red)`, then the implementation?>

## Where the project's records live

- Glossary / lessons / decisions / backlog / failure ledger: <paths, also set in .ant/config>
- Design system and UI states spec: <path, or "none">
- Feature specs: <path>
