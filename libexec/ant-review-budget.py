#!/usr/bin/env python3
# S-review-budget-001 S-review-budget-002 S-review-budget-003 S-review-budget-005 S-review-budget-006
# S-review-budget-007 S-review-budget-008 S-review-budget-009 S-review-budget-010 S-review-budget-011
# S-review-budget-012 N-review-budget-001 N-review-budget-002
"""The review budget of ant-mode: plan, evidence, decide, resume, pending, reminder, hook.

    ant-review-budget.py plan <change> <tier>
    ant-review-budget.py evidence <change> <tier>
    ant-review-budget.py decide <change> continue|stop|skip [--rounds N] [--budget +N] [--by "<words>"]
    ant-review-budget.py resume <change>
    ant-review-budget.py pending [--hook]
    ant-review-budget.py reminder

There is a budget only where .ant/config sets review_budget_tier<N>= or
review_budget_tier<N>_base= (operator, 2026-11-20: no token ceiling by default);
without one, plan and evidence say nothing and nothing parks. Every text
read from review.md or a checkpoint is printed and written through clean().
The backlog file a STOP writes to comes from ANT_BACKLOG_FILE (ant review
works it out: backlog= only in a trusted repo) and must stay in the repo.
Every file under .ant/work, and .ant/config, is read only as a regular file of
this repository, never through a link, and at most READ_MAX bytes; a write
goes through a temporary file renamed over the path, an append refuses a link
(review CD r1: a clone's committed links must not reach the user's files).
"""
from __future__ import annotations

import datetime as dt
import errno
import hashlib
import json
import math
import os
import re
import stat
import subprocess
import sys
import tempfile

DEFAULT_ROUND = 300000
DEFAULT_PER_KLOC = 100000
RISK = {"money", "authz", "audit", "data-loss", "tenant-isolation"}
SEVS = ["critical", "high", "medium", "low", "nit"]
AWAIT, RESUME = "awaiting decision", "resume at next safe point"
NAME_RE = re.compile(r"[a-z0-9][a-z0-9-]*")
NUM_RE = re.compile(r"[1-9]\d{0,9}")
# N-review-budget-002: C0 controls (a tab becomes a space first), DEL, C1
# (U+0080-009F), and what reorders, hides or breaks a line: U+061C, U+200B-200F,
# U+2028-202E, U+2060-2064, U+2066-2069, U+FEFF, the tag characters. The set
# ant evidence's cell() and lib.sh's strip_unsafe() remove.
UNSAFE = re.compile("[\x00-\x1f\x7f-\x9f؜​-‏ -‮⁠-⁤⁦-⁩﻿\U000e0000-\U000e007f]")


def clean(s: str) -> str:
    return UNSAFE.sub("", s.replace("\t", " "))


READ_MAX = 1 << 20      # ant writes these small: a review, a parked review, the config, a base
PENDING_TOTAL = 8 << 20  # all parked reviews together, read per pass (review CD r2: 300 x 1 MiB took 1.25 GB)
BACKLOG_MAX = 8 << 20   # the size ant backlog reads a backlog under


def real_dirs(path: str, make: bool = False) -> None:
    """Each directory on a path relative to the repository's top is a directory, not a link
    (made when make is set): a committed link at .ant or .ant/work must not carry a read or a
    write out of the repository."""
    if os.path.isabs(path):
        raise OSError(f"{path}: not a path in this repository")
    d = ""
    for part in os.path.normpath(os.path.dirname(path)).split(os.sep):
        if part in ("", "."):
            continue
        d = os.path.join(d, part)
        try:
            st = os.lstat(d)
        except FileNotFoundError:
            if not make:
                raise
            os.mkdir(d)
            continue
        if not stat.S_ISDIR(st.st_mode):
            raise OSError(f"{d}: not a directory of this repository (a link?)")


def read(path: str, cap: int = READ_MAX) -> str:
    """A regular file's text, at most cap bytes, never through a link; a FIFO, a device or a
    longer file raises OSError."""
    real_dirs(path)
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise OSError(f"{path}: not a regular file")
        parts, n = [], 0
        while n <= cap:
            b = os.read(fd, 1 << 16)
            if not b:
                break
            parts.append(b)
            n += len(b)
        if n > cap:
            raise OSError(f"{path}: over {cap} bytes")
    finally:
        os.close(fd)
    return b"".join(parts).decode("utf-8", errors="replace")


def write(path: str, text: str, append: bool = False) -> None:
    """Write, or append to, a file of this repository, never through a link: a whole write goes
    to a temporary file renamed over the path (a rename replaces a link, it does not follow it);
    an append refuses a link and anything but a regular file."""
    real_dirs(path, make=True)
    data = text.encode("utf-8")
    if append:
        fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o644)
        try:
            if not stat.S_ISREG(os.fstat(fd).st_mode):
                raise OSError(f"{path}: not a regular file")
            while data:
                data = data[os.write(fd, data):]
        finally:
            os.close(fd)
        return
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".", prefix=".ant-tmp-")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def why(e: OSError) -> str:
    """An OSError in a line: the file and what was wrong, a link named as one."""
    if e.errno == errno.ELOOP:
        return clean(f"{e.filename}: a link, not followed")
    if e.strerror:
        return clean(f"{e.filename}: {e.strerror}" if e.filename else e.strerror)
    return clean(str(e))


def work_state() -> str:
    """"" when .ant and .ant/work are directories of this repository (or absent), else why not."""
    for d in (".ant", os.path.join(".ant", "work")):
        try:
            st = os.lstat(d)
        except FileNotFoundError:
            return ""
        if not stat.S_ISDIR(st.st_mode):
            return f"{d} is not a directory of this repository (a link?)"
    return ""


def git(*args: str, env: dict | None = None) -> str:
    r = subprocess.run(["git", *args], capture_output=True, text=True, env=env)
    return r.stdout if r.returncode == 0 else ""


def root() -> str:
    return git("rev-parse", "--show-toplevel").strip()


def conf(key: str) -> str:
    """One key of .ant/config, read as lib.sh conf reads it: never through a link. One that is
    there and not read is never "no keys" (S-antchup-013): OSError, which every entry turns into
    FAILED (the Stop hook lets the stop through)."""
    if not os.path.lexists(".ant/config"):
        return ""
    for line in read(".ant/config").split("\n"):
        if line.startswith(key + "="):
            return line[len(key) + 1:].rstrip("\r")
    return ""


def today() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d")


def now() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def work(change: str) -> str:
    return os.path.join(".ant", "work", change)


def changed_lines(base: str) -> int:
    n = 0
    for line in git("diff", "--numstat", base, "--").splitlines():
        a, d = (line.split("\t") + ["", ""])[:2]
        if a.isdigit() and d.isdigit():
            n += int(a) + int(d)
    for f in git("ls-files", "--others", "--exclude-standard", "-z").split("\0"):
        if f and os.path.isfile(f) and not os.path.islink(f):
            try:
                with open(f, "rb") as fh:
                    n += fh.read().count(b"\n")
            except OSError:
                pass
    return n


def base_of(change: str) -> str:
    """The change's recorded base as a commit id, else HEAD: recorded text that names no commit
    is never handed to git (it could be an option: --output=<file> writes a file)."""
    try:
        rec = read(os.path.join(work(change), "base"), cap=4096).strip()
    except OSError:
        rec = ""
    sha = git("rev-parse", "-q", "--verify", rec + "^{commit}").strip() if re.fullmatch(r"[0-9a-fA-F]{4,64}", rec) else ""
    return sha or git("rev-parse", "-q", "--verify", "HEAD").strip() or "HEAD"


def worktree_tree() -> str:
    fd, idx = tempfile.mkstemp()
    os.close(fd)
    env = dict(os.environ, GIT_INDEX_FILE=idx)
    try:
        if git("rev-parse", "-q", "--verify", "HEAD").strip():
            git("read-tree", "HEAD", env=env)
        git("add", "-A", "--", ".", env=env)
        return git("write-tree", env=env).strip()
    finally:
        os.unlink(idx)


class Review:
    def __init__(self, change: str):
        self.change = change
        self.path = os.path.join(work(change), "review.md")
        # \r and NUL dropped as the shell side of ant evidence drops them: both read one header.
        text = read(self.path).replace("\r", "").replace("\0", "") if os.path.lexists(self.path) else ""
        self.text = text
        hdr = []
        for line in text.split("\n"):
            if line.startswith("## "):
                break
            hdr.append(line)
        self.rounds = 0
        self.usage: dict[int, list[tuple[str, int]]] = {}
        self.findings: dict[int, dict] = {}
        self.unverified = ""
        self.opens: list[tuple[str, str]] = []
        self.stop = ""
        self.stop_lines = 0
        self.raises = 0
        self.raise_items: list[str] = []
        self.autos = 0
        self.rounds_lines = 0
        for line in hdr:
            if re.match(r"^- rounds:", line, re.I):
                self.rounds_lines += 1  # ant evidence reads the first; two are refused
                m = re.match(r"^- rounds:\s*(\d+)\s*$", line, re.I)
                if m and self.rounds_lines == 1:
                    self.rounds = int(m.group(1))
            m = re.match(r"^- round (\d+):\s*(\S+)\s+(\d+)\s*tok\b", line, re.I)
            if m:
                self.usage.setdefault(int(m.group(1)), []).append((clean(m.group(2).lower()), int(m.group(3))))
            m = re.match(r"^- findings round (\d+):\s*(.*)$", line, re.I)
            if m:
                f = {k: 0 for k in SEVS}
                f["classes"] = set()
                for k, v in re.findall(r"([a-z-]+)=(\S+)", m.group(2)):
                    if k in SEVS and v.isdigit():
                        f[k] = int(v)
                    elif k == "classes":
                        f["classes"] = {c.strip().lower() for c in v.split(",") if c.strip()}
                self.findings[int(m.group(1))] = f
            m = re.match(r"^- unverified fixes:\s*(.*)$", line, re.I)
            if m:
                u = clean(m.group(1)).strip()
                self.unverified = "" if u.lower().rstrip(".") == "none" else u
            m = re.match(r"^- open:\s*([a-z]+):\s*(.+)$", line, re.I)
            if m:
                self.opens.append((m.group(1).lower(), clean(m.group(2)).strip()))
            m = re.match(r"^- budget stop:(.*)$", line, re.I | re.A)
            if m:  # the first line, as the report names it (review CD r3)
                self.stop_lines += 1
                if self.stop_lines == 1:
                    self.stop = clean(m.group(1)).strip()
            # A raise counts only in the form ant review decide or plan writes it, and is named
            # in the report and the commit like an override (review CD r1).
            m = re.match(r'^- budget raise: \+(\d{1,10}) tok by "([^"]+)" \((\d{4}-\d{2}-\d{2})\)\s*$', line)
            if m:
                self.raises += int(m.group(1))
                self.raise_items.append(clean(f'+{m.group(1)} tok by "{m.group(2)}" ({m.group(3)})'))
            m = re.match(r"^- autocontinue: \+(\d{1,10}) tok \((review_autocontinue_tier[34]=[^()]*)\) \((\d{4}-\d{2}-\d{2})\)\s*$", line)
            if m:
                self.raises += int(m.group(1))
                self.autos += 1
                self.raise_items.append(clean(f"+{m.group(1)} tok autocontinue ({m.group(2)}) ({m.group(3)})"))

    def totals(self) -> dict[int, int]:
        return {r: sum(t for _, t in v) for r, v in sorted(self.usage.items())}

    def used(self) -> int:
        return sum(self.totals().values())

    def insert_header(self, line: str) -> None:
        lines = self.text.split("\n") if self.text else []
        at = next((i for i, l in enumerate(lines) if l.startswith("## ")), len(lines))
        while at > 0 and lines[at - 1].strip() == "":
            at -= 1
        lines.insert(at, line)  # every caller passes clean text
        write(self.path, "\n".join(lines) + ("" if lines and lines[-1] == "" else "\n"))
        self.__init__(self.change)


def budget(tier: int, change: str) -> tuple[int | None, str]:
    explicit = conf(f"review_budget_tier{tier}")
    if NUM_RE.fullmatch(explicit):
        return int(explicit), f"budget: {explicit} tok (review_budget_tier{tier}=)"
    b = conf(f"review_budget_tier{tier}_base")
    if not NUM_RE.fullmatch(b):
        return None, f"budget: none (neither review_budget_tier{tier}= nor review_budget_tier{tier}_base= is set)"
    base = int(b)
    p = conf("review_budget_per_kloc")
    per = int(p) if re.fullmatch(r"\d{1,10}", p) else DEFAULT_PER_KLOC
    lines = changed_lines(base_of(change))
    kloc = math.ceil(lines / 1000)
    total = base + kloc * per
    return total, f"budget: {total} tok = {base} base + {kloc} kloc x {per} ({lines} changed lines)"


def price(model: str) -> float | None:
    v = conf(f"review_price_{model}")
    m = re.match(r"^blended:([0-9]+(?:\.[0-9]+)?)", v)
    if m:
        return float(m.group(1))
    m = re.match(r"^([0-9]+(?:\.[0-9]+)?),", v)
    return float(m.group(1)) if m else None


def usd(pairs: list[tuple[str, int]]) -> str:
    total = 0.0
    for who, t in pairs:
        p = price(who)
        if p is None:
            return "US$ unknown"
        total += t * p / 1e6
    return f"US${total:.2f}"


def estimate(rv: Review) -> tuple[int, str, list[tuple[str, int]]]:
    tot = rv.totals()
    if tot:
        e = round(sum(tot.values()) / len(tot))
        pairs = [(w, round(t / len(tot))) for r in tot for w, t in rv.usage[r]]
        return e, f"average of {len(tot)} rounds", pairs
    d = conf("review_round_tokens")
    e = int(d) if NUM_RE.fullmatch(d) else DEFAULT_ROUND
    return e, "review_round_tokens default, no round recorded yet", []


def recommend(rv: Review, tier: int) -> tuple[str, str]:
    if rv.findings:
        last = rv.findings[max(rv.findings)]
        if last["critical"] + last["high"] > 0:
            return "CONTINUE", "rule: critical/high in the last round"
        if tier == 4 and last["medium"] > 0 and last["classes"] & RISK:
            return "CONTINUE", "rule: tier 4 medium+ in a risk class"
    if rv.unverified:
        return "CONTINUE", "rule: unverified fixes"
    if rv.findings:
        rs = sorted(rv.findings)
        last = rv.findings[rs[-1]]
        counts = [sum(rv.findings[r][k] for k in SEVS) for r in rs]
        if last["critical"] + last["high"] + last["medium"] == 0 and len(counts) >= 3 \
                and counts[-3] > counts[-2] > counts[-1]:
            return "STOP", "rule: converging, low/nit only"
    return "ONE MORE ROUND, then reassess", "rule: none of the above"


def kfmt(n: int) -> str:
    return f"{round(n / 1000)}k"


def this_round(rv: Review) -> str:
    if not rv.findings:
        return "no findings recorded"
    last = rv.findings[max(rv.findings)]
    parts = [f"{k} {last[k]}" for k in SEVS if last[k]]
    return " · ".join(parts) or "no findings"


def trend(rv: Review) -> str:
    return "→".join(str(sum(rv.findings[r][k] for k in SEVS)) for r in sorted(rv.findings)) or "—"


def prompt(change: str, tier: int, rv: Review, b: int, e: int, epairs) -> list[str]:
    allpairs = [p for r in sorted(rv.usage) for p in rv.usage[r]]
    worst = sorted(rv.opens, key=lambda o: SEVS.index(o[0]) if o[0] in SEVS else 9)
    rec, why = recommend(rv, tier)
    head = "Recommend 1 more round" + (", then reassess" if rec.startswith("ONE MORE") else "")
    return [f"⏸ Review budget used up: {change}",
            f"Used {kfmt(rv.used())} tok ({usd(allpairs)}) / cap {kfmt(b)}; next round ~{kfmt(e)} ({usd(epairs) if epairs else 'US$ unknown'})",
            f"This round: {this_round(rv)}   trend {trend(rv)}",
            f"Most severe: {worst[0][0]}: {worst[0][1]}" if worst else "Most severe: none recorded",
            f"{head}: {why}",
            "Reply \"continue\", \"continue until converged, cap N k\" or \"stop\"; no reply = keep working on other tasks, asked again at the end."]


def summary(rv: Review, e: int, epairs) -> str:
    return f"this round {this_round(rv)}, next round ~{kfmt(e)} tok ({usd(epairs) if epairs else 'US$ unknown'})"


BACKLOG_AUTO = os.path.join(".ant", "work", ".backlog-auto")


def auto_items() -> list[list[str]]:
    try:
        text = read(BACKLOG_AUTO)
    except FileNotFoundError:
        return []
    except OSError as e:  # named, never read through a link or whole
        return [[".ant/work/.backlog-auto", f"unreadable, not shown ({why(e)})", "?"]]
    return [[clean(x) for x in l.split("\t")] + ["", "", ""] for l in text.split("\n") if l.strip()]


def backlog_target() -> tuple[str, str]:
    """The backlog file (relative to the root) and why it is refused ("" when not).
    A symbolic link is followed: what it points at must be in the repository too."""
    path = os.environ.get("ANT_BACKLOG_FILE") or os.path.join("docs", "backlog.md")
    top = os.path.realpath(".")
    full = os.path.realpath(os.path.join(top, path))
    if os.path.isabs(path) or not full.startswith(top + os.sep):
        return path, "it is outside the repository"
    if ".git" in os.path.relpath(full, top).split(os.sep):
        return path, "it is inside .git"
    if os.path.exists(full) and not os.path.isfile(full):
        return path, "it is not a file"
    return os.path.relpath(full, top), ""


def auto_stop(change: str, rv: Review, why: str) -> int:
    path, refused = backlog_target()
    if refused:
        print(f"ant review plan: FAILED (the backlog, backlog={clean(path)}, is refused: {refused} -- nothing written; set backlog= to a file in this repository)")
        return 1
    prio = os.environ.get("ANT_BACKLOG_PRIO", "")
    prio = prio if re.fullmatch(r"[A-Za-z0-9_-]{1,16}", prio) else "P4"
    try:
        existing = read(path, cap=BACKLOG_MAX) if os.path.lexists(path) else ""
    except OSError as e:
        print(f"ant review plan: FAILED (the backlog, {clean(path)}, could not be read: {why(e)} -- nothing written)")
        return 1
    n0 = existing.count("\n") + (0 if existing.endswith("\n") or not existing else 1)
    entries = [f"- `{prio}` **{x}** (review of {change}, {sev}) -- known limit left by a review stopped at its budget ({why})" for sev, x in rv.opens]
    if entries:
        write(path, ("\n" if existing and not existing.endswith("\n") else "") + "\n".join(entries) + "\n", append=True)
        write(BACKLOG_AUTO, "".join(f"{change}\t{x}\t{sev}\n" for sev, x in rv.opens), append=True)
    rv.insert_header(f"- budget stop: auto (recommendation STOP, {why}) {today()}")
    print(f"Review budget used up: {change} has {len(rv.opens)} low-risk finding(s) left, added to the backlog ({path} L{n0 + 1}); carrying on.")
    return 0


def pendings() -> list[tuple[str, str, str]]:
    out = []
    base = os.path.join(".ant", "work")
    if work_state() or not os.path.isdir(base):
        return out
    total = 0
    for c in sorted(os.listdir(base)):
        p = os.path.join(base, c, "review-pending.md")
        if NAME_RE.fullmatch(c) and os.path.lexists(p):
            try:
                if total > PENDING_TOTAL:
                    raise OSError(f"{p}: past the {PENDING_TOTAL >> 20} MiB read for all parked reviews")
                t = read(p)
                total += len(t)
            except OSError as e:  # asked about, never read through a link or whole
                t = f"- status: {AWAIT}\n- summary: unreadable ({why(e)})\n"
            st = AWAIT if f"- status: {AWAIT}" in t else RESUME
            m = re.search(r"^- summary: (.*)$", t, re.M)
            # Kept: the summary line (cut) and a digest for the decision state -- never the text.
            out.append((c, st, (f"- summary: {m.group(1)[:300]}\n" if m else "") + hashlib.sha256(t.encode()).hexdigest()))
    return out


def state_hash(items) -> str:
    extra = "".join("\t".join(i) for i in auto_items())
    return hashlib.sha256(("".join(c + t for c, s, t in items if s == AWAIT) + extra).encode()).hexdigest()


def mark_reminded() -> None:
    items = pendings()
    if any(s == AWAIT for _, s, _ in items) or auto_items():
        try:
            write(os.path.join(".ant", "work", ".pending-reminded"), state_hash(items))
        except OSError:
            pass


def reminder_lines() -> list[str]:
    items = auto_items()
    aw = [(c, t) for c, s, t in pendings() if s == AWAIT]
    if not items and not aw:
        return []
    out = ["Pending"]
    if items:
        out.append(f"Added to the backlog ({len(items)})")
        out += [f"  {i}. {it[0]}: {it[1]} ({it[2]})" for i, it in enumerate(items, 1)]
    if aw:
        out.append(f"Reviews recommended to continue ({len(aw)})")
        for i, (c, t) in enumerate(aw, 1):
            m = re.search(r"^- summary: (.*)$", t, re.M)
            out.append(f"  {i}. {c}: {clean(m.group(1)) if m else 'see ant pending'}")
    out.append("Reply \"continue 1\" or \"continue all\"; if not needed, reply \"skip\".")
    return out


def shown() -> None:
    try:
        write(BACKLOG_AUTO + ".shown", read(BACKLOG_AUTO), append=True)
        os.unlink(BACKLOG_AUTO)
    except OSError:  # absent, or not a regular file of this repository: left as it is
        pass
    mark_reminded()


def write_pending(change: str, tier: int, rv: Review, b: int, e: int, rec: tuple[str, str], summ: str) -> None:
    bsha = base_of(change)
    tot = rv.totals()
    lines = [f"# Review paused: {change}", "",
             f"- status: {AWAIT}", f"- tier: {tier}", f"- rounds done: {rv.rounds}",
             "- usage: " + ("; ".join(f"round {r} = {t} tok" for r, t in tot.items()) or "none recorded"),
             f"- used: {rv.used()} tok", f"- budget: {b} tok", f"- next round estimate: {e} tok"]
    lines += [f"- open: {s}: {t}" for s, t in rv.opens] or ["- open: none recorded"]
    lines += [f"- unverified fixes: {rv.unverified or 'none'}",
              f"- reviewed range: {clean(bsha)}..{worktree_tree()}",
              f"- recommendation: {rec[0]} -- {rec[1]}", f"- summary: {summ}", f"- parked: {now()}"]
    write(os.path.join(work(change), "review-pending.md"), "\n".join(lines) + "\n")


def autocontinue(tier: int, rv: Review) -> str | None:
    v = conf(f"review_autocontinue_tier{tier}")
    m = re.fullmatch(r"(\d{1,3}):(critical|high|medium|any)", v)
    if not m or rv.autos >= int(m.group(1)) or not rv.findings:
        return None
    last = rv.findings[max(rv.findings)]
    need = {"critical": ["critical"], "high": ["critical", "high"], "medium": ["critical", "high", "medium"], "any": SEVS}[m.group(2)]
    return v if sum(last[k] for k in need) > 0 else None


def set_aside(p: str, how: str) -> None:
    if os.path.isfile(p):
        os.replace(p, p.replace("review-pending.md", f"review-pending.{how}.md"))


def check(change: str, tier: int, resuming: bool = False) -> int:
    rv = Review(change)
    p = os.path.join(work(change), "review-pending.md")
    b, line = budget(tier, change)
    print("  " + line)
    if b is None:  # N-review-budget-001: no budget, no ceiling
        if resuming:
            set_aside(p, "resumed")
        return 0
    if rv.raises:
        print(f"  raised: +{rv.raises} tok (budget raise / autocontinue lines in review.md)")
    b += rv.raises
    e, how, epairs = estimate(rv)
    used = rv.used()
    print(f"  used: {used} tok; remaining: {b - used} tok; next round estimate: {e} tok ({how})")
    if os.path.isfile(p) and not resuming and f"- status: {AWAIT}" in read(p):
        for l in prompt(change, tier, rv, b, e, epairs):
            print(l)
        print("over budget: operator approval needed")
        print("review paused: operator decision pending")
        return 3
    if rv.stop:
        print("  budget stop recorded in review.md: no further round")
        set_aside(p, "resumed")
        return 0
    if used + e <= b:
        set_aside(p, "resumed")
        return 0
    ac = autocontinue(tier, rv)
    if ac and not resuming:
        rv.insert_header(f"- autocontinue: +{e} tok (review_autocontinue_tier{tier}={ac}) ({today()})")
        print(f"  autocontinue: one round pre-authorised by review_autocontinue_tier{tier}={ac}; recorded in review.md")
        return 0
    rec = recommend(rv, tier)
    print(f"  recommendation: {rec[0]} -- {rec[1]}")
    if rec[0] == "STOP" and not resuming:
        return auto_stop(change, rv, rec[1])
    write_pending(change, tier, rv, b, e, rec, summary(rv, e, epairs))
    for l in prompt(change, tier, rv, b, e, epairs):
        print(l)
    print("over budget: operator approval needed")
    print("review paused: operator decision pending")
    return 3


def cmd_evidence(change: str, tier: int) -> int:
    """Lines for ant evidence: "row <text>" and "bad <why>"; nothing without a budget."""
    rv = Review(change)
    b, _ = budget(tier, change)
    if b is None:
        return 0
    bad = [f"round {r} has no usage line -- \"- round {r}: <who> <tokens> tok\" in review.md"
           for r in range(1, rv.rounds + 1) if r not in rv.usage]
    if rv.rounds_lines > 1:
        bad.append(f"review.md has {rv.rounds_lines} \"- rounds:\" lines in its header -- keep one")
    b += rv.raises
    used = rv.used()
    # The first override line, its words cleaned, the key in ASCII: what the report names is what
    # counts (review CD r3: an empty first line, a zero-width word or a look-alike key passed unnamed).
    ovs = [m for m in (re.match(r"^- budget override:(.*)$", l, re.I | re.A) for l in rv.text.split("\n## ")[0].split("\n")) if m]
    override = clean(ovs[0].group(1)).strip() if ovs else ""
    if used > b and not override and not rv.stop:
        bad.append(f"the review used {used} tok, over its budget of {b} tok -- the operator's words go in \"- budget override: <words> (<date>)\"")
    print(f"row used {used} of {b} tok")
    if override:
        print(f"override {override}")
    if rv.stop:
        print(f"stop {rv.stop}")
    if rv.raise_items:
        print("raise " + "; ".join(rv.raise_items))
    for x in bad:
        print(f"bad {x}")
    return 1 if bad else 0


def tier_of(change: str) -> int:
    try:
        m = re.search(r"^- tier: ([34])$", read(os.path.join(work(change), "review-pending.md")), re.M)
        return int(m.group(1)) if m else 3
    except OSError:
        return 3


def cmd_decide(argv: list[str]) -> int:
    use = "ant review decide <change> continue [--rounds N] [--budget +N] --by \"<words>\" | stop --by \"<words>\" | skip"
    if len(argv) < 2:
        print(use, file=sys.stderr)
        return 2
    change, verb, rest = argv[0], argv[1], argv[2:]
    if NAME_RE.fullmatch(change) is None:
        print(f"ant review decide: '{clean(change)[:40]}' is not a change name", file=sys.stderr)
        return 2
    by, rounds, plus = "", 1, None
    i = 0
    while i < len(rest):
        if rest[i] == "--by" and i + 1 < len(rest):
            by = clean(rest[i + 1]).strip(); i += 2
        elif rest[i] == "--rounds" and i + 1 < len(rest) and re.fullmatch(r"[1-9]\d?", rest[i + 1]):
            rounds = int(rest[i + 1]); i += 2
        elif rest[i] == "--budget" and i + 1 < len(rest) and re.fullmatch(r"\+?[1-9]\d{0,9}", rest[i + 1]):
            plus = int(rest[i + 1].lstrip("+")); i += 2
        else:
            print(f"ant review decide: bad argument '{clean(rest[i])[:40]}' -- {use}", file=sys.stderr)
            return 2
    if verb not in ("continue", "stop", "skip"):
        print(use, file=sys.stderr)
        return 2
    p = os.path.join(work(change), "review-pending.md")
    if not os.path.isfile(p):
        print(f"ant review decide: FAILED (no review of {change} is parked)")
        return 1
    if verb != "skip" and not by:
        print(f"ant review decide: FAILED ({verb} needs --by \"<the operator's words>\")")
        return 1
    t = read(p)
    rv = Review(change)
    if verb == "skip":
        write(p, f"- decision: skip ({now()})\n", append=True)
        print(f"ant review decide: skip -- {change} stays parked; asked again at the end")
        return 0
    words = by.replace('"', "'")
    if verb == "continue":
        e, _, _ = estimate(rv)
        add = plus if plus is not None else rounds * e
        rv.insert_header(f"- budget raise: +{add} tok by \"{words}\" ({today()})")
        t = t.replace(f"- status: {AWAIT}", f"- status: {RESUME}") + f"- decision: continue +{add} tok by \"{words}\" ({now()})\n"
        write(p, t)
        print(f"ant review decide: continue -- budget +{add} tok; ant review resume {change} after the current task")
        return 0
    rv.insert_header(f"- budget stop: {words} ({today()})")
    lines = rv.text.split("\n")
    at = next((i for i, l in enumerate(lines) if re.match(r"^## Consider\s*$", l)), None)
    known = [f"- known limit (budget stop): {s}: {x}" for s, x in rv.opens]
    if known:
        if at is None:
            lines += ["", "## Consider"] + known
        else:
            lines[at + 1:at + 1] = known
        write(rv.path, "\n".join(lines))
    set_aside(p, "stopped")
    print(f"  unverified fixes: {rv.unverified or 'none'}")
    for s, x in rv.opens:
        print(f"- **{x}** (review of {change}, {s}) -- known limit from a review stopped at its budget")
    print(f"ant review decide: stop -- {len(known)} open finding(s) recorded as known limits; ant evidence {change} may pass")
    return 0


def cmd_resume(change: str) -> int:
    if not NAME_RE.fullmatch(change):
        print(f"ant review resume: '{clean(change)[:40]}' is not a change name", file=sys.stderr)
        return 2
    p = os.path.join(work(change), "review-pending.md")
    if not os.path.isfile(p):
        print(f"ant review resume: FAILED (no review of {change} is parked)")
        return 1
    t = read(p)
    if f"- status: {RESUME}" not in t:
        print(f"ant review resume: FAILED ({change} awaits the operator's decision -- ant pending)")
        return 1
    rng = re.search(r"^- reviewed range: \S+\.\.([0-9a-f]{40})$", t, re.M)
    rc = check(change, tier_of(change), resuming=True)
    if rc:
        return rc
    rv = Review(change)
    if rng:
        print(f"  send: git diff {rng.group(1)} -- (the delta since the last round), with the open findings:")
    for s, x in rv.opens:
        print(f"    - {s}: {x}")
    print(f"ant review resume: OK ({change}: round {rv.rounds + 1}, taken now that the current task is done)")
    return 0


def cmd_hook() -> int:
    """S-review-budget-009: the Stop hook. Off unless review_stop_hook=on."""
    try:
        data = json.loads(sys.stdin.read() or "{}")
    except ValueError:
        return 0
    if not isinstance(data, dict) or data.get("stop_hook_active"):
        return 0
    cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else os.getcwd()
    try:
        os.chdir(cwd)
    except OSError:
        return 0
    top = root()
    if not top:
        return 0
    os.chdir(top)
    if conf("review_stop_hook") != "on" or work_state():
        return 0
    items = pendings()
    lines = reminder_lines()
    if not lines:
        return 0
    try:
        if read(os.path.join(".ant", "work", ".pending-reminded")).strip() == state_hash(items):
            return 0
    except OSError:
        pass
    shown()
    print(json.dumps({"decision": "block", "reason": "ask the operator about parked reviews (ant pending) -- render this in the user's language; no answer means skip:\n" + "\n".join(lines)}))
    return 0


def cmd_pending() -> int:
    ws = work_state()
    if ws:
        print(f"ant pending: FAILED ({ws} -- nothing under it read or written)")
        return 1
    items = pendings()
    aw = [c for c, s, _ in items if s == AWAIT]
    ap = [c for c, s, _ in items if s == RESUME]
    lines = reminder_lines()
    for l in lines:
        print(l)
    if lines:
        shown()
    for c in ap:
        print(f"  approved, not resumed: {c} -- ant review resume {c} after the current task")
    print(f"ant pending: {len(aw)} awaiting a decision, {len(ap)} approved to resume")
    return 0


def main(argv: list[str]) -> int:
    if argv[:2] == ["pending", "--hook"]:
        try:
            return cmd_hook()
        except OSError:  # the hook lets the stop through
            return 0
    try:
        return dispatch(argv)
    except OSError as e:
        print(f"ant review budget: FAILED ({why(e)})")
        return 1


def dispatch(argv: list[str]) -> int:
    top = root()
    if not top:
        print("ant review budget: not in a git repository", file=sys.stderr)
        return 2
    os.chdir(top)
    c, rest = (argv[0], argv[1:]) if argv else ("", [])
    if c in ("plan", "evidence") and len(rest) == 2 and NAME_RE.fullmatch(rest[0]) and rest[1] in ("3", "4"):
        return check(rest[0], int(rest[1])) if c == "plan" else cmd_evidence(rest[0], int(rest[1]))
    if c == "decide":
        return cmd_decide(rest)
    if c == "resume" and len(rest) == 1:
        return cmd_resume(rest[0])
    if c == "pending" and not rest:
        return cmd_pending()
    if c == "reminder" and not rest:
        if work_state():
            return 0
        lines = reminder_lines()
        for l in lines:
            print(l)
        if lines:
            shown()
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
