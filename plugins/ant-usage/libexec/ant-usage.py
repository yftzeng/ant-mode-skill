#!/usr/bin/env python3
"""ant usage -- token usage of Claude Code sessions and of the account, the
guard that pauses a session on a spike, and ant claude-batch. Run through
libexec/ant-usage.sh or ant-claude-batch.sh; python3 standard library only.

Units are input-token equivalents, an ESTIMATE from API list-price ratios
(input 1, cache write 1.25, cache read 0.1, output 5), not the plan's own
accounting. They answer "which session, which day, which batch", not "how
many percent of my plan".

Sources (<dir> is $ANT_USAGE_DIR, else <claude dir>/ant-usage; <claude dir>
is $CLAUDE_CONFIG_DIR, else ~/.claude):
  transcripts   <claude dir>/projects/<project>/<session>.jsonl (+ <session>/subagents/*.jsonl):
                lines carrying message.usage and a top-level timestamp. One API
                message can be written as several lines with the same message
                id; it is counted once.
  snapshots     <dir>/statusline.jsonl, written by `ant usage statusline-tap`
                from the statusline's stdin: the only source of the account's
                seven-day / five-hour %. Without it the account rule is
                "off", never an error.
  batch log     <dir>/batch.jsonl, one line per ant claude-batch call.
  fork log      <dir>/fork.jsonl, one line per fork the fork rule allowed
                because its prompt said why (ant-fork-ok).
  state         <dir>/state/: per session, the byte offset read so far and the
                last hour's records; ack.json; batch/<job>.json ledgers. Files
                untouched for 7 days are pruned.
  config        <dir>/config (key=value): the user's own thresholds, and the
                only place usage_guard=off or a looser threshold is read from.
                A repo's .ant/config may only make a threshold stricter.

The guard catches accidental usage blowups; it is advisory against an agent
running as the same user that is trying to defeat it, and so it never risks a
false deny (one pauses every session) to chase a spelling. It reads
what a tool call says, and a determined script can always write these files
or call claude itself. It closes the obvious doors (an agent acking its own
pause, editing the user config, a raw print-mode claude call without the lean flags);
scripts that call claude internally are covered by ant claude-batch and a
repo's own scan of its call sites, not by this hook.
"""

import json
import math
import os
import re
import shlex
import subprocess
import sys
import time
from datetime import datetime, timezone

W_IN, W_CW, W_CR, W_OUT = 1.0, 1.25, 0.1, 5.0
UNITS_NOTE = ("units = input-token equivalents, an estimate from API list-price ratios "
              "(input 1, cache write 1.25, cache read 0.1, output 5), not the plan's accounting")
TAIL = 2 * 1024 * 1024        # the most a check reads of a transcript, ever
WINDOW = 3600                 # the burn window and the account rule's window
SNAP_MAX_AGE = 30 * 60        # an older snapshot says nothing about now
FUTURE_SLACK = 300            # a record more than this ahead of now is not believed
PRUNE_AGE = 7 * 86400
SNAP_TAIL = 256 * 1024
SNAP_MAX = int(os.environ.get("ANT_USAGE_SNAPSHOT_MAX") or 1024 * 1024)
BATCH_MAX = int(os.environ.get("ANT_USAGE_BATCH_MAX") or 4 * 1024 * 1024)
BATCH_TAIL = 1024 * 1024
ERRORS_MAX = 64 * 1024
TAP_TIMEOUT = float(os.environ.get("ANT_USAGE_TAP_TIMEOUT") or 10)
DEFAULTS = {
    "usage_ctx_warn": 250000,         # tokens of context per call: finish the item, then hand over
    "usage_warn_every": 20,           # calls between two context warnings
    "usage_burn_pause": 10000000,     # units in the last 60 min of this session
    "usage_week_pct_per_hour": 5,     # seven-day % points gained in the last hour
    "usage_project_hours": 5,         # how far the last hour's pace is projected
    "usage_batch_pause": 5000000,     # units of ant claude-batch calls in the last 60 min, all jobs
    "usage_fork_ctx": 100000,         # tokens of context per call above which a fork is refused
    "usage_ctx_handoff": 300000,      # tokens of context per call above which the agent hands over
    "usage_poll_repeat": 3,           # the same wait/check command this often in the last 10 calls is polling
}
# A larger value is stricter for these; for every other key a smaller one is.
STRICTER_IF_LARGER = {"usage_project_hours"}
LEAN_HINT = ('--setting-sources user --strict-mcp-config --tools "<only the tools it needs>", '
             'run from a directory outside the repo')
PAUSE_RULES = ("burn", "account", "batch", "context")      # what `ant usage ack` covers by default
ACK_RULES = ("burn", "account", "batch", "context", "lean", "fork", "handoff", "poll", "dupmem")
RECENT = 10                   # the calls the poll rule looks back over
MEM_MAX = 200                 # memory files a session's state remembers
HANDOFF_TOOLS = ("SubagentHandback", "SendMessage")           # reporting: allowed past the hand-over point
STATUS_FILE = re.compile(r"(?i)status[^/]*\.md$")
FORK_LEVELS = ("off", "warn", "deny")                      # usage_fork, loosest first
FORK_OK = re.compile(r"^[ \t]*ant-fork-ok:(.*)$", re.M)  # linear: (.*?)[ \t]*$ was quadratic on long blank runs
FORK_REASON_MIN = 20
FORK_MAX = 256 * 1024
FORK_TAIL = 256 * 1024
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
_HERE = os.path.dirname(os.path.abspath(__file__))
# The ant command, when this copy sits inside the ant-mode plugin (plugins/ant-usage).
# Installed on its own there is none, and no message may send the agent to it: the
# user's steps go through ant-usage.sh, and the files are written by hand.
_ANT = os.path.normpath(os.path.join(_HERE, "..", "..", "..", "bin", "ant"))
USAGE = f"{_ANT} usage" if os.path.isfile(_ANT) else f"bash {os.path.join(_HERE, 'ant-usage.sh')}"
if os.path.isfile(_ANT):
    STATUS_STEP = f"`{_ANT} brief --status > <scratchpad>/status-<task>.md`"
    BRIEF_STEP = f"made with `{_ANT} brief > <scratchpad>/brief-<task>.md` plus the task's own lines"
    BATCH_STEP = f"run it through `{_ANT} claude-batch` (lean, with a call and token budget), or pass {{lean}}"
else:
    STATUS_STEP = "a file <scratchpad>/status-<task>.md"
    BRIEF_STEP = "you write, <scratchpad>/brief-<task>.md: the goal, the decisions, the files, the next step"
    BATCH_STEP = "pass {lean}"
ENTRY_POINTS = ("ant", "ant-usage.sh", "ant-usage.py")
SHELLS = ("bash", "sh", "zsh", "dash", "ksh")
KEYWORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "{", "}", "time", "fi", "done"}
WRAPPERS = {"env", "command", "exec", "nohup", "nice", "sudo", "xargs", "stdbuf", "setsid", "timeout",
            "caffeinate", "ionice", "chronic"}
WRITE_HINT = re.compile(r">|\b(tee|cp|mv|install|dd|ln|touch|rm|truncate|chmod|sed\s+-i|perl|python3?|ruby|node)\b")
EDIT_TOOLS = ("Write", "Edit", "MultiEdit", "NotebookEdit")


def now():
    return float(os.environ.get("ANT_USAGE_NOW") or time.time())


def claude_dir():
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")


def usage_dir():
    """<claude dir>/ant-usage. $ANT_USAGE_DIR is honoured only inside <claude dir>, or when
    $ANT_USAGE_TEST=1 (the test suite): a repo's settings env must not move the guard's state."""
    default = os.path.join(claude_dir(), "ant-usage")
    alt = os.environ.get("ANT_USAGE_DIR")
    if alt:
        real, top = os.path.realpath(alt), os.path.realpath(claude_dir())
        if os.environ.get("ANT_USAGE_TEST") == "1" or real == top or real.startswith(top + os.sep):
            return alt
    return default


def ensure_dir(d):
    """Make d (and the usage dir above it) private to this user."""
    top = usage_dir()
    os.makedirs(top, mode=0o700, exist_ok=True)
    try:
        if os.stat(top).st_mode & 0o777 != 0o700:
            os.chmod(top, 0o700)
    except OSError:
        pass
    os.makedirs(d, mode=0o700, exist_ok=True)


def num(v):
    """v as a finite float, or None (booleans and strings are not numbers here)."""
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    return float(v) if math.isfinite(v) else None


def n(x):
    return f"{int(round(x)):,}"


def mega(x):
    return f"{x / 1e6:,.1f}M"


def local(ts, fmt="%Y-%m-%d %H:%M"):
    return datetime.fromtimestamp(ts).astimezone().strftime(fmt + " %Z").strip()


def parse_ts(v):
    if num(v) is not None:
        return float(v)
    if not isinstance(v, str) or not v:
        return None
    try:
        return datetime.fromisoformat(v.replace("Z", "+00:00")).timestamp()
    except ValueError:
        pass
    try:
        return datetime.strptime(v[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    except ValueError:
        return None


def log_error(where, e):
    """One line per swallowed failure, so failing open is never silent. Capped."""
    try:
        p = os.path.join(usage_dir(), "errors.log")
        ensure_dir(usage_dir())
        append_capped(p, f"{datetime.now().isoformat(timespec='seconds')} {where}: {type(e).__name__}: {e}\n",
                      ERRORS_MAX)
    except Exception:  # noqa: BLE001 -- the error log must not raise either
        pass


KV_MAX = 64 * 1024


def read_kv(p):
    """key=value lines, first match wins; at most 64 KB, never through a symlink."""
    vals = {}
    try:
        fd = os.open(p, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
        with os.fdopen(fd, "rb") as f:
            data = f.read(KV_MAX)
    except OSError:
        return vals
    for line in data.decode("utf-8", "replace").splitlines():
        k, sep, v = line.partition("=")
        if sep and k.strip() not in vals:
            vals[k.strip()] = v.strip()[:1000]
    return vals


def repo_config_path(cwd):
    d = os.path.abspath(cwd or ".")
    while True:
        p = os.path.join(d, ".ant", "config")
        if os.path.isfile(p):
            return p
        up = os.path.dirname(d)
        if up == d:
            return None
        d = up


def positive(v):
    return int(v) if len(v) <= 12 and v.isascii() and v.isdigit() and 0 < int(v) < 10 ** 12 else None


def user_config_path():
    """The user's own file: always <claude dir>/ant-usage/config, whatever $ANT_USAGE_DIR says."""
    return os.path.join(claude_dir(), "ant-usage", "config")


def safe_to_run(p):
    """usage_notify_cmd executes: its file must be this user's, not group/world-writable, not a symlink."""
    try:
        st = os.lstat(p)
    except OSError:
        return False
    import stat
    return (stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and not st.st_mode & 0o022)


def config(cwd):
    """config_(cwd), or the defaults when it cannot be read: a hostile repo file never crashes the guard."""
    try:
        return config_(cwd)
    except Exception as e:  # noqa: BLE001
        log_error("config", e)
        out = dict(DEFAULTS)
        out.update(usage_guard="on", usage_account="on", usage_mode="warn", notify_cmd="", usage_fork="deny")
        return out


def config_(cwd):
    """Thresholds: the defaults, then the user's own <dir>/config (any value,
    and the only place usage_guard=off is honoured), then the nearest repo
    .ant/config above cwd, which may only make a threshold stricter."""
    user = read_kv(user_config_path())
    rp = repo_config_path(cwd)
    repo = read_kv(rp) if rp else {}
    out = {}
    for k, dv in DEFAULTS.items():
        base = positive(user.get(k, "")) or dv
        r = positive(repo.get(k, ""))
        if r is not None:
            base = max(base, r) if k in STRICTER_IF_LARGER else min(base, r)
        out[k] = base
    out["usage_guard"] = (user.get("usage_guard", "") or "on").lower()
    # Off is looser, so only the user's own file can say it.
    out["usage_account"] = "off" if user.get("usage_account", "").lower() == "off" else "on"
    # warn (default) or block; a repo may only tighten it to block.
    mode = (user.get("usage_mode", "") or "warn").lower()
    if (repo.get("usage_mode", "") or "").lower() == "block":
        mode = "block"
    out["usage_mode"] = mode if mode in ("warn", "block") else "warn"
    # deny (default), warn or off; the user's file may set any, a repo may only tighten.
    fork = (user.get("usage_fork", "") or "").lower()
    fork = fork if fork in FORK_LEVELS else "deny"
    rfork = (repo.get("usage_fork", "") or "").lower()
    if rfork in FORK_LEVELS and FORK_LEVELS.index(rfork) > FORK_LEVELS.index(fork):
        fork = rfork
    out["usage_fork"] = fork
    # It executes, so it is read from the user's own file only, never a repo's.
    out["notify_cmd"] = user.get("usage_notify_cmd", "")
    return out


# ---------------------------------------------------------------- files

def open_private(p, flags):
    return os.open(p, flags | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_CLOEXEC", 0), 0o600)


def load_json(p, default):
    try:
        with open(p, encoding="utf-8") as f:
            v = json.load(f)
            return v if isinstance(v, type(default)) else default
    except (OSError, ValueError):
        return default


def save_json(p, v):
    ensure_dir(os.path.dirname(p))
    tmp = f"{p}.{os.getpid()}.tmp"
    try:
        os.unlink(tmp)
    except OSError:
        pass
    fd = open_private(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(v, f, separators=(",", ":"))
    os.replace(tmp, p)


class Lock:
    """An exclusive flock on <path>.lock (O_NOFOLLOW)."""

    def __init__(self, path):
        ensure_dir(os.path.dirname(path))
        self.fd = open_private(path + ".lock", os.O_WRONLY | os.O_CREAT | os.O_APPEND)

    def __enter__(self):
        import fcntl
        fcntl.flock(self.fd, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        import fcntl
        fcntl.flock(self.fd, fcntl.LOCK_UN)
        os.close(self.fd)


def append_capped(p, text, cap):
    """Append text to p; past cap, keep its newest half. Under p's lock, so two
    writers never interleave a trim with an append."""
    with Lock(p):
        fd = open_private(p, os.O_WRONLY | os.O_CREAT | os.O_APPEND)
        with os.fdopen(fd, "a", encoding="utf-8") as f:
            f.write(text)
            size = f.tell()
        if size > cap:
            with open(p, "rb") as f:
                f.seek(-(cap // 2), os.SEEK_END)
                f.readline()
                keep = f.read()
            tmp = f"{p}.{os.getpid()}.tmp"
            try:
                os.unlink(tmp)
            except OSError:
                pass
            with os.fdopen(open_private(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL), "wb") as f:
                f.write(keep)
            os.replace(tmp, p)


def prune(d, t):
    """Remove state files untouched for 7 days."""
    try:
        for name in os.listdir(d):
            p = os.path.join(d, name)
            if (os.path.isfile(p) and not os.path.islink(p) and not name.startswith("pause-")
                    and os.path.getmtime(p) < t - PRUNE_AGE):
                os.unlink(p)
    except OSError:
        pass


def jsonl_tail(p, tail, t):
    """The JSON objects with a believable numeric ts in the last `tail` bytes of p, oldest first."""
    try:
        size = os.path.getsize(p)
        with open(p, "rb") as f:
            if size > tail:
                f.seek(size - tail)
                f.readline()
            data = f.read()
    except OSError:
        return []
    out = []
    for line in data.split(b"\n"):
        try:
            s = json.loads(line)
        except ValueError:
            continue
        if isinstance(s, dict):
            ts = num(s.get("ts"))
            if ts is not None and 0 < ts <= t + FUTURE_SLACK:
                s["ts"] = ts
                out.append(s)
    return sorted(out, key=lambda s: s["ts"])


# ---------------------------------------------------------------- transcripts

def record(line):
    """One usage record from a transcript line, or None."""
    if b'"usage"' not in line:
        return None
    try:
        d = json.loads(line)
    except ValueError:
        return None
    m = d.get("message") if isinstance(d, dict) else None
    u = m.get("usage") if isinstance(m, dict) else None
    if not isinstance(u, dict):
        return None

    def g(k):
        return num(u.get(k)) or 0.0

    i, cw, cr, o = (g("input_tokens"), g("cache_creation_input_tokens"),
                    g("cache_read_input_tokens"), g("output_tokens"))
    rid = m.get("id") or d.get("requestId") or d.get("uuid")
    return {"id": rid if isinstance(rid, str) else None,
            "ts": parse_ts(d.get("timestamp")),
            "ctx": i + cw + cr,
            "units": i * W_IN + cw * W_CW + cr * W_CR + o * W_OUT}


def read_from(path, start):
    """Records appended to path since byte `start` (None: the tail), never more
    than TAIL bytes. Returns (records, next offset, whether bytes were skipped)."""
    size = os.path.getsize(path)
    if not isinstance(start, int) or start < 0 or start > size:
        start = max(0, size - TAIL)
        skipped = start > 0
    else:
        skipped = False
        if size - start > TAIL:
            start, skipped = size - TAIL, True
    with open(path, "rb") as f:
        f.seek(start)
        data = f.read(size - start)
    lines = data.split(b"\n")
    keep = lines[-1]                       # a line still being written: next time
    body = lines[:-1]
    if skipped and body:
        body = body[1:]                    # the first line starts mid-way
    recs = [r for r in (record(x) for x in body) if r]
    loads = [m for m in (memory_load(x) for x in body if b'"nested_memory"' in x) if m]
    return recs, start + len(data) - len(keep), skipped, loads


def memory_load(line):
    """(path, sha256 of the content) of a nested memory attachment line, or None."""
    try:
        d = json.loads(line)
    except ValueError:
        return None
    a = d.get("attachment") if isinstance(d, dict) and isinstance(d.get("attachment"), dict) else {}
    if a.get("type") != "nested_memory" or not isinstance(a.get("path"), str):
        return None
    c = a.get("content")
    c = c.get("content") if isinstance(c, dict) else c
    import hashlib
    return a["path"], hashlib.sha256((c if isinstance(c, str) else "").encode("utf-8", "replace")).hexdigest()


def safe(sid):
    return re.sub(r"[^A-Za-z0-9_.-]", "_", sid or "unknown")[:80]


def session_view(sid, tpath, t):
    """This session's state, advanced to the end of its transcript."""
    sp = os.path.join(usage_dir(), "state", safe(sid) + ".json")
    st = load_json(sp, {})
    calls = st.get("calls") if isinstance(st.get("calls"), int) else 0
    warned = st.get("warned_at") if isinstance(st.get("warned_at"), int) else None
    if st.get("path") != tpath:
        st = {"path": tpath}
    st["calls"], st["warned_at"] = calls, warned
    if not tpath or not os.path.isfile(tpath):
        return sp, st, False
    new, off, skipped, loads = read_from(tpath, st.get("offset"))
    # S-usage-guard-042: a repository file loaded from a second checkout.
    mem = st.get("mem") if isinstance(st.get("mem"), dict) else {}
    st["dupnew"] = []
    for path, sha in loads:
        root, ident = memory_key(path, None, sha)
        ident = json.dumps(ident)
        first = mem.setdefault(ident, root) if len(mem) < MEM_MAX or ident in mem else root
        if first != root:
            st["dupnew"].append([path, first])
    st["mem"] = mem
    recs = {}
    for r in st.get("recs", []) if isinstance(st.get("recs"), list) else []:
        if (isinstance(r, list) and len(r) == 3 and num(r[0]) is not None and num(r[1]) is not None
                and isinstance(r[2], str)):
            recs[r[2]] = r
    for r in new:
        ts = r["ts"] if r["ts"] is not None and r["ts"] <= t + FUTURE_SLACK else t
        key = r["id"] or f"{ts}:{r['units']}"
        recs[key] = [ts, r["units"], key]   # a later line of the same message wins
        if r["ctx"] > 0:
            st["last_ctx"], st["last_ts"] = r["ctx"], ts
    if skipped:
        st["gap_after"] = min((r["ts"] for r in new if r["ts"] is not None), default=t)
    st["recs"] = sorted((r for r in recs.values() if r[0] >= t - WINDOW), key=lambda r: r[0])
    st["offset"] = off
    if num(st.get("last_ctx")) is None:
        st["last_ctx"] = 0
    if num(st.get("gap_after")) is None:
        st.pop("gap_after", None)
    return sp, st, True


# ---------------------------------------------------------------- snapshots and the batch log

def snap_path():
    return os.path.join(usage_dir(), "statusline.jsonl")


def batch_path():
    return os.path.join(usage_dir(), "batch.jsonl")


def fork_path():
    return os.path.join(usage_dir(), "fork.jsonl")


def job_of(r):
    j = r.get("job")
    return j if isinstance(j, str) and NAME_RE.match(j) else "?"


def batch_rule(t, cfg):
    """(level, text) for the ant claude-batch calls of the last 60 min, every job and session together."""
    recs = [r for r in jsonl_tail(batch_path(), BATCH_TAIL, t)
            if r["ts"] >= t - WINDOW and num(r.get("units")) is not None and r["units"] >= 0 and not r.get("refused")]
    jobs = {}
    units = 0.0
    for r in recs:
        u = num(r.get("units"))
        units += u
        jobs[job_of(r)] = jobs.get(job_of(r), 0.0) + u
    top = ", ".join(f"{j} {n(u)}" for j, u in sorted(jobs.items(), key=lambda kv: -kv[1])[:3])
    text = (f"ant claude-batch, last 60 min, all jobs of every session on this account: {n(units)} units over "
            f"{len(recs)} calls (pause above {n(cfg['usage_batch_pause'])})" + (f"; top jobs: {top}" if top else ""))
    return ("pause" if units > cfg["usage_batch_pause"] else "ok"), text, units


def account_rule(t, cfg):
    """(level, text, rise): level is ok, pause, unavailable (set up, and not working) or off
    (never set up, or switched off by the user); rise is the seven-day points gained in the hour."""
    if cfg["usage_account"] == "off":
        return "off", f"usage_account=off in {user_config_path()}", 0.0
    if not os.path.lexists(snap_path()):
        return "off", "not set up (no statusline snapshot: ant usage statusline-tap records them, on a plan that reports rate limits)", 0.0
    snaps = [s for s in jsonl_tail(snap_path(), SNAP_TAIL, t) if num(s.get("w")) is not None]
    if not snaps:
        return "unavailable", "the snapshot log has no seven-day % (the plan reports no rate limits, or the tap stopped) -- skipped; usage_account=off in your own config silences this", 0.0
    last = snaps[-1]
    age = t - last["ts"]
    if age > SNAP_MAX_AGE:
        return "unavailable", f"the latest statusline snapshot is {int(age // 60)} min old (over {SNAP_MAX_AGE // 60}) -- skipped; usage_account=off in your own config silences this", 0.0
    reset = num(last.get("wr"))
    hour = [s for s in snaps if num(s.get("wr")) == reset and s["ts"] >= t - WINDOW]
    base = hour[0] if hour else last
    rise, span = last["w"] - base["w"], last["ts"] - base["ts"]
    reset_s = f"resets {local(reset)}" if reset else "reset time unknown"
    head = (f"account seven-day {last['w']:.1f}% (was {base['w']:.1f}% at {local(base['ts'], '%H:%M')}, "
            f"{rise:+.1f} points in {int(span // 60)} min); {reset_s}")
    why = []
    if rise > cfg["usage_week_pct_per_hour"]:
        why.append(f"rose more than {cfg['usage_week_pct_per_hour']} points in the last hour")
    if span >= 900 and rise >= 1.0:
        rate = rise / span
        to_full = max(0.0, (100.0 - last["w"]) / rate)
        horizon = cfg["usage_project_hours"] * 3600
        if reset:
            horizon = min(horizon, reset - t)
        if to_full < horizon:
            why.append(f"at this hour's pace it reaches 100% in {to_full / 3600:.1f} h, before the reset")
    if why:
        return "pause", head + " -- " + "; ".join(why), rise
    return "ok", head, rise


# ---------------------------------------------------------------- shell commands
#
# The guard reads a Bash command as commands, not text, so that a commit
# message or a grep pattern never trips it. It does not try to read every
# spelling an agent could use to hide a call: variables ($c -p), base64,
# aliases, functions, python/perl one-liners and files written then run are
# out of its reach. What it cannot read (a script fed to a shell on stdin, a
# nesting deeper than it follows) is "opaque" and denied only when its text
# names claude, ack or ant-usage -- otherwise allowed, never a false deny.

HEREDOC = re.compile(r"(?<!<)<<(?!<)(-?)\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2")
ARITH = re.compile(r"\$\(\([^)]*\)\)")
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
# Wrappers before the real command word, and their options that take a value.
WRAPPER_OPTS = {
    "env": {"-u", "--unset", "-C", "--chdir"}, "command": set(), "exec": {"-a"}, "nohup": set(),
    "nice": {"-n", "--adjustment"}, "sudo": {"-u", "-g", "-h", "-p", "-C", "-D", "-r", "-t", "-U", "-T"},
    "xargs": {"-I", "-P", "-n", "-L", "-d", "-a", "-E", "-s", "--max-procs", "--max-args", "--delimiter"},
    "stdbuf": {"-i", "-o", "-e"}, "setsid": set(), "timeout": {"-s", "-k", "--signal", "--kill-after"},
    "caffeinate": {"-t", "-w"}, "ionice": {"-c", "-n", "-p"}, "chronic": set(), "time": set(),
}
WRAPPER_POSITIONAL = {"timeout": 1}            # timeout DURATION cmd
WRITERS = {"rm", "cp", "mv", "install", "dd", "ln", "touch", "truncate", "chmod", "chown", "rsync", "tee",
           "rmdir", "unlink", "shred", "mkdir"}
INTERPRETERS = SHELLS + ("python", "python3", "env")
REDIRECT_OUT = {">", ">>", ">|", "&>", "&>>"}


class Cmd:
    """One simple command: its words from the command word on, the assignments
    before it, and the targets of its output redirections."""

    def __init__(self, words, assigns, outs):
        self.words, self.assigns, self.outs = words, assigns, outs


def _lines(cmd):
    """The command's logical lines, with heredoc bodies taken out. A body fed to
    a shell (bash <<EOF) is returned as its own script to read; any other body
    is data (a commit message, a file) and is never read."""
    raw = cmd.replace("\\\n", " ").split("\n")
    lines, scripts = [], []
    i = 0
    while i < len(raw):
        line = raw[i]
        lines.append(line)
        i += 1
        for m in HEREDOC.finditer(ARITH.sub(" ", line)):
            body = []
            while i < len(raw) and (raw[i].lstrip("\t") if m.group(1) else raw[i]) != m.group(3):
                body.append(raw[i])
                i += 1
            i += 1                                     # the delimiter
            if any(os.path.basename(w.strip("|;&()")) in SHELLS for w in line.split()):
                scripts.append("\n".join(body))
    return lines, scripts


def _split(line):
    try:
        lex = shlex.shlex(line, posix=True, punctuation_chars=";&|()<>")
        lex.whitespace_split = True
        lex.commenters = ""
        return list(lex)
    except ValueError:
        return line.split()


def parse(cmd, depth=0):
    """(commands, opaque): every simple command, including those in $( ),
    backticks, `bash -c`, `eval`, `env -S`, `find -exec` and heredocs read by a
    shell; opaque is set when part of it cannot be read."""
    cmds, opaque = [], False
    if depth > 3:
        return cmds, True
    lines, scripts = _lines(cmd)
    for s in scripts:
        c, o = parse(s, depth + 1)
        cmds, opaque = cmds + c, opaque or o
    for line in lines:
        for m in re.finditer(r"`([^`]*)`|\$\(([^()]*)\)", ARITH.sub(" ", line)):
            c, o = parse(m.group(1) if m.group(1) is not None else m.group(2), depth + 1)
            cmds, opaque = cmds + c, opaque or o
        segs, seg = [], []
        for tok in _split(ARITH.sub(" 0 ", line)):
            if tok and set(tok) <= set(";&|()") and tok not in ("&>",):
                segs.append(seg)
                seg = []
            else:
                seg.append(tok)
        segs.append(seg)
        for seg in segs:
            c, o = _command(seg, depth)
            cmds, opaque = cmds + c, opaque or o
    return cmds, opaque


def _command(seg, depth):
    """The simple command(s) of one segment."""
    words, outs, assigns = [], [], []
    j = 0
    while j < len(seg):
        tok = seg[j]
        if tok and set(tok) <= set("<>&"):
            target = seg[j + 1] if j + 1 < len(seg) else ""
            if tok in REDIRECT_OUT or (tok.startswith(">") and tok not in ("<", "<<", "<<<")):
                outs.append(target)
            j += 2
            continue
        words.append(tok.lstrip("`").rstrip("`") if tok else tok)
        j += 1
    k = 0
    opaque = False
    extra = []
    while k < len(words):
        w = words[k]
        if not w or w in KEYWORDS:
            k += 1
            continue
        if ASSIGN.match(w):
            assigns.append(w)
            k += 1
            continue
        b = os.path.basename(w)
        if b in WRAPPER_OPTS:
            opts = WRAPPER_OPTS[b]
            k += 1
            while k < len(words) and words[k].startswith("-"):
                if words[k] == "--":
                    k += 1
                    break
                if b == "env" and words[k] in ("-S", "--split-string") and k + 1 < len(words):
                    c, o = parse(" ".join(words[k + 1:]), depth + 1)
                    extra += c
                    opaque = opaque or o
                    k = len(words)
                    break
                k += 2 if words[k] in opts else 1
            k += WRAPPER_POSITIONAL.get(b, 0)
            continue
        break
    if k >= len(words):
        # Only assignments (D=~/.claude/ant-usage): kept, so a later write through $D is seen.
        return ([Cmd([":assign"], assigns, outs)] if assigns or outs else []) + extra, opaque
    words = words[k:]
    cmds = [Cmd(words, assigns, outs)] + extra
    first = os.path.basename(words[0])
    if first in SHELLS:
        rest = words[1:]
        script = None
        j = 0
        while j < len(rest) and rest[j].startswith("-"):
            if rest[j] == "--":
                break
            if not rest[j].startswith("--") and "c" in rest[j][1:]:
                script = rest[j + 1] if j + 1 < len(rest) and rest[j + 1] != "--" else None
                if script is None:
                    opaque = True          # bash -c -- ..., or -c with nothing after it
                break
            j += 1
        if script is not None:
            c, o = parse(script, depth + 1)
            cmds += c
            opaque = opaque or o
        elif not opaque and not [x for x in rest[j:] if not x.startswith("-")]:
            opaque = True                  # a shell reading its script from stdin
    elif first == "eval":
        c, o = parse(" ".join(words[1:]), depth + 1)
        cmds += c
        opaque = opaque or o
    elif first in ("source", ".") and len(words) > 1 and words[1] in ("/dev/stdin", "-", "/proc/self/fd/0"):
        opaque = True
    elif first == "coproc":
        opaque = True
    elif first == "find":
        for j, x in enumerate(words):
            if x in ("-exec", "-execdir", "-ok", "-okdir"):
                sub = []
                for y in words[j + 1:]:
                    if y in (";", "+"):
                        break
                    sub.append(y)
                if sub:
                    cmds.append(Cmd(sub, [], []))
    return cmds, opaque


def simple_commands(cmd):
    """Every simple command's words (the command word first)."""
    return [c.words for c in parse(cmd)[0]]


def _flag_values(rest, flag):
    """Every value given to flag before a `--`: `--flag v` and `--flag=v`."""
    out = []
    for j, x in enumerate(rest):
        if x == "--":
            break
        if x == flag:
            out.append(rest[j + 1] if j + 1 < len(rest) else "")
        elif x.startswith(flag + "="):
            out.append(x[len(flag) + 1:])
    return out


def lean_missing(words):
    """For one print-mode claude command: the lean conditions it does not meet."""
    rest = words[1:]
    miss = []
    ss = _flag_values(rest, "--setting-sources")
    if not ss or any(v != "user" for v in ss):
        miss.append("--setting-sources user")
    flags = rest[:rest.index("--")] if "--" in rest else rest
    if "--strict-mcp-config" not in flags:
        miss.append("--strict-mcp-config")
    tools = _flag_values(rest, "--tools")
    if not tools or any(v.strip().lower() == "default" for v in tools):
        miss.append("--tools <only the tools it needs>")
    return miss


def claude_calls(cmd):
    """Each print-mode claude command in command position: (words, unmet lean conditions)."""
    out = []
    for words in simple_commands(cmd):
        rest = words[1:]
        if "--" in rest:
            rest = rest[:rest.index("--")]
        if os.path.basename(words[0]) == "claude" and any(x in ("-p", "--print") for x in rest):
            out.append((words, lean_missing(words)))
    return out


def plugin_root():
    return os.path.realpath(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def installed_plugin_root():
    """The plugin root when it is an installed copy (under a .claude/plugins
    directory). A copy inside a repo is the one being developed: editable."""
    r = plugin_root()
    return r if "/.claude/plugins/" in r + "/" else None


def resolve(word, cwd, env):
    """A shell word as the real path it names: $VAR from earlier assignments or the
    environment, ~, relative to cwd. Guard files are matched by this path only."""
    w = re.sub(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?",
               lambda m: env.get(m.group(1), os.environ.get(m.group(1), m.group(0))), word)
    w = os.path.expanduser(w)
    if not os.path.isabs(w):
        w = os.path.join(cwd or os.getcwd(), w)
    return os.path.realpath(w)


def _under(real, top):
    return real == top or real.startswith(top + os.sep)


def guard_kind(real):
    """'state' for the usage directory itself and its state (ack, pause): the user's
    alone, denied in every mode. 'guard' for the user config, the installed plugin
    copy and ~/.claude/settings*.json. None for anything else."""
    tops = {os.path.realpath(usage_dir()), os.path.realpath(os.path.join(claude_dir(), "ant-usage"))}
    for top in tops:
        if real == top or _under(real, os.path.join(top, "state")):
            return "state"
        if _under(real, top):
            return "guard"
    inst = installed_plugin_root()
    if inst and _under(real, inst):
        return "guard"
    if os.path.dirname(real) == os.path.realpath(claude_dir()) and re.match(r"^settings[^/]*\.json$", os.path.basename(real)):
        return "guard"
    return None


def is_ant_config(real):
    return os.path.basename(real) == "config" and os.path.basename(os.path.dirname(real)) == ".ant"


HUMAN_ONLY = ("ack", "pause", "resume")


def _is_ack(words):
    """`ant usage ack|pause|resume`, however invoked: the user's steps, never the agent's."""
    low = [x.lower() for x in words]
    b = os.path.basename(low[0])
    if b in INTERPRETERS:
        j = 1
        while j < len(low) and low[j].startswith("-"):
            j += 1
        if j < len(low) and os.path.basename(low[j]) in ENTRY_POINTS:
            low, b = low[j:], os.path.basename(low[j])
        else:
            return False
    if b == "ant" or low[0].startswith("$"):
        return len(low) > 2 and low[1] == "usage" and low[2] in HUMAN_ONLY
    if b in ("ant-usage.sh", "ant-usage.py"):
        rest = [x for x in low[1:] if not x.startswith("-")]
        return bool(rest) and rest[0] in HUMAN_ONLY
    return False


def _writes(c):
    b = os.path.basename(c.words[0])
    return bool(c.outs) or b in WRITERS or (b in ("sed", "perl") and any(x.startswith("-i") for x in c.words[1:]))


STATE_WHY = "acking, pausing or resuming the usage guard, or writing its state, is the user's step, not the agent's"
GUARD_WHY = ("changing the usage guard's own files (its config, the installed plugin or ~/.claude/settings) "
             "is the user's step, not the agent's")
CONFIG_WHY = "changing usage_ settings in .ant/config is the user's step, not the agent's"


def touches_guard(cmd, cwd=None):
    """(kind, why) for a Bash command that touches the guard, or None. kind 'state'
    (ack, pause, resume, the state files) is denied in every mode; kind 'guard' is
    denied in block mode and an alert in warn mode. Only command words,
    assignments, redirect targets, write commands' arguments and cd targets are
    read -- never a message argument or a heredoc body -- and paths are compared
    after resolving them, never by their spelling."""
    cmds, opaque = parse(cmd)
    env, here, found = {}, cwd, None
    for c in cmds:
        for a in c.assigns:
            k, v = a.split("=", 1)
            env[k] = v
        if c.words[0] != ":assign" and _is_ack(c.words):
            return "state", STATE_WHY
        b = os.path.basename(c.words[0])
        if b == "cd" and len(c.words) > 1:
            here = resolve(c.words[1], here, env)
            continue
        if not _writes(c):
            continue
        targets = c.outs + ([x for x in c.words[1:] if not x.startswith("-")]
                            if b in WRITERS or b in ("sed", "perl") else [])
        reals = [resolve(x, here, env) for x in targets if x]
        kinds = {guard_kind(r) for r in reals}
        if "state" in kinds:
            return "state", STATE_WHY
        if "guard" in kinds:
            found = found or ("guard", GUARD_WHY)
        if any(is_ant_config(r) for r in reals) and any("usage_" in x for x in c.words[1:]):
            found = found or ("guard", CONFIG_WHY)
    if found:
        return found
    # "claude" as a word, not the ~/.claude in a path.
    if opaque and re.search(r"\back\b|ant-usage|(?<![\w./-])claude(?![\w/-])", cmd.lower()):
        return "guard", ("a script the guard cannot read (fed to a shell on stdin, or nested too deep) names claude, "
                         "ack or ant-usage")
    return None


def edits_guard(tool, ti, cwd=None):
    """(kind, why) for an Edit / Write / MultiEdit / NotebookEdit on the guard's files, or None."""
    if tool not in EDIT_TOOLS:
        return None
    p = ti.get("file_path") or ti.get("notebook_path") or ""
    if not isinstance(p, str) or not p:
        return None
    real = resolve(p, cwd, {})
    kind = guard_kind(real)
    if kind == "state":
        return "state", f"{tool} on the usage guard's state is the user's step, not the agent's"
    if kind == "guard":
        return "guard", f"{GUARD_WHY} with {tool}"
    if is_ant_config(real):
        text = " ".join(str(ti.get(k) or "") for k in ("content", "new_string", "new_source"))
        for e in ti.get("edits") or [] if isinstance(ti.get("edits"), list) else []:
            if isinstance(e, dict):
                text += " " + str(e.get("new_string") or "")
        if "usage_" in text:
            return "guard", f"{CONFIG_WHY} with {tool}"
    return None


# ---------------------------------------------------------------- check

def acks(t):
    a = load_json(os.path.join(usage_dir(), "state", "ack.json"), {})
    until = num(a.get("until"))
    rules = a.get("rules")
    if until is None or until <= t or until > t + 1441 * 60 or not isinstance(rules, list):
        return set(), None
    return {r for r in rules if isinstance(r, str) and r in ACK_RULES}, until


def remedies(rule):
    r = []
    if rule == "handoff":
        return [f"write your status file now: {STATUS_STEP}, and fill in "
                f"the goal, the decisions, the files touched, the open items and the exact next step",
                "then end your run and report the status file's path: the orchestrator resumes the work with a "
                "fresh agent from that file, never with this one",
                "a fresh agent starts at the size of its brief instead of re-reading this context on every call"]
    if rule == "poll":
        return ["launch the job in the background and end the run: its completion notification, or a fresh "
                "agent, picks the result up",
                "or make it one long blocking wait (scripts/detach.sh wait <name> <secs>, a loop that ends on the "
                "condition) instead of a check every few calls"]
    if rule == "dupmem":
        return ["start the agent with its working directory in the worktree, and do not read files of the main "
                "checkout: each checkout's memory files load again, and stay in the context for every later call"]
    if rule == "context":
        r.append(f"finish the current item, then hand over: {STATUS_STEP}, "
                 f"end the run and report its path -- past usage_ctx_handoff the handoff rule asks for exactly that")
    if rule in ("burn", "account", "context"):
        r.append("/compact, or start a new session: every call re-reads the whole context")
    if rule != "context":
        r.append(f"a scripted claude call: {BATCH_STEP.format(lean=LEAN_HINT)}; "
                 f"measure one call (tokens per call x calls) before the batch")
        r.append("move batch work to an API key instead of the plan's quota")
        r.append("make the batch smaller, or split it across days")
    return r


def block(title, evidence, rule):
    """A pause (usage_mode=block): the call is denied until the user acks."""
    lines = [f"ant usage guard: PAUSED -- {title}"]
    lines += [f"  evidence: {e}" for e in evidence]
    lines.append("  remedies:")
    lines += [f"    - {x}" for x in remedies(rule)]
    if rule == "handoff":
        lines.append("  allowed until you end: writing or reading a status*.md file, `ant brief --status`, "
                     "SubagentHandback or SendMessage to report, and one blocking wait")
        lines.append(f"  the user (not the agent) can run `{USAGE} ack --rule handoff` in a terminal")
    else:
        lines.append(f"  resume: the user (not the agent) runs `{USAGE} ack [--minutes 60]` in a terminal;"
                     f" until then every tool call is paused by this rule")
    lines.append(f"  ({UNITS_NOTE})")
    return "\n".join(lines)


SID = [""]          # this hook's session id prefix, for the pause hint


def alert(title, evidence, rule):
    """A warning (usage_mode=warn, the default): nothing is denied; the agent is told to stop and say so."""
    lines = [f"⚠ USAGE ALERT -- {title}"]
    lines += [f"  evidence: {e}" for e in evidence]
    lines.append("  remedies:")
    lines += [f"    - {x}" for x in remedies(rule)]
    lines.append("  agent: stop at the next safe point and report this alert to the user before you continue.")
    lines.append(f"  user: `{USAGE} ack` silences it for an hour; `{USAGE} pause --session {SID[0] or '<id>'}` "
                 f"stops this agent, `--all` every session (from a terminal or with !).")
    lines.append(f"  ({UNITS_NOTE})")
    return "\n".join(lines)


# ---------------------------------------------------------------- pause (the human's stop)

def pause_path(session=None):
    d = os.path.join(usage_dir(), "state")
    return os.path.join(d, "pause-all.json") if session is None else os.path.join(d, f"pause-session-{safe(session)}.json")


def paused(sid):
    """The pause in force for this session (an --all pause, or one whose id prefixes sid), or None."""
    p = load_json(pause_path(), {})
    if p:
        return p
    d = os.path.join(usage_dir(), "state")
    try:
        names = [x for x in os.listdir(d) if x.startswith("pause-session-")]
    except OSError:
        return None
    for name in names:
        q = load_json(os.path.join(d, name), {})
        s = q.get("session")
        if isinstance(s, str) and s and sid and sid.startswith(s):
            return q
    return None


def pause_cmd(args, resume=False):
    verb = "resume" if resume else "pause"
    session, reason, everything = None, "", False
    i = 0
    while i < len(args):
        if args[i] == "--all":
            everything, i = True, i + 1
        elif args[i] == "--session" and i + 1 < len(args) and re.match(r"^[A-Za-z0-9-]{4,64}$", args[i + 1]):
            session, i = args[i + 1], i + 2
        elif args[i] == "--reason" and i + 1 < len(args) and not resume:
            reason, i = args[i + 1].replace("\n", " ")[:300], i + 2
        else:
            print(f"usage: ant usage {verb} [--all | --session <id from ant usage report>]"
                  + ("" if resume else ' [--reason "..."]'), file=sys.stderr)
            return 2
    if everything == bool(session):
        print(f"ant usage {verb}: say which -- --all (every session) or --session <id from ant usage report>",
              file=sys.stderr)
        return 2
    if not resume:
        p = pause_path(session)
        save_json(p, {"session": session or "", "reason": reason or "no reason given", "ts": now()})
        who = f"session {session}" if session else "every session"
        print(f"ant usage pause: {who} paused -- every tool call is denied until `ant usage resume"
              f"{' --session ' + session if session else ' --all'}`"
              + ("" if session else "; ant claude-batch refuses too"))
        return 0
    removed = 0
    d = os.path.join(usage_dir(), "state")
    targets = [pause_path(session)] if session else [pause_path()] + (
        [os.path.join(d, x) for x in os.listdir(d) if x.startswith("pause-session-")] if os.path.isdir(d) else [])
    for p in targets:
        try:
            os.unlink(p)
            removed += 1
        except OSError:
            pass
    still = " (an --all pause is still in force: `ant usage resume --all`)" if session and os.path.exists(pause_path()) else ""
    print(f"ant usage resume: {removed} pause(s) removed{still}")
    return 0


# ---------------------------------------------------------------- alerts outside the conversation

def alert_path():
    return os.path.join(usage_dir(), "alert.json")


def notify(cmd_line, text):
    """Run usage_notify_cmd detached, the alert on stdin; after 10 s its whole process group
    is killed. Never waited for."""
    code = ("import os,signal,subprocess,sys\n"
            "p=subprocess.Popen(['bash','-c',sys.argv[1]],stdin=subprocess.PIPE,stdout=subprocess.DEVNULL,"
            "stderr=subprocess.DEVNULL,start_new_session=True)\n"
            "try: p.communicate(sys.stdin.buffer.read(),timeout=10)\n"
            "except Exception:\n"
            "    try: os.killpg(p.pid,signal.SIGKILL)\n"
            "    except OSError: pass\n")
    p = subprocess.Popen([sys.executable, "-I", "-c", code, cmd_line], stdin=subprocess.PIPE,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    try:
        p.stdin.write(text.encode()[:60000])
        p.stdin.close()
    except OSError:
        pass


def printable(x):
    """Printable ASCII and ⚠ only: alert.json is a file, and a statusline is a terminal."""
    return "".join(ch for ch in x if " " <= ch <= "~" or ch == "⚠")


def statusline_prefix(t, sid=""):
    """The red marker the tap puts before the statusline while a rule fires, or ''. A
    session's own rules show only on its own statusline (all of them when sid is unknown);
    account-wide rules show everywhere."""
    a = load_json(alert_path(), {})
    ent = a.get("entries") if isinstance(a.get("entries"), dict) else {}
    shorts = []
    for e in ent.values():
        if not (isinstance(e, dict) and num(e.get("ts")) is not None and -FUTURE_SLACK <= t - e["ts"] <= 900
                and isinstance(e.get("short"), str)):
            continue
        if sid and e.get("rule") in SESSION_RULES and e.get("session") != sid[:64]:
            continue
        x = printable(e["short"])[:40]
        if x and x not in shorts:
            shorts.append(x)
    return f"\033[31m⚠ usage: {', '.join(shorts)}\033[0m " if shorts else ""


# ---------------------------------------------------------------- check

def wait_key(tool, ti, cmd):
    """What identifies a wait or a check, to see it repeated; "" for any other call."""
    if tool in WAIT_TOOLS:
        return tool + ":" + json.dumps(ti, sort_keys=True, default=str)[:300]
    if cmd and is_wait(cmd):
        return "Bash:" + " ".join(cmd.split())[:500]
    return ""


def handover_call(tool, ti, cmd):
    """Why a call is part of handing over (writing or reading the status file, ant brief --status,
    reporting), or None."""
    if tool in HANDOFF_TOOLS:
        return f"{tool}: reporting"
    if tool in EDIT_TOOLS_ALL or tool == "Read":
        fp = ti.get("file_path") or ti.get("notebook_path")
        if isinstance(fp, str) and STATUS_FILE.search(os.path.basename(fp)):
            return "the status file"
    if cmd:
        try:
            words = simple_commands(cmd)
        except Exception:  # noqa: BLE001 -- what cannot be read is not a hand-over
            return None
        if words and all(len(w) == 3 and os.path.basename(w[0]) == "ant" and w[1:] == ["brief", "--status"]
                         for w in words):
            return "ant brief --status"
    return None


def check(args):
    explain = "--explain" in args
    try:
        raw = "" if sys.stdin.isatty() else sys.stdin.read()
        inp = json.loads(raw) if raw.strip() else {}
        if not isinstance(inp, dict):
            inp = {}
    except (ValueError, OSError):
        inp = {}
    cwd = inp.get("cwd") if isinstance(inp.get("cwd"), str) else os.getcwd()
    status = []                         # (rule, level, text) for --explain
    t = now()
    sid = inp.get("session_id") if isinstance(inp.get("session_id"), str) else ""
    SID[0] = re.sub(r"[^A-Za-z0-9-]", "", sid)[:8]
    tool = inp.get("tool_name") if isinstance(inp.get("tool_name"), str) else ""
    ti = inp.get("tool_input") if isinstance(inp.get("tool_input"), dict) else {}
    cmd = ti.get("command") if tool == "Bash" and isinstance(ti.get("command"), str) else ""
    denies, warns, firings = [], [], []
    evaluated = set()                   # rules that ran and could say "not firing"

    def finish():
        if explain:
            for rule, level, text in status:
                print(f"  {rule:8} {level:12} {text}")
            for x in denies + warns:
                print(x)
            verdict = "pause" if denies else ("warn" if warns else "ok")
            names = sorted({r for r, lv, _ in status if lv in ("pause", "deny", "warn", "acked", "alert", "paused")})
            print(f"ant usage check: {verdict}" + (f" ({', '.join(names)})" if names else ""))
            return 1 if denies else 0
        if denies:
            text = "\n\n".join(denies + warns)
            print(json.dumps({"systemMessage": text, "hookSpecificOutput": {
                "hookEventName": "PreToolUse", "permissionDecision": "deny",
                "permissionDecisionReason": text}}, ensure_ascii=False))
        elif warns:
            print(json.dumps({"systemMessage": "\n\n".join(warns)}, ensure_ascii=False))
        return 0

    # The human's pause: every call of the session (or of all sessions) is denied, whatever the mode.
    p = paused(sid)
    if p:
        status.append(("pause", "paused", str(p.get("reason"))))
        denies.append(f"ant usage guard: Paused by the user: {p.get('reason')}. Run `{USAGE} resume` "
                      f"from a terminal or with `!`.")
        return finish()

    # Only now is any config read: a hostile repo config cannot get in front of the user's pause.
    cfg = config(cwd)
    block_mode = cfg["usage_mode"] == "block"

    # The guard's own doors. Acking, pausing, resuming and its state are the user's in every
    # mode; its config, the installed plugin and ~/.claude/settings are denied in block mode
    # and an alert in warn mode, where the only denies are the user's pause and these.
    door = (touches_guard(cmd, cwd) if cmd else None) or edits_guard(tool, ti, cwd)
    if door:
        kind, why = door
        if kind == "state" or block_mode:
            status.append(("self", "deny", why))
            denies.append(f"ant usage guard: {why} -- ask the user to run it (or edit {user_config_path()}) "
                          f"in a terminal or with !")
        else:
            status.append(("self", "alert", why))
            warns.append(f"⚠ USAGE ALERT -- {why}\n  agent: stop at the next safe point and report this to the user "
                         f"before you continue; this is the user's to change.")

    if cfg["usage_guard"] == "off":
        status.append(("guard", "off", f"usage_guard=off in {user_config_path()}"))
        return finish()

    acked, until = acks(t)
    sess = {"st": None, "sp": None, "calls": 0}
    if sid:
        tpath = inp.get("transcript_path") if isinstance(inp.get("transcript_path"), str) else ""
        try:
            sp, st, have = session_view(sid, tpath, t)
            st["calls"] = st["calls"] + (0 if explain else 1)
            sess.update(sp=sp, st=st, calls=st["calls"], have=have)
        except Exception as e:  # noqa: BLE001
            log_error("check/session", e)
            status.append(("context", "unavailable", f"error ({type(e).__name__}) -- logged"))
            status.append(("burn", "unavailable", f"error ({type(e).__name__}) -- logged"))

    def rule(name, fn):
        try:
            fn()
        except Exception as e:  # noqa: BLE001 -- one broken rule must not open the others
            log_error(f"check/{name}", e)
            status.append((name, "unavailable", f"error ({type(e).__name__}) -- logged to {usage_dir()}/errors.log"))

    def fire(name, title, evidence, value, threshold, short, pausing):
        """A rule's condition holds. Block mode: pausing rules deny; warn mode: an alert, escalating."""
        evaluated.add(name)
        firings.append({"rule": name, "value": value, "threshold": threshold, "short": short,
                        "text": alert(title, evidence, name)})
        if name in acked:
            status.append((name, "acked", evidence[0]))
            if block_mode and pausing:
                warns.append(f"ant usage guard: {evidence[0]} (acknowledged until {local(until, '%H:%M')}; "
                             f"would have paused)")
            return
        if block_mode and pausing:
            status.append((name, "pause" if name != "lean" else "deny", evidence[0]))
            denies.append(block(title, evidence, name))
            return
        status.append((name, "alert" if not block_mode else "warn", evidence[0]))
        # The first trigger always shows; then every usage_warn_every calls, every 5 when twice over.
        st = sess.get("st")
        if name == "lean" or st is None or explain:
            show = True
        else:
            eps = st.setdefault("episodes", {})
            last = eps.get(name)
            every = cfg["usage_warn_every"]
            if not block_mode and threshold and value >= 2 * threshold:
                every = min(5, every)                 # twice over: say it more often
            show = not isinstance(last, int) or sess["calls"] - last >= every
            if show:
                eps[name] = sess["calls"]
        if show:
            if block_mode and name == "context":      # block mode's context reminder, as before
                warns.append(f"ant usage guard: {evidence[0]}; every call re-reads it -- finish the current item, "
                             f"then hand over ({STATUS_STEP}), or /compact or start a new session. "
                             f"Next reminder in {cfg['usage_warn_every']} calls.")
            else:
                warns.append(alert(title, evidence, name))

    def quiet(name, level, text):
        evaluated.add(name)
        status.append((name, level, text))
        st = sess.get("st")
        if st is not None and level in ("ok", "unavailable", "off"):
            st.setdefault("episodes", {}).pop(name, None)      # the episode is over

    # d) a print-mode claude call without the lean flags
    def lean():
        if not cmd:
            status.append(("lean", "n/a", "not a shell command"))
            return
        calls = claude_calls(cmd)
        bad = sorted({m for _, miss in calls for m in miss})
        if not bad:
            status.append(("lean", "ok", "the print-mode claude calls are lean" if calls else
                           "no print-mode claude call in this command"))
            return
        ev = [f"a print-mode claude call in this command lacks: {', '.join(bad)}",
              "started without them, each call loads the project's CLAUDE.md, memory, plugins, "
              "skills and MCP tool schemas"]
        fire("lean", "a print-mode claude call without the lean flags", ev, 1, 1, "lean", True)

    # a) context per call, b) burn -- from this session's transcript
    def session():
        st = sess.get("st")
        if st is None or not sess.get("have"):
            if not any(r == "context" for r, _, _ in status):
                status.append(("context", "unavailable", "no transcript_path in the hook input"))
                status.append(("burn", "unavailable", "no transcript_path in the hook input"))
            return
        short = sid[:8] or "unknown"
        ctx = num(st.get("last_ctx")) or 0
        if ctx > cfg["usage_ctx_handoff"]:
            status.append(("context", "superseded", f"{n(ctx)} tokens per call: past the hand-over point "
                                                    f"(the handoff rule)"))
        elif ctx > cfg["usage_ctx_warn"]:
            fire("context", "this session's context per call is large",
                 [f"session {short} carries {n(ctx)} tokens of context per call (warn above {n(cfg['usage_ctx_warn'])})"],
                 ctx, cfg["usage_ctx_warn"], f"context {ctx / 1000:.0f}k", False)
        else:
            quiet("context", "ok", f"{n(ctx)} tokens per call (warn above {n(cfg['usage_ctx_warn'])})")
        recs = st["recs"]
        units = sum(r[1] for r in recs)
        gap = num(st.get("gap_after"))
        partial = gap is not None and gap > t - WINDOW
        since = f"since {local(gap, '%H:%M')}, the start of the last {TAIL // (1024 * 1024)} MB read" if partial else "last 60 min"
        line = (f"session {short}, {since}: {'at least ' if partial else ''}{n(units)} units over {len(recs)} calls "
                f"(pause above {n(cfg['usage_burn_pause'])}); context {n(ctx)} per call")
        if units > cfg["usage_burn_pause"]:
            fire("burn", "this session's burn rate", [line], units, cfg["usage_burn_pause"], f"burn {mega(units)}/h", True)
        else:
            quiet("burn", "ok", line)

    # c) the account, from statusline snapshots; never fires without them
    def account():
        level, text, rise = account_rule(t, cfg)
        if level == "pause":
            fire("account", "the account's seven-day usage is climbing", [text],
                 max(rise, cfg["usage_week_pct_per_hour"]), cfg["usage_week_pct_per_hour"], f"7d +{rise:.1f}pt/h", True)
        else:
            quiet("account", level, text)

    # e) ant claude-batch calls, account-wide, from the batch log
    def batch_calls():
        level, text, units = batch_rule(t, cfg)
        if level == "pause":
            fire("batch", "scripted claude calls are burning fast", [text], units, cfg["usage_batch_pause"],
                 f"batch {mega(units)}/h", True)
        else:
            quiet("batch", level, text)

    # f) a fork (Agent, subagent_type "fork") re-sends this session's whole context on every call
    def fork():
        if tool not in ("Agent", "Task") or not isinstance(ti.get("subagent_type"), str) \
                or ti["subagent_type"].strip().lower() != "fork":
            status.append(("fork", "n/a", "not a fork"))
            return
        st = sess.get("st")
        if st is None or not sess.get("have"):
            status.append(("fork", "unavailable", "no transcript_path in the hook input: the context is not measured"))
            return
        ctx = num(st.get("last_ctx")) or 0
        limit = cfg["usage_fork_ctx"]
        if ctx <= limit or cfg["usage_fork"] == "off":
            status.append(("fork", "ok", f"{n(ctx)} tokens of context per call (refused above {n(limit)})"
                           + ("; usage_fork=off" if ctx > limit else "")))
            return
        prompt = ti.get("prompt") if isinstance(ti.get("prompt"), str) else ""
        m = FORK_OK.search(prompt)
        reason = m.group(1).strip(" \t") if m else ""
        if len(reason) >= FORK_REASON_MIN:
            status.append(("fork", "allowed", f"{n(ctx)} tokens of context per call; ant-fork-ok: {reason[:200]}"))
            if not explain:
                try:
                    ensure_dir(usage_dir())
                    append_capped(fork_path(), json.dumps({"ts": int(t), "sid": sid[:64], "ctx": int(ctx),
                                                           "reason": reason[:500]}) + "\n", FORK_MAX)
                except Exception as e:  # noqa: BLE001 -- a record that cannot be written never fails the call
                    log_error("check/fork record", e)
            return
        short = (f" The prompt's ant-fork-ok line gives a reason of {len(reason)} characters: too short, "
                 f"it needs {FORK_REASON_MIN} or more." if m else "")
        text = (f"this session carries {n(ctx)} tokens of context per call (refused above {n(limit)}), and a fork "
                f"(subagent_type \"fork\") re-sends that whole context on every one of its calls. Use a fresh agent "
                f"instead: name a non-fork type such as general-purpose (do not rely on omitting subagent_type: some "
                f"Claude Code versions fork by default), and point its prompt at a brief file "
                f"{BRIEF_STEP}. A short task that truly "
                f"needs this unwritten context may fork with a prompt line `ant-fork-ok: <why, {FORK_REASON_MIN}+ "
                f"characters>`.{short} The user (not the agent) can silence this rule with "
                f"`{USAGE} ack --rule fork`.")
        if "fork" in acked:
            status.append(("fork", "acked", f"{n(ctx)} tokens of context per call"))
        elif cfg["usage_fork"] == "warn":
            status.append(("fork", "alert", f"{n(ctx)} tokens of context per call"))
            warns.append(f"⚠ USAGE ALERT -- a fork on a large context: {text}")
        else:
            status.append(("fork", "deny", f"{n(ctx)} tokens of context per call"))
            denies.append(f"ant usage guard: fork refused -- {text}")

    # g) S-usage-guard-043: past usage_ctx_handoff the agent writes its status file and ends.
    st0 = sess.get("st")
    prev = [x for x in (st0.get("recent") if st0 and isinstance(st0.get("recent"), list) else [])
            if isinstance(x, str)][-RECENT:]
    wkey = wait_key(tool, ti, cmd)

    def handoff():
        st = sess.get("st")
        if st is None or not sess.get("have"):
            status.append(("handoff", "unavailable", "no transcript_path in the hook input"))
            return
        ctx = num(st.get("last_ctx")) or 0
        limit = cfg["usage_ctx_handoff"]
        if ctx <= limit:
            st.pop("hw", None)  # a new hand-over point gets its own one wait
            quiet("handoff", "ok", f"{n(ctx)} tokens of context per call (hand over above {n(limit)})")
            return
        why = handover_call(tool, ti, cmd)
        # The one wait: a call made only of waits and checks, once past the point (review CD r1:
        # a wait inside another command, or a new wait each time, was any call).
        if why is None and wkey and not st.get("hw") and only_waits(tool, cmd):
            why = "one wait for a running job: its result goes into the status file"
            if not explain:
                st["hw"] = 1
        if why:  # a hand-over call, or the one wait
            status.append(("handoff", "allowed", f"{n(ctx)} tokens of context per call; {why}"))
            return
        fire("handoff", "this session's context is past the hand-over point",
             [f"session {sid[:8] or 'unknown'} carries {n(ctx)} tokens of context per call "
              f"(hand over above {n(limit)})"], ctx, limit, f"handoff {ctx / 1000:.0f}k", True)

    # h) S-usage-guard-041: the same wait or check, again and again, on a large context.
    def poll():
        if not wkey:
            status.append(("poll", "n/a", "not a wait or a check"))
            return
        st = sess.get("st")
        if st is None or not sess.get("have"):
            status.append(("poll", "unavailable", "no transcript_path in the hook input"))
            return
        ctx = num(st.get("last_ctx")) or 0
        k = prev.count(wkey) + 1
        rep_ = cfg["usage_poll_repeat"]
        text = (f"session {sid[:8] or 'unknown'} ran the same wait or check {k} time(s) in its last {RECENT} calls "
                f"at {n(ctx)} tokens of context per call (advice from {rep_} times above {n(cfg['usage_ctx_warn'])})")
        if k >= rep_ and ctx > cfg["usage_ctx_warn"]:
            fire("poll", "this session is polling on a large context", [text], k, rep_, f"poll x{k}", False)
        else:
            quiet("poll", "ok", text)

    # i) S-usage-guard-042: a repository file loaded again from a second checkout.
    def dupmem():
        st = sess.get("st")
        if st is None or not sess.get("have"):
            status.append(("dupmem", "unavailable", "no transcript_path in the hook input"))
            return
        new = [x for x in st.get("dupnew") or [] if isinstance(x, list) and len(x) == 2]
        if not new:
            quiet("dupmem", "ok", "no memory file loaded again from a second checkout since the last call")
            return
        path, first = new[0]
        fire("dupmem", "a memory file loaded again from a second checkout",
             [f"{printable(str(path))[-160:]} was loaded, and the same file from {printable(str(first))[-120:]} is "
              f"already in this context: both stay for every later call"], len(new), 1, "dupmem", False)

    rule("lean", lean)
    rule("session", session)
    rule("handoff", handoff)
    rule("poll", poll)
    rule("dupmem", dupmem)
    rule("fork", fork)
    rule("account", account)
    rule("batch", batch_calls)

    # A rule that cannot see is said out loud, not only under --explain: once every
    # usage_warn_every calls of the session (every call when there is no session state).
    st = sess.get("st")
    blind = [(r, x) for r, lv, x in status if r in ("account", "batch") and lv == "unavailable"]
    if blind:
        wa = st.get("blind_at") if st and isinstance(st.get("blind_at"), int) else None
        if st is None or wa is None or sess["calls"] - wa >= cfg["usage_warn_every"] or explain:
            warns.append("ant usage guard: " + "; ".join(f"the {r} rule is unavailable: {x}" for r, x in blind))
            if st is not None and not explain:
                st["blind_at"] = sess["calls"]

    if not explain:
        rule("alerts", lambda: publish(firings, evaluated, sid, t, cfg, acked))
        if st is not None:
            st["recent"] = (prev + [wkey])[-RECENT:]
            st.pop("dupnew", None)
            try:
                save_json(sess["sp"], st)
                prune(os.path.dirname(sess["sp"]), t)
            except OSError as e:
                log_error("check/save", e)
    return finish()


SESSION_RULES = ("context", "burn", "lean", "handoff", "poll", "dupmem")


def publish(firings, evaluated, sid, t, cfg, acked):
    """alert.json for the statusline tap, and usage_notify_cmd once per rule per episode.
    An acked rule is neither shown nor notified; its episode is kept alive so the end of
    the ack window does not notify again. Both files change under a lock: parallel hooks."""
    def key(rule):
        return f"{rule}:{sid}" if rule in SESSION_RULES else rule

    live = [f for f in firings if f["rule"] not in acked]
    fired = {f["rule"] for f in firings}
    ap = alert_path()
    with Lock(ap):
        a = load_json(ap, {})
        ent = a.get("entries") if isinstance(a.get("entries"), dict) else {}
        before = json.dumps(ent, sort_keys=True)
        ent = {k: v for k, v in ent.items() if isinstance(v, dict) and num(v.get("ts")) is not None and t - v["ts"] <= 900}
        for r in evaluated:
            if (r not in fired and r != "lean") or r in acked:
                ent.pop(key(r), None)
        stale = False
        for f in live:
            k = key(f["rule"])
            old = ent.get(k)
            fresh = not old or t - (num(old.get("ts")) or 0) >= 60
            stale = stale or fresh
            ent[k] = {"rule": f["rule"], "value": f["value"], "threshold": f["threshold"], "short": f["short"],
                      "ts": t if fresh else old["ts"], "session": sid[:64]}
        if stale or json.dumps(ent, sort_keys=True) != before:
            save_json(ap, {"entries": ent})

    cmd_line = cfg.get("notify_cmd")
    if not cmd_line:
        return
    npth = os.path.join(usage_dir(), "state", "notify.json")
    with Lock(npth):
        seen = load_json(npth, {})
        seen = {k: v for k, v in seen.items() if num(v) is not None and t - v <= 86400}
        for r in evaluated:
            if r not in fired and r != "lean":
                seen.pop(key(r), None)
        send = []
        for f in firings:
            k = key(f["rule"])
            last = num(seen.get(k))
            if f["rule"] not in acked and (last is None or t - last > 900):
                send.append(f)
            seen[k] = t                     # acked or not, the episode is alive
        save_json(npth, seen)
    if send and safe_to_run(user_config_path()):
        for f in send:
            notify(cmd_line, f["text"])
    elif send:
        log_error("notify", PermissionError(f"{user_config_path()} is not this user's, or is group/world-writable, "
                                            f"or a symlink: usage_notify_cmd not run"))


def ack(args):
    minutes, rules = 60, list(PAUSE_RULES)
    i = 0
    while i < len(args):
        if args[i] == "--minutes" and i + 1 < len(args) and positive(args[i + 1]) and int(args[i + 1]) <= 1440:
            minutes = int(args[i + 1])
            i += 2
        elif args[i] == "--rule" and i + 1 < len(args):
            rules = list(ACK_RULES) if args[i + 1] == "all" else [r for r in args[i + 1].split(",") if r in ACK_RULES]
            if not rules:
                print(f"ant usage ack: --rule takes {', '.join(ACK_RULES)} or all", file=sys.stderr)
                return 2
            i += 2
        else:
            print("usage: ant usage ack [--minutes 1-1440] [--rule burn,account,batch,context,lean,fork|all]", file=sys.stderr)
            return 2
    until = now() + minutes * 60
    save_json(os.path.join(usage_dir(), "state", "ack.json"), {"until": until, "rules": list(rules)})
    print(f"ant usage ack: {', '.join(rules)} acknowledged until {local(until)} -- pauses for them are warnings until then")
    return 0


# ---------------------------------------------------------------- statusline tap

def to_epoch(v):
    x = num(v)
    if x is not None:
        return x / 1000 if x > 10 ** 11 else x
    return parse_ts(v)


def record_snapshot(data, t):
    d = json.loads(data.decode("utf-8", "replace"))
    if not isinstance(d, dict):
        return None
    rl = d.get("rate_limits") if isinstance(d.get("rate_limits"), dict) else {}
    sd = rl.get("seven_day") if isinstance(rl.get("seven_day"), dict) else {}
    fh = rl.get("five_hour") if isinstance(rl.get("five_hour"), dict) else {}
    w, h = num(sd.get("used_percentage")), num(fh.get("used_percentage"))
    w = sd.get("used_percentage") if w is not None else None
    h = fh.get("used_percentage") if h is not None else None
    cost = d.get("cost") if isinstance(d.get("cost"), dict) else {}
    snap = {"ts": int(t), "sid": str(d.get("session_id") or "")[:64], "w": w, "wr": to_epoch(sd.get("resets_at")),
            "h": h, "hr": to_epoch(fh.get("resets_at")), "c": num(cost.get("total_cost_usd"))}
    if w is None and h is None:
        return snap
    p = snap_path()
    ensure_dir(os.path.dirname(p))
    try:
        size = os.path.getsize(p)
    except OSError:
        size = 0
    if size:
        with open(p, "rb") as f:
            f.seek(max(0, size - 2048))
            tail = f.read().rstrip(b"\n").split(b"\n")[-1]
        try:
            prev = json.loads(tail)
            if (all(prev.get(k) == snap[k] for k in ("w", "wr", "h", "hr"))
                    and t - (num(prev.get("ts")) or 0) < 60):
                return snap          # nothing new in the last minute
        except (ValueError, AttributeError):
            pass
    append_capped(p, json.dumps(snap, separators=(",", ":")) + "\n", SNAP_MAX)
    return snap


def tap(args):
    then = None
    if len(args) >= 2 and args[0] == "--then":
        then = args[1]
    try:
        data = sys.stdin.buffer.read()
    except (OSError, ValueError):
        data = b""
    snap = None
    try:
        snap = record_snapshot(data, now())
    except Exception as e:  # noqa: BLE001 -- a statusline must never fail
        if data.strip():
            log_error("statusline-tap", e)
    prefix = ""
    try:
        try:
            tap_sid = json.loads(data.decode("utf-8", "replace")).get("session_id") or ""
        except (ValueError, AttributeError):
            tap_sid = ""
        prefix = statusline_prefix(now(), tap_sid if isinstance(tap_sid, str) else "")
    except Exception as e:  # noqa: BLE001
        log_error("statusline-tap/alert", e)
    try:
        sys.stdout.write(prefix)
        sys.stdout.flush()
        if then:
            subprocess.run(["bash", "-c", then], input=data, check=False, timeout=TAP_TIMEOUT)
        else:
            def pct(v):
                return f"{v:.0f}%" if num(v) is not None else "--"
            print(f"7d {pct((snap or {}).get('w'))} · 5h {pct((snap or {}).get('h'))}")
    except Exception:  # noqa: BLE001
        pass
    return 0


# ---------------------------------------------------------------- report

def transcripts():
    root = os.path.join(claude_dir(), "projects")
    try:
        projects = sorted(os.listdir(root))
    except OSError:
        return
    for proj in projects:
        pd = os.path.join(root, proj)
        if not os.path.isdir(pd):
            continue
        for name in sorted(os.listdir(pd)):
            p = os.path.join(pd, name)
            if name.endswith(".jsonl") and os.path.isfile(p):
                yield proj, name[:-6], p
            elif os.path.isdir(os.path.join(p, "subagents")):
                sub = os.path.join(p, "subagents")
                for s in sorted(os.listdir(sub)):
                    if s.endswith(".jsonl"):
                        yield proj, name, os.path.join(sub, s)


def report(args):
    if "--attribute" in args:
        return attribute([a for a in args if a != "--attribute"])
    days, want = 7, None
    i = 0
    while i < len(args):
        if args[i] == "--days" and i + 1 < len(args) and positive(args[i + 1]):
            days = int(args[i + 1])
            i += 2
        elif args[i] == "--session" and i + 1 < len(args):
            want = args[i + 1]
            i += 2
        else:
            print("usage: ant usage report [--days N] [--session ID]", file=sys.stderr)
            return 2
    t = now()
    since = t - days * 86400
    by_day, by_sess, day_sessions = {}, {}, {}
    seen = {}
    files = 0
    for proj, sid, p in transcripts():
        if want and not sid.startswith(want):
            continue
        try:
            if os.path.getmtime(p) < since:
                continue
            f = open(p, "rb")
        except OSError:
            continue
        files += 1
        ids = seen.setdefault(sid, set())
        with f:
            for line in f:
                r = record(line)
                if not r or r["ts"] is None or r["ts"] < since or r["ts"] > t:
                    continue
                if r["id"]:
                    if r["id"] in ids:
                        continue
                    ids.add(r["id"])
                day = datetime.fromtimestamp(r["ts"]).astimezone().strftime("%Y-%m-%d")
                for agg, key in ((by_day, day), (by_sess, (proj, sid))):
                    a = agg.setdefault(key, [0.0, 0, 0])
                    a[0] += r["units"]
                    a[1] += 1
                    a[2] += r["ctx"]
                day_sessions.setdefault(day, set()).add(sid)
    total = sum(a[0] for a in by_day.values())
    calls = sum(a[1] for a in by_day.values())
    scope = f"session {want}*" if want else "all sessions"
    print(f"ant usage report -- last {days} days, {scope}, {files} transcripts")
    print(f"  {UNITS_NOTE}")
    if calls:
        print("\nby day")
        print(f"  {'day':10}  {'units':>10}  {'calls':>7}  {'ctx/call':>10}  {'sessions':>8}")
        for day in sorted(by_day):
            u, c, x = by_day[day]
            print(f"  {day:10}  {mega(u):>10}  {n(c):>7}  {n(x / c):>10}  {n(len(day_sessions[day])):>8}")
        print("\ntop sessions (subagents counted with their session)")
        print(f"  {'share':>6}  {'units':>10}  {'calls':>7}  {'ctx/call':>10}  project / session")
        for (proj, sid), (u, c, x) in sorted(by_sess.items(), key=lambda kv: -kv[1][0])[:10]:
            print(f"  {100 * u / total:5.1f}%  {mega(u):>10}  {n(c):>7}  {n(x / c):>10}  {proj[-40:]} / {sid[:8]}")
    recent = []
    for proj, sid, p in transcripts():
        if p.endswith(f"{sid}.jsonl"):
            try:
                recent.append((os.path.getmtime(p), sid, proj))
            except OSError:
                pass
    recent = [x for x in sorted(recent, reverse=True) if x[0] >= since][:10]
    if recent:
        print("\nsessions, latest activity first (ant usage pause --session <id>)")
        for mt, sid, proj in recent:
            mark = "  paused" if paused(sid) else ""
            print(f"  {sid:36}  {local(mt):22}  {proj[-40:]}{mark}")
    jobs = {}
    for r in jsonl_tail(batch_path(), BATCH_MAX + BATCH_TAIL, t):
        if since <= r["ts"] <= t and num(r.get("units")) is not None and not r.get("refused"):
            j = jobs.setdefault(job_of(r), [0.0, 0, 0.0])
            j[0] += num(r.get("units"))
            j[1] += 1
            j[2] = max(j[2], r["ts"])
    if jobs:
        print("\nbatch jobs (ant claude-batch)")
        print(f"  {'units':>10}  {'calls':>7}  {'units/call':>10}  {'last call':22}  job")
        for job, (u, c, last_ts) in sorted(jobs.items(), key=lambda kv: -kv[1][0]):
            print(f"  {mega(u):>10}  {n(c):>7}  {n(u / c):>10}  {local(last_ts):22}  {job}")
    forks = [r for r in jsonl_tail(fork_path(), FORK_TAIL, t) if since <= r["ts"] <= t]
    if forks:
        print(f"\nforks allowed by ant-fork-ok: {len(forks)} in {days} days; "
              f"latest: {printable(str(forks[-1].get('reason', '')))[:200]}")
    snaps = [s for s in jsonl_tail(snap_path(), SNAP_TAIL, t) if s["ts"] >= since]
    if snaps:
        hours = {}
        for s in snaps:
            hours[local(s["ts"], "%Y-%m-%d %H:00")] = s
        print("\naccount (statusline snapshots, last value per hour)")
        print(f"  {'hour':22}  {'seven-day':>9}  {'five-hour':>9}")

        def pct(v):
            return f"{v:.1f}%" if num(v) is not None else "--"
        for h in sorted(hours)[-48:]:
            s = hours[h]
            print(f"  {h:22}  {pct(s.get('w')):>9}  {pct(s.get('h')):>9}")
    else:
        print("\naccount: no statusline snapshots -- `ant usage statusline-tap` records the seven-day and five-hour %")
    if not calls:
        print(f"ant usage report: no usage records in the last {days} days")
        return 0
    (tp, ts_), (tu, _, _) = max(by_sess.items(), key=lambda kv: kv[1][0])
    print(f"ant usage report: {n(calls)} calls, {mega(total)} units in {days} days; "
          f"top session {ts_[:8]} ({tp[-40:]}) {100 * tu / total:.1f}%")
    return 0


# ---------------------------------------------------------------- report --attribute (S-usage-guard-040)

# What a call was for, read from what it issued. Heuristics over the command text: the report
# attributes cost, it decides nothing.
WAIT_RE = re.compile(r"\bsleep\s+\d|\buntil\b|\bdetach\.sh\s+(wait|status)\b|\btail\s+-[fF]\b|"
                     r"\bpgrep\b|\bps\s+(-[a-zA-Z]+|aux)\b|\bstat\s+-c\b|\.lock\b|\.rc\b|"
                     r"\b(tail|cat|head)\b[^|;&]*\.(log|out|output)\b|^\s*wait(\s+[%0-9]|\s*$)")
WAIT_TOOLS = {"TaskOutput", "TaskGet", "TaskList", "BashOutput", "Monitor", "ScheduleWakeup"}
TEST_RE = re.compile(r"\b(pytest|jest|vitest|go\s+test|cargo\s+test|(npm|yarn|pnpm)\s+(run\s+)?test|"
                     r"make\s+(test|check|ci)|tox|rspec|phpunit|playwright|mutants\.sh|ci\.sh)\b|\.test\.sh\b")
GIT_RE = re.compile(r"^\s*git\b|\bcommit\.sh\b")
READ_RE = re.compile(r"^\s*(cat|sed\s+-n|grep|rg|head|tail|ls|find|wc|awk|nl|less)\b")
READ_TOOLS = {"Read", "Glob", "Grep", "LS", "NotebookRead"}
EDIT_TOOLS_ALL = {"Edit", "Write", "MultiEdit", "NotebookEdit"}
DISPATCH_TOOLS = {"Agent", "Task"}
# A subagent's role: the pattern that matches earliest in its first prompt wins.
ROLES = (("reviewer", r"\breview(er|ing|s)?\b|\bsecurity lens\b|\badversarial\b|\bdisprove\b"),
         ("mutants", r"\bmutants?\b|\bmutation\b"),
         ("evidence", r"\bant evidence\b|\bevidence\b"),
         ("land", r"\bland(er|ing)?\b|\brebase\b|\bmerge\b"),
         ("implement", r"\bimplement(ing|s)?\b|\bfix(ing)?\b|\bbuild(ing)?\b"),
         ("research", r"\bresearch(ing)?\b|\binvestigat\w*|\bsurvey\b|\bcompare\b"))
ROLES = tuple((name, re.compile(rx, re.I)) for name, rx in ROLES)
BUCKETS = ((100000, "<100k"), (300000, "100-300k"), (500000, "300-500k"), (float("inf"), ">500k"))
CHARS_PER_TOKEN = 4


def is_wait(cmd):
    """A shell command that waits or checks on something: read as commands, so a commit message
    or an echo that says "sleep 5" is not one."""
    try:
        cmds = simple_commands(cmd)
    except Exception:  # noqa: BLE001 -- what cannot be parsed is read as one command
        cmds = [cmd.split()]
    return any(w and os.path.basename(w[0]) not in ("git", "echo", "printf") and WAIT_RE.search(" ".join(w))
               for w in cmds)


def only_waits(tool, cmd):
    """Whether a call is a wait or check and nothing else: every simple command in it waits or
    checks (a wait tool is one)."""
    if tool in WAIT_TOOLS:
        return True
    try:
        cmds = simple_commands(cmd or "")
    except Exception:  # noqa: BLE001 -- what cannot be read is not only a wait
        return False
    return bool(cmds) and all(w and os.path.basename(w[0]) not in ("git", "echo", "printf") and WAIT_RE.search(" ".join(w))
                              for w in cmds)


def step_of(tool, ti):
    """The step a call belongs to, from the tool it issued (None: no tool, the final answer)."""
    if not tool:
        return "final/report"
    if tool in READ_TOOLS:
        return "read"
    if tool in EDIT_TOOLS_ALL:
        return "edit"
    if tool in DISPATCH_TOOLS:
        return "dispatch"
    if tool in WAIT_TOOLS:
        return "wait/poll"
    if tool != "Bash":
        return "other tool"
    cmd = ti.get("command") if isinstance(ti, dict) and isinstance(ti.get("command"), str) else ""
    if is_wait(cmd):
        return "wait/poll"
    for name, rx in (("test", TEST_RE), ("git", GIT_RE), ("read", READ_RE)):
        if rx.search(cmd):
            return name
    return "other shell"


def role_of(prompt):
    best = (len(prompt) + 1, "other")
    for name, rx in ROLES:
        m = rx.search(prompt[:3000])
        if m and m.start() < best[0]:
            best = (m.start(), name)
    return best[1]


def bucket_of(ctx):
    return next(name for top, name in BUCKETS if ctx < top)


def checkout_of(path):
    """(the checkout a file is in, its path inside it), or None: the nearest directory above it
    with a .git (a directory in a main checkout, a file in a worktree)."""
    d = os.path.dirname(os.path.abspath(path))
    while True:
        if os.path.exists(os.path.join(d, ".git")):
            return d, os.path.relpath(path, d)
        up = os.path.dirname(d)
        if up == d:
            return None
        d = up


def memory_key(path, content, sha=None):
    """(checkout, the file's identity across checkouts). The checkout is found on disk; a file no
    longer there is known by its name and content (a copy in another directory is a second load)."""
    where = checkout_of(path) if path else None
    if where:
        return where[0], where[1]
    if sha is None:
        import hashlib
        sha = hashlib.sha256((content or "").encode("utf-8", "replace")).hexdigest()
    return os.path.dirname(path or ""), [os.path.basename(path or ""), sha]


def prices():
    """{family: (input, output, cache read, cache write) US$ per MTok}, the source line, and why not
    when there is none. From the user's own usage config only; never a built-in table."""
    user = read_kv(user_config_path())
    fam = {}
    for k, v in user.items():
        if not k.startswith("usage_price_") or k == "usage_price_source":
            continue
        parts = [x.strip() for x in v.split(",")]
        try:
            vals = tuple(float(x) for x in parts)
        except ValueError:
            continue
        if len(vals) == 4 and all(math.isfinite(x) and x >= 0 for x in vals):
            fam[k[len("usage_price_"):].lower()] = vals
    src = user.get("usage_price_source", "").strip()
    if fam and not src:
        return {}, "", (f"usage_price_* is set in {user_config_path()} without usage_price_source=<where and when "
                        f"the prices were read> -- not used")
    return fam, src, ""


def price_of(fam, model, i, o, cr, cw):
    m = (model or "").lower()
    keys = sorted((k for k in fam if k and k in m), key=len, reverse=True)
    if not keys:
        return None
    p = fam[keys[0]]
    return (i * p[0] + o * p[1] + cr * p[2] + cw * p[3]) / 1e6


def first_prompt(d):
    m = d.get("message")
    c = m.get("content") if isinstance(m, dict) else None
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return " ".join(x.get("text", "") for x in c if isinstance(x, dict) and isinstance(x.get("text"), str))
    return ""


def attribute(args):
    days, want = 7, None
    i = 0
    while i < len(args):
        if args[i] == "--days" and i + 1 < len(args) and positive(args[i + 1]):
            days = int(args[i + 1])
            i += 2
        elif args[i] == "--session" and i + 1 < len(args):
            want = args[i + 1]
            i += 2
        else:
            print("usage: ant usage report --attribute [--days N] [--session ID]", file=sys.stderr)
            return 2
    t = now()
    since = t - days * 86400
    fam, src, unpriced_why = prices()
    tabs = {"role": {}, "step": {}, "context": {}}
    dups, compactions = [], []
    tot_units, tot_calls, tot_usd, unpriced = 0.0, 0, 0.0, 0
    files = 0
    for proj, sid, p in transcripts():
        if want and not sid.startswith(want):
            continue
        try:
            if os.path.getmtime(p) < since:
                continue
            f = open(p, "rb")
        except OSError:
            continue
        files += 1
        main = p.endswith(f"{sid}.jsonl") and os.path.basename(os.path.dirname(p)) != "subagents"
        who = os.path.basename(p)[:-6]
        prompt, calls, order, loads = None, {}, [], []
        with f:
            for line in f:
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(d, dict):
                    continue
                kind = d.get("type")
                if kind == "user" and prompt is None:
                    prompt = first_prompt(d)
                    continue
                if kind == "system" and d.get("subtype") == "compact_boundary":
                    meta = d.get("compactMetadata") if isinstance(d.get("compactMetadata"), dict) else {}
                    ts = parse_ts(d.get("timestamp"))
                    if ts is None or since <= ts <= t:
                        compactions.append((ts or 0, who, str(meta.get("trigger") or "?")[:20],
                                            num(meta.get("preTokens"))))
                    continue
                if kind == "attachment":
                    a = d.get("attachment") if isinstance(d.get("attachment"), dict) else {}
                    if a.get("type") == "nested_memory" and isinstance(a.get("path"), str):
                        c = a.get("content")
                        c = c.get("content") if isinstance(c, dict) else c
                        loads.append((len(order), a["path"], c if isinstance(c, str) else ""))
                    continue
                m = d.get("message")
                u = m.get("usage") if isinstance(m, dict) else None
                if kind != "assistant" or not isinstance(u, dict):
                    continue
                ts = parse_ts(d.get("timestamp"))
                if ts is None or ts < since or ts > t:
                    continue
                rid = m.get("id") or d.get("requestId") or d.get("uuid") or f"line{len(order)}"
                tool = None
                for c in m.get("content") or []:
                    if isinstance(c, dict) and c.get("type") == "tool_use" and isinstance(c.get("name"), str):
                        tool = (c["name"], c.get("input") if isinstance(c.get("input"), dict) else {})
                        break
                if rid in calls:
                    if tool and calls[rid]["tool"] is None:
                        calls[rid]["tool"] = tool       # one message written as several lines
                    continue

                def g(k):
                    return num(u.get(k)) or 0.0
                ii, cw, cr, o = (g("input_tokens"), g("cache_creation_input_tokens"),
                                 g("cache_read_input_tokens"), g("output_tokens"))
                calls[rid] = {"ctx": ii + cw + cr, "units": ii * W_IN + cw * W_CW + cr * W_CR + o * W_OUT,
                              "usd": price_of(fam, m.get("model"), ii, o, cr, cw) if fam else None, "tool": tool}
                order.append(rid)
        if not order:
            continue
        role = "main session" if main else role_of(prompt or "")
        for rid in order:
            c = calls[rid]
            tool = c["tool"] or (None, {})
            for tab, key in (("role", role), ("step", step_of(*tool)), ("context", bucket_of(c["ctx"]))):
                a = tabs[tab].setdefault(key, [0.0, 0, 0.0])
                a[0] += c["units"]
                a[1] += 1
                a[2] += c["usd"] or 0.0
            tot_units += c["units"]
            tot_calls += 1
            if c["usd"] is None:
                unpriced += 1
            else:
                tot_usd += c["usd"]
        # A memory file loaded from a second checkout is carried on every later call.
        seen = {}
        for at, path, content in loads:
            root, ident = memory_key(path, content)
            first = seen.setdefault(json.dumps(ident), root)
            if first != root:
                later = len(order) - at
                dups.append((who, path, len(content), later,
                             len(content) / CHARS_PER_TOKEN * W_CR * later))
    print(f"ant usage report --attribute -- last {days} days, {f'session {want}*' if want else 'all sessions'}, "
          f"{files} transcripts")
    print(f"  {UNITS_NOTE}")
    if fam:
        print(f"  US$ from usage_price_* in {user_config_path()} (source: {printable(src)[:200]}"
              + (f"; {unpriced} call(s) of a model with no price" if unpriced else "") + ")")
    elif unpriced_why:
        print(f"  {unpriced_why}")
    else:
        print("  no usage_price_* in the user's usage config: units only")
    if not tot_calls:
        print(f"ant usage report --attribute: no usage records in the last {days} days")
        return 0
    titles = {"role": "by role (a subagent's role is read from its first prompt)",
              "step": "by step (the tool each call issued)", "context": "by context at the call"}
    order_ctx = [name for _, name in BUCKETS]
    for tab in ("role", "step", "context"):
        rows = tabs[tab]
        keys = order_ctx if tab == "context" else sorted(rows, key=lambda k: -rows[k][0])
        print(f"\n{titles[tab]}")
        print(f"  {'share':>6}  {'units':>10}  {'calls':>7}" + (f"  {'US$':>10}" if fam else "") + "  ")
        for k in keys:
            u, c, usd = rows.get(k, [0.0, 0, 0.0])
            print(f"  {100 * u / tot_units if tot_units else 0:5.1f}%  {mega(u):>10}  {n(c):>7}"
                  + (f"  {usd:>10,.2f}" if fam else "") + f"  {k}")
    if dups:
        print(f"\nmemory loaded twice (the same repository file from a second checkout; units: an estimate at "
              f"{CHARS_PER_TOKEN} characters a token, read on every later call)")
        for who, path, chars, later, units in sorted(dups, key=lambda x: -x[4])[:20]:
            print(f"  {n(units):>10} units  {n(later):>6} later calls  {n(chars):>8} chars  {who[:24]}  "
                  f"{printable(path)[-80:]}")
    if compactions:
        print("\ncompactions (a context that reached the auto-compact window, or a manual /compact)")
        for ts, who, trig, pre in sorted(compactions)[-20:]:
            print(f"  {local(ts) if ts else '--':22}  {printable(trig):8}  before {n(pre) if pre else '--':>9}  "
                  f"{who[:24]}")
    wait = tabs["step"].get("wait/poll", [0.0])[0]
    high = tabs["context"].get(">500k", [0.0])[0]
    usd = f" (US${tot_usd:,.2f})" if fam else ""
    print(f"ant usage report --attribute: {n(tot_calls)} calls, {mega(tot_units)} units{usd} in {days} days; "
          f"wait/poll {100 * wait / tot_units:.1f}%; above 500k context {100 * high / tot_units:.1f}%; "
          f"{len(dups)} memory load(s) from a second checkout; {len(compactions)} compaction(s)")
    return 0


# ---------------------------------------------------------------- ant claude-batch

def usage_units(d):
    """(input, cache write, cache read, output, units, models) from a print-mode claude JSON result."""
    mu = d.get("modelUsage") if isinstance(d.get("modelUsage"), dict) else {}
    tot = [0.0, 0.0, 0.0, 0.0]
    keys = ("inputTokens", "cacheCreationInputTokens", "cacheReadInputTokens", "outputTokens")
    for m in mu.values():
        if isinstance(m, dict):
            for k, key in enumerate(keys):
                tot[k] += num(m.get(key)) or 0.0
    if not mu and isinstance(d.get("usage"), dict):
        u = d["usage"]
        for k, key in enumerate(("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens",
                                 "output_tokens")):
            tot[k] += num(u.get(key)) or 0.0
    i, cw, cr, o = tot
    return i, cw, cr, o, i * W_IN + cw * W_CW + cr * W_CR + o * W_OUT, sorted(k for k in mu if isinstance(k, str))


class Ledger:
    """One job's calls and units, under an exclusive lock: parallel workers of one job share it.
    units = settled units of finished calls; inflight = {id: [expires_at, units reserved]}, one
    entry per call started and not settled. An entry past its expiry (its call's --timeout + 60 s)
    belongs to a process that died without settling, and is ignored and dropped."""

    def __init__(self, job):
        d = os.path.join(usage_dir(), "state", "batch")
        ensure_dir(d)
        self.dir = d
        self.path = os.path.join(d, job + ".json")

    def __enter__(self):
        self.lock = Lock(self.path).__enter__()
        self.data = load_json(self.path, {})
        for k in ("calls", "done"):
            if not isinstance(self.data.get(k), int):
                self.data[k] = 0
        if num(self.data.get("units")) is None:
            self.data["units"] = 0.0
        fl = self.data.get("inflight") if isinstance(self.data.get("inflight"), dict) else {}
        t = now()
        self.data["inflight"] = {k: v for k, v in fl.items()
                                 if isinstance(v, list) and len(v) == 2 and num(v[0]) is not None
                                 and num(v[1]) is not None and v[0] > t}
        return self.data

    def __exit__(self, *exc):
        try:
            if exc[0] is None:
                save_json(self.path, self.data)
                prune(self.dir, now())
        finally:
            self.lock.__exit__()


def reserved(led):
    return sum(v[1] for v in led["inflight"].values())


BATCH_USAGE = ("usage: ant claude-batch --name <job> --budget-calls N --budget-tokens T [--tools X] [--add-dir D]... "
               "[--system-prompt S] [--model M] [--max-call-tokens K] [--timeout S] [--json-out FILE] -- [prompt]  "
               "(no prompt: read from stdin) | ant claude-batch --name <job> --reset-ledger [--confirm-halt]")
PATH_TOOLS = ("Read", "Glob", "Grep")


def allowed_tools(tools, dirs):
    """--allowedTools for the given tools: path tools only scoped to each --add-dir,
    and left out when there is none. With --permission-mode dontAsk that is a
    boundary: a Read outside them is denied (measured 2026-11-09; without
    dontAsk the same Read succeeded)."""
    out = []
    for tl in re.split(r"[,\s]+", tools.strip()):
        if not tl:
            continue
        if tl in PATH_TOOLS:
            out += [f"{tl}(/{d}/**)" for d in dirs]
        else:
            out.append(tl)
    return out


class Killed(Exception):
    pass


def _on_signal(signum, _frame):
    raise Killed(signum)


def _kill_group(proc):
    import signal
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except OSError:
        pass


def batch(args):
    opt = {"tools": "", "add_dir": [], "system_prompt": None, "model": None, "max_call": 20000, "json_out": None,
           "timeout": 600}
    name = bc = bt = None
    reset = confirm_halt = False
    i = 0
    prompt_args = None
    try:
        while i < len(args):
            a = args[i]
            if a == "--":
                prompt_args = args[i + 1:]
                break
            if a in ("--reset-ledger", "--confirm-halt"):
                reset = reset or a == "--reset-ledger"
                confirm_halt = confirm_halt or a == "--confirm-halt"
                i += 1
                continue
            v = args[i + 1]
            if a == "--name":
                name = v
            elif a == "--budget-calls":
                bc = int(v)
            elif a == "--budget-tokens":
                bt = int(v)
            elif a == "--tools":
                opt["tools"] = v
            elif a == "--add-dir":
                opt["add_dir"].append(os.path.abspath(v))
            elif a == "--system-prompt":
                opt["system_prompt"] = v
            elif a == "--model":
                opt["model"] = v
            elif a == "--max-call-tokens":
                opt["max_call"] = int(v)
            elif a == "--timeout":
                opt["timeout"] = int(v)
            elif a == "--json-out":
                opt["json_out"] = v
            else:
                raise ValueError(a)
            i += 2
    except (IndexError, ValueError):
        print(BATCH_USAGE, file=sys.stderr)
        return 2
    if not name or not NAME_RE.match(name):
        print("ant claude-batch: --name <job> is required (letters, digits, . _ -)", file=sys.stderr)
        return 2
    if reset:
        with Ledger(name) as led:
            was = dict(led)
            if was.get("halted") and not confirm_halt:
                print(f"ant claude-batch: {name} is halted -- {was['halted']}\n"
                      f"  evidence: {was['calls']} calls started, {was['done']} finished, {n(was['units'])} units; "
                      f"its first measured call used {n(num(was.get('measured')) or 0)} units\n"
                      f"  reset it anyway with --reset-ledger --confirm-halt, once you know what was in that context",
                      file=sys.stderr)
                return 3
            led.clear()
        print(f"ant claude-batch: {name} ledger reset (was {was.get('calls', 0)} calls, {n(was.get('units', 0))} units"
              + (f"; it was halted: {was['halted']}" if was.get("halted") else "") + ")")
        return 0
    if not bc or bc <= 0 or not bt or bt <= 0 or opt["max_call"] <= 0 or opt["timeout"] <= 0:
        print("ant claude-batch: --budget-calls and --budget-tokens are required and positive: say what the batch "
              "may cost before it starts (measure one call, then calls x tokens per call)", file=sys.stderr)
        return 2
    prompt = " ".join(prompt_args) if prompt_args else sys.stdin.read()
    if not prompt.strip():
        print("ant claude-batch: an empty prompt", file=sys.stderr)
        return 2

    import signal
    signal.signal(signal.SIGTERM, _on_signal)
    signal.signal(signal.SIGINT, _on_signal)

    # The human's --all pause stops every batch call before it starts.
    held_by = load_json(pause_path(), {})
    if held_by:
        print(f"ant claude-batch: {name} refused -- paused by the user: {held_by.get('reason')}. "
              f"`ant usage resume` lifts it", file=sys.stderr)
        sid = os.environ.get("CLAUDE_CODE_SESSION_ID") or os.environ.get("CLAUDE_SESSION_ID") or ""
        try:
            append_capped(batch_path(), json.dumps({"ts": int(now()), "job": name, "pid": os.getpid(), "sid": sid[:64],
                                                    "units": 0, "ok": False, "refused": "paused"},
                                                   separators=(",", ":")) + "\n", BATCH_MAX)
        except OSError:
            pass
        return 3

    # Reserve a slot and --max-call-tokens units, or refuse with the numbers.
    rid = f"{os.getpid()}-{now()}"
    with Ledger(name) as led:
        calls, done, units, held = led["calls"], led["done"], led["units"], reserved(led)
        avg = f"{n(units / done)} units per finished call" if done else "no call finished yet"
        why = None
        if led.get("halted"):
            why = str(led["halted"])
        elif calls >= bc:
            why = f"the call budget is spent: {calls} of {bc} calls started"
        elif units + held >= bt:
            why = (f"the token budget is spent: {n(units)} units used + {n(held)} reserved by calls in flight, "
                   f"of {n(bt)}")
        if why:
            print(f"ant claude-batch: {name} refused -- {why}\n"
                  f"  evidence: {calls} calls started, {done} finished, {n(units)} units ({avg}); "
                  f"budget {bc} calls, {n(bt)} units\n"
                  f"  next: read the numbers (ant usage report), then raise the budget in the script or "
                  f"`ant claude-batch --name {name} --reset-ledger`\n  ({UNITS_NOTE})", file=sys.stderr)
            return 3
        led["calls"] = calls + 1
        led["inflight"][rid] = [now() + opt["timeout"] + 60, float(opt["max_call"])]
        led.setdefault("started", now())

    claude = os.environ.get("ANT_CLAUDE_BIN") or "claude"
    cmd = [claude, "-p", "--setting-sources", "user", "--strict-mcp-config", "--disable-slash-commands",
           "--no-session-persistence", "--output-format", "json", "--permission-mode", "dontAsk",
           "--tools", opt["tools"]]
    allow = allowed_tools(opt["tools"], opt["add_dir"])
    if allow:
        cmd += ["--allowedTools", ",".join(allow)]
    for d in opt["add_dir"]:
        cmd += ["--add-dir", d]
    if opt["system_prompt"] is not None:
        cmd += ["--system-prompt", opt["system_prompt"]]
    if opt["model"]:
        cmd += ["--model", opt["model"]]
    import shutil
    import tempfile
    wd = tempfile.mkdtemp(prefix="ant-claude-batch-")
    ended = "failed"                     # how the call ended: ok, failed, timeout, killed
    d, units_now, parts, models = {}, None, (0.0, 0.0, 0.0, 0.0), []
    r = subprocess.CompletedProcess(cmd, 1, b"", b"")
    try:
        try:
            # Its own process group, so a timeout or a signal stops claude and anything it started.
            proc = subprocess.Popen(cmd, cwd=wd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, start_new_session=True)
            try:
                out, err = proc.communicate(prompt.encode(), timeout=opt["timeout"])
                r = subprocess.CompletedProcess(cmd, proc.returncode, out, err)
            except subprocess.TimeoutExpired:
                ended = "timeout"
                _kill_group(proc)
                out, err = proc.communicate()
                r = subprocess.CompletedProcess(cmd, 124, out or b"", err or b"")
            except BaseException:
                _kill_group(proc)
                raise
        except OSError as e:
            r = subprocess.CompletedProcess(cmd, 127, b"", str(e).encode())
        try:
            d = json.loads(r.stdout.decode("utf-8", "replace"))
            if not isinstance(d, dict):
                d = {}
        except ValueError:
            d = {}
        if d or ended != "timeout":
            i_, cw, cr, o, units_now, models = usage_units(d)
            parts = (i_, cw, cr, o)
        if ended != "timeout" and r.returncode == 0 and d.get("subtype") == "success" and not d.get("is_error"):
            ended = "ok"
    except Killed as e:
        ended = "killed"
        r = subprocess.CompletedProcess(cmd, 128 + e.args[0], b"", b"")
    finally:
        shutil.rmtree(wd, ignore_errors=True)
        settle = units_now if units_now is not None else 0.0
        sid = os.environ.get("CLAUDE_CODE_SESSION_ID") or os.environ.get("CLAUDE_SESSION_ID") or ""
        line = {"ts": int(now()), "job": name, "pid": os.getpid(), "sid": sid[:64], "models": models,
                "i": parts[0], "cw": parts[1], "cr": parts[2], "o": parts[3],
                "units": round(units_now, 1) if units_now is not None else None,
                "cost": num(d.get("total_cost_usd")), "ok": ended == "ok"}
        if units_now is None:
            line["unknown"] = True          # killed or timed out before claude reported usage
        if ended == "timeout":
            line["timeout"] = opt["timeout"]
        if ended == "killed":
            line["killed"] = True
        try:
            append_capped(batch_path(), json.dumps(line, separators=(",", ":")) + "\n", BATCH_MAX)
        except OSError as e:
            print(f"ant claude-batch: could not write the batch log ({e})", file=sys.stderr)
        first = over = False
        with Ledger(name) as led:
            led["inflight"].pop(rid, None)
            led["units"] += settle
            led["done"] += 1
            # The measurement is the first call that used anything: a failed call's 0 says nothing.
            first = settle > 0 and not led.get("measured")
            if first:
                led["measured"] = settle
            over = settle > opt["max_call"]
            if over and first:
                led["halted"] = (f"its first measured call used {n(settle)} units, over --max-call-tokens "
                                 f"{n(opt['max_call'])}: something besides the task is in the context (CLAUDE.md, "
                                 f"skills, MCP schemas, a large file); find it, or raise --max-call-tokens if the task "
                                 f"needs it")
    if ended == "killed":
        print(f"ant claude-batch: {name}: stopped by a signal; its reservation was settled", file=sys.stderr)
        return r.returncode
    if opt["json_out"] and ended != "timeout":
        try:
            with open(opt["json_out"], "wb") as f:
                f.write(r.stdout)
        except OSError as e:
            print(f"ant claude-batch: could not write {opt['json_out']} ({e})", file=sys.stderr)
    if over:
        i_, cw, cr, o = parts
        print(f"ant claude-batch: {name}: this call used {n(settle)} units (input {n(i_)}, cache write {n(cw)}, "
              f"cache read {n(cr)}, output {n(o)}), over {n(opt['max_call'])}"
              + (" -- it was the job's first measured call, so the job stops here: the next call is refused"
                 if first else ""), file=sys.stderr)
    if ended == "timeout":
        print(f"ant claude-batch: {name}: the call ran past --timeout {opt['timeout']} s and was killed"
              + ("" if units_now is not None else "; its usage is unknown"), file=sys.stderr)
        return 124
    if ended != "ok":
        err = r.stderr.decode("utf-8", "replace").strip()[-500:]
        print(f"ant claude-batch: {name}: the call failed (exit {r.returncode}, subtype {d.get('subtype')})"
              + (f": {err}" if err else ""), file=sys.stderr)
        return r.returncode or 1
    result = str(d.get("result") or "")
    sys.stdout.write(result if result.endswith("\n") else result + "\n")
    return 0


def main(argv):
    sub, rest = (argv[0], argv[1:]) if argv else ("", [])
    if sub == "check":
        try:
            return check(rest)
        except Exception as e:  # noqa: BLE001 -- the guard never breaks a tool call
            log_error("check", e)
            if "--explain" in rest:
                print(f"ant usage check: error ({type(e).__name__}: {e}) -- the hook lets the call through")
                return 2
            return 0
    if sub == "statusline-tap":
        return tap(rest)
    if sub == "report":
        return report(rest)
    if sub == "ack":
        return ack(rest)
    if sub in ("pause", "resume"):
        return pause_cmd(rest, resume=sub == "resume")
    if sub == "batch":
        try:
            return batch(rest)
        except OSError as e:
            # O_NOFOLLOW refuses a planted symlink; any other file error ends here too, with its reason.
            print(f"ant claude-batch: {e.strerror or e}: {e.filename or ''} -- refusing to run", file=sys.stderr)
            return 2
    print("usage: ant usage report [--attribute] [--days N] [--session ID] | check [--explain] | ack [--minutes M] [--rule R]"
          " | pause [--all | --session ID] [--reason R] | resume [--all | --session ID]"
          " | statusline-tap [--then '<command>']", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
