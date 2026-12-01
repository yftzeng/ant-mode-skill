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
``git cat-file -e <tok>^{commit}`` would say so -- asked of git once for every
token (git_commits), and reachability in one walk (git_reach), whose names and
tips are hex commit ids (or HEAD): a ref name is no id here.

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

Library: cited_tokens, premise_holds, dangling, git_commits, git_reach,
git_is_commit, git_is_ancestor; ROOT, BACKLOG and BASELINE from the repo's .ant/config.
Command: python3 scripts/_backlog_dangling_shas.py  (`ant backlog check`
runs the same functions).
"""

from __future__ import annotations

import pathlib
import re
import subprocess
import threading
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
_FULL = re.compile(r"[0-9a-f]{40}|[0-9a-f]{64}")
#: git reads an annotated tag whole to say what it names: a larger one (a
#: clone can carry one of any size that packs to KBs) is not followed (review B r13).
_TAG_MAX = 1 << 20


def _types(root: pathlib.Path, names: list[str]) -> dict[str, tuple[str, str, int]]:
    """{name: (full id, type, size)} for each hex name git has an object for, from
    `git cat-file --batch-check`, which reads each object's type and parses
    nothing: peeling every id at once kept every cited commit in memory
    (review B r12). A short id that also names a blob or tree is read as the
    commit (core.disambiguate=committish, as `<id>^{commit}` reads it). A full
    id is asked as a prefix one digit shorter: git looks a prefix up only in
    the objects this clone has, where a full id of one a partial clone lacks
    stops the whole batch (GIT_NO_LAZY_FETCH). Should git stop anyway, the
    answers before stand, that name has none, and the rest are asked again,
    up to 1000 times (then the rest have none, as `git cat-file -e` failing
    on each would say). stderr is not kept: an ambiguous id's hints carry each
    candidate's subject."""
    out: dict[str, tuple[str, str, int]] = {}
    tries = 0
    while names and tries < 1000:
        tries += 1
        asks = [n[:-1] if len(n) in (40, 64) else n for n in names]
        r = subprocess.run(["git", "-c", "core.disambiguate=committish", "cat-file",
                            "--batch-check=%(objectname) %(objecttype) %(objectsize)"], cwd=root,
                           input="".join(a + "\n" for a in asks).encode(),
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        got = r.stdout.decode("ascii", "replace").split("\n")[:-1]
        for n, line in zip(names, got):
            w = line.split()
            if len(w) == 3 and _HEX.fullmatch(w[0]) and w[0].startswith(n) and w[2].isdigit():
                out[n] = (w[0], w[1], int(w[2]))
        if r.returncode == 0 or len(got) >= len(names):
            break
        names = names[len(got) + 1:]
    return out


def _tag_targets(root: pathlib.Path, tags: list[str]) -> dict[str, tuple[str, str]]:
    """{tag id: (id, type) it names}, from each annotated tag's own header,
    read as a stream: neither a tag's message nor what it names is held by
    this process (git reads each tag whole: callers pass none over _TAG_MAX).
    A header git would not parse as a tag -- an id not full length, no "tag"
    line -- names nothing (review B r13)."""
    out: dict[str, tuple[str, str]] = {}
    p = subprocess.Popen(["git", "cat-file", "--batch"], cwd=root, stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    assert p.stdin is not None and p.stdout is not None
    data = "".join(t + "\n" for t in tags).encode()

    def feed() -> None:
        try:
            p.stdin.write(data)
            p.stdin.close()
        except OSError:
            pass
    th = threading.Thread(target=feed, daemon=True)
    th.start()
    try:
        for t in tags:
            w = p.stdout.readline(200).split()
            if len(w) != 3 or not w[2].isdigit():
                if not w:
                    break
                continue  # "<id> missing": no content follows
            left = int(w[2]) + 1
            head = p.stdout.read(min(left, 256))
            left -= len(head)
            while left > 0:
                b = p.stdout.read(min(left, 1 << 16))
                if not b:
                    break
                left -= len(b)
            lines = head.split(b"\n")
            if (len(lines) > 3 and lines[0].startswith(b"object ") and lines[1].startswith(b"type ")
                    and lines[2].startswith(b"tag ")):
                tid, tty = lines[0][7:].decode("ascii", "replace"), lines[1][5:].decode("ascii", "replace")
                if _FULL.fullmatch(tid):
                    out[t] = (tid, tty)
    finally:
        p.kill()
        p.wait()
        th.join(5)
        p.stdout.close()
    return out


def git_commits(root: pathlib.Path, names: Iterable[str]) -> dict[str, str]:
    """{name: full commit id} for each name git resolves as a commit, as
    `git cat-file -e <name>^{commit}` does, in a few git processes for all of
    them: a process per id let a committed backlog hold check for minutes
    (review B r11). An annotated tag counts as the commit it names, through
    up to 8 tags of at most _TAG_MAX each. Only hex names reach git."""
    names = [n for n in dict.fromkeys(names) if _HEX.fullmatch(n)]
    typed = _types(root, names) if names else {}
    out = {n: i for n, (i, ty, _) in typed.items() if ty == "commit"}
    pending = {n: i for n, (i, ty, sz) in typed.items() if ty == "tag" and sz <= _TAG_MAX}
    for _ in range(8):
        if not pending:
            break
        named = _tag_targets(root, sorted(set(pending.values())))
        heads = {n: named[i] for n, i in pending.items() if i in named}
        # What a tag names must be an object this clone has, of the type the
        # tag says, as git's peel needs; its full id is git's, not the header's.
        have = _types(root, sorted({tid for tid, _ in heads.values()})) if heads else {}
        pending = {}
        for n, (tid, tty) in heads.items():
            i, ty, sz = have.get(tid, ("", "", 0))
            if ty != tty:
                continue
            if ty == "commit":
                out[n] = i
            elif ty == "tag" and sz <= _TAG_MAX:
                pending[n] = i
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
    try:
        tokens = cited_tokens(BACKLOG.read_text(encoding="utf-8"))
    except UnicodeDecodeError:
        print(f"  ✗ {BACKLOG} is not UTF-8: not read")
        print("backlog citations: FAILED (the backlog is not UTF-8)")
        return 1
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
