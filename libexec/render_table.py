#!/usr/bin/env python3
"""Render a backlog ranking as a fixed-width box table (`ant backlog table`).

Why a script and not a table drawn by the model: column widths have to be
counted by East Asian Width (a CJK character is two columns, ASCII one), and
rows mix scripts. A hand-drawn table skews at its first wrapped line, and a
skewed table looks like odd data, not a broken renderer -- the reader starts
doubting the numbers.

It does not rank, count or verify: the counts come from the kit's
_backlog_ranking.py, the order from judgment (references/backlog.md). It only
draws, and refuses what it cannot draw truthfully.

    render_table.py [--lang en|zh-TW|zh-CN] [rows.json]     (stdin when no file)
    render_table.py --selftest

rows.json = [{"n": "1", "item": "...", "why": "...", "size": "M", "cost": "0"}, ...]

A row may carry "route": ready (with "check", the exact test), checks-first
(with "owner") or owner-decision; when any row does, the table gains a Route
column and an untagged row shows "-" (S-backlog-013).
"""

from __future__ import annotations

import json
import sys
import unicodedata

# Inner widths (display columns between two │) per language. Total width =
# sum + len + 1 = 100 columns: a table that passes through a chat renderer
# with an indent or a side panel this program cannot see needs headroom, and
# a few columns of overflow is the worst amount -- it reads as odd data, not
# as a broken layout. Every column must fit its own header (_assert_uniform).
LOCALES = {
    "en": {"headers": ("#", "Item", "Why", "Size", "Cost"), "widths": (4, 28, 44, 6, 12)},
    "zh-TW": {"headers": ("#", "項目", "理由", "量", "費用"), "widths": (4, 28, 46, 4, 12)},
    "zh-CN": {"headers": ("#", "项目", "理由", "量", "费用"), "widths": (4, 28, 46, 4, 12)},
}
KEYS = ("n", "item", "why", "size", "cost")
# The Route column takes its width from Why, so the total stays 100.
ROUTE_W = 10
ROUTES = {
    "en": {"header": "Route", "ready": "ready", "checks-first": "checks", "owner-decision": "owner"},
    "zh-TW": {"header": "路線", "ready": "就緒", "checks-first": "先建檢查", "owner-decision": "待決定"},
    "zh-CN": {"header": "路线", "ready": "就绪", "checks-first": "先建检查", "owner-decision": "待决定"},
}


def route_problems(rows: list[dict]) -> list[str]:
    """A route must be one of three, and a ready one names its check, a checks-first one its owner."""
    bad = []
    for i, r in enumerate(rows):
        route = r.get("route")
        if route is None:
            continue
        if route not in ROUTES["en"] or route == "header":
            bad.append(f"row {i + 1}: route is ready, checks-first or owner-decision, got {route!r}")
        elif route == "ready" and not str(r.get("check") or "").strip():
            bad.append(f"row {i + 1}: route ready names no check (\"check\": the exact test that reproduces it)")
        elif route == "checks-first" and not str(r.get("owner") or "").strip():
            bad.append(f"row {i + 1}: route checks-first names no owner (\"owner\": who builds the check)")
    return bad

# The consumer renders cells as markdown, so a cell must be plain text: `**no**`
# is 6 columns raw and 2 rendered, the renderer pads for 6, the chat eats 4,
# and that row comes out 4 columns short. Refuse rather than draw it.
_HAZARDS = (
    ("**", "emphasis (bold)"),
    ("__", "emphasis (bold)"),
    ("~~", "strikethrough"),
    ("`", "inline code"),
    ("](", "link"),
)


def markdown_hazards(s: str) -> list[str]:
    """The constructs markdown would eat in this cell; [] = plain text."""
    found = [name for tok, name in _HAZARDS if tok in s]
    if "*" in s.replace("**", ""):
        found.append("emphasis (italic *)")
    # An intraword _ is not emphasis in CommonMark (actor_id is safe); only one
    # at a word boundary is.
    for i, ch in enumerate(s):
        if ch != "_":
            continue
        before = s[i - 1] if i else " "
        after = s[i + 1] if i + 1 < len(s) else " "
        if not before.isalnum() or not after.isalnum():
            found.append("emphasis (_ at a word boundary)")
            break
    return sorted(set(found))


def width(s: str) -> int:
    """Display columns: East Asian Wide / Fullwidth 2, combining marks 0, the rest 1."""
    return sum(
        0 if unicodedata.combining(c) else (2 if unicodedata.east_asian_width(c) in "WF" else 1)
        for c in s
    )


def _breakable(ch: str) -> bool:
    """May a line break right before this character (CJK, fullwidth, space)?"""
    return ch.isspace() or unicodedata.east_asian_width(ch) in "WF"


def wrap(s: str, w: int) -> list[str]:
    """Break by display width. CJK breaks anywhere; a Latin word goes back to
    its last space (found on the line before rstrip, or a break that sits
    exactly at the line's end is lost and a whole word moves down)."""
    if w <= 0:
        return [""]
    out: list[str] = []
    for para in s.split("\n"):
        line = ""
        for ch in para:
            if width(line) + width(ch) > w:
                cut, rest = line, ""
                i = line.rfind(" ")
                if not _breakable(ch) and i > 0:
                    cut, rest = line[:i].rstrip(), line[i + 1:]
                out.append(cut)
                line = rest
            line += ch
        out.append(line)
    return out or [""]


def pad(s: str, w: int, align: str = "left") -> str:
    gap = w - width(s)
    if gap <= 0:
        return s
    if align == "center":
        left = gap // 2
        return " " * left + s + " " * (gap - left)
    return s + " " * gap


def render(rows: list[dict], lang: str = "en") -> str:
    if lang not in LOCALES:
        raise ValueError(f"unknown language {lang!r}: en, zh-TW or zh-CN")
    headers, widths = LOCALES[lang]["headers"], LOCALES[lang]["widths"]
    if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
        raise ValueError('rows.json is a list of objects ({"n": ..., "item": ...})')
    bad = route_problems(rows)
    if bad:
        raise ValueError("; ".join(bad))
    keys = KEYS
    if any("route" in r for r in rows):
        names = ROUTES[lang]
        headers = headers + (names["header"],)
        widths = widths[:2] + (widths[2] - ROUTE_W - 1,) + widths[3:] + (ROUTE_W,)
        rows = [dict(r, route=names.get(r.get("route"), "-")) for r in rows]
        keys = KEYS + ("route",)
    for i, r in enumerate(rows):
        for k in keys:
            hz = markdown_hazards(str(r.get(k, "")))
            if hz:
                raise ValueError(
                    f"row {i + 1}, `{k}` carries markdown: {', '.join(hz)}. Cells must be plain "
                    "text -- the consumer renders it away and the row comes out shorter. Put "
                    "emphasis in the note outside the table.")

    def rule(left: str, mid: str, right: str) -> str:
        return left + mid.join("─" * w for w in widths) + right

    def row(cells: list[str], align: str = "left") -> str:
        return "│" + "│".join(" " + pad(c, w - 2, align) + " " for c, w in zip(cells, widths)) + "│"

    out = [rule("┌", "┬", "┐"), row(list(headers), "center"), rule("├", "┼", "┤")]
    for i, r in enumerate(rows):
        cols = [wrap(str(r.get(k, "")), w - 2) for k, w in zip(keys, widths)]
        height = max(len(c) for c in cols)
        # Vertically centred: a three-line row puts # / size / cost on the middle line.
        placed = [[""] * height for _ in cols]
        for ci, c in enumerate(cols):
            top = (height - len(c)) // 2
            placed[ci][top: top + len(c)] = c
        for line in range(height):
            out.append(row([placed[ci][line] for ci in range(len(cols))]))
        out.append(rule("├", "┼", "┤") if i < len(rows) - 1 else rule("└", "┴", "┘"))
    _assert_uniform(out, widths)
    return "\n".join(out)


def _assert_uniform(lines: list[str], widths: tuple[int, ...]) -> None:
    """Every line is exactly the declared width, or nothing is returned.
    pad() returns content wider than its target unchanged, so a column too
    narrow for its own header would emit rows one column over and nothing
    would say so; the check sits where every line passes and raises."""
    want = sum(widths) + len(widths) + 1
    bad = [(i, width(line)) for i, line in enumerate(lines) if width(line) != want]
    if bad:
        first, got = bad[0]
        raise ValueError(
            f"the table is not uniform: {want} columns declared, {len(bad)} line(s) differ, the "
            f"first is line {first + 1} ({got} columns). Most often a column cannot fit its own "
            "header: check widths[i] - 2 >= width(headers[i]).")


def _selftest() -> int:
    bad: list[str] = []

    def eq(got, want, what):
        if got != want:
            bad.append(f"{what}: got {got!r}, want {want!r}")

    for lang, loc in LOCALES.items():
        tight = [h for h, w in zip(loc["headers"], loc["widths"]) if width(h) > w - 2]
        eq(tight, [], f"{lang}: every column fits its header")
    if bad:
        for b in bad:
            print(f"  x {b}")
        print(f"render_table selftest: FAIL -- {len(bad)}")
        return 1
    eq(width("中"), 2, "CJK is 2 wide")
    eq(width("a"), 1, "ASCII is 1 wide")
    eq(width("（"), 2, "a fullwidth parenthesis is 2 wide")
    eq(width("é"), 1, "a combining mark takes no width")
    eq(wrap("一二三四五", 4), ["一二", "三四", "五"], "CJK wraps anywhere")
    eq(wrap("alpha beta gamma", 11), ["alpha beta", "gamma"], "Latin wraps at a space")
    try:
        render([{"n": "1", "item": "x", "why": "it **never** ran", "size": "M", "cost": "0"}])
        bad.append("a bold cell was not refused")
    except ValueError as exc:
        if "bold" not in str(exc):
            bad.append(f"the refusal does not name bold: {exc}")
    eq(markdown_hazards("actor_id and company_teardown"), [], "an intraword _ is not flagged")
    for lang, loc in LOCALES.items():
        widths = loc["widths"]
        per = (widths[2] - 2) // 2
        t = render([{"n": "1", "item": "一" * ((widths[1] - 2) // 2 * 2 + 1),
                     "why": "一" * (per * 3 + 1), "size": "M", "cost": "0"}], lang)
        ws = {width(x) for x in t.split("\n")}
        eq(ws, {sum(widths) + len(widths) + 1}, f"{lang}: every line as wide as declared, wrapped rows too")
    for b in bad:
        print(f"  x {b}")
    print("render_table selftest: " + ("PASS" if not bad else f"FAIL -- {len(bad)}"))
    return 1 if bad else 0


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    if "--selftest" in args:
        return _selftest()
    lang = "en"
    if args[:1] == ["--lang"]:
        if len(args) < 2:
            print("render_table: --lang needs en, zh-TW or zh-CN", file=sys.stderr)
            return 2
        lang, args = args[1], args[2:]
    try:
        if args and args[0] != "-":
            with open(args[0], encoding="utf-8") as f:
                rows = json.load(f)
        else:
            rows = json.load(sys.stdin)
        print(render(rows, lang))
    except (OSError, ValueError) as e:
        print(f"render_table: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
