#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# Install the pre-commit hook that admits only commits scripts/commit.sh
# cleared, and prove git will run it.
#
#   scripts/install-hook.sh            -> last line `install-hook: OK (...)`
#
# Why a script and not `cp`, measured:
#   - without `chmod +x`, git SKIPS the hook with a one-line hint and the commit
#     exits 0 -- a gate that never runs, reading as installed;
#   - in a worktree `.git` is a file, so a path under it does not exist;
#   - under `core.hooksPath` git never looks in .git/hooks at all.
# `git rev-parse --git-path hooks` answers all three: it names the directory git
# will actually read.
#
# Hooks are not versioned: every clone runs this once. A hook this script did
# not write is refused, not overwritten -- merging two hooks is the owner's call.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC="$HERE/pre-commit.hook"
MARK="# ant-mode:install-hook"

[ -f "$SRC" ] || { echo "install-hook: FAIL ($SRC not found)"; exit 2; }
dir=$(git rev-parse --git-path hooks 2>/dev/null) \
  || { echo "install-hook: FAIL (not inside a git repository)"; exit 2; }
hook="$dir/pre-commit"

# In a clone the hook's path can be one the clone commits: a relative
# core.hooksPath (the user's own global setting) is a directory of the work
# tree. It must resolve inside the work tree before anything is made in it, and
# the hook is never read or written through a link, nor read when it is not a
# regular file: a committed link to a FIFO or /dev/stdin blocked ant init, one
# to a file of the user's took the kit's hook (review E r2, OE2-M3).
hp=$(git config --path --get core.hooksPath 2>/dev/null) || hp=""
case "$hp" in
  ""|/*) ;;
  *)
    case "/$hp/" in */../*) echo "install-hook: FAIL (core.hooksPath $hp leaves the work tree -- nothing written)"; exit 2 ;; esac
    top=$(git rev-parse --show-toplevel 2>/dev/null) && top=$(cd -P -- "$top" && pwd -P) \
      || { echo "install-hook: FAIL (core.hooksPath $hp is relative and there is no work tree)"; exit 2; }
    p="$dir"
    while [ ! -e "$p" ] && [ ! -L "$p" ]; do p=$(dirname -- "$p"); done
    r=$(cd -P -- "$p" 2>/dev/null && pwd -P) || r=""
    case "$r/" in
      "$top"/*) ;;
      *) echo "install-hook: FAIL ($dir is not a directory inside this work tree (a link out of it?) -- nothing written)"; exit 2 ;;
    esac ;;
esac
if [ -L "$hook" ] || { [ -e "$hook" ] && [ ! -f "$hook" ]; }; then
  echo "install-hook: FAIL ($hook is a link or not a regular file -- not read, nothing written; replace it with a regular file or remove it)"
  exit 2
fi
if [ -e "$hook" ] && ! grep -qF -- "$MARK" "$hook"; then
  echo "install-hook: FAIL ($hook exists and was not written by this script -- merge it by hand)"
  exit 2
fi

mkdir -p "$dir" || { echo "install-hook: FAIL (cannot create $dir)"; exit 2; }
cp "$SRC" "$hook" || { echo "install-hook: FAIL (cannot write $hook)"; exit 2; }
chmod +x "$hook" || { echo "install-hook: FAIL (cannot make $hook executable)"; exit 2; }
# The claim is "git will run it", and the executable bit is the half of that
# git checks silently. Read it back rather than trust chmod's status.
[ -x "$hook" ] || { echo "install-hook: FAIL ($hook is still not executable)"; exit 2; }

echo "install-hook: OK ($hook admits only commits scripts/commit.sh cleared; hooks are not versioned -- every clone runs this once)"
