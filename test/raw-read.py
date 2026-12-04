"""S-antchup-012: every read of a repository path in libexec/ and hooks/ goes
through lib.sh repo_file, or is listed in test/raw-read.allow with its reason.

A tripwire for the plausible forms, not a proof: it errs towards flagging, and
the allow list says why each flagged line is fine. A shell can name a file in
ways no pattern sees (eval, a function whose name is a variable, a path built
in a loop), so a clean run says no plausible raw read was added, not that none
exists. What counts as a raw read:
- a read command (cat, tac, nl, head, tail, grep, sed, awk, cmp, diff, cut,
  sort, wc, cp's sources, git hash-object, dd if=, source, ., ...) with a file
  operand: any word that is not an option, an option's value, a number, quoted
  text, grep's/sed's/awk's/jq's pattern or program, an absolute or ~/ path, or
  the ant install's own files ($ANT_HOME, $HERE, BASH_SOURCE);
  wrappers (timeout, nice, env, command, exec, stdbuf, ionice, nohup, time)
  are skipped with their options and numbers, and a "$(...)" or `...` operand
  is an operand -- the command inside is checked on its own;
- a "<" redirection from such a path, fd numbers included (exec 3< f), and
  $(< f).
A line that also calls repo_file is not exempt: only a read whose operand is
the reader's output is (none is -- repo_file prints the text).
Usage: raw-read.py <root> [--line <text>]  (--line: classify one line, for the test's own check)."""
import os, re, sys

VERBS = {'cat', 'tac', 'nl', 'head', 'tail', 'grep', 'egrep', 'fgrep', 'zgrep', 'rg', 'sed', 'awk', 'gawk', 'cmp',
         'diff', 'cut', 'sort', 'uniq', 'wc', 'md5sum', 'sha1sum', 'sha256sum', 'shasum', 'cksum', 'od', 'xxd',
         'hexdump', 'strings', 'base64', 'iconv', 'jq', 'dd', 'cp', 'source', '.', 'git'}
PATTERN_FIRST = {'grep', 'egrep', 'fgrep', 'zgrep', 'rg', 'sed', 'awk', 'gawk', 'jq'}
# options that take a value; the ones whose value is a file to read are in FILE_OPTS
VALUE_OPTS = {
    'head': {'-n', '-c'}, 'tail': {'-n', '-c'}, 'cut': {'-d', '-f', '-c', '-b'}, 'sort': {'-t', '-k', '-o', '-S', '-T'},
    'uniq': {'-f', '-s', '-w'}, 'od': {'-A', '-t', '-N', '-j', '-w'}, 'xxd': {'-l', '-s', '-c', '-g'},
    'grep': {'-m', '-A', '-B', '-C', '-e', '-f'}, 'egrep': {'-m', '-A', '-B', '-C', '-e', '-f'},
    'fgrep': {'-m', '-A', '-B', '-C', '-e', '-f'}, 'rg': {'-m', '-A', '-B', '-C', '-e', '-f', '-g', '-t'},
    'awk': {'-F', '-v', '-f'}, 'gawk': {'-F', '-v', '-f'}, 'sed': {'-e', '-f'}, 'diff': {'-U', '-C'},
    'cmp': {'-n', '-i'}, 'tac': {'-s'}, 'nl': {'-s', '-w', '-b', '-v', '-i'}, 'base64': {'-w'},
    'iconv': {'-f', '-t'}, 'cp': {'-t'}, 'jq': {'--arg', '--argjson', '--slurpfile', '--rawfile', '--indent', '-f',
                                              '--from-file'},
}
TWO_VALUES = {'--arg', '--argjson', '--slurpfile', '--rawfile'}
FILE_OPTS = {('grep', '-f'), ('egrep', '-f'), ('fgrep', '-f'), ('rg', '-f'), ('awk', '-f'), ('gawk', '-f'),
             ('sed', '-f'), ('jq', '-f'), ('jq', '--from-file'), ('jq', '--slurpfile'), ('jq', '--rawfile')}
KEYWORDS = {'{', '}', 'if', 'elif', 'while', 'until', '!', 'then', 'do', 'else', 'local', 'builtin', 'command',
            'exec', 'nohup', 'time', 'env', 'nice', 'timeout', 'stdbuf', 'ionice'}
NOT_REPO = re.compile(r'^"?(\$ANT_HOME|\$\{ANT_HOME|\$HERE\b|\$\{HERE\}|/|~/|-$|\$_A\b|\$\{BASH_SOURCE)')
OPT_ARG = re.compile(r'^([0-9][0-9.]*[smhd]?|[+-][0-9]+|-[A-Za-z0-9-].*|\+[A-Za-z]\S*)$')
INSTALL = re.compile(r'BASH_SOURCE|\$ANT_HOME|\$\{ANT_HOME|\$HERE\b|\$\{HERE\}')


def close_of(s, i, open_tok, close_tok):
    """Index just past the close_tok that matches the open at i (quotes and
    nesting aware); len(s) when it does not close on this line."""
    j, depth, q = i + len(open_tok), 1, None
    while j < len(s):
        c = s[j]
        if q == "'":
            if c == "'":
                q = None
        elif c == '\\':
            j += 1
        elif q == '"' and c == '"':
            q = None
        elif q is None and c == "'":
            q = "'"
        elif c == '"' and q is None:
            q = '"'
        elif s.startswith('$(', j) or (q is None and c == '(' and close_tok == ')'):
            depth += 1
            j += 1 if s.startswith('$(', j) else 0
        elif c == close_tok and (q is None or close_tok == ')'):
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return len(s)


def flatten(s, inner):
    """The line at this level: '...' -> '', a "..." that is one word stays a
    word (its quotes dropped), "..." with blanks -> '' (a message); $(...),
    `...` -> $_C (or $_A when it names the ant install), each body appended
    to inner to be checked as a line of its own; <(...) -> ''; $((...)) -> 0."""
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == '\\':
            out.append(s[i:i + 2]); i += 2
        elif c == "'":
            j = s.find("'", i + 1)
            j = len(s) if j < 0 else j
            out.append("''"); i = j + 1
        elif s.startswith('$((', i):
            j = close_of(s, i + 1, '(', ')')
            out.append('0'); i = j
        elif s.startswith('((', i) and (i == 0 or s[i - 1] in ' \t;&|'):
            j = close_of(s, i, '(', ')')
            out.append(':'); i = j
        elif s.startswith('$(', i) or c == '`' or (s.startswith(('<(', '>('), i) and (i == 0 or s[i - 1] != '$')):
            if c == '`':
                j = s.find('`', i + 1)
                j = len(s) if j < 0 else j + 1
                body = s[i + 1:j - 1]
            else:
                j = close_of(s, i + 1, '(', ')')
                body = s[i + 2:j - 1]
            inner.append(body)
            out.append("''" if c in '<>' else ('$_A' if INSTALL.search(body) else '$_C')); i = j
        elif c == '"':
            j, buf = i + 1, []
            while j < len(s) and s[j] != '"':
                if s[j] == '\\':
                    buf.append(s[j:j + 2]); j += 2; continue
                if s.startswith('$((', j):
                    k = close_of(s, j + 1, '(', ')'); buf.append('0'); j = k; continue
                if s.startswith('$(', j) or s[j] == '`':
                    if s[j] == '`':
                        k = s.find('`', j + 1); k = len(s) if k < 0 else k + 1; body = s[j + 1:k - 1]
                    else:
                        k = close_of(s, j + 1, '(', ')'); body = s[j + 2:k - 1]
                    inner.append(body); buf.append('$_A' if INSTALL.search(body) else '$_C'); j = k; continue
                buf.append(s[j]); j += 1
            body = ''.join(buf)
            out.append("''" if (not body or re.search(r'\s', body)) else re.sub(r'[<>|;&()]', '_', body))
            i = j + 1
        else:
            out.append(c); i += 1
    return ''.join(out)


def operands(cmd, args):
    """The file operands of one read command."""
    if cmd == 'dd':
        return [a[3:] for a in args if a.startswith('if=')]
    if cmd == 'git':
        if not args or args[0] != 'hash-object' or '--stdin' in args:
            return []
        args = args[1:]
    vals, files, rest, i, pat_given = VALUE_OPTS.get(cmd, set()), [], [], 0, False
    while i < len(args):
        a = args[i]
        if a == '--':
            rest += args[i + 1:]; break
        if re.fullmatch(r'-[A-Za-z]{2,}', a) and '-' + a[-1] in vals:
            a = '-' + a[-1]                     # -qf <file>: the last letter takes the value
        if a in vals:
            pat_given = pat_given or a in ('-e', '-f', '--from-file')
            n = 2 if a in TWO_VALUES else 1
            if (cmd, a) in FILE_OPTS:
                files += args[i + n:i + n + 1]
            i += n + 1
            continue
        if a.startswith('-') and a != '-':
            i += 1
            continue
        rest.append(a); i += 1
    if cmd in PATTERN_FIRST and rest and not pat_given:
        rest = rest[1:]                         # the pattern or program, not a file
    if cmd == 'cp':
        rest = rest[:-1]                        # the destination
    return [a for a in files + rest if a not in ("''", '""', '0', ':') and not re.fullmatch(r'[0-9]+', a)]


def check(line):
    """The raw reads on one line, at this level and inside each $(...)."""
    inner = []
    s = flatten(line.replace('< <(', ' <('), inner)
    s = re.sub(r"\$''", "''", s)               # $'...' (ANSI-C) text
    s = re.sub(r'\[\[.*?\]\]', '[[ ]]', s)     # [[ a < b ]] compares strings
    s = re.sub(r'<<<?-?\s*[^\s;|&()<>]+', ' ', s)          # here-strings and here-documents: text, not a file
    hits = []
    for m in re.finditer(r'(?<![<\\])(?:\b[0-9]+|\{[A-Za-z_]+\})?<>?(?![<(&])\s*([^\s;|&()<>]+)', s):
        op = m.group(1)
        if op and op not in ("''", '0') and not NOT_REPO.match(op):
            hits.append('< ' + op)
    s = re.sub(r'(?<![<\\])(?:\b[0-9]+|\{[A-Za-z_]+\})?(<>?|>>?|&>>?)(?![<(&])\s*[^\s;|&()<>]+', ' ', s)
    s = re.sub(r'[0-9]*>&[0-9-]+|<&[0-9-]+', ' ', s)
    for seg in re.split(r'\|\|?|&&|;|&|\(|\)|\n', s):
        w = seg.split()
        i = 0
        while i < len(w):
            if re.match(r'^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=', w[i]) or w[i] in KEYWORDS:
                wrap = w[i] in ('env', 'nice', 'timeout', 'stdbuf', 'ionice', 'exec', 'command')
                i += 1
                while wrap and i < len(w) and (OPT_ARG.match(w[i]) or re.match(r'^[A-Za-z_]\w*=', w[i])):
                    i += 1
                continue
            break
        if i >= len(w) or w[i] not in VERBS:
            continue
        cmd = w[i]
        hits += [cmd + ' ' + o for o in operands(cmd, w[i + 1:]) if not NOT_REPO.match(o)]
    for b in inner:
        hits += check(b)
    return hits


def flagged(line):
    s = line.strip()
    if not s or s.startswith('#'):
        return []
    s = re.sub(r'(^|\s)#\s.*$', '', s)
    return check(s)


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
    files = sorted(os.path.join(d, f) for d in ('libexec', 'hooks', 'plugins/ant-usage/libexec') for f in os.listdir(os.path.join(root, d)) if f.endswith(('.sh', '.py')))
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
            if (rel, text) in allow:
                used.add((rel, text))
                continue
            print(f'raw  {rel}:{n}: {text[:160]}'); bad += 1
    for k in list(allow) + list(whole):
        if k not in used:
            print(f'stale raw-read.allow entry (no such read any more): {k if isinstance(k, str) else k[0] + ": " + k[1][:120]}'); bad += 1
    print(f'raw reads: {bad} unlisted or stale')
    sys.exit(1 if bad else 0)
