"""S-antchup-012: every read of a repository path in libexec/ and hooks/ goes
through lib.sh repo_file, or is listed in test/raw-read.allow with its reason.
A raw read here is a read command with a file operand that is a variable or a
repository path, a "<" redirection from a file, or ". file" -- a tripwire, not
a parser: it errs towards flagging, and the allow list says why each is fine.
Usage: raw-read.py <root> [--line <text>]  (--line: classify one line, for the test's own check)."""
import os, re, sys

VERBS = r'(cat|grep|egrep|cmp|awk|sed|head|tail|wc|cut|sort|uniq|diff|md5sum|sha256sum|shasum|od|xxd|jq|dd|source|\.)'
OK_OPERAND = re.compile(r'^"?(\$ANT_HOME|\$\{ANT_HOME|\$HERE|/dev/null|-$|.*BASH_SOURCE)')
KEYWORDS = {'{', '}', 'nice', 'command', 'exec', 'timeout', 'env', 'if', 'elif', 'while', 'until', '!', 'then', 'do', 'else', 'local'}

def squash(s):
    """Quoted text: '...' becomes ''; "..." stays an operand when it is one
    expansion ("$f", "$ROOT/x"), is opened up when it holds a $(...), and is
    otherwise a message ("")."""
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == '\\':
            out.append(s[i:i + 2]); i += 2
        elif c == "'":
            j = s.find("'", i + 1)
            j = len(s) if j < 0 else j
            out.append("''"); i = j + 1
        elif c == '"':
            j, depth = i + 1, 0
            while j < len(s):
                if s[j] == '\\':
                    j += 2; continue
                if s.startswith('$(', j):
                    depth += 1; j += 2; continue
                if s[j] == ')' and depth:
                    depth -= 1
                elif s[j] == '"' and depth == 0:
                    break
                j += 1
            body = s[i + 1:j]
            if '$(' in body:
                out.append(' ' + squash(body) + ' ')
            elif body.startswith('$') and not re.search(r'\s', body):
                out.append('"' + body + '"')
            else:
                out.append('""')
            i = j + 1
        else:
            out.append(c); i += 1
    return ''.join(out)

def flagged(line):
    s = line.strip()
    if not s or s.startswith('#'):
        return []
    s = re.sub(r'\s#\s.*$', '', s)
    s = squash(s)
    s = re.sub(r'\[\[.*?\]\]', '[[ ]]', s)     # [[ a < b ]] compares strings
    s = s.replace('< <(', ' <(')
    hits = []
    for m in re.finditer(r'(?<![<0-9])<(?![<(&])\s*("[^"]*"|[^\s;|&)]+)', s):
        if not OK_OPERAND.match(m.group(1)):
            hits.append('< ' + m.group(1))
    s = re.sub(r"\$''", "''", s)               # $'...' (ANSI-C) text, emptied above
    for seg in re.split(r'\|\|?|&&|;|\$\(|<\(|`|\(|\)', s):
        w = seg.split()
        i = 0
        while i < len(w) and (re.match(r'^[A-Za-z_][A-Za-z0-9_]*=', w[i]) or w[i] in KEYWORDS):
            i += 1
        if i >= len(w) or not re.fullmatch(VERBS, w[i]):
            continue
        cmd, args = w[i], w[i + 1:]
        clean, skip = [], False
        for a in args:
            if skip:
                skip = False
                continue
            if a.startswith(('<', '>', '2>')):
                skip = a in ('<<<', '<', '>', '>>')
                continue
            clean.append(a)
        ops = [a for a in clean if re.match(r'^"?(\$|\.ant/|scripts/|\.claude/|docs/|specs/)', a) and not OK_OPERAND.match(a)]
        if cmd in ('grep', 'egrep', 'sed', 'awk') and ops and not any(x in clean for x in ('-e', '-f')):
            nonopt = [a for a in clean if not a.startswith('-')]
            if nonopt and nonopt[0] == ops[0]:
                ops = ops[1:]                  # the pattern or program, not a file
        hits += [cmd + ' ' + o for o in ops]
    return hits

def unfinished(s):
    """Whether s leaves a quote or a $( open: the logical line goes on."""
    st, i = [], 0
    while i < len(s):
        c, top = s[i], (st[-1] if st else 'top')
        if top == 'sq':
            if c == "'":
                st.pop()
        elif c == '\\':
            i += 1
        elif top == 'dq' and c == '"':
            st.pop()
        elif s.startswith('$(', i):
            st.append('cmd'); i += 1
        elif top == 'cmd' and c == ')':
            st.pop()
        elif top != 'dq' and c == "'":
            st.append('sq')
        elif c == '"':
            st.append('dq')
        elif top == 'top' and c == '#' and (i == 0 or s[i - 1] in ' \t;'):
            break
        i += 1
    return bool(st)

def scan(path):
    """(line number, first line trimmed) of each logical line with a raw read:
    lines joined while a quote or $( is open or a line ends in a backslash;
    here-document bodies skipped."""
    out, heredoc, buf, start = [], None, '', 0
    for n, raw in enumerate(open(path, encoding='utf-8', errors='replace'), 1):
        line = raw.rstrip('\n')
        if heredoc:
            if line.strip() == heredoc:
                heredoc = None
            continue
        if buf:
            buf += '\n' + line
        else:
            buf, start = line, n
        if (unfinished(buf) or buf.endswith('\\')) and n - start < 200:
            continue
        logical, buf = buf, ''
        first = logical.split('\n')[0].strip()
        if flagged(logical.replace('\\\n', ' ').replace('\n', ' ')):
            out.append((start, first))
        m = re.search(r"<<-?\s*['\"]?([A-Za-z_]+)['\"]?", logical.split('\n')[0])
        if m and '<<<' not in logical.split('\n')[0]:
            heredoc = m.group(1)
    return out

if __name__ == '__main__':
    if len(sys.argv) > 2 and sys.argv[2] == '--line':
        print('raw' if flagged(sys.argv[3]) else 'clean')
        sys.exit(0)
    root = sys.argv[1]
    files = sorted(os.path.join(d, f) for d in ('libexec', 'hooks') for f in os.listdir(os.path.join(root, d)) if f.endswith(('.sh', '.py')))
    allow, whole, used = {}, {}, set()
    for l in open(os.path.join(root, 'test/raw-read.allow'), encoding='utf-8'):
        if not l.strip() or l.startswith('#'):
            continue
        f, text, reason = (l.rstrip('\n').split('\t') + ['', ''])[:3]
        if not reason.strip():
            print(f'FAIL raw-read.allow: no reason for {f}: {text}'); sys.exit(1)
        (whole if text == '*' else allow)[(f, text) if text != '*' else f] = reason
    bad = 0
    for rel in files:
        if rel in whole:
            used.add(rel)
            continue
        if rel.endswith('.py'):
            print(f'raw  {rel}: a python file is listed whole in test/raw-read.allow with its reason'); bad += 1
            continue
        for n, text in scan(os.path.join(root, rel)):
            if 'repo_file' in text or 'hotfix_ledger' in text or 'logs_file' in text:
                continue
            if (rel, text) in allow:
                used.add((rel, text))
                continue
            print(f'raw  {rel}:{n}: {text[:160]}'); bad += 1
    for k in list(allow) + list(whole):
        if k not in used:
            print(f'stale raw-read.allow entry (no such read any more): {k if isinstance(k, str) else k[0] + ": " + k[1][:120]}'); bad += 1
    print(f'raw reads: {bad} unlisted or stale')
    sys.exit(1 if bad else 0)
