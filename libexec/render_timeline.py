#!/usr/bin/env python3
"""Render a plan as a top-down timeline (`ant backlog timeline`, the antchup skill).

Why a script: the same as render_table.py -- mixed scripts align by East Asian
Width, and a hand-drawn timeline skews. And the item names come from the
table's rows.json, never retyped in the plan: two copies of a name drift,
and nothing says so when they do.

It does not order or estimate. Order, batch cuts and who a batch waits on are
judgment; it draws, and refuses input it cannot draw truthfully: a table row
missing from the timeline (or placed twice), a waiting batch that does not
say on whom, a ready batch that says it waits.

    render_timeline.py [--lang en|zh-TW|zh-CN] rows.json plan.json
    render_timeline.py --selftest

rows.json = render_table.py's input (n, item, size); size S / M / L (also
small / medium / large, 小 / 中 / 大).
plan.json = {
  "cost": "one-off US$7; monthly 0",             optional, on the first line
  "milestones": [
    {"id": "B0", "title": "send now, takes no round", "state": "ready", "items": ["1a", "5a"]},
    {"id": "B2", "title": "unbounded, a round of its own", "state": "wait", "wait": "B1", "items": ["2b"]}
  ],
  "aside": ["7 waits on 12-19", "fixed, dropped: 3af2206"],   optional: off the main line
  "fastest": {"order": ["6", "3", "1a", "5a", "2b"], "why": "the backend first, the sends wait"}
}
state: done ● / ready ◐ / wait ○ -- the glyphs speak for themselves, no legend.

The first line is the Optimal plan, derived from the milestones in order
("Optimal: B0 1a, 5a → B2 2b"), never written in the plan: the timeline IS
the Optimal plan, and a line nobody labels reads as missing. The last line is
Fastest: every row exactly once, in its order, and why; an order equal to
Optimal's reads "same as Optimal". The string form of fastest (before 0.13.6)
still draws as written, with a warning on stderr, for 0.13.6 only.

A schedule (the antchup skill) is the same shape with "kind": "schedule": no
Fastest line, no sizes; a row may carry "eta" and a milestone "eta", each a
range ("10-20 min", "1-2 h") or "unknown" -- a single number is refused,
because an estimate written as a point reads as a measurement. The plan's
"eta" (optional) goes on the first line.
"""

from __future__ import annotations

import json
import math
import re
import sys
import unicodedata
from pathlib import Path

# No __pycache__ in the plugin's libexec/.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from render_table import pad, route_problems, width  # noqa: E402

GLYPH = {"done": "●", "ready": "◐", "wait": "○"}
SIZES = {"S": "S", "M": "M", "L": "L", "small": "S", "medium": "M", "large": "L",
         "小": "S", "中": "M", "大": "L"}
# Size -> hours: a conversion convention, not a measurement (the criteria for
# the three sizes are in references/backlog.md). Change it here, nowhere else.
HOURS = {"S": 1, "M": 4, "L": 8}
LABEL_W = 34  # item name column, display columns
MAX_W = 100   # as render_table.py's total width

L10N = {
    "en": {"size": {"S": "S", "M": "M", "L": "L"},
           "size_label": {"S": "~1h", "M": "~half a day", "L": "1 day+"},
           "hours": "~{h}h", "days": "~{d} day", "days_pl": "~{d} days",
           "batch": "this batch {t}", "items": "{n} items", "done": "{ids} done {k}/{n} items",
           "next": "next {id}", "all_wait": "all waiting", "cost": "cost {c}",
           "wait": "waits on {w}", "aside": "Off the main line  ", "fastest": "Fastest: ", "optimal": "Optimal: ",
           "same": "same as Optimal",
           "eta": "all done {e}", "join": ", "},
    "zh-TW": {"size": {"S": "小", "M": "中", "L": "大"},
              "size_label": {"S": "約 1h", "M": "約半天", "L": "1 天以上"},
              "hours": "約 {h}h", "days": "約 {d} 天", "days_pl": "約 {d} 天",
              "batch": "本批 {t}", "items": "{n} 條", "done": "{ids} 完成 {k}/{n} 條",
              "next": "下一步 {id}", "all_wait": "全部在等", "cost": "費用 {c}",
              "wait": "等 {w}", "aside": "主線之外  ", "fastest": "Fastest：", "optimal": "Optimal：",
              "same": "與 Optimal 相同",
              "eta": "預計 {e} 全部完成", "join": "、"},
    "zh-CN": {"size": {"S": "小", "M": "中", "L": "大"},
              "size_label": {"S": "约 1h", "M": "约半天", "L": "1 天以上"},
              "hours": "约 {h}h", "days": "约 {d} 天", "days_pl": "约 {d} 天",
              "batch": "本批 {t}", "items": "{n} 条", "done": "{ids} 完成 {k}/{n} 条",
              "next": "下一步 {id}", "all_wait": "全部在等", "cost": "费用 {c}",
              "wait": "等 {w}", "aside": "主线之外  ", "fastest": "Fastest：", "optimal": "Optimal：",
              "same": "与 Optimal 相同",
              "eta": "预计 {e} 全部完成", "join": "、"},
}
# An ETA is a range somewhere in the value ("20-40 min", "~1-2 h", "1h30-2h",
# "1-2 working days", "20 minutes - 40 minutes") or "unknown" -- not a point,
# and not a date: "2026-12-01" and "2026-12" hold no range, and a "range" whose
# end is below its start ("12-01") is a date too (review B r2: the whole-value
# rule refused real ETAs) -- unless a unit stands on both sides: "45 min - 1 h"
# (review B r3: a unit of up to two words of 16 characters, and across units).
_RANGE = re.compile(
    r"(?<![\d.:-])(\d+(?:[.:]\d+)?)\s*((?:[^\d\s-]{1,16}\s*){0,2})(?:\d+\s*[^\d\s-]{0,16}\s*)?"
    r"(?:-|–|~|to|到)\s*(\d+(?:\.\d+)?)(?![\d.:-])\s*([^\d\s-]?)", re.I)
# The doubled prefix ("Fastest: Fastest: 6 -> 3") drew fine before 0.13.6.
_LABEL = re.compile(r"(?i)^\s*fastest\b|\bfastest\s*[:：]")
ARROW = " → "
# Characters that draw a line, or a look, nobody checked (review r1, r2).
_CTL = ("Cc", "Cf", "Zl", "Zp")
_DATE = re.compile(r"\b(?:19|20)\d\d-\d{1,2}\b")


def is_range(v: str) -> bool:
    v = str(v).strip()
    if re.fullmatch(r"(?i)unknown|未知", v):
        return True
    if _DATE.search(v):
        return False
    for m in _RANGE.finditer(v):
        a, b = float(m.group(1).replace(":", ".")), float(m.group(3))
        if b >= a or (m.group(2).strip() and m.group(4)):
            return True
    return False


def hours_text(h: int, lang: str = "en") -> str:
    """8 hours or more in days, rounded up to the half day: "~2.75 days" is an
    estimate dressed as a measurement."""
    t = L10N[lang]
    if h < 8:
        return t["hours"].format(h=h)
    d = math.ceil(h / 4) / 2
    return (t["days"] if d == 1 else t["days_pl"]).format(d=f"{d:g}")


def clip(s: str, w: int) -> str:
    if width(s) <= w:
        return s
    out = ""
    for ch in s:
        if width(out + ch) > w - 1:
            break
        out += ch
    return out + "…"


def check(rows: list[dict], plan: dict) -> list[str]:
    bad: list[str] = []
    if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
        return ["rows.json is a list of objects ({\"n\": ..., \"item\": ...})"]
    if not isinstance(plan, dict) or not isinstance(plan.get("milestones", []), list) \
            or not all(isinstance(m, dict) and isinstance(m.get("items", []), list) for m in plan.get("milestones") or []):
        return ["plan.json is an object whose milestones are a list of objects, each with a list of items"]
    sched = plan.get("kind") == "schedule"
    if plan.get("kind") not in (None, "backlog", "schedule"):
        bad.append(f"kind is backlog or schedule, got {plan.get('kind')!r}")
    ns = [str(r.get("n")) for r in rows]
    for n in sorted({n for n in ns if ns.count(n) > 1}):
        bad.append(f"row {n} is in rows.json {ns.count(n)} times: each row once, by its own n")
    placed = [str(n) for m in plan.get("milestones", []) for n in m.get("items", [])]
    for n in ns:
        if placed.count(n) != 1:
            bad.append(f"row {n} is on the timeline {placed.count(n)} time(s), exactly once is required")
    for n in sorted(set(placed) - set(ns)):
        bad.append(f"timeline item {n} is not a row")
    if not plan.get("milestones"):
        bad.append("no milestones")
    # S-backlog-014: an item without a check never enters a batch as ready.
    bad += route_problems(rows)
    route = {str(r.get("n")): r.get("route") for r in rows}
    for m in plan.get("milestones", []):
        if m.get("state") == "ready":
            for n in m.get("items", []):
                if route.get(str(n)) in ("checks-first", "owner-decision"):
                    bad.append(f"row {n} is {route[str(n)]} and sits in ready batch {m.get('id')}: only a row with a check is ready")
    for m in plan.get("milestones", []):
        st = m.get("state")
        if st not in GLYPH:
            bad.append(f"{m.get('id')}: state is done, ready or wait, got {st!r}")
        if st == "wait" and not m.get("wait"):
            bad.append(f"{m.get('id')}: waits, and does not say on whom")
        if st != "wait" and m.get("wait"):
            bad.append(f"{m.get('id')}: not waiting, and says it waits on {m['wait']}")
        if not m.get("items"):
            bad.append(f"{m.get('id')}: no items")
        if sched and m.get("eta") and not is_range(m["eta"]):
            bad.append(f"{m.get('id')}: eta {m['eta']!r} is not a range (10-20 min) or unknown")
    if sched:
        if plan.get("eta") and not is_range(plan["eta"]):
            bad.append(f"plan eta {plan['eta']!r} is not a range (1-2 h) or unknown")
        for r in rows:
            if r.get("eta") and not is_range(r["eta"]):
                bad.append(f"{r.get('n')}: eta {r['eta']!r} is not a range (10-20 min) or unknown")
    else:
        bad += fastest_problems(ns, plan)
        for r in rows:
            if str(r.get("size")) not in SIZES:
                bad.append(f"{r.get('n')}: size is S, M or L, got {r.get('size')!r}")
    return bad


def optimal_order(plan: dict) -> list[str]:
    return [str(n) for m in plan.get("milestones", []) for n in m.get("items", [])]


def _text_problems(what: str, v: str) -> list[str]:
    """A newline in it would add a line nobody checked (review r1)."""
    if any(unicodedata.category(c) in _CTL for c in v):
        return [f"{what} holds a control or format character (newline, line separator, escape, zero-width, bidi)"]
    if _LABEL.search(unicodedata.normalize("NFKC", v)):
        return [f"{what} repeats the Fastest label: the renderer writes it"]
    return []


def fastest_problems(ns: list[str], plan: dict) -> list[str]:
    f = plan.get("fastest")
    if not f:
        return ["no fastest (where Fastest differs from Optimal, and why)"]
    if isinstance(f, str):
        return _text_problems("fastest", f)
    if not isinstance(f, dict) or not isinstance(f.get("order"), list) \
            or not all(isinstance(n, (str, int)) for n in f["order"]) or not isinstance(f.get("why", ""), str):
        return ['fastest is {"order": [<n>, ...], "why": "<short reason>"}']
    bad: list[str] = []
    order = [str(n) for n in f["order"]]
    for n in ns:
        if order.count(n) != 1:
            bad.append(f"row {n} is in the fastest order {order.count(n)} time(s), exactly once is required")
    for n in sorted(set(order) - set(ns)):
        bad.append(f"fastest order item {n} is not a row")
    why = f.get("why", "").strip()
    bad += _text_problems("fastest why", why)
    if not bad and order != optimal_order(plan) and not why:
        bad.append("fastest differs from Optimal and gives no why")
    return bad


def fastest_text(plan: dict, t: dict) -> str:
    f = plan["fastest"]
    if isinstance(f, str):
        return f
    order = [str(n) for n in f["order"]]
    why = f.get("why", "").strip()
    head = t["same"] if order == optimal_order(plan) else ARROW.join(order)
    return t["join"].join([head, why]) if why else head


def render(rows: list[dict], plan: dict, lang: str = "en") -> str:
    if lang not in L10N:
        raise ValueError(f"unknown language {lang!r}: en, zh-TW or zh-CN")
    bad = check(rows, plan)
    if bad:
        raise ValueError("the timeline input is inconsistent:\n  " + "\n  ".join(bad))
    t = L10N[lang]
    sched = plan.get("kind") == "schedule"
    by_n = {str(r["n"]): r for r in rows}
    ms = plan["milestones"]
    nw = max([4] + [width(str(n)) + 1 for n in by_n])

    def hours(m: dict) -> int:
        return sum(HOURS[SIZES[str(by_n[str(n)]["size"])]] for n in m["items"])

    nxt = next((m["id"] for m in ms if m["state"] == "ready"), None)
    done = [m["id"] for m in ms if m["state"] == "done"]
    if sched:
        head = [t["items"].format(n=len(rows))]
    else:
        head = [t["batch"].format(t=hours_text(sum(hours(m) for m in ms if m["state"] != "done"), lang)),
                t["items"].format(n=len(rows))]
    if done:
        k = sum(len(m["items"]) for m in ms if m["state"] == "done")
        head[-1] = t["done"].format(ids=t["join"].join(done), k=k, n=len(rows))
    head.append(t["next"].format(id=nxt) if nxt else t["all_wait"])
    if sched and plan.get("eta"):
        head.append(t["eta"].format(e=plan["eta"]))
    if plan.get("cost"):
        head.append(t["cost"].format(c=plan["cost"]))
    out = [" · ".join(head), "│"]
    if not sched:
        out.insert(0, t["optimal"] + ARROW.join(
            f"{m['id']} {t['join'].join(str(n) for n in m['items'])}" for m in ms))
    for i, m in enumerate(ms):
        last = i == len(ms) - 1
        if m["state"] == "wait":
            tail = t["wait"].format(w=m["wait"])
        elif sched:
            tail = str(m.get("eta", ""))
        else:
            tail = hours_text(hours(m), lang)
        out.append(f"{GLYPH[m['state']]} {m['id']} {m['title']}  {tail}".rstrip())
        bar = "    " if last else "│   "
        for n in m["items"]:
            r = by_n[str(n)]
            label = pad(clip(str(r["item"]), LABEL_W), LABEL_W)
            if sched:
                info = str(r.get("eta", ""))
            else:
                s = SIZES[str(r["size"])]
                info = f"{t['size'][s]} · {t['size_label'][s]}"
            out.append(f"{bar}{pad(str(n), nw)}{label}  {info}".rstrip())
        if not last:
            out.append("│")
    if plan.get("aside"):
        out += ["", t["aside"] + " · ".join(plan["aside"])]
    if not sched:
        if isinstance(plan["fastest"], str):
            print('render_timeline: a string fastest is deprecated and goes after 0.13.6: write '
                  '{"order": [<n>, ...], "why": "<short reason>"}', file=sys.stderr)
        out.append(t["fastest"] + fastest_text(plan, t))
    ctl = [i for i, ln in enumerate(out) if any(unicodedata.category(c) in _CTL for c in ln)]
    if ctl and not sched:
        raise ValueError(f"line {ctl[0] + 1} holds a control or format character (newline, line separator, "
                         f"escape, zero-width, bidi): {clip(out[ctl[0]], 120)!r}")
    wide = [ln for ln in out if width(ln) > MAX_W]
    if wide:
        raise ValueError(f"{len(wide)} line(s) wider than {MAX_W} columns; shorten a title, "
                         f"the aside, fastest or the batches: {clip(wide[0], 120)!r}")
    return "\n".join(out)


def _selftest() -> int:
    bad: list[str] = []

    def eq(got, want, what):
        if got != want:
            bad.append(f"{what}: got {got!r}, want {want!r}")

    rows = [{"n": "1a", "item": "send the request", "size": "S"},
            {"n": "3", "item": "一個很長很長很長很長很長很長很長很長很長的條目名稱 with latin", "size": "中"},
            {"n": "6", "item": "backend + DB", "size": "L"}]
    plan = {"milestones": [
        {"id": "B0", "title": "send now", "state": "done", "items": ["1a"]},
        {"id": "B1", "title": "backend + DB", "state": "ready", "items": ["6"]},
        {"id": "B2", "title": "then", "state": "wait", "wait": "B1", "items": ["3"]}],
        "aside": ["7 waits on 12-19"], "fastest": {"order": ["6", "3", "1a"], "why": "as above"}}
    lines = render(rows, plan).split("\n")
    eq(lines[0], "Optimal: B0 1a → B1 6 → B2 3", "the first line is Optimal")
    eq(lines[1], "this batch ~1.5 days · B0 done 1/3 items · next B1", "first line: done batches are not left")
    eq(lines[-1], "Fastest: 6 → 3 → 1a, as above", "the last line is Fastest")
    eq([hours_text(h) for h in (4, 8, 12, 22)], ["~4h", "~1 day", "~1.5 days", "~3 days"], "days round up")
    for p, what in ((dict(plan, milestones=plan["milestones"][1:]), "a row off the timeline"),
                    (dict(plan, fastest=""), "no Fastest")):
        try:
            render(rows, p)
            bad.append(f"{what}: not refused")
        except ValueError:
            pass
    print("render_timeline selftest: " + ("PASS" if not bad else f"FAIL -- {len(bad)}"))
    for b in bad:
        print("  " + b)
    return 1 if bad else 0


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    if "--selftest" in args:
        return _selftest()
    lang = "en"
    if args[:1] == ["--lang"]:
        if len(args) < 2:
            print("render_timeline: --lang needs en, zh-TW or zh-CN", file=sys.stderr)
            return 2
        lang, args = args[1], args[2:]
    if len(args) != 2:
        print("usage: render_timeline.py [--lang en|zh-TW|zh-CN] rows.json plan.json", file=sys.stderr)
        return 2
    try:
        rows = json.loads(Path(args[0]).read_text(encoding="utf-8"))
        plan = json.loads(Path(args[1]).read_text(encoding="utf-8"))
        print(render(rows, plan, lang))
    except (OSError, ValueError, KeyError, TypeError, RecursionError) as e:
        print(f"render_timeline: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
