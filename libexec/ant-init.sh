#!/usr/bin/env bash
# ant init [--force] -- vendor the kit into this repo and install the hook.
#
# The kit lands in the repo, not in the plugin: the repo's gate and CI call
# these scripts, and a script that lives in a plugin breaks every caller the
# day the plugin is removed -- and CI never sees it at all.
#
# A kit file edited locally is not overwritten without --force. A file the kit
# did not write is never overwritten: merging it is the owner's call.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

force=0
[ "${1:-}" = "--force" ] && force=1
cd "$ROOT" || exit 2
mkdir -p scripts .ant

problems=0 copied=0 same=0
# S-antchup-012: a path a clone commits is read through lib.sh repo_file and
# written only where repo_write_ok holds -- never through a link.
notw() { echo "  ✗ $(strip_unsafe <<<"$1") is a link, not a regular file, or outside this repository -- not written"; problems=$((problems + 1)); }
# The repo's gate decides whether the kit's minimal gate is installed.
gate="$(conf gate)"
for src in "$ANT_HOME"/kit/scripts/*; do
  # Files only: a __pycache__ left beside the kit's python is not a kit file.
  [ -f "$src" ] || continue
  base="$(basename "$src")"
  case "$base" in
    precommit.sh|precommit.test.sh)
      [ -n "$gate" ] && [ "$gate" != "scripts/precommit.sh" ] && continue ;;
  esac
  dst="scripts/$base" drc=0
  repo_file_ok "$dst" || drc=$?
  if [ "$drc" -eq 1 ]; then
    if repo_write_ok "$dst"; then cp -p "$src" "$dst"; copied=$((copied + 1)); else notw "$dst"; fi
  elif [ "$drc" -eq 2 ]; then
    echo "  ✗ $dst $REPO_FILE_NOTREAD -- left as it is"; problems=$((problems + 1))
  elif cmp -s "$src" "$dst"; then
    same=$((same + 1))
  elif ! grep -qE 'Part of the ant-mode kit|ant-mode:install-hook' "$dst"; then
    echo "  ✗ $dst exists and is not a kit file -- left as it is; merge it by hand"
    problems=$((problems + 1))
  elif [ "$force" -eq 1 ]; then
    cp -p "$src" "$dst"; copied=$((copied + 1))
    echo "  ↻ $dst replaced with the kit's"
  else
    echo "  ✗ $dst differs from the kit (a local edit?) -- rerun with --force to replace it"
    problems=$((problems + 1))
  fi
done

crc=0; repo_file .ant/config > /dev/null || crc=$?  # its cap and readability too, as conf_guard
if [ "$crc" -eq 2 ]; then echo "  ✗ .ant/config $REPO_FILE_NOTREAD -- left as it is; every ant command but doctor and init stops on it: $(conf_notread)"; problems=$((problems + 1))
elif [ "$crc" -eq 1 ] && ! repo_write_ok .ant/config; then notw .ant/config
elif [ "$crc" -eq 1 ]; then
  cat > .ant/config <<'C'
# ant-mode settings for this repo (key=value, first match wins).
# gate: the one command whose last line is the verdict; scripts/commit.sh runs it.
gate=scripts/precommit.sh
# deployed_sha_cmd: prints the deployed commit, for `ant stale` and
# `ant post-deploy` (empty = unknown).
deployed_sha_cmd=
# post_deploy: the check `ant post-deploy` runs once the deployed commit is the
# one shipped; it gets EXPECT_SHA (empty = nothing checks a deploy).
post_deploy=
# deps_layer: the gauntlet layer that audits dependencies; `ant evidence`
# requires it when a manifest changed.
deps_layer=deps
# logs_dir: the one root every log and run record goes under (default
# .ant/work/logs, which is ignored). A repo whose tooling reads another
# directory sets it, e.g. logs_dir=logs; it must be ignored by git.
# logs_dir=.ant/work/logs
# Is approving a spec a human step? auto (default): the agent approves and the
# commit says so; human: ant change approve needs --by "<their words>".
# Switch with `ant approval auto|human`.
approval=auto
# Where EVIDENCE goes: trailer (default) = the commit carries the verdict, the
# report stays in .ant/work; commit = also specs/evidence/, committed with the
# change. Switch with `ant evidence-mode trailer|commit`.
evidence=trailer
# Feature specs (space separated directories), decisions, and the index
# `ant spec lint` keeps current (index= empty: none).
features=specs/features
decisions=specs/decisions
index=specs/README.md
# The records `ant record` writes and lints.
lessons=docs/LESSONS.md
# Split it when it outgrows its cap: an index row per lesson plus the full
# text that bites in any task here, every full text in the archive
# (`ant record sync`, `ant record archive L-<n>`; labels: here archived).
# lessons_archive=docs/lessons/_archive.md
# Each lesson ends in "Enforced by: <path of its check>" or "judgment: <why>";
# the ones written before that rule are listed here, and the list only shrinks.
# lessons_unenforced=.ant/lessons-unenforced
glossary=docs/GLOSSARY.md
lessons_max_kb=64
glossary_row_max=400
C
  echo "  + .ant/config"
fi
if [ ! -e .ant/brief.md ] && [ ! -L .ant/brief.md ] && repo_write_ok .ant/brief.md; then
  cat > .ant/brief.md <<'B'
# What a fresh sub-agent must know about this repo
# `ant brief` prints its generic part and then this file, verbatim.
# Keep it short: every agent reads all of it on every call.
- Data, tenants or hosts it must never touch:
- Commands it must not run here (and what to run instead):
- How to run one test in isolation:
B
  echo "  + .ant/brief.md -- what a fresh sub-agent must know here (ant brief)"
fi
grc=0; repo_file_ok .ant/gauntlet.conf || grc=$?
if [ "$grc" -eq 2 ]; then echo "  ✗ .ant/gauntlet.conf $REPO_FILE_NOTREAD -- left as it is"; problems=$((problems + 1))
elif [ "$grc" -eq 1 ] && ! repo_write_ok .ant/gauntlet.conf; then notw .ant/gauntlet.conf
elif [ "$grc" -eq 1 ]; then
  cp "$ANT_HOME/skills/ant-mode/templates/gauntlet.conf" .ant/gauntlet.conf
  echo "  + .ant/gauntlet.conf -- name this repo's layers in it"
fi
if repo_write_ok .ant/kit-version; then cp "$ANT_HOME/VERSION" .ant/kit-version; else notw .ant/kit-version; fi
# S-lessons-007: the lessons written before a lesson had to name its check,
# listed once; the list only shrinks.
# A clone's config names both files: grandfather reads lessons= through
# repo_file and writes the list only where repo_write_ok holds (review E r2,
# OE2-H1: lessons_unenforced= through a committed link made a file of the
# user's); a list it does not write is a problem named here.
unenf="$(conf lessons_unenforced)"; unenf="${unenf:-.ant/lessons-unenforced}"
if [ ! -e "$unenf" ] && ! git show "HEAD:$unenf" >/dev/null 2>&1; then
  if gf_out="$(bash "$ANT_HOME/libexec/ant-record.sh" grandfather 2>&1)"; then
    echo "  + $(strip_unsafe <<<"$unenf") -- the lessons that name no check yet; the list only shrinks"
  else
    echo "  ✗ $(tail -1 <<<"$gf_out" | strip_unsafe)"; problems=$((problems + 1))
  fi
fi

# .ant/work/ holds a change's working files and, by default, every log the
# kit writes. It ignores itself, the way .pytest_cache does: the repo's own
# .gitignore is never edited, and a repo's own logs/ is never hidden.
if ! repo_mkdir .ant/work; then notw .ant/work
elif [ "$(repo_file .ant/work/.gitignore 64)" != "*" ]; then
  if repo_write_ok .ant/work/.gitignore; then echo '*' > .ant/work/.gitignore; echo "  + .ant/work/ ignores itself"; else notw .ant/work/.gitignore; fi
fi

# S-antchup-010: the kit's own installer, from the ant install this runs from,
# installs the kit's own pre-commit.hook -- never the repository's
# scripts/install-hook.sh, which in a clone is the clone's program (a copy
# that differs is named above and left as it is; running it is the user's call).
if ! hook_out="$(bash "$ANT_HOME/kit/scripts/install-hook.sh" 2>&1)"; then
  echo "  ✗ the hook was not installed: $(tail -1 <<<"$hook_out")"
  problems=$((problems + 1))
fi

# S-review-setup-014: a suggestion, never a problem.
security_skill_path >/dev/null || echo "  optional: $SECURITY_SKILL_INSTALL -- the security lens for tier 3-4 reviews (references/review.md)"
if [ "$problems" -eq 0 ]; then
  echo "ant init: OK ($copied copied, $same unchanged, kit $(cat "$ANT_HOME/VERSION"))"
else
  echo "ant init: FAILED ($problems problem(s) above)"
  exit 1
fi
