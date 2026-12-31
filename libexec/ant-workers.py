"""The stuck hook (SubagentStop) and ant workers: a worker's state from files alone.

  python3 -I ant-workers.py hook                       hook JSON on stdin; a decision (or nothing) on stdout; exit 0
  python3 -I ant-workers.py report [--dir D] [--hours H]   one line per unfinished worker, then the verdict

Feature: specs/features/stuck-hook.md. A worker is a sub-agent whose first
prompt names an absolute path ending in status-<task>.md. Its own jobs are the
ones its own tool output shows started ("detach: started '<name>' -> <log>");
the job's .pid and .rc sit beside that log. A background task of its own is
live from "Command running in background with ID: X", "moved to the
background (ID: X)" or an async agent launch "agentId: X" until a later
"<task-id>X</task-id>" notification: the harness wakes the worker when it
ends, so a stop then is a wait, not a stall (S-stuck-hook-004).

Files only: no child process, no network (N-stuck-hook-001). Every doubt lets
the stop through: an unread config, transcript or status file, a malformed
input, an uncountable send.
"""
import json
import os
import re
import shlex
import stat
import sys
import tempfile
import time

TX_MAX = 256 * 1024 * 1024
SMALL_MAX = 4096
CONFIG_MAX = 64 * 1024
# First words, not regexes: a config regex can backtrack for minutes, past the
# hook's timeout (review r2 SEC-R2-1). "# Status: " opens ant brief --status's
# hand-over template and is always final.
DEFAULT_OK = "LANDED,BLOCKED,READY"
TEMPLATE = "# Status: "
DEFAULT_MAX = 3

# The file name first, then back to the start of its path: a lazy path pattern
# took 19 s on an 80 KB run of "/a" (review r1 SEC-2). Path characters are a
# plain set, so a path never carries a shell or terminal metacharacter.
STATUS_NAME_RE = re.compile(r"/status-[A-Za-z0-9._-]{1,128}\.md")
PATH_CHARS = frozenset("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/+@-")
HARD_MAX = 10
CTRL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2066-\u2069]")
# Anchored: the harness's own words open a tool result, and detach.sh's own
# line opens a line. A worker that prints another transcript (a grep, a dump)
# quotes them mid-text, and must not make their ids its own.
STARTED_RE = re.compile(r"^detach: started '([A-Za-z0-9._-]+)' -> (/[^\s\"']+\.log)$", re.M)
# The harness's forms, as seen in this host's transcripts (review r1 F1). A
# quoted one counts too when it is not line-anchored: a wrong "live" lets a
# stop through, a missed one makes a waiting worker poll.
BG_RES = (
    re.compile(r"^Command running in background with ID: ([A-Za-z0-9_-]+)", re.M),
    re.compile(r"moved to the background \(ID: ([A-Za-z0-9_-]+)\)"),
    re.compile(r"^Monitor started \(task ([A-Za-z0-9_-]+)", re.M),
)
# A first line that may end a run with its own job still running: a hand-over
# for the next phase (review r1 F2). READY or LANDED with a running job may not.
DEFAULT_HANDOVER = "BLOCKED"
NOTIF_RE = re.compile(r"<task-id>([A-Za-z0-9_-]+)</task-id>")
AGENT_ID_RE = re.compile(r"[A-Za-z0-9_-]{1,64}")


class Unread(Exception):
    """A file that could not be read as a regular file within its cap."""


def read_small(path, cap):
    """The text of a regular file of at most cap bytes; None if absent; Unread otherwise."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NONBLOCK", 0) | getattr(os, "O_NOFOLLOW", 0))
    except FileNotFoundError:
        return None
    except OSError as e:
        raise Unread(str(e))
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_size > cap:
            raise Unread("not a regular file of at most %d bytes" % cap)
        return os.read(fd, cap + 1).decode("utf-8", "replace")
    finally:
        os.close(fd)


def read_head(path, cap):
    """The first cap bytes of a regular file of any size (a status file's first line, review r1 F3)."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NONBLOCK", 0) | getattr(os, "O_NOFOLLOW", 0))
    except FileNotFoundError:
        return None
    except OSError as e:
        raise Unread(str(e))
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise Unread("not a regular file")
        return os.read(fd, cap).decode("utf-8", "replace")
    finally:
        os.close(fd)


def find_repo(cwd):
    """(repo root, config dict) for the nearest .ant/config above cwd, or (None, {})."""
    d = os.path.abspath(cwd or ".")
    while True:
        ant = os.path.join(d, ".ant")
        if os.path.isdir(ant) and not os.path.islink(ant):
            try:
                text = read_small(os.path.join(ant, "config"), CONFIG_MAX)
            except Unread:
                return None, {}
            if text is not None:
                conf = {}
                for line in text.splitlines():
                    k, sep, v = line.partition("=")
                    if sep and re.fullmatch(r"[A-Za-z0-9_]+", k) and k not in conf:
                        conf[k] = v
                return d, conf
        parent = os.path.dirname(d)
        if parent == d:
            return None, {}
        d = parent


def strings(obj):
    if isinstance(obj, str):
        yield obj
    elif isinstance(obj, list):
        for x in obj:
            yield from strings(x)
    elif isinstance(obj, dict):
        for x in obj.values():
            yield from strings(x)


def prompt_text(rec):
    content = (rec.get("message") or {}).get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(b.get("text", "") for b in content
                         if isinstance(b, dict) and b.get("type") == "text")
    return None


def scan(path, cap):
    """A worker transcript, read once. Raises Unread on anything but a regular file within cap."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NONBLOCK", 0))
    except OSError as e:
        raise Unread(str(e))
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_size > cap:
            raise Unread("transcript not a regular file within the cap")
        f = os.fdopen(fd, "rb")
    except BaseException:
        os.close(fd)
        raise
    info = {"prompt": None, "jobs": {}, "live": [], "ended": False, "mtime": st.st_mtime}
    live = {}
    with f:
        for raw in f:
            if info["prompt"] is None:
                if b'"user"' not in raw:
                    continue
                try:
                    rec = json.loads(raw)
                except ValueError:
                    continue
                if rec.get("type") == "user":
                    info["prompt"] = prompt_text(rec) or ""
                continue
            is_asst = b'"assistant"' in raw and b'"stop_reason"' in raw
            hit = (b"detach: started" in raw or b"background" in raw
                   or b"agentId" in raw or b"<task-id>" in raw or b"Monitor started" in raw)
            if not (is_asst or hit):
                continue
            try:
                rec = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(rec, dict):
                continue
            kind = rec.get("type")
            if kind == "assistant":
                msg = rec.get("message") or {}
                info["ended"] = msg.get("stop_reason") == "end_turn"
                continue
            if kind not in ("user", "attachment"):
                continue
            if kind == "user":
                info["ended"] = False
            content = (rec.get("message") or {}).get("content")
            results = [b for b in content if isinstance(b, dict) and b.get("type") == "tool_result"] \
                if isinstance(content, list) else []
            for b in results:
                for s in strings(b.get("content")):
                    for m in STARTED_RE.finditer(s):
                        info["jobs"][m.group(1)] = m.group(2)
                    for r in BG_RES:
                        for m in r.finditer(s):
                            live[m.group(1)] = True
                    if s.startswith("Async agent launched successfully."):
                        m = re.search(r"agentId: ([A-Za-z0-9_-]+)", s)
                        if m:
                            live[m.group(1)] = True
            for s in strings(rec.get("message") if kind == "user" else rec.get("attachment")):
                if "<task-notification>" in s:
                    # One block per notification; a Monitor sends one per event
                    # (<event>), each saying completed, while it still runs (review r2 R2-1).
                    for block in s.split("<task-notification>")[1:]:
                        block = block.split("</task-notification>")[0]
                        if "\n<event>" in block:
                            continue
                        for m in NOTIF_RE.finditer(block):
                            live.pop(m.group(1), None)
    info["live"] = list(live)
    return info


def status_path(prompt, status_dir):
    if not prompt:
        return None
    m = STATUS_NAME_RE.search(prompt)
    if not m:
        return None
    i = m.start()
    while i > 0 and prompt[i - 1] in PATH_CHARS:
        i -= 1
        if m.end() - i > 4096:
            return None
    p = prompt[i:m.end()]
    if not p.startswith("/") or p.startswith("//"):
        return None
    if status_dir:
        base = os.path.realpath(os.path.expanduser(status_dir))
        if not os.path.realpath(p).startswith(base.rstrip("/") + "/"):
            return None
    return p


def pid_alive(pid):
    if pid <= 0:
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except (OSError, OverflowError, ValueError):
        return False
    return True


def job_state(name, log, now):
    """('running'|'died'|'done'|None, detail) for one own job."""
    if not log.endswith(".log"):
        return None, ""
    stem = log[:-4]
    rc = read_small(stem + ".rc", SMALL_MAX)
    if rc is not None:
        return "done", (rc.split() or ["?"])[0][:16]
    pid = read_small(stem + ".pid", SMALL_MAX)
    if pid is None:
        return None, ""
    try:
        alive = pid_alive(int(pid.strip()))
    except ValueError:
        alive = False
    try:
        age = int((now - os.stat(log).st_mtime) // 60)
        grew = "log grew %d min ago" % age
    except OSError:
        grew = "no log"
    return ("running" if alive else "died"), grew


def first_line(path):
    """(final?, first line or 'missing'); Unread when the file cannot be read."""
    text = read_head(path, SMALL_MAX)
    if text is None:
        return None, "missing"
    return text, (text.splitlines() or [""])[0]


def words(value, default):
    """A comma list of words, each stripped; unset or empty is the default (review r3 R3-1)."""
    ws = [w.strip() for w in (value or "").split(",") if w.strip()]
    return ws or [w for w in default.split(",") if w]


def first_word_in(line, ws):
    return line.startswith(TEMPLATE) or (line.split(" ", 1)[0] in ws)


def worker_state(info, spath, ok_words, now):
    jobs = []
    for name, log in info["jobs"].items():
        state, detail = job_state(name, log, now)
        if state:
            jobs.append((name, log, state, detail))
    text, line = first_line(spath)
    final = text is not None and first_word_in(line, ok_words)
    return jobs, final, line


def hook():
    try:
        data = json.loads(sys.stdin.read(1024 * 1024))
    except ValueError:
        return
    if not isinstance(data, dict):
        return
    root, conf = find_repo(data.get("cwd"))
    if not root or conf.get("stuck_hook") != "on":
        return
    agent = data.get("agent_id")
    tx = data.get("agent_transcript_path")
    if not isinstance(agent, str) or not AGENT_ID_RE.fullmatch(agent) or not isinstance(tx, str) or not tx:
        return
    try:
        cap = int(os.environ.get("ANT_STUCK_TX_MAX", TX_MAX))
    except ValueError:
        cap = TX_MAX
    info = scan(tx, cap)
    spath = status_path(info["prompt"], conf.get("stuck_status_dir"))
    if not spath or info["live"]:
        return
    ok_words = words(conf.get("stuck_status_ok"), DEFAULT_OK)
    now = time.time()
    jobs, final, line = worker_state(info, spath, ok_words, now)
    handover = final and first_word_in(line, words(conf.get("stuck_status_handover"), DEFAULT_HANDOVER))
    reasons = []
    for name, log, state, detail in ([] if handover else jobs):
        if state == "running":
            reasons.append("your job %s is still running (%s; %s). Wait on it as a background task: "
                           "`detach.sh wait %s` with run_in_background, so you are woken when it ends; "
                           "never poll it." % (name, log, detail, name))
        elif state == "died":
            reasons.append("your job %s died without an exit status (%s: a .pid and no .rc). "
                           "Read its log and say so in the status file." % (name, log))
    if not final:
        done = ["%s exited %s" % (n, d) for n, _, s, d in jobs if s == "done"]
        reasons.append("your status file %s is not final: its first line is %s. It must start with "
                       "one of %s (or be an ant brief --status hand-over)%s." % (
                           spath, "missing" if line == "missing" else repr(line[:200]),
                           ", ".join(sorted(ok_words))[:200],
                           ("; your finished jobs: " + ", ".join(done)) if done else ""))
    if not reasons:
        return
    try:
        mx = min(HARD_MAX, max(1, int(conf.get("stuck_hook_max") or DEFAULT_MAX)))
    except ValueError:
        mx = DEFAULT_MAX
    logs = conf.get("logs_dir") or ".ant/work/logs"
    cdir = os.path.join(root if not os.path.isabs(logs) else "", logs, "ant", "stuck-hook")
    cfile = os.path.join(cdir, agent + ".n")
    # Inside this repository only, links resolved: a config may not make the
    # hook write elsewhere (review r1 SEC-1). Outside, there is no count, so no send.
    real_root = os.path.realpath(root)
    inside = lambda: os.path.realpath(cdir).startswith(real_root.rstrip("/") + "/")  # noqa: E731
    try:
        if not inside():
            return
        os.makedirs(cdir, exist_ok=True)
        if not inside():
            return
        old = read_small(cfile, SMALL_MAX)
        n = int(old.strip()) if old and old.strip().isdigit() else 0
    except (OSError, Unread):
        return
    if n >= mx:
        print(json.dumps({"systemMessage": "ant stuck hook: released worker %s (status file %s) after %d "
                                           "sends back; it ended unfinished -- check it with ant workers"
                                           % (agent, spath, n)}))
        return
    try:
        fd, tmp = tempfile.mkstemp(dir=cdir)
    except OSError:
        return
    try:
        with os.fdopen(fd, "w") as w:
            w.write("%d\n" % (n + 1))
        os.replace(tmp, cfile)
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        return
    reason = ("ant stuck hook (send %d of %d): " % (n + 1, mx)) + " ".join(reasons)
    if not final:  # a final status is not to be overwritten by the template (review r2 SEC-R2-3)
        reason += (" If you must stop before that, hand over: ant brief --status > %s, fill it in, then end."
                   % shlex.quote(spath))
    print(json.dumps({"decision": "block", "reason": CTRL_RE.sub("?", reason)}))


def report(argv):
    base = None
    hours = 12.0
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--dir", "--hours") and i + 1 < len(argv):
            if a == "--dir":
                base = argv[i + 1]
            else:
                try:
                    hours = float(argv[i + 1])
                except ValueError:
                    print("ant workers: --hours takes a number")
                    return 2
            i += 2
            continue
        print("usage: ant workers [--dir <claude projects dir>] [--hours H]")
        return 2
    if base is None:
        cdir = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
        base = os.path.join(cdir, "projects")
    root, conf = find_repo(os.getcwd())
    ok_words = words(conf.get("stuck_status_ok"), DEFAULT_OK)
    now = time.time()
    paths = []
    try:
        for proj in sorted(os.listdir(base)):
            pdir = os.path.join(base, proj)
            for sess in sorted(os.listdir(pdir)) if os.path.isdir(pdir) else []:
                sdir = os.path.join(pdir, sess, "subagents")
                if not os.path.isdir(sdir):
                    continue
                for name in sorted(os.listdir(sdir)):
                    if name.startswith("agent-") and name.endswith(".jsonl"):
                        paths.append(os.path.join(sdir, name))
    except OSError as e:
        print("ant workers: FAILED -- cannot list %s (%s)" % (base, e.strerror))
        return 2
    n = final_n = stuck = 0
    for p in paths:
        try:
            if now - os.stat(p).st_mtime > hours * 3600:
                continue
            info = scan(p, TX_MAX)
        except (OSError, Unread):
            continue
        spath = status_path(info["prompt"], None)
        if not spath:
            continue
        n += 1
        try:
            jobs, final, line = worker_state(info, spath, ok_words, now)
        except Unread:
            jobs, final, line = [], False, "unreadable"
        if final:
            final_n += 1
            continue
        task = os.path.basename(spath)[len("status-"):-len(".md")]
        aid = os.path.basename(p)[len("agent-"):-len(".jsonl")][:12]
        parts = ["%s (agent %s): transcript grew %d min ago" % (task, aid, int((now - info["mtime"]) // 60)),
                 "status %s" % (line[:80] if line else "empty")]
        running = []
        for name, log, state, detail in jobs:
            if state == "running":
                running.append(name)
                parts.append("%s running, %s" % (name, detail))
            elif state == "died":
                parts.append("%s died without an exit status" % name)
        if info["ended"]:
            if info["live"]:
                parts.append("waiting on a background task")
            elif running:
                parts.append("ended, job %s still running" % running[0])
                stuck += 1
            else:
                parts.append("ended, status not final")
                stuck += 1
        print(CTRL_RE.sub("?", "; ".join(parts)))
    if stuck:
        print("ant workers: STUCK -- %d of %d ended unfinished" % (stuck, n))
        return 1
    print("ant workers: OK -- %d workers, %d final, none stuck" % (n, final_n))
    return 0


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "hook":
        try:
            hook()
        except Exception:  # noqa: BLE001 -- the hook never fails a stop (N-stuck-hook-001)
            pass
        return 0
    if mode == "report":
        return report(sys.argv[2:])
    print("usage: ant workers [--dir D] [--hours H]")
    return 2


if __name__ == "__main__":
    sys.exit(main())
