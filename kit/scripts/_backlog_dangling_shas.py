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
``git cat-file -e <tok>^{commit}`` would say so of it as an id -- the objects
this clone has whose id starts with it, never a ref named like it -- asked of
git once for every token (git_commits), and reachability in one walk
(git_reach), whose names and tips are hex commit ids (or HEAD). A git call
that fails, is cut short or runs past the scan's deadline (SCAN_SECONDS)
makes the citations unreadable, a failure, never "none".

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
head_state, start_scan, Unreadable, git_is_commit, git_is_ancestor; ROOT,
BACKLOG and BASELINE from the repo's .ant/config.
Command: python3 scripts/_backlog_dangling_shas.py  (`ant backlog check`
runs the same functions).
"""

from __future__ import annotations

import os
import pathlib
import re
import subprocess
import sys
import threading
import time
from typing import IO, Callable, Iterable, TypeVar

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

T = TypeVar("T")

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
#: clone can carry one of any size that packs to KBs) is not read (review B r13),
#: and a citation that needs it is unreadable (review B r14), as is one behind
#: more than _TAG_DEPTH tags.
_TAG_MAX = 1 << 20
_TAG_DEPTH = 8
#: The one tag header the scan follows: the form git itself writes (git
#: mktag, fsck --strict) -- "object <full lower-case id>", "type <commit|tree|
#: blob|tag>", "tag <name>", "tagger <...>", then a blank line or the tag's
#: end. A cited tag in any other shape is not followed and not skipped: the
#: citations are unreadable. git's own parser is laxer, and each gap between
#: it and a copy of it was a dangling commit read "OK" (review B r14, r15);
#: git writes no other shape, so only a crafted tag fails (coordinator
#: 2026-12-01).
_TAG_HEAD = re.compile(rb"object ([0-9a-f]+)\ntype (commit|tree|blob|tag)\ntag [\x21-\x7e\x80-\xff]+\n"
                       rb"tagger [^\x00\r\n]+\n\n?")
#: Bytes of names per `git rev-parse` call, well under any system's ARG_MAX.
_ARGV_MAX = 100_000

#: The whole scan's wall-clock bound, in seconds. A scan that runs past it
#: leaves the citations unreadable (FAILED), whatever it had read by then:
#: what a clone delivers must not hold "what next" for longer.
SCAN_SECONDS = 120
_deadline: float | None = None
_limit: float = SCAN_SECONDS


class Unreadable(RuntimeError):
    """A git call of the scan failed, was cut short or ran past the scan's
    deadline: which citations are commits cannot be told, and "none" would
    be that failure wearing the words of a clean result (review B r13)."""


def start_scan() -> None:
    """Start the scan's clock: every git call from here on shares one
    deadline, SCAN_SECONDS from now (ANT_TEST_SCAN_SECONDS shortens it, for
    tests; it never lengthens it)."""
    global _deadline, _limit
    _limit = SCAN_SECONDS
    try:
        t = float(os.environ.get("ANT_TEST_SCAN_SECONDS", ""))
        if 0 < t < SCAN_SECONDS:
            _limit = t
    except ValueError:
        pass
    _deadline = time.monotonic() + _limit


def _left() -> float:
    """Seconds left before the deadline (a call made outside a scan has the
    whole bound to itself); none left raises Unreadable."""
    if _deadline is None:
        return float(SCAN_SECONDS)
    left = _deadline - time.monotonic()
    if left <= 0:
        raise Unreadable(f"the scan ran past its {_limit:g} s deadline")
    return left


def _run(root: pathlib.Path, args: list[str], data: bytes = b"", what: str = "",
         ok: tuple[int, ...] = (0,)) -> subprocess.CompletedProcess:
    """One git call of the scan, bounded by its deadline. stderr is not kept
    (an ambiguous id's hint carries each candidate's subject). A git that
    cannot start, exits with a code not in ok or runs past the deadline
    raises Unreadable."""
    what = what or f"git {args[0]}"
    try:
        r = subprocess.run(["git", *args], cwd=root, input=data, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=_left())
    except subprocess.TimeoutExpired:
        raise Unreadable(f"{what} ran past the scan's {_limit:g} s deadline") from None
    except OSError as e:
        raise Unreadable(f"git could not be run ({e.strerror})") from None
    if r.returncode not in ok:
        raise Unreadable(f"{what} failed (exit {r.returncode})")
    return r


def _stream(root: pathlib.Path, args: list[str], data: bytes, what: str,
            read: Callable[[IO[bytes]], tuple[T, bool]]) -> T:
    """One git call of the scan whose answer is read as a stream: data is fed
    by a thread while read(stdout) takes the answer and returns (value,
    stopped) -- stopped when it had all it needed before git was done. git
    is killed at the deadline. A git that cannot start, fails, or whose
    answer read() finds cut short (it raises Unreadable) raises Unreadable."""
    left = _left()
    try:
        p = subprocess.Popen(["git", *args], cwd=root, stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError as e:
        raise Unreadable(f"git could not be run ({e.strerror})") from None
    assert p.stdin is not None and p.stdout is not None
    fired = threading.Event()

    def expire() -> None:
        fired.set()
        p.kill()

    def feed() -> None:
        try:
            p.stdin.write(data)
            p.stdin.close()
        except OSError:
            pass
    timer = threading.Timer(left, expire)
    timer.daemon = True
    th = threading.Thread(target=feed, daemon=True)
    timer.start()
    th.start()
    err = ""
    try:
        try:
            value, stopped = read(p.stdout)
            rc = 0 if stopped else p.wait()
            if rc != 0:
                err = f"{what} failed (exit {rc})"
        except Unreadable as e:
            err = str(e)
    finally:
        timer.cancel()
        p.kill()
        p.wait()
        th.join(5)
        p.stdout.close()
    if fired.is_set():
        raise Unreadable(f"{what} ran past the scan's {_limit:g} s deadline")
    if err:
        raise Unreadable(err)
    return value


def _local(root: pathlib.Path, names: list[str]) -> dict[str, list[str]]:
    """{name: [full id, ...]}: every object this clone has whose id starts
    with name, from `git rev-parse --disambiguate=<name>` -- by id alone. No
    ref is read (a tag named like a cited id hid it), no object is parsed,
    peeled or fetched, and no ambiguity hint is built (git parsed and kept
    every candidate to word one: 327 MB from a 16 KB pack), so a full id of an
    object a partial clone lacks, or a tag of a tree a treeless clone lacks,
    is simply not listed (review B r13)."""
    found: set[str] = set()
    chunk: list[str] = []
    size = 0
    for n in [*names, ""]:
        if chunk and (not n or size + len(n) > _ARGV_MAX):
            out = _run(root, ["rev-parse", *chunk], what="git rev-parse --disambiguate").stdout
            found.update(w for w in out.decode("ascii", "replace").split() if _FULL.fullmatch(w))
            chunk, size = [], 0
        if n:
            chunk.append("--disambiguate=" + n)
            size += len(n) + 16
    lens = sorted({len(n) for n in names})
    want = set(names)
    cands: dict[str, list[str]] = {}
    for i in sorted(found):
        for k in lens:
            if i[:k] in want:
                cands.setdefault(i[:k], []).append(i)
    return cands


def _info(root: pathlib.Path, ids: list[str]) -> dict[str, tuple[str, int]]:
    """{full id: (type, size)} for objects this clone has, from one `git
    cat-file --batch-check`: each object's header, nothing parsed. Each id
    must come back as asked; anything else is an answer cut short."""
    if not ids:
        return {}
    out = _run(root, ["cat-file", "--batch-check=%(objectname) %(objecttype) %(objectsize)"],
               "".join(i + "\n" for i in ids).encode(), "git cat-file --batch-check").stdout
    lines = out.decode("ascii", "replace").split("\n")
    info: dict[str, tuple[str, int]] = {}
    for k, i in enumerate(ids):
        w = lines[k].split() if k < len(lines) else []
        if len(w) != 3 or w[0] != i or not w[2].isdigit():
            raise Unreadable(f"git cat-file --batch-check gave no type for {i[:12]}")
        info[i] = (w[1], int(w[2]))
    return info


def _tag_targets(root: pathlib.Path, tags: list[str]) -> dict[str, tuple[str, str] | None]:
    """{tag id: (id, type) it names, or None when its header is not
    _TAG_HEAD}, from each annotated tag's own header, read as a stream: what
    a tag names is not held by this process, and of a tag only its header
    (git reads each tag whole: callers pass none over _TAG_MAX). The id must
    be as long as the tag's own. An answer cut short raises."""
    def read(out: IO[bytes]) -> tuple[dict[str, tuple[str, str] | None], bool]:
        named: dict[str, tuple[str, str] | None] = {}
        for t in tags:
            w = out.readline(200).split()
            if len(w) != 3 or w[0] != t.encode() or not w[2].isdigit():
                raise Unreadable(f"git cat-file --batch stopped at {t[:12]}")
            left = int(w[2])
            head = b""
            for _ in range(5):
                if left <= 0:
                    break
                ln = out.readline(left)
                if not ln:
                    raise Unreadable(f"git cat-file --batch stopped inside {t[:12]}")
                left -= len(ln)
                head += ln
            left += 1  # the batch's own LF after the object
            while left > 0:
                b = out.read(min(left, 1 << 16))
                if not b:
                    raise Unreadable(f"git cat-file --batch stopped inside {t[:12]}")
                left -= len(b)
            m = _TAG_HEAD.fullmatch(head)
            ok = m is not None and len(m[1]) == len(t)
            named[t] = (m[1].decode(), m[2].decode()) if m and ok else None
        return named, False
    return _stream(root, ["cat-file", "--batch"], "".join(t + "\n" for t in tags).encode(),
                   "git cat-file --batch", read)


def _peel(root: pathlib.Path, tags: list[str]) -> dict[str, str]:
    """{tag id: commit id} for each annotated tag that names a commit, through
    up to _TAG_DEPTH tags of at most _TAG_MAX each, each with the header git
    writes (_TAG_HEAD); a longer chain, a tag in it over _TAG_MAX or one in
    another shape raises Unreadable: git may peel it, the scan cannot tell
    what it names (review B r14; coordinator 2026-12-01). What a tag names
    must be an object this clone has, of the type the tag says, as git's
    peel needs."""
    out: dict[str, str] = {}
    pending = {t: t for t in tags}
    for _ in range(_TAG_DEPTH):
        if not pending:
            break
        named = _tag_targets(root, sorted(set(pending.values())))
        odd = sorted(s for s, c in pending.items() if named[c] is None)
        if odd:
            s, c = odd[0], pending[odd[0]]
            via = f" ({c[:12]})" if c != s else ""
            raise Unreadable(f"cited tag {s[:12]}{via} is not in the form git writes, not followed")
        heads = {s: named[c] for s, c in pending.items()}
        local = _local(root, sorted({tid for tid, _ in heads.values()})) if heads else {}
        have = _info(root, sorted({i for cs in local.values() for i in cs}))
        pending = {}
        for s, (tid, tty) in heads.items():
            ty, sz = have.get(tid, ("", 0))
            if ty != tty:
                continue
            if ty == "commit":
                out[s] = tid
            elif ty == "tag" and sz > _TAG_MAX:
                raise Unreadable(f"cited tag {s[:12]} names a tag over 1 MiB ({tid[:12]}), not read")
            elif ty == "tag":
                pending[s] = tid
    if pending:
        raise Unreadable(f"cited tag {min(pending)[:12]} is more than {_TAG_DEPTH} tags from what it names, not followed")
    return out


def git_commits(root: pathlib.Path, names: Iterable[str]) -> dict[str, str]:
    """{name: full commit id} for each name that reads as a commit here, in a
    few git processes for all of them: a process per id let a committed
    backlog hold check for minutes (review B r11). A name is looked up as an
    id, among the objects this clone has (_local): one is that object;
    several are the one commit-ish among them, as `<name>^{commit}` reads a
    short id (core.disambiguate=committish), else none. An annotated tag
    counts as the commit it names, through up to _TAG_DEPTH tags of at most
    _TAG_MAX each. Only hex names reach git. A git call that fails, is cut
    short or runs past the scan's deadline raises Unreadable: no name reads as
    none because git could not answer (review B r13); nor because the scan
    would not read a tag, a candidate tag over _TAG_MAX, a longer chain
    (review B r14) or a tag in a shape git does not write (_TAG_HEAD)."""
    names = [n for n in dict.fromkeys(names) if _HEX.fullmatch(n)]
    if not names:
        return {}
    cands = _local(root, names)
    info = _info(root, sorted({i for cs in cands.values() for i in cs}))
    big = sorted(i for i, (ty, sz) in info.items() if ty == "tag" and sz > _TAG_MAX)
    if big:
        raise Unreadable(f"cited tag {big[0][:12]} is over 1 MiB, not read")
    peeled = _peel(root, sorted(i for i, (ty, sz) in info.items() if ty == "tag"))
    out: dict[str, str] = {}
    for n, cs in cands.items():
        ok = [i for i in cs if info[i][0] == "commit" or i in peeled]
        pick = cs[0] if len(cs) == 1 else ok[0] if len(ok) == 1 else ""
        if pick and info[pick][0] == "commit":
            out[n] = pick
        elif pick in peeled:
            out[n] = peeled[pick]
    return out


def head_state(root: pathlib.Path) -> tuple[bool, bool]:
    """(HEAD names a commit, the clone is shallow): the scan's premise. A git
    that cannot say raises Unreadable."""
    h = _run(root, ["rev-parse", "-q", "--verify", "HEAD^{commit}"], what="git rev-parse --verify HEAD", ok=(0, 1))
    s = _run(root, ["rev-parse", "--is-shallow-repository"], what="git rev-parse --is-shallow-repository")
    return h.returncode == 0, s.stdout.strip() == b"true"


def git_reach(root: pathlib.Path, names: Iterable[str], tips: Iterable[str]) -> set[str]:
    """The names that are commits reachable from one of tips (hex ids, or
    HEAD), in one walk that stops once every candidate is seen: what
    `git merge-base --is-ancestor` answers per pair, asked once. A walk git
    does not finish raises Unreadable."""
    ids = git_commits(root, names)
    tips = list(tips)
    starts = [t for t in tips if t == "HEAD"] + list(git_commits(root, [t for t in tips if t != "HEAD"]).values())
    want = set(ids.values())
    if not want or not starts:
        return set()

    def read(out: IO[bytes]) -> tuple[set[str], bool]:
        seen: set[str] = set()
        for line in out:
            c = line.strip().decode("ascii", "replace")
            if c in want:
                seen.add(c)
                if len(seen) == len(want):
                    return seen, True
        return seen, False
    seen = _stream(root, ["rev-list", "--stdin"], "".join(f"{s}\n" for s in starts).encode(), "git rev-list", read)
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
    # A few git processes for every id and one walk, as the counter's check asks.
    start_scan()
    try:
        ids = git_commits(ROOT, tokens)
        if tokens and not premise_holds(tokens, lambda t: t in ids):
            print(f"  ✗ git resolves none of {len(tokens)} candidate(s) as a commit -- the scan is broken "
                  "(shallow clone, git not on PATH, the file moved), not a backlog without dangling citations")
            print("backlog citations: FAILED (scan broken)")
            return 1
        reach = git_reach(ROOT, list(ids), ["HEAD"])
    except Unreadable as e:
        print(f"  ✗ the citations cannot be read: {e} -- a dangling one would go unseen")
        print(f"backlog citations: FAILED (citations unreadable: {e})")
        return 1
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
