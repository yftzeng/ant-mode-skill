#!/usr/bin/env python3
# Part of the ant-mode kit -- the last line is the verdict.
"""A backlog's ranking numbers, derived from its entries, never retyped by hand.

A backlog often opens with a summary line ("Open items: 42 -- P0 0 / P1 5 /
...") and a few ranking tables, all copied by hand from entries that change
every day. A hand-kept count drifts, and it drifts one way: it shows fewer
open items than there are, which reads as "the problem got smaller", and
every number in a drifted table still looks plausible. So the entries are the
only truth and the tables are a projection: check() names every place where
the two disagree. Labels are not checked (a person abbreviates them); numbers
are.

What a repo writes its own way is a key in .ant/config (the KEYS table below,
the ant-mode reference references/backlog.md, `ant backlog config`). With no
key set it reads this layout:

    - `P1` **Short heading** (where) -- one line of description

An entry is open when it starts with a priority in backticks and is not
struck through (`- ~~`P1`...`), and no closed marker (backlog_closed_re=)
follows the priority. Headings (`#` to `######`) group entries.

Library (used by `ant backlog` and by a repo's own lint): open_items, counts,
declared, check, plans, plan_progress, history_done, tasks, task_lines, plans_md, section_pairs, time_blocked,
deployed_shas,
stale_deploy_markers, unjudgeable_deploy_claims, load_config, active. They
take text, not files, and what needs git or a clock (is_ancestor, today) is
passed in, so their tests need neither. Each takes cfg=; without it the
active config is read once from the repo's .ant/config.

Command (`ant backlog` runs it; a repo's gate may run its vendored copy
without the plugin). The last line is the verdict, the exit status matches:
    python3 scripts/_backlog_ranking.py [--root DIR] facts [--pri P0,P1] [--today YYYY-MM-DD] [--since D] [--plans|--tasks|--plans-md [--lang L]]
    python3 scripts/_backlog_ranking.py [--root DIR] check [--deployed SHA]
    python3 scripts/_backlog_ranking.py [--root DIR] config
--no-config (before the subcommand) reads the defaults only, never
.ant/config: `ant backlog` passes it in a repository the user has not trusted.
Exit: 0 consistent / printed; 1 drift, a dangling citation over the
baseline, or a backlog configured and missing; 2 usage or a key that does
not compile.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from datetime import date, datetime, timedelta
from pathlib import Path
from typing import Callable, Iterable

# Every key, its default, and what it means. One table: `config` prints it,
# the reference documents it, and a key not listed here is not read.
KEYS: list[tuple[str, str, str]] = [
    ("backlog", "docs/backlog.md",
     "the backlog file, relative to the repo root; a file git tracks"),
    ("backlog_priorities", "P0 P1 P2 P3 P4",
     "the priority scale, highest first, space separated"),
    ("backlog_item_re", "",
     "an entry line: group 1 the priority, group 2 the rest of the line "
     "(empty: ^\\s*[-*] `(<a priority>)`(.*)$ from the scale)"),
    ("backlog_closed_re", r"^~|^\W{0,4}\((?i:fixed|done)\b",
     "searched in the rest of an entry line: a match means not open"),
    ("backlog_summary_re", r"(?i)\bopen items\W{0,4}(?P<n>\d+)",
     "the summary line: group n (or 1) is the declared total; the per-priority "
     "counts are read after it, up to the next blank line"),
    ("backlog_summary_item_re", "",
     "one per-priority count after the summary: groups (priority, number) "
     "(empty: `<priority>` then the number, bold allowed)"),
    ("backlog_tables", "",
     "ranking tables to check, space separated <id>=<kind>:<priority>[,<priority>]; "
     "kind count (the heading states the open count), bands (the heading count "
     "and the band rows' sum), top (the heading states covered and universe, "
     "the rows are the top sections); empty: none"),
    ("backlog_count_re", r"(?<!\d)\*{0,2}(?P<n>\d+)\*{0,2} (?:open )?items?\b",
     "the count in a count or bands table's heading: group n (or 1)"),
    ("backlog_top_re", r"(?P<covered>\d+)\*{0,2} of \*{0,2}(?P<universe>\d+)",
     "a top table's heading: groups covered and universe"),
    ("backlog_band_re", r"^\|\s*\*{0,2}[A-Z]\*{0,2}\s*\|[^|]*\|\s*\*{0,2}(\d+)\*{0,2}\s*\|",
     "a band row in a bands table: group 1 its count"),
    ("backlog_clock", "⏰",
     "the mark of a time-gated entry; its latest ISO date is the gate"),
    ("backlog_deployed_re", r"(?i)(?<!not )\bdeployed `([0-9a-f]{7,40})`",
     "a deploy record in the file: group 1 the commit deployed"),
    ("backlog_undeployed_re", r"(?i)\b(?:not (?:yet )?deployed|never deployed|undeployed)\b",
     "a claim that a fix is not deployed yet"),
    ("backlog_quote_re", r'"[^"\n]*"|“[^“”\n]*”',
     "quoted text: a claim inside quotes is talk about the words, not a claim "
     "(empty: no quotes)"),
    ("backlog_dangling_baseline", "0",
     "how many cited commits HEAD cannot reach are tolerated (a ratchet: lower "
     "it, never raise it without saying which citation and why)"),
    ("backlog_lang", "en",
     "the language of the rendered table and timeline: en, zh-TW or zh-CN"),
    ("backlog_plan_re", r"`plan:([a-z0-9][a-z0-9._-]{0,39}(?:,[a-z0-9][a-z0-9._-]{0,39})*)`",
     "a plan tag on an entry line: group 1 the plan names, comma separated; "
     "an open entry with none belongs to the plan default"),
    ("backlog_plan_decl_re",
     r"^\s*[-*] plan `(?P<name>[a-z0-9][a-z0-9._-]{0,39})` rank (?P<rank>\d{1,4})(?: -- (?P<file>\S+))?",
     "a plan declaration line: named groups name and rank, optional file "
     "(the plan's own document, named and never opened)"),
    ("backlog_low_re", r"審查 LOW|\breview LOW\b",
     "S-backlog-024: an open entry whose bold title (else its text) matches is "
     "not real work (empty: no title is)"),
    ("backlog_low_pri", "P3 P4",
     "S-backlog-024: priorities whose open entries are not real work, space "
     "separated (empty: none; a default one not on the scale is ignored)"),
    ("backlog_trust_re", r"(?i)trust[ -]boundary|\btier[ -]?4\b|信任邊界",
     "S-backlog-024: an entry with a line that matches is real work, whatever "
     "else it is (empty: none)"),
]
DEFAULTS = {k: v for k, v, _ in KEYS}
KINDS = ("count", "bands", "top")

HEAD = re.compile(r"^(#{1,6}) (.+)$")
SHA = re.compile(r"`([0-9a-f]{7,40})`")
#: Dates are ISO only: "next month" has no value to compare, and guessing one
#: is deciding the user's deadline for them.
ISO = re.compile(r"\b(20\d\d)-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])\b")


class ConfigError(ValueError):
    """A key that does not compile or does not parse; the message names it."""


class Table:
    def __init__(self, tid: str, kind: str, prios: tuple[str, ...]):
        self.id, self.kind, self.prios = tid, kind, prios

    def __repr__(self) -> str:
        return f"{self.id}={self.kind}:{','.join(self.prios)}"


def _rx(key: str, pattern: str, flags: int = 0) -> re.Pattern:
    try:
        return re.compile(pattern, flags)
    except re.error as e:
        raise ConfigError(f"{key}= does not compile: {e}") from None


def _num(m: re.Match, name: str) -> int:
    """Group `name` when the pattern names it, else group 1."""
    return int(m.group(name) if name in m.re.groupindex else m.group(1))


class Config:
    """The effective settings: .ant/config's backlog keys over the defaults."""

    def __init__(self, values: dict[str, str] | None = None, root: Path | None = None):
        given = dict(values or {})
        unknown = sorted(k for k in given if k not in DEFAULTS)
        if unknown:
            raise ConfigError(f"{'=, '.join(unknown)}= is not a backlog key (`ant backlog config` lists them)")
        self.set_keys = frozenset(given)
        self.config_read = True
        v = {**DEFAULTS, **given}
        self.values, self.root = v, root
        self.path = v["backlog"]
        self.priorities = tuple(v["backlog_priorities"].split())
        if not self.priorities:
            raise ConfigError("backlog_priorities= is empty")
        if len(set(self.priorities)) != len(self.priorities):
            raise ConfigError("backlog_priorities= names a priority twice")
        alt = "|".join(re.escape(p) for p in self.priorities)
        self.item = _rx("backlog_item_re", v["backlog_item_re"] or rf"^\s*[-*] `({alt})`(.*)$")
        if self.item.groups < 2:
            raise ConfigError("backlog_item_re= needs two groups: the priority and the rest")
        self.closed = _rx("backlog_closed_re", v["backlog_closed_re"]) if v["backlog_closed_re"] else None
        self.summary = _rx("backlog_summary_re", v["backlog_summary_re"], re.M) if v["backlog_summary_re"] else None
        self.summary_item = _rx("backlog_summary_item_re",
                                v["backlog_summary_item_re"] or rf"`({alt})` \*{{0,2}}(\d+)")
        if self.summary_item.groups < 2:
            raise ConfigError("backlog_summary_item_re= needs two groups: the priority and the number")
        self.tables = self._tables(v["backlog_tables"])
        self.count = _rx("backlog_count_re", v["backlog_count_re"])
        self.top = _rx("backlog_top_re", v["backlog_top_re"])
        if not {"covered", "universe"} <= set(self.top.groupindex):
            raise ConfigError("backlog_top_re= needs the named groups covered and universe")
        self.band = _rx("backlog_band_re", v["backlog_band_re"], re.M)
        self.clock = v["backlog_clock"]
        self.deployed = _rx("backlog_deployed_re", v["backlog_deployed_re"])
        self.undeployed = _rx("backlog_undeployed_re", v["backlog_undeployed_re"])
        self.quote = _rx("backlog_quote_re", v["backlog_quote_re"]) if v["backlog_quote_re"] else None
        b = v["backlog_dangling_baseline"]
        if not re.fullmatch(r"\d{1,6}", b):
            raise ConfigError(f"backlog_dangling_baseline={b} is not a whole number")
        self.baseline = int(b)
        if v["backlog_lang"] not in ("en", "zh-TW", "zh-CN"):
            raise ConfigError(f"backlog_lang={v['backlog_lang']} is not en, zh-TW or zh-CN")
        self.lang = v["backlog_lang"]
        self.plan = _rx("backlog_plan_re", v["backlog_plan_re"])
        if self.plan.groups < 1:
            raise ConfigError("backlog_plan_re= needs a group: the plan names, comma separated")
        self.plan_decl = _rx("backlog_plan_decl_re", v["backlog_plan_decl_re"])
        if not {"name", "rank"} <= set(self.plan_decl.groupindex):
            raise ConfigError("backlog_plan_decl_re= needs the named groups name and rank")
        self.low = _rx("backlog_low_re", v["backlog_low_re"]) if v["backlog_low_re"] else None
        self.trust = _rx("backlog_trust_re", v["backlog_trust_re"]) if v["backlog_trust_re"] else None
        low_pri = v["backlog_low_pri"].split()
        off = [p for p in low_pri if p not in self.priorities]
        if off and "backlog_low_pri" in given:
            raise ConfigError(f"backlog_low_pri=: {', '.join(off)} not in backlog_priorities=")
        self.low_pri = frozenset(p for p in low_pri if p in self.priorities)

    def _tables(self, spec: str) -> list[Table]:
        out, seen = [], set()
        for word in spec.split():
            m = re.fullmatch(r"([^\s=]+)=([a-z]+):(\S+)", word)
            if not m:
                raise ConfigError(f"backlog_tables=: '{word}' is not <id>=<kind>:<priority>[,<priority>]")
            tid, kind, prios = m.group(1), m.group(2), tuple(m.group(3).split(","))
            if kind not in KINDS:
                raise ConfigError(f"backlog_tables=: '{word}': kind {kind} is not count, bands or top")
            bad = [p for p in prios if p not in self.priorities]
            if bad:
                raise ConfigError(f"backlog_tables=: '{word}': {', '.join(bad)} not in backlog_priorities=")
            if tid in seen:
                raise ConfigError(f"backlog_tables=: table {tid} is listed twice")
            seen.add(tid)
            out.append(Table(tid, kind, prios))
        return out

    def is_open(self, rest: str) -> bool:
        return not (self.closed and self.closed.search(rest))

    def backlog_file(self) -> Path:
        p = Path(self.path)
        return p if p.is_absolute() or self.root is None else self.root / p


def read_conf(path: Path) -> dict[str, str]:
    """The backlog_* keys of a .ant/config file: key=value, first match wins,
    trailing whitespace dropped (a regex that ends in a space is a typo far
    more often than a choice)."""
    out: dict[str, str] = {}
    try:
        # A regular file only, read bounded: a committed link to /dev/zero or
        # a FIFO is no config, and holds nothing (review B r7); one over 1 MiB
        # is refused whole, never cut inside a character (review B r8).
        if not path.is_file():
            return out
        with path.open("rb") as fh:
            data = fh.read((1 << 20) + 1)
        if len(data) > 1 << 20:
            raise ConfigError(".ant/config is over 1 MiB")
        text = data.decode("utf-8")
    except OSError:
        return out
    except UnicodeDecodeError:
        raise ConfigError(".ant/config is not UTF-8") from None
    for line in text.splitlines():
        k, sep, v = line.partition("=")
        # Every backlog* key, known or not: a misspelt key read as "unset"
        # would quietly fall back to a default; Config names it instead.
        if sep and re.fullmatch(r"backlog(_[a-z_]+)?", k) and k not in out:
            out[k] = v.rstrip()
    return out


def find_root(start: str | None = None) -> Path | None:
    """The repo whose .ant/config applies. A vendored copy (scripts/ in the
    repo) answers for its own repo; otherwise walk up from the working
    directory to the first .ant/config or .git, never past it."""
    here = Path(__file__).resolve().parent.parent
    if (here / ".ant" / "config").is_file():
        return here
    p = Path(start or os.getcwd()).resolve()
    for d in (p, *p.parents):
        if (d / ".ant" / "config").is_file() or (d / ".git").exists():
            return d
    return None


# --no-config clears it for the length of main()'s call: the sibling citation
# module loads a config when it is first imported, and must not open an
# untrusted one either (review B r7). A sibling first imported during such a
# call keeps the defaults it loaded then.
_READ_CONFIG = True


def load_config(root: Path | str | None = None, read: bool | None = None) -> Config:
    """read=False (--no-config): the defaults only, .ant/config not opened --
    `ant backlog` in a repository the user has not trusted."""
    if read is None:
        read = _READ_CONFIG
    r = Path(root) if root is not None else find_root()
    vals = read_conf(r / ".ant" / "config") if r is not None and read else {}
    c = Config(vals, r)
    c.config_read = read
    return c


_ACTIVE: Config | None = None


def active() -> Config:
    global _ACTIVE
    if _ACTIVE is None:
        _ACTIVE = load_config()
    return _ACTIVE


# ── counting ─────────────────────────────────────────────────────────────────


def open_items(text: str, cfg: Config | None = None) -> list[tuple[int, str, str]]:
    """(line number, priority, nearest heading above). The third value is the
    heading, not the entry: read the entry by its line number."""
    c = cfg or active()
    head, out = "", []
    for lineno, line in enumerate(text.split("\n"), 1):
        m = HEAD.match(line)
        if m:
            head = m.group(2).strip()
            continue
        m = c.item.match(line)
        if m and c.is_open(m.group(2)):
            out.append((lineno, m.group(1), head))
    return out


def counts(text: str, cfg: Config | None = None) -> dict[str, int]:
    """Open entries per priority of the scale. An entry whose priority is not
    on the scale (a custom backlog_item_re) is not counted here; check() names it."""
    c = cfg or active()
    out = {p: 0 for p in c.priorities}
    for _, pri, _ in open_items(text, c):
        if pri in out:
            out[pri] += 1
    return out


def section_pairs(text: str, prios: Iterable[str] | None = None,
                  cfg: Config | None = None) -> list[tuple[int, ...]]:
    """Per heading, the open count of each priority in `prios`, largest total
    first -- what a top table's "top N sections" claims to list. Default
    prios: the first top table's, else the last two of the scale."""
    c = cfg or active()
    if prios is None:
        top = [t for t in c.tables if t.kind == "top"]
        prios = top[0].prios if top else c.priorities[-2:]
    prios = tuple(prios)
    per: dict[str, list[int]] = {}
    for _, pri, head in open_items(text, c):
        if pri in prios:
            per.setdefault(head, [0] * len(prios))[prios.index(pri)] += 1
    return sorted((tuple(v) for v in per.values()),
                  key=lambda t: (-sum(t), *(-x for x in t)))


def _slice(text: str, tid: str) -> tuple[str, int]:
    """A table's section: its heading line up to the next heading of the same
    or a higher level, and where its id ends in the heading line."""
    m = re.search(rf"^(#{{1,6}}) {re.escape(tid)}(?=[\s:.,(]|$)", text, re.M)
    if not m:
        return "", 0
    level = len(m.group(1))
    nxt = re.search(rf"^#{{1,{level}}} ", text[m.end():], re.M)
    end = m.end() + nxt.start() if nxt else len(text)
    return text[m.start():end], m.end() - m.start()


def declared(text: str, cfg: Config | None = None) -> dict:
    r"""What the summary and the tables claim. A number not found is absent,
    never 0: absent and zero are different claims. Bold (``**``) around a
    number is tolerated everywhere -- emphasis is everyday editing, and a
    reader that skipped a bolded number would silently count one row fewer.
    """
    c = cfg or active()
    d: dict = {}
    if c.summary:
        m = c.summary.search(text)
        if m:
            d["total"] = _num(m, "n")
            tail = text[m.end():]
            stop = re.search(r"\n>\s*\n|\n\s*\n", tail)
            chunk = tail[: stop.start()] if stop else tail
            by: dict[str, int] = {}
            for pm in c.summary_item.finditer(chunk):
                by.setdefault(pm.group(1), int(pm.group(2)))
            if by:
                d["summary"] = by
    tables: dict[str, dict] = {}
    for t in c.tables:
        sec, idend = _slice(text, t.id)
        if not sec:
            continue
        heading = sec.split("\n", 1)[0][idend:]
        e: dict = {}
        if t.kind in ("count", "bands"):
            m = c.count.search(heading)
            if m:
                e["count"] = _num(m, "n")
        if t.kind == "bands":
            e["bands"] = [_num(b, "n") for b in c.band.finditer(sec)]
        if t.kind == "top":
            m = c.top.search(heading)
            if m:
                e["universe"], e["covered"] = int(m.group("universe")), int(m.group("covered"))
            n = r"\s*\*{0,2}(\d+)\*{0,2}\s*\|"
            row = re.compile(r"^\|[^|\n]+\|" + n * (len(t.prios) + 1), re.M)
            e["rows"] = [tuple(int(x) for x in rm.groups()) for rm in row.finditer(sec)]
        tables[t.id] = e
    if tables:
        d["tables"] = tables
    return d


DEFAULT_PLAN = "default"


def plans(text: str, cfg: Config | None = None) -> tuple[list[dict], dict[str, dict[str, int]], list[str]]:
    """(declared plans in rank order, open count per plan and priority, drift).
    The per-plan done count and next entry are plan_progress()'s.

    A plan is declared by a line backlog_plan_decl_re= matches, anywhere in
    the backlog; an open entry belongs to every plan its line tags, or to
    "default" when it tags none. The plan file is named, never opened. One
    pass over the lines: nothing here grows faster than the file."""
    c = cfg or active()
    decl: list[dict] = []
    first: dict[str, int] = {}
    bad: list[str] = []
    for lineno, line in enumerate(text.split("\n"), 1):
        m = c.plan_decl.match(line)
        if not m:
            continue
        name, rank, f = m.group("name"), int(m.group("rank")), (m.groupdict().get("file") or "")
        if name in first:
            bad.append(f"L{lineno}: plan {name} is declared twice (first on L{first[name]})")
            continue
        for d in decl:
            if d["rank"] == rank:
                bad.append(f"L{lineno}: plans {d['name']} and {name} share rank {rank}")
        if f and (f.startswith("/") or f.startswith("~") or ".." in Path(f).parts):
            bad.append(f"L{lineno}: plan {name} names the file {f}, outside the repository")
        first[name] = lineno
        decl.append({"name": name, "rank": rank, "file": f, "line": lineno})
    decl.sort(key=lambda d: d["rank"])
    prog = _progress(text, c, set(first) | {DEFAULT_PLAN}, bad)
    return decl, {n: v["cnt"] for n, v in prog.items()}, bad


def _tags(c: Config, line: str) -> list[str]:
    names: list[str] = []
    for m in c.plan.finditer(line):
        names += [n for n in m.group(1).split(",") if n and n not in names]
    return names


def _progress(text: str, c: Config, known: set[str], bad: list[str],
              real: set[int] | None = None) -> dict[str, dict]:
    """Per known plan: open count per priority, done (closed entries the item
    pattern still reads), next (the highest-priority open entry, first in
    the file) and real (its open entries whose line is in `real`). Drift for
    an open entry's unknown tag goes to bad."""
    per = {n: {"cnt": {p: 0 for p in c.priorities}, "done": 0, "next": None, "real": 0} for n in known}
    rank = {p: i for i, p in enumerate(c.priorities)}
    for ln, line in enumerate(text.split("\n"), 1):
        if HEAD.match(line):
            continue
        m = c.item.match(line)
        if not m:
            continue
        pri, is_open = m.group(1), c.is_open(m.group(2))
        names = _tags(c, line)
        if is_open:
            for n in names:
                if n not in known:
                    bad.append(f"L{ln}: plan {n} is not declared (declare it: - plan `{n}` rank <n> -- <file>)")
        for n in [n for n in names if n in known] or ([] if names else [DEFAULT_PLAN]):
            v = per[n]
            if not is_open:
                v["done"] += 1
            elif pri in v["cnt"]:
                v["cnt"][pri] += 1
                v["real"] += ln in (real or ())
                if v["next"] is None or rank[pri] < rank[v["next"]["pri"]]:
                    rest = c.plan.sub("", m.group(2)).strip()
                    v["next"] = {"line": ln, "pri": pri, "text": re.sub(r"\s+", " ", rest)[:120]}
    return per


def real_work(text: str, today: date, cfg: Config | None = None) -> set[int]:
    """S-backlog-024: the lines of the open entries that are real work. Not
    real work: a bold title (else text) backlog_low_re= matches, a priority in
    backlog_low_pri=, or a time gate still ahead (time_blocked); a line of the
    entry backlog_trust_re= matches makes it real work all the same."""
    c = cfg or active()
    gated = {ln for ln, _, _ in time_blocked(text, today, c)}
    lines = text.split("\n")
    out: set[int] = set()
    for ln, body in _bodies(text, c):
        if c.trust and any(c.trust.search(raw) for raw in body):
            out.add(ln)
            continue
        m = c.item.match(lines[ln - 1])
        if ln in gated or m.group(1) in c.low_pri or (c.low and c.low.search(_title(c, m.group(2)))):
            continue
        out.add(ln)
    return out


def plan_progress(text: str, cfg: Config | None = None, extra: dict[str, int] | None = None,
                  today: date | None = None) -> list[dict]:
    """One record per plan, rank order, default last unless declared: name,
    rank (None for an undeclared default), state, open, done, next, file, low
    (open, and none of its open entries is real work: S-backlog-024) and
    display (the name, "_low" appended when low; the declared name never
    changes). extra: per plan, entries done outside the file (history_done),
    added to done. today: for the time gate (default the process's today)."""
    c = cfg or active()
    decl, _, _ = plans(text, c)
    real = real_work(text, today or date.today(), c)
    prog = _progress(text, c, {d["name"] for d in decl} | {DEFAULT_PLAN}, [], real)
    rows = [(d["name"], d["rank"], d["file"]) for d in decl]
    if DEFAULT_PLAN not in {d["name"] for d in decl}:
        rows.append((DEFAULT_PLAN, None, ""))
    out = []
    for name, rank, f in rows:
        v = prog[name]
        n = sum(v["cnt"].values())
        low = bool(n) and not v["real"]
        out.append({"name": name, "rank": rank, "state": "open" if n else "clear", "open": n,
                    "done": v["done"] + (extra or {}).get(name, 0), "next": v["next"], "file": f,
                    "low": low, "display": f"{name}_low" if low else name})
    return out


# ── done from git history (S-backlog-022) ────────────────────────────────────

#: git log runs at most this long and returns at most this much; past either
#: the count falls back to the in-place one (a clone's history is in scope).
_HIST_SECONDS = 10
_HIST_MAX = 64 << 20
_BOLD = re.compile(r"\*\*(.+?)\*\*")


def _title(c: Config, rest: str) -> str:
    """An entry's identity across a rewrite: its first bold title, else its
    text without plan tags, whitespace folded."""
    m = _BOLD.search(rest)
    return m.group(1).strip() if m else re.sub(r"\s+", " ", c.plan.sub("", rest)).strip()


def window(since: str | None, now: datetime | None = None) -> datetime:
    """The window's start, aware, in the process's local timezone (TZ, else
    the system's): today 00:00, a YYYY-MM-DD[THH:MM] as local time, or <n>h
    before now. ValueError for anything else."""
    now = now or datetime.now().astimezone()
    if not since:
        return now.replace(hour=0, minute=0, second=0, microsecond=0)
    m = re.fullmatch(r"([1-9]\d{0,5})h", since)
    if m:
        return now - timedelta(hours=int(m.group(1)))
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?", since):
        raise ValueError(since)
    return datetime.fromisoformat(since).astimezone()


def _git_bounded(args: list[str], cwd: Path) -> tuple[int | None, bytes]:
    """(rc, stdout); rc None when it ran past _HIST_SECONDS or _HIST_MAX."""
    import selectors
    import time
    p = subprocess.Popen(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    out, end = bytearray(), time.monotonic() + _HIST_SECONDS
    with selectors.DefaultSelector() as sel:
        sel.register(p.stdout, selectors.EVENT_READ)
        while True:
            left = end - time.monotonic()
            if left <= 0 or len(out) > _HIST_MAX:
                p.kill()
                p.wait()
                return None, b""
            if not sel.select(left):
                continue
            chunk = os.read(p.stdout.fileno(), 1 << 16)
            if not chunk:
                break
            out += chunk
    p.stdout.close()
    try:
        return p.wait(max(0.1, end - time.monotonic())), bytes(out)
    except subprocess.TimeoutExpired:
        p.kill()
        p.wait()
        return None, b""


def history_done(text: str, start: datetime, cfg: Config | None = None) -> tuple[dict[str, int] | None, str]:
    """Per plan, the entries deleted from the backlog file by a commit since
    start whose title no entry line in text has: (counts, "") or (None, why).
    A rewrite, a move between plans or a mark in place keeps the title in the
    file and is not counted here; a title counts once, for the plans its most
    recent deleted line tagged (default when untagged; an undeclared plan is
    ignored). One git log, newest first, bounded in time and size."""
    c = cfg or active()
    if c.root is None:
        return None, "no repository root"
    root = Path(c.root).resolve()
    top = next((d for d in (root, *root.parents) if (d / ".git").exists()), None)
    if top is None:
        return None, "no git history"
    try:
        rel = c.backlog_file().resolve().relative_to(top).as_posix()
    except ValueError:
        return None, "the backlog is outside the checkout"
    git = ["git", "-c", "core.fsmonitor=false", "-c", "core.quotepath=off"]
    try:
        sh = subprocess.run(git + ["rev-parse", "--is-shallow-repository"], cwd=top,
                            capture_output=True, text=True, timeout=_HIST_SECONDS)
    except (OSError, subprocess.TimeoutExpired):
        return None, "git could not be asked"
    if sh.returncode != 0:
        return None, f"git rev-parse failed (rc {sh.returncode})"
    if sh.stdout.strip() == "true":
        return None, "shallow clone"
    try:
        rc, out = _git_bounded(git + ["--literal-pathspecs", "log", "-p", "-U0", "--no-color", "--no-textconv",
                                      "--no-ext-diff", "--no-renames", "--no-mailmap", "--no-show-signature",
                                      f"--since-as-filter={start.isoformat()}", "--format=%x00C", "--", rel], top)
    except OSError:
        return None, "git could not be run"
    if rc is None:
        return None, f"git log ran past {_HIST_SECONDS} s or {_HIST_MAX >> 20} MiB"
    if rc != 0:
        return None, f"git log failed (rc {rc})"
    present = {_title(c, m.group(2)) for m in map(c.item.match, text.split("\n")) if m}
    gone: dict[str, list[str]] = {}
    hunk = False
    for raw in out.decode("utf-8", "replace").split("\n"):
        if raw.startswith("\0C") or raw.startswith("diff --git "):
            hunk = False
        elif raw.startswith("@@"):
            hunk = True
        elif hunk and raw.startswith("-"):
            m = c.item.match(raw[1:])
            if m:
                t = _title(c, m.group(2))
                if t not in present and t not in gone:
                    gone[t] = _tags(c, raw[1:])
    known = {d["name"] for d in plans(text, c)[0]} | {DEFAULT_PLAN}
    counts_: dict[str, int] = {}
    for names in gone.values():
        for n in [n for n in names if n in known] or ([] if names else [DEFAULT_PLAN]):
            counts_[n] = counts_.get(n, 0) + 1
    return counts_, ""


def _done_note(start: datetime, why: str) -> str:
    return f"done in place only -- {why}" if why else f"done since {start.strftime('%Y-%m-%d %H:%M %z')}"


def _plan_lines(c: Config, text: str, today: date | None = None) -> list[str]:
    decl, per, _ = plans(text, c)
    if not decl:
        n = sum(per[DEFAULT_PLAN].values())
        return [f"  PLANS: none declared -- every open entry is in default ({n} open)"]
    rows = plan_progress(text, c, None, today)
    shown = {p["name"]: p["display"] for p in rows}
    out = [f"  PLANS: {len(decl)} declared, by rank; an untagged open entry is in default"]
    for d in decl:
        cnt = per[d["name"]]
        tail = f" -- {d['file']}" if d["file"] else ""
        out.append(f"    #{d['rank']} {shown[d['name']]}: {sum(cnt.values())} open ({_tally(c, cnt)}){tail}")
    if not any(d["name"] == DEFAULT_PLAN for d in decl):
        cnt = per[DEFAULT_PLAN]
        out.append(f"    {shown[DEFAULT_PLAN]}: {sum(cnt.values())} open ({_tally(c, cnt)})")
    low = [p["display"] for p in rows if p["low"]]
    if low:
        out.append(f"  LOW-ONLY: {', '.join(low)} -- every open entry is a LOW, a low priority or time-gated:"
                   " pick them after the plans with real work")
    return out


def _label(prios: Iterable[str]) -> str:
    return "+".join(prios)


def check(text: str, cfg: Config | None = None) -> list[str]:
    """Where the summary or a table disagrees with the entries. [] = consistent.

    With tables configured, finding no summary and none of the tables is
    drift (edited away, or deleted). With none configured and no summary
    line, there is nothing to compare: [] and the caller says so.
    """
    c = cfg or active()
    cnt, d, bad = counts(text, c), declared(text, c), []
    scale = set(c.priorities)
    for ln, pri, _ in open_items(text, c):
        if pri not in scale:
            bad.append(f"line {ln}: priority {pri} is not in backlog_priorities=")
    bad += plans(text, c)[2]
    # A summary line the repo configured and that is gone is drift: finding
    # nothing must not read as "nothing disagrees" (N-backlog-002).
    if "backlog_summary_re" in c.set_keys and c.summary and "total" not in d:
        bad.append("the summary line backlog_summary_re= describes is not in the backlog -- edited away, or deleted?")
    if not d:
        if c.tables:
            ids = ", ".join(t.id for t in c.tables)
            bad.append(f"no ranking block found (neither the summary nor {ids}) -- edited away, or deleted?")
        return bad

    # A summary whose per-priority counts do not read compares only its total:
    # where the repo set the summary keys, that is drift (review B r2).
    if "total" in d and "summary" not in d and sum(cnt.values()) and \
            {"backlog_summary_re", "backlog_summary_item_re"} & c.set_keys:
        bad.append("the summary line's per-priority counts do not read (backlog_summary_item_re=)")
    if "summary" in d:
        for pri in c.priorities:
            if pri in d["summary"] and d["summary"][pri] != cnt[pri]:
                bad.append(f"summary says {pri} {d['summary'][pri]}, open {pri} is {cnt[pri]}")
        parts = sum(d["summary"].values())
        if "total" in d and d["total"] != parts:
            bad.append(f"summary total {d['total']} is not the sum of its own parts, {parts}")
    if "total" in d and d["total"] != sum(cnt.values()):
        bad.append(f"summary total {d['total']}, open entries {sum(cnt.values())}")

    for t in c.tables:
        e = d.get("tables", {}).get(t.id)
        want = sum(cnt[p] for p in t.prios)
        lab = _label(t.prios)
        if e is None:
            bad.append(f"table {t.id} is configured (backlog_tables=) and not in the backlog")
            continue
        if t.kind in ("count", "bands") and "count" not in e and not (t.kind == "bands" and e["bands"]):
            bad.append(f"table {t.id}: no count in its heading (backlog_count_re=)")
        if "count" in e and e["count"] != want:
            bad.append(f"{t.id} heading says {e['count']}, open {lab} is {want}")
        # Rows that do not parse are not rows that agree (N-backlog-002).
        if t.kind == "bands" and not e["bands"] and want:
            bad.append(f"table {t.id}: no band rows read (backlog_band_re=), {want} open {lab}")
        if t.kind == "bands" and e["bands"]:
            s = sum(e["bands"])
            if "count" in e and e["count"] != s:
                bad.append(f"{t.id} heading says {e['count']}, its bands add up to {s}")
            elif "count" not in e and s != want:
                bad.append(f"{t.id} bands add up to {s}, open {lab} is {want}")
        if t.kind == "top":
            if "universe" not in e:
                bad.append(f"table {t.id}: no covered/universe in its heading (backlog_top_re=)")
            elif e["universe"] != want:
                bad.append(f"{t.id} universe says {e['universe']}, open {lab} is {want}")
            rows = e["rows"]
            if not rows and want:
                bad.append(f"table {t.id}: no rows read (| <label> | one number per priority of {lab} | total |), "
                           f"{want} open {lab}")
            for i, r in enumerate(rows, 1):
                if sum(r[:-1]) != r[-1]:
                    bad.append(f"{t.id} row {i}: {'+'.join(map(str, r[:-1]))} is not its total {r[-1]}")
            if rows:
                covered = sum(r[-1] for r in rows)
                if "covered" in e and e["covered"] != covered:
                    bad.append(f"{t.id} heading covers {e['covered']}, its rows' totals add up to {covered}")
                bad += _top_n(t.id, [r[:-1] for r in rows], section_pairs(text, t.prios, c))
    return bad


def _top_n(tid: str, rows: list[tuple[int, ...]], mech: list[tuple[int, ...]]) -> list[str]:
    """Are the rows really the top N? Compares count tuples, not labels (a
    person abbreviates labels). Ties make "top N" non-unique, so: every row's
    tuple must exist, and no section left off may total more than the
    smallest row -- a section that grew into the top N without being listed
    is exactly how this table drifts next."""
    pool, out = list(mech), []
    for r in rows:
        if r in pool:
            pool.remove(r)
        else:
            out.append(f"{tid} lists {r}, and no section has those counts")
    if out or not pool:
        return out
    floor = min(sum(r) for r in rows)
    hi = max(sum(p) for p in pool)
    if hi > floor:
        out.append(f"{tid} claims the top {len(rows)}, and a section totalling {hi} "
                   f"(more than the smallest row, {floor}) is not listed")
    return out


# ── "not deployed" markers ──────────────────────────────────────────────────
#
# "Fixed, not deployed" is a sentence with an expiry date, and nothing watches
# it expire: the next deploy ships the commit and the entry keeps saying it is
# not deployed, so the ranking overstates what is left. Ancestry comes from
# the caller (is_ancestor), so this module needs no repo to test.


def deployed_shas(text: str, cfg: Config | None = None) -> list[str]:
    """The commits the file itself records as deployed, in order, deduplicated."""
    c = cfg or active()
    out = []
    for line in text.split("\n"):
        bare = c.quote.sub(lambda q: " " * len(q.group(0)), line) if c.quote else line
        neg = [n.span() for n in c.undeployed.finditer(bare)]
        j = 0
        for m in c.deployed.finditer(line):
            # "never deployed `abc1234`": the claim overlaps the record, so no
            # deploy; "deployed `abc1234`; the rest not deployed" still is one.
            # Both run left to right: one pass, not records x claims (review B r12).
            while j < len(neg) and neg[j][1] <= m.start():
                j += 1
            if j < len(neg) and neg[j][0] < m.end():
                continue
            # A custom backlog_deployed_re= group reaches git's argv: a commit id only.
            if re.fullmatch(r"[0-9a-f]{7,40}", m.group(1)):
                out.append(m.group(1))
    return list(dict.fromkeys(out))


def _item_body(lines: list[str], start_ln: int, next_ln: int | None) -> str:
    """One entry's text, without a quote block (``>``) between it and the
    next entry: a note between two entries belongs to neither, and reading on
    to the next entry would pin every such note on the entry above it."""
    end = (next_ln - 1) if next_ln is not None else len(lines)
    body = []
    for raw in lines[start_ln - 1:end]:
        if raw.lstrip().startswith(">"):
            break
        body.append(raw)
    return "\n".join(body)


def _bodies(text: str, c: Config):
    """(line number, body lines) of every open entry, up to the next heading."""
    lines = text.split("\n")
    starts = [i + 1 for i, line in enumerate(lines) if c.item.match(line)]
    # The next entry's line by a lookup: a list search per entry was quadratic
    # in the entries (review B r11: 100k entries held show for half a minute).
    after = dict(zip(starts, [*starts[1:], None]))
    for ln, _pri, _head in open_items(text, c):
        body = _item_body(lines, ln, after[ln]).split("\n")
        # A heading ends the entry: the next section's text is not its own, so
        # no reader (trust word, time gate, deploy claim) pins it on the entry
        # above (review lowplan r1 F1).
        cut = next((k for k, raw in enumerate(body) if k and HEAD.match(raw)), len(body))
        yield ln, body[:cut]


def _claims_undeployed(line: str, c: Config) -> bool:
    """Does the line CLAIM "not deployed", or quote the words? Quoted spans
    (backlog_quote_re=) are removed first; what remains decides."""
    stripped = c.quote.sub("", line) if c.quote else line
    return bool(c.undeployed.search(stripped))


def stale_deploy_markers(text: str, is_ancestor: Callable[[str, str], bool],
                         extra_bases: Iterable[str] = (),
                         cfg: Config | None = None,
                         deployed_of: Callable[[list[str], list[str]], set[str]] | None = None
                         ) -> list[tuple[int, list[str]]]:
    """Lines of open entries whose "not deployed" no longer holds:
    [(line number, [sha, ...]), ...].

    The unit is the line, not the entry: one entry can log months of work,
    and per entry its newest sentence would vouch for all the older ones. A
    line must name commits, and every commit it names must be deployed --
    half deployed means the sentence is still true for the other half.

    The bases are the commits the file records as deployed plus extra_bases:
    pass the commit running in production, or the latest deploy is invisible
    until someone writes it down.

    deployed_of(shas, bases) answers for every claim at once -- the shas
    reachable from any base -- as check passes git's batch; without it,
    is_ancestor is asked per pair, which a file of many records and claims
    makes a git process per pair (review B r11).
    """
    c = cfg or active()
    bases = list(dict.fromkeys([*deployed_shas(text, c), *extra_bases]))
    if not bases:
        return []
    claims: list[tuple[int, list[str]]] = []
    for ln, body in _bodies(text, c):
        for k, line in enumerate(body):
            if not _claims_undeployed(line, c):
                continue
            shas = list(dict.fromkeys(SHA.findall(line)))
            if shas:
                claims.append((ln + k, shas))
    if deployed_of is not None:
        dep = deployed_of(list(dict.fromkeys(s for _, ss in claims for s in ss)), bases)
        return [(ln, shas) for ln, shas in claims if all(s in dep for s in shas)]
    return [(ln, shas) for ln, shas in claims
            if all(any(is_ancestor(sh, b) for b in bases) for sh in shas)]


def unjudgeable_deploy_claims(text: str, cfg: Config | None = None) -> list[tuple[int, str]]:
    """Lines of open entries that claim "not deployed" and name no commit, so
    git can never judge them: [(line number, line), ...]. The complement of
    stale_deploy_markers over the same population; without this list the
    skipped lines and a clean file print the same sentence."""
    c = cfg or active()
    out: list[tuple[int, str]] = []
    for ln, body in _bodies(text, c):
        for k, line in enumerate(body):
            if _claims_undeployed(line, c) and not SHA.findall(line):
                out.append((ln + k, line.strip()))
    return out


# ── the time gate ───────────────────────────────────────────────────────────
#
# An entry deferred to a date ("not before 2026-12-01") must stay off the
# ranking until then, or the user answers the same question again. The
# command that prints the counts prints this list too, so a ranking cannot be
# written without seeing it.


def time_blocked(text: str, today: date, cfg: Config | None = None) -> list[tuple[int, date, int]]:
    """Open entries carrying the clock mark whose latest ISO date is after
    `today`: [(entry line, latest date, line of that date), ...].

    The latest date in the whole entry, not the one on the clock's line: the
    clock line often carries the day the deferral was decided, and the
    deadline comes later. It errs toward "go and read it" -- an entry with
    the mark that mentions any future date is listed -- and the third value
    lets a reader dismiss a false one in seconds.
    """
    c = cfg or active()
    out: list[tuple[int, date, int]] = []
    for ln, body in _bodies(text, c):
        if not any(c.clock in raw for raw in body):
            continue
        latest: tuple[date, int] | None = None
        for k, raw in enumerate(body):
            for y, m, d in ISO.findall(raw):
                try:
                    seen = date(int(y), int(m), int(d))
                except ValueError:
                    continue  # "2026-02-30" is no date: not a gate
                if latest is None or seen > latest[0]:
                    latest = (seen, ln + k)
        if latest is not None and latest[0] > today:
            out.append((ln, latest[0], latest[1]))
    return out


# ── the command ─────────────────────────────────────────────────────────────


# A command that only reads fetches nothing: in a partial clone, asking git
# about a cited id it lacks would fetch it from the origin (review B r5). The
# sibling citation module's git calls inherit this too.
os.environ["GIT_NO_LAZY_FETCH"] = "1"


def _tally(c: Config, cnt: dict[str, int]) -> str:
    return " / ".join(f"{p} {cnt[p]}" for p in c.priorities)


def _outside(c: Config) -> bool:
    """A backlog that resolves outside the repo (an absolute backlog=, a ../
    path, a committed link to ~/.aws/credentials) is not read: the file a
    clone brings must not choose which of the user's files get printed."""
    if c.root is None:
        return False
    try:
        c.backlog_file().resolve().relative_to(Path(c.root).resolve())
        return False
    except ValueError:
        return True


def _untracked(c: Config) -> str:
    """Inside the repo is not enough: the user's git-ignored .env and the git
    directory's config are inside it too, and are the user's, not the clone's.
    So the file read must be one git tracks -- the repo's own committed text --
    unless it is the default path itself, reached through no link (a repo
    whose backlog is not added yet). A tree with no git anywhere above it was
    not cloned, and is read as before (review B r3). git runs from the
    checkout's top with the path relative to it, never from a directory the
    key names: there a committed bare-repository layout would be git's
    repository, and its config would run its core.fsmonitor (review B r4).
    Returns why the file is not read, or "" when it is."""
    if c.root is None:
        return ""
    f = c.backlog_file()
    if not f.is_file():
        return ""  # _missing says it
    root = Path(c.root).resolve()
    rf = f.resolve()
    try:
        if rf.relative_to(root) == Path(DEFAULTS["backlog"]):
            return ""
    except ValueError:
        return "outside"  # _outside names it
    top = next((d for d in (root, *root.parents) if (d / ".git").exists()), None)
    if top is None:
        return ""
    try:
        t = subprocess.run(["git", "-c", "core.fsmonitor=false", "--literal-pathspecs", "ls-files",
                            "--error-unmatch", "--", rf.relative_to(top).as_posix()],
                           cwd=top, capture_output=True, text=True)
    except OSError:
        return "git could not say whether git tracks it (no git here)"
    if t.returncode == 0:
        return ""
    if t.returncode == 1:
        return "not tracked"
    return f"git could not say whether git tracks it (rc {t.returncode})"


#: The backlog is read whole, so bounded as .ant/config is: a committed file
#: of any size (a few KB packed) or a sparse one is refused, never allocated
#: (review B r10).
_BACKLOG_MAX = 8 << 20


def _too_big(c: Config) -> bool:
    try:
        return c.backlog_file().stat().st_size > _BACKLOG_MAX
    except OSError:
        return False


def _read(c: Config) -> tuple[str | None, str]:
    f = c.backlog_file()
    # A regular file only: a FIFO at the path (a tarball's) is no backlog, and
    # is never waited on (review B r9).
    if not f.is_file() or _too_big(c) or _outside(c) or _untracked(c):
        return None, str(f)
    try:
        with f.open(encoding="utf-8") as fh:
            text = fh.read(_BACKLOG_MAX + 1)
    except (OSError, UnicodeDecodeError):
        return None, str(f)
    return (None if len(text) > _BACKLOG_MAX else text), str(f)


def _not_utf8(c: Config) -> bool:
    try:
        with c.backlog_file().open("rb") as fh:
            fh.read(_BACKLOG_MAX).decode("utf-8")
        return False
    except UnicodeDecodeError:
        return True
    except OSError:
        return False


def _missing(c: Config, name: str, verb: str) -> int:
    """A backlog= that names no file is a moved file, never a clean one; the
    default path missing is a repo without a backlog: check says SKIPPED (its
    last line, so a skip never reads as a pass), show cannot show anything."""
    if _outside(c):
        print(f"  ✗ backlog={c.path} resolves outside the repository: not read")
        print(f"{name}: FAILED (backlog={c.path} outside the repository)")
        return 1
    why = _untracked(c)
    if why == "not tracked":
        print(f"  ✗ backlog={c.path} is not a file git tracks: not read -- a backlog is the repo's own"
              " committed text, and a clone's .ant/config or link must not choose a file of yours (git add it)")
        print(f"{name}: FAILED (backlog={c.path} not tracked)")
        return 1
    if why:
        print(f"  ✗ backlog={c.path}: {why}: not read")
        print(f"{name}: FAILED (backlog={c.path} not read)")
        return 1
    if _too_big(c):
        print(f"  ✗ backlog={c.path} is over {_BACKLOG_MAX >> 20} MiB: not read")
        print(f"{name}: FAILED (backlog={c.path} over {_BACKLOG_MAX >> 20} MiB)")
        return 1
    if c.backlog_file().is_file() and _not_utf8(c):
        print(f"  ✗ backlog={c.path} is not UTF-8: not read")
        print(f"{name}: FAILED (backlog={c.path} not UTF-8)")
        return 1
    if "backlog" in c.set_keys:
        print(f"  ✗ backlog={c.path} is set and there is no such file -- moved, or renamed?")
        print(f"{name}: FAILED (backlog={c.path} missing)")
        return 1
    print(f"  - no backlog at {c.path} (the default) -- set backlog= in .ant/config to {verb} one")
    if verb == "check":
        print(f"{name}: SKIPPED -- no backlog")
        return 0
    print(f"{name}: no backlog at {c.path} -- set backlog= in .ant/config")
    return 2


def cmd_plans(c: Config, name: str, text: str, extra: dict[str, int] | None = None, note: str = "",
              today: date | None = None) -> int:
    """S-backlog-018: one "PLAN <json>" line per plan, then the verdict. JSON
    in ASCII: an entry's text can add no line and no terminal escape."""
    import json
    for p in plan_progress(text, c, extra, today):
        print("PLAN " + json.dumps(p, ensure_ascii=True, separators=(",", ":")))
    drift = check(text, c)
    cnt = counts(text, c)
    tail = f"{sum(cnt.values())} open ({_tally(c, cnt)})"
    note = f"; {note}" if note else ""
    if drift:
        print(f"{name}: {tail}; {len(drift)} drift(s) -- run ant backlog show to read them{note}")
        return 1
    print(f"{name}: {tail}{note}")
    return 0


#: S-backlog-023: the plans table's header per language; "{done}" is the done
#: column, "today" only for the default window.
_MD_HEAD = {
    "en": ("plan", "open", "done today", "done since {start}", "status"),
    "zh-TW": ("計畫", "未完成", "今天完成", "自 {start} 完成", "現況"),
    "zh-CN": ("计划", "未完成", "今天完成", "自 {start} 完成", "现况"),
}


def _md_cell(v: object) -> str:
    """A cell that cannot split its row: backslash and pipe escaped."""
    return str(v).replace("\\", "\\\\").replace("|", "\\|")


def plans_md(text: str, cfg: Config | None = None, extra: dict[str, int] | None = None,
             lang: str = "en", since: str | None = None, today: date | None = None) -> list[str]:
    """S-backlog-023: the per-plan Markdown table, plan_progress's rows and
    numbers; the status cell left empty for the agent. No plan declared: one
    notice line instead. since: the window start when not the default."""
    c = cfg or active()
    rows = plan_progress(text, c, extra, today)
    if not plans(text, c)[0]:
        d = rows[-1]
        return [f"PLANS: none declared -- every open entry is in default ({d['open']} open, {d['done']} done); no table"]
    plan, open_, today, window_, status = _MD_HEAD[lang]
    done = window_.format(start=since) if since else today
    out = [f"| # | {plan} | {open_} | {done} | {status} |", "|--:|---|--:|--:|---|"]
    for p in rows:
        rank = "-" if p["rank"] is None else p["rank"]
        out.append("| " + " | ".join(_md_cell(v) for v in (rank, p["display"], p["open"], p["done"])) + " |  |")
    return out


def cmd_plans_md(c: Config, name: str, text: str, extra: dict[str, int] | None, note: str,
                 lang: str, since: str | None, today: date | None = None) -> int:
    for ln in plans_md(text, c, extra, lang, since, today):
        print(ln)
    drift = check(text, c)
    cnt = counts(text, c)
    tail = f"{sum(cnt.values())} open ({_tally(c, cnt)})" + (f"; {note}" if note else "")
    if drift:
        print(f"{name}: {tail}; {len(drift)} drift(s) -- run ant backlog show to read them")
        return 1
    print(f"{name}: {tail}")
    return 0


def tasks(text: str, cfg: Config | None = None, extra: dict[str, int] | None = None,
          today: date | None = None) -> list[dict]:
    """S-backlog-019: the session task list, one item per plan, generated so
    it cannot drift. Order: plan_progress's, every LOW-only declared plan
    moved after the other declared ones and before an undeclared default
    (S-backlog-024). Status by rule, no judgement: a clear plan is completed,
    the first open one that is not LOW-only is in_progress (the first open one
    when all are), other open ones pending. An undeclared default with no
    entry is left out. extra: done outside the file, per plan (history_done)."""
    rows = [p for p in plan_progress(text, cfg, extra, today)
            if not (p["rank"] is None and not p["open"] and not p["done"])]
    decl = [p for p in rows if p["rank"] is not None]
    rows = ([p for p in decl if not p["low"]] + [p for p in decl if p["low"]]
            + [p for p in rows if p["rank"] is None])
    busy = [p for p in rows if p["open"]]
    pick = next((p for p in busy if not p["low"]), busy[0] if busy else None)
    out = []
    for p in rows:
        head = f"{p['rank']}. {p['display']}" if p["rank"] is not None else p["display"]
        st = "completed" if not p["open"] else "in_progress" if p is pick else "pending"
        out.append({"plan": p["name"], "subject": f"{head}: {p['open']} open / {p['done']} done",
                    "status": st, "description": p["next"]["text"] if p["next"] else "nothing open"})
    return out


def task_lines(text: str, cfg: Config | None = None,
               extra: dict[str, int] | None = None, today: date | None = None) -> tuple[list[str], str]:
    """The TASK lines and their digest: the first 16 hex of the SHA-256 of
    the lines as they read without extra (done counted in place only), each
    with its newline, so the window never moves it: the file does
    (S-backlog-022). JSON in ASCII, keys in a fixed order."""
    import hashlib
    import json

    def render(x: dict[str, int] | None) -> list[str]:
        return ["TASK " + json.dumps(t, ensure_ascii=True, separators=(",", ":")) for t in tasks(text, cfg, x, today)]
    base = render(None)
    lines = render(extra) if extra else base
    return lines, hashlib.sha256("".join(ln + "\n" for ln in base).encode()).hexdigest()[:16]


def cmd_tasks(c: Config, name: str, text: str, extra: dict[str, int] | None = None, note: str = "",
              today: date | None = None) -> int:
    lines, dg = task_lines(text, c, extra, today)
    for ln in lines:
        print(ln)
    print(f"DIGEST {dg}")
    n_open = sum(1 for ln in lines if '"status":"completed"' not in ln)
    drift = check(text, c)
    tail = f"{len(lines)} task(s), {n_open} open, digest {dg}" + (f"; {note}" if note else "")
    if drift:
        print(f"{name} tasks: {tail}; {len(drift)} drift(s) -- run ant backlog show to read them")
        return 1
    print(f"{name} tasks: {tail}")
    return 0


def cmd_facts(c: Config, name: str, pri: list[str], today: date, as_plans: bool = False,
              as_tasks: bool = False, start: datetime | None = None, as_md: bool = False,
              lang: str = "en") -> int:
    text, where = _read(c)
    if text is None:
        return _missing(c, name, "show")
    given = start is not None
    start = start or window(None)
    extra, why = history_done(text, start, c)
    note = _done_note(start, why)
    if as_md:
        return cmd_plans_md(c, name, text, extra, note, lang,
                            start.strftime("%Y-%m-%d %H:%M") if given else None, today)
    if as_plans:
        return cmd_plans(c, name, text, extra, note, today)
    if as_tasks:
        return cmd_tasks(c, name, text, extra, note, today)
    lines = text.split("\n")
    cnt = counts(text, c)
    total = sum(cnt.values())
    print(f"  {c.path}: {total} open ({_tally(c, cnt)}) -- counted by _backlog_ranking.py, never by hand")
    drift = check(text, c)
    for b in drift:
        print(f"  DRIFT: {b}")
    d = declared(text, c)
    if not d:
        print("  - no summary line and no ranking table found: nothing to cross-check the counts against")
    for ln_ in _plan_lines(c, text, today):
        print(ln_)
    if why:
        print(f"  DONE: closed in place only -- {why}")
    else:
        got = [(p["name"], p["done"]) for p in plan_progress(text, c, extra, today) if p["done"]]
        print(f"  DONE since {start.strftime('%Y-%m-%d %H:%M %z')}: "
              + (", ".join(f"{n} {k}" for n, k in got) or "none"))
    blocked = time_blocked(text, today, c)
    print(f"  TIME-GATED: {len(blocked)} -- leave them off the table until their date, and name them under it")
    for ln, until, src in blocked:
        print(f"    L{ln} not before {until} (date on L{src})  {lines[ln - 1].strip()[:90]}")
    pri = pri or list(c.priorities[:2])
    bad = [p for p in pri if p not in c.priorities]
    if bad:
        print(f"{name}: --pri {','.join(bad)} is not on the scale ({' '.join(c.priorities)})")
        return 2
    cand = [(ln, p, h) for ln, p, h in open_items(text, c) if p in pri]
    print(f"  OPEN {','.join(pri)}: {len(cand)} -- the third field is the heading above, read the entry by its line")
    for ln, p, h in cand:
        print(f"    L{ln} [{p}] ({h[:40]}) {lines[ln - 1].strip()[:120]}")
    tail = f"{total} open ({_tally(c, cnt)})"
    if drift:
        print(f"{name}: {tail}; {len(drift)} drift(s) -- report them before ranking")
        return 1
    print(f"{name}: {tail}")
    return 0


def cmd_check(c: Config, name: str, deployed: str) -> int:
    text, where = _read(c)
    if text is None:
        return _missing(c, name, "check")
    root = c.root or Path.cwd()
    failed: list[str] = []
    notes: list[str] = []
    lines = text.split("\n")

    print("== counts ==")
    cnt = counts(text, c)
    drift = check(text, c)
    for b in drift:
        print(f"  ✗ {b}")
    if drift:
        failed.append(f"{len(drift)} drift(s)")
    elif declared(text, c):
        d = declared(text, c)
        read = ([] if "total" not in d else ["the summary"] if "summary" in d else ["the summary's total"])
        read += [f"table {t}" for t in d.get("tables", {})]
        print(f"  ✓ {' and '.join(read)} {'match' if len(read) > 1 else 'matches'} the entries"
              f" ({_tally(c, cnt)}; {sum(cnt.values())} open)")
        if "total" not in d:
            print("  - no summary line read (backlog_summary_re=): only the tables were cross-checked")
        elif "summary" not in d:
            print("  - the summary's per-priority counts do not read (backlog_summary_item_re=): only its total was checked")
    else:
        print("  - no summary line and no ranking table found: the counts are not cross-checked"
              " (backlog_summary_re=, backlog_tables=)")

    print("== plans ==")
    decl = plans(text, c)[0]
    print(f"  · plans: {len(decl)} declared (a tag naming none is drift, above)")
    for ln_ in _plan_lines(c, text)[1:]:
        print(ln_)

    print("== commits the entries cite ==")
    # No __pycache__ beside the kit: in a repo it is an untracked directory,
    # in the plugin a "kit file" ant init would try to copy.
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import _backlog_dangling_shas as D  # noqa: E402  (the sibling kit file)
    toks = D.cited_tokens(text)
    is_anc = D.git_is_ancestor(root)
    # Every git call from here on shares one deadline; one that fails, is cut
    # short or runs past it leaves what it was asked unreadable -- FAILED,
    # never "none" (review B r13).
    D.start_scan()
    if not toks:
        print("  - the backlog cites no commit (`<7-40 hex>`): nothing to check")
    else:
        try:
            head_ok, shallow = D.head_state(root)
            if not head_ok or shallow:
                # The premise: git can resolve commits here. Without it every cited
                # commit reads as "not a commit" and none is reported -- the words of
                # a clean result over a scan that never looked.
                why = "a shallow clone" if shallow else "git cannot resolve HEAD here"
                print(f"  ✗ {why}: a cited commit would read as not a commit, and a dangling one would go unseen")
                failed.append("citations unreadable")
            else:
                # A few git processes resolve every id and one walk answers reachability:
                # a process per id let a committed backlog hold check for minutes (review B r11).
                ids = D.git_commits(root, toks)
                reach = D.git_reach(root, list(ids), ["HEAD"])
                bad = D.dangling(toks, lambda t: t in ids, lambda t: t in reach)
                if len(bad) > c.baseline:
                    print(f"  ✗ {len(bad)} cited commit(s) HEAD cannot reach (baseline {c.baseline}): "
                          "a staleness check on them answers \"not in\", which reads like \"not fixed\"")
                    for t in bad:
                        print(f"      {t}")
                    print("    point them at the commit that replaced them (git patch-id), or raise "
                          "backlog_dangling_baseline= and say which and why")
                    failed.append(f"{len(bad)} dangling citation(s)")
                else:
                    print(f"  ✓ {len(bad)} dangling of {len(toks)} candidate(s) (baseline {c.baseline})")
                    if bad:
                        print("      " + " ".join(bad))
        except D.Unreadable as e:
            print(f"  ✗ the citations cannot be read: {e} -- a cited commit would read as none, "
                  "and a dangling one would go unseen")
            failed.append(f"citations unreadable: {e}")

    print("== \"not deployed\" claims ==")
    if deployed and not re.fullmatch(r"[0-9a-f]{7,40}", deployed):
        print(f"  ✗ --deployed '{deployed}' is not a commit id (7-40 hex)")
        failed.append("bad --deployed")
        deployed = ""
    recorded = deployed_shas(text, c)
    stale: list[tuple[int, list[str]]] | None = None
    try:
        if deployed:
            full = D.git_commits(root, [deployed]).get(deployed, "")
            if not full:
                print(f"  ✗ the deployed commit {deployed} is not in this clone -- fetch first")
                failed.append("deployed commit unknown")
            deployed = full
        stale = stale_deploy_markers(text, lambda s, b: is_anc(s, b), (deployed,) if deployed else (), c,
                                     deployed_of=lambda shas, bases: D.git_reach(root, shas, bases))
    except D.Unreadable as e:
        print(f"  ✗ the \"not deployed\" claims cannot be judged: {e}")
        failed.append(f"\"not deployed\" claims unreadable: {e}")
    base = (f"base {deployed[:12]}, deployed" if deployed else
            (f"base: the {len(recorded)} deploy(s) the file records; a later deploy is invisible "
             "without --deployed or deployed_sha_cmd=" if recorded else "no base"))
    if stale is None:
        pass
    elif stale:
        print(f"  ! {len(stale)} line(s) still say not deployed, and every commit they name is ({base}):")
        for ln, shas in stale[:12]:
            print(f"      L{ln} {' '.join(shas[:3])}  {lines[ln - 1].strip()[:60]}")
        if len(stale) > 12:
            print(f"      ... {len(stale) - 12} more")
        notes.append(f"{len(stale)} stale \"not deployed\"")
    elif recorded or deployed:
        print(f"  ✓ no stale \"not deployed\" claim ({base})")
    else:
        print("  - no deploy recorded and no --deployed: \"not deployed\" claims cannot be judged")
    unj = unjudgeable_deploy_claims(text, c)
    if unj:
        print(f"  · {len(unj)} \"not deployed\" claim(s) name no commit -- git cannot judge them; check where they live:")
        for ln, _t in unj[:8]:
            print(f"      L{ln}  {lines[ln - 1].strip()[:64]}")
        if len(unj) > 8:
            print(f"      ... {len(unj) - 8} more")
        notes.append(f"{len(unj)} unjudgeable")

    tail = f"{sum(cnt.values())} open" + (f"; {', '.join(notes)}" if notes else "")
    if failed:
        print(f"{name}: FAILED ({', '.join(failed)}; {tail})")
        return 1
    print(f"{name}: OK ({tail})")
    return 0


def cmd_config(c: Config, name: str) -> int:
    for k, default, what in KEYS:
        v = c.values[k]
        src = "set" if k in c.set_keys else "default"
        print(f"  {k}={v}    ({src}) {what}")
    print(f"  derived item pattern: {c.item.pattern}")
    print(f"  backlog file: {c.backlog_file()}")
    if not c.config_read:
        print(f"{name}: .ant/config not read -- every key is its default")
        return 0
    print(f"{name}: {len(c.set_keys)} key(s) set in .ant/config, the rest default")
    return 0


def main(argv: list[str] | None = None) -> int:
    """The command. --no-config holds for this call only: a lint that calls
    main() in-process reads its config again afterwards (review B r8)."""
    global _READ_CONFIG
    prev = _READ_CONFIG
    try:
        return _main(argv)
    finally:
        _READ_CONFIG = prev


def _main(argv: list[str] | None) -> int:
    global _READ_CONFIG
    args = list(sys.argv[1:] if argv is None else argv)
    root: str | None = None
    name = "backlog"
    read = True
    while args and args[0] in ("--root", "--name", "--no-config"):
        if args[0] == "--no-config":
            read, args = False, args[1:]
            continue
        if len(args) < 2:
            print("_backlog_ranking.py: --root and --name take a value", file=sys.stderr)
            return 2
        if args[0] == "--root":
            root = args[1]
        else:
            name = args[1]
        args = args[2:]
    # This call's choice, for the sibling's import-time load too.
    _READ_CONFIG = read
    cmd = args.pop(0) if args else "facts"
    try:
        c = load_config(root, read)
    except ConfigError as e:
        print(f"  ✗ .ant/config: {e}")
        print(f"{name}: FAILED (a backlog key in .ant/config is wrong)")
        return 2
    if cmd == "facts":
        pri: list[str] = []
        today = date.today()
        as_plans = as_tasks = as_md = False
        lang = "en"
        start: datetime | None = None
        while args:
            a = args.pop(0)
            if a == "--plans":
                as_plans = True
            elif a == "--tasks":
                as_tasks = True
            elif a == "--plans-md":
                as_md = True
            elif a == "--lang" and args:
                lang = args.pop(0)
                if lang not in _MD_HEAD:
                    print(f"{name}: --lang needs {', '.join(_MD_HEAD)}")
                    return 2
            elif a == "--since" and args:
                try:
                    start = window(args.pop(0))
                except ValueError:
                    print(f"{name}: --since needs YYYY-MM-DD, YYYY-MM-DDTHH:MM or <n>h")
                    return 2
            elif a == "--pri" and args:
                pri = [p for p in args.pop(0).split(",") if p]
            elif a == "--today" and args:
                try:
                    today = date.fromisoformat(args.pop(0))
                except ValueError:
                    print(f"{name}: --today needs YYYY-MM-DD")
                    return 2
            else:
                print(f"{name}: unknown argument '{a}'")
                return 2
        return cmd_facts(c, name, pri, today, as_plans, as_tasks, start, as_md, lang)
    if cmd == "check":
        deployed = ""
        while args:
            a = args.pop(0)
            if a == "--deployed" and args:
                deployed = args.pop(0).strip()
            else:
                print(f"{name}: unknown argument '{a}'")
                return 2
        return cmd_check(c, name, deployed)
    if cmd == "config":
        return cmd_config(c, name)
    print(f"{name}: unknown subcommand '{cmd}' (facts, check, config)")
    return 2


if __name__ == "__main__":
    # The sibling imports this file by name: give it this running module, not
    # a second copy with its own settings (--no-config included).
    sys.modules.setdefault("_backlog_ranking", sys.modules[__name__])
    raise SystemExit(main())
