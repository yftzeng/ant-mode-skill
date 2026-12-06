---
name: backlog
description: Show and rank the backlog, read-only. Drift and time-gated entries first, candidates checked as not already fixed, a 4-6 row table by Impact, the Optimal plan as a timeline and Fastest in one line. Use for "/backlog", "what next", "rank the backlog", 「接下來做什麼」.
---

# backlog

Read `../ant-mode/references/backlog.md` (the ant-mode skill's `references/backlog.md`) now and follow it in full, in its order. It is the one copy of the method; this file only makes it a command.

The commands it uses, from the path session start printed:

- `ant backlog show` for every number, drift and time-gated entry
- `ant stale` and `ant backlog check` to drop candidates already fixed or deployed
- `ant backlog table` and `ant backlog timeline` to draw; never by hand

Arguments after `/backlog` (a priority such as `P0,P1`, a domain, a count) narrow which entries are ranked; they never change the method.
