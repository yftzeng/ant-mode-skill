#!/usr/bin/env python3
# Part of the ant-mode kit -- the last line is the verdict.
"""A backlog entry citing a commit HEAD cannot reach silently defeats the
staleness check that decides what gets worked on.

WHAT GOES WRONG
---------------
"Has this already been fixed?" is answered with

    git merge-base --is-ancestor <sha> HEAD

and a rebase or an --amend leaves the old sha behind in the entry. The check
then answers "not in", and that answer reads exactly like "not fixed yet" --
so a finished item is ranked back onto tonight's list. The failure is in the
direction of doing work twice, and nothing says a word. When it happens, the
replacement is usually found with ``git patch-id --stable``: the same change,
rewritten by a rebase.

WHY THE REGEX ONLY PROPOSES
---------------------------
The obvious check -- every 7-40 character hex run in backticks is a sha --
reports dates (20250101), file magic numbers (504b0304 is a ZIP header), hashes of files and
eight-digit registration numbers: a predicate built from what a sha usually
looks like, and a report that is mostly noise is one nobody finishes reading.
So the regex proposes and git disposes: a token is a commit iff
``git cat-file -e <tok>^{commit}`` says so.

WHAT THIS DOES NOT SEE
----------------------
A sha amended away entirely does not resolve either, so it lands with the
dates and is not reported. Nothing in the text tells a lost sha from a date,
and inventing a predicate for it would be the habit refused above. The
reported class is the one the staleness check mis-answers; an unresolvable
token makes --is-ancestor error out rather than say "not in".

A RATCHET
---------
backlog_dangling_baseline= (default 0) is how many dangling citations are
tolerated. Lower it whenever the file drops below; raising it is a decision,
and the commit says which citation now points nowhere reachable and why.

Library: cited_tokens, premise_holds, dangling, git_is_commit,
git_is_ancestor; ROOT, BACKLOG and BASELINE from the repo's .ant/config.
Command: python3 scripts/_backlog_dangling_shas.py  (`ant backlog check`
runs the same functions).
"""

from __future__ import annotations

import pathlib
import re
import subprocess
import sys
from typing import Callable, Iterable

# No __pycache__ beside the kit (an untracked directory in the repo).
sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import _backlog_ranking as _R  # noqa: E402  (the sibling kit file: one config reader)

try:
    _CFG = _R.load_config()
    _CFG_ERROR = ""
except _R.ConfigError as _e:
    _CFG, _CFG_ERROR = _R.Config({}, _R.find_root()), str(_e)
ROOT = _CFG.root or pathlib.Path.cwd()
BACKLOG = _CFG.backlog_file()
#: Lower it whenever the file drops below; raising it is a decision.
BASELINE = _CFG.baseline

#: CANDIDATES only: this proposes, git disposes.
_CANDIDATE = re.compile(r"`([0-9a-f]{7,40})`")


def cited_tokens(text: str) -> list[str]:
    """Every backticked hex run long enough to be a sha, deduplicated, sorted."""
    return sorted(set(_CANDIDATE.findall(text)))


def premise_holds(tokens: Iterable[str], is_commit: Callable[[str], bool]) -> bool:
    """True when at least one candidate resolves as a commit. False on a
    backlog that cites commits means the scan is broken -- git off PATH, a
    shallow clone, the file moved -- and "no dangling references" would be
    that failure wearing the words of a clean result."""
    return any(is_commit(t) for t in tokens)


def dangling(tokens: Iterable[str], is_commit: Callable[[str], bool],
             is_ancestor: Callable[[str], bool]) -> list[str]:
    """Tokens git resolves as a commit and HEAD cannot reach."""
    return [t for t in tokens if is_commit(t) and not is_ancestor(t)]


def git_is_commit(root: pathlib.Path) -> Callable[[str], bool]:
    def f(tok: str) -> bool:
        return subprocess.run(["git", "cat-file", "-e", f"{tok}^{{commit}}"],
                              cwd=root, capture_output=True).returncode == 0
    return f


_HEX = re.compile(r"[0-9a-f]{4,64}")


def git_commits(root: pathlib.Path, names: Iterable[str]) -> dict[str, str]:
    """{name: full commit id} for each name git resolves as a commit, in one
    `git cat-file --batch-check` for all of them: a process per id let a
    committed backlog hold check for minutes (review B r11). Only hex names
    reach git."""
    names = [n for n in dict.fromkeys(names) if _HEX.fullmatch(n)]
    if not names:
        return {}
    r = subprocess.run(["git", "cat-file", "--batch-check=%(objectname) %(objecttype)"], cwd=root,
                       input="".join(f"{n}^{{commit}}\n" for n in names), capture_output=True, text=True)
    out: dict[str, str] = {}
    got = r.stdout.split("\n") if r.returncode == 0 else []
    for n, line in zip(names, got):
        w = line.split()
        if len(w) == 2 and w[1] == "commit" and _HEX.fullmatch(w[0]):
            out[n] = w[0]
    return out


def git_reach(root: pathlib.Path, names: Iterable[str], tips: Iterable[str]) -> set[str]:
    """The names that are commits reachable from one of tips (hex ids, or
    HEAD), in one walk that stops once every candidate is seen: what
    `git merge-base --is-ancestor` answers per pair, asked once."""
    ids = git_commits(root, names)
    tips = list(tips)
    starts = [t for t in tips if t == "HEAD"] + list(git_commits(root, [t for t in tips if t != "HEAD"]).values())
    want = set(ids.values())
    if not want or not starts:
        return set()
    seen: set[str] = set()
    p = subprocess.Popen(["git", "rev-list", "--stdin"], cwd=root, stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    assert p.stdin is not None and p.stdout is not None
    try:
        p.stdin.write("".join(f"{s}\n" for s in starts))
        p.stdin.close()
        for line in p.stdout:
            c = line.strip()
            if c in want:
                seen.add(c)
                if len(seen) == len(want):
                    break
    except BrokenPipeError:
        pass
    finally:
        p.kill()
        p.wait()
        p.stdout.close()
    return {n for n, i in ids.items() if i in seen}


def git_is_ancestor(root: pathlib.Path) -> Callable[..., bool]:
    def f(tok: str, base: str = "HEAD") -> bool:
        return subprocess.run(["git", "merge-base", "--is-ancestor", tok, base],
                              cwd=root, capture_output=True).returncode == 0
    return f


# The two callables a lint built on this module passes in, bound to this repo.
_git_is_commit = git_is_commit(ROOT)
_git_is_ancestor = git_is_ancestor(ROOT)


def main() -> int:
    if _CFG_ERROR:
        print(f"  ✗ .ant/config: {_CFG_ERROR}")
        print("backlog citations: FAILED (a backlog key in .ant/config is wrong)")
        return 2
    if not BACKLOG.exists():
        print(f"  - {BACKLOG} does not exist")
        print("backlog citations: SKIPPED -- no backlog")
        return 0
    tokens = cited_tokens(BACKLOG.read_text(encoding="utf-8"))
    # One git process for every id and one walk, as the counter's check asks.
    ids = git_commits(ROOT, tokens)
    if tokens and not premise_holds(tokens, lambda t: t in ids):
        print(f"  ✗ git resolves none of {len(tokens)} candidate(s) as a commit -- the scan is broken "
              "(shallow clone, git not on PATH, the file moved), not a backlog without dangling citations")
        print("backlog citations: FAILED (scan broken)")
        return 1
    reach = git_reach(ROOT, list(ids), ["HEAD"])
    bad = dangling(tokens, lambda t: t in ids, lambda t: t in reach)
    if len(bad) > BASELINE:
        print(f"  ✗ {len(bad)} cited commit(s) HEAD cannot reach, baseline {BASELINE}. A staleness check "
              "on them answers \"not in\", which reads like \"not fixed\" -- a finished item gets ranked again.")
        for t in bad:
            print(f"      {t}")
        print("backlog citations: FAILED (point them at the current commit, or raise "
              "backlog_dangling_baseline= and say which and why)")
        return 1
    tail = " (baseline can be lowered)" if len(bad) < BASELINE else ""
    if bad:
        print("      " + " ".join(bad))
    print(f"backlog citations: OK ({len(bad)} dangling of {len(tokens)} candidate(s), baseline {BASELINE}){tail}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
