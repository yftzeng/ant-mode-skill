#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# Find, in shell test suites run under pipefail, a pipe into a reader that
# stops early: `head`, or grep with -q, -m, -l or -L (--quiet, --silent,
# --max-count, --files-with(out)-match).
#
#   scripts/sigpipe-scan.sh [--allow <file>] <file>...
#
# Why. The reader exits at its first match; a writer with output left gets
# SIGPIPE and ends 141, and pipefail makes the whole pipeline 141: a passing
# check reads red, and under `!` a failing one reads green. It shows only under
# load, as a flake. The fix reads the whole output:
#   grep -q PAT <<<"$(cmd)"     cmd > "$T/out"; grep -q PAT "$T/out"
#   cmd | sed -n 1p             (not cmd | head -1)
#
# Not named: a writer of one line (`last f |`, `tail -n 1 f |`, `tail -1 f |`),
# which has written everything before the reader starts; `||`; a file that
# never sets pipefail; comment lines and here-document bodies; a line marked
# "sigpipe-ok: <why>".
#
# --allow <file>: "<path> <count>" lines (# comments), the pipes a file already
# has. A file passes with exactly its count; more fails, fewer fails until the
# count is lowered (it only goes down), and a path not scanned is stale.
#
# Exit 0 = nothing over the allowance, 1 = a pipe to fix or an allowance to
# change, 2 = it could not scan (no file, a file it cannot read, a bad line).
set -uo pipefail

err() { echo "sigpipe-scan: ERROR ($*)"; exit 2; }
allow=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --allow) [ "$#" -ge 2 ] || err "--allow needs a file"; allow="$2"; shift 2 ;;
    --) shift; break ;;
    -*) err "usage: scripts/sigpipe-scan.sh [--allow <file>] <file>..." ;;
    *) break ;;
  esac
done
[ "$#" -gt 0 ] || err "no file to scan"
for f in "$@"; do [ -f "$f" ] && [ -r "$f" ] || err "cannot read $f"; done
if [ -n "$allow" ]; then
  [ -f "$allow" ] && [ -r "$allow" ] || err "cannot read the allowance $allow"
  n=0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "$line" in ""|\#*) continue ;; esac
    [[ "$line" =~ ^[^[:space:]]+\ [0-9]+$ ]] || err "$allow:$n: expected '<path> <count>'"
  done < "$allow"
fi

# A relative name goes to awk as ./name: awk reads "x=y" as an assignment.
ops=()
for f in "$@"; do case "$f" in /*) ops+=("$f") ;; *) ops+=("./$f") ;; esac; done
# One awk over every file (bash 3.2 has no associative arrays): the pipes,
# the counts against the allowance, the verdict and its exit status.
ALLOW="$allow" LC_ALL=C awk '
  FNR == 1 { nf++; file[nf] = FILENAME }
  { lines[FILENAME, FNR] = $0; last[FILENAME] = FNR }
  # pipefail is a file-wide property here: a suite sets it once, at the top.
  /^[^#]*set [^#]*-[A-Za-z]*o[ \t]+pipefail/ { pf_of[FILENAME] = 1 }
  function norm(p) { while (substr(p, 1, 2) == "./") p = substr(p, 3); return p }
  # (( ... )) with its nested parentheses taken out: << there is a shift.
  function noarith(s,   i, d, j, c) {
    while ((i = index(s, "((")) > 0) {
      d = 0
      for (j = i; j <= length(s); j++) {
        c = substr(s, j, 1)
        if (c == "(") d++
        else if (c == ")" && --d == 0) break
      }
      s = substr(s, 1, i - 1) substr(s, j + 1)
    }
    return s
  }
  function heredoc(l,   s, m) {
    # Not inside arithmetic or a quoted string, nor in a trailing comment
    # (review rounds 1 and 2).
    s = l; gsub(/<<</, "", s); s = noarith(s); gsub(/\$\[[^]]*\]/, "", s)
    # <<'EOF' and <<"EOF" lose their quotes first, then quoted text goes.
    while (match(s, /<<-?[ \t]*["\047][A-Za-z_][A-Za-z0-9_]*["\047]/)) {
      m = substr(s, RSTART, RLENGTH); gsub(/["\047]/, "", m); s = substr(s, 1, RSTART - 1) m substr(s, RSTART + RLENGTH)
    }
    gsub(/"[^"]*"/, "", s); gsub(/\047[^\047]*\047/, "", s); sub(/(^|[ \t;])#.*/, "", s)
    if (match(s, /<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*["\047]?/)) {
      m = substr(s, RSTART, RLENGTH); sub(/^<<-?[ \t]*/, "", m); gsub(/["\047]/, "", m); term = m
    }
  }
  function scan(f, n, l, nx,   i, c, rest, prod, j, reader, args, k, tok, ntok, toks, hit, t) {
    for (i = 1; i <= length(l); i++) {
      c = substr(l, i, 1)
      if (c != "|") continue
      if (substr(l, i + 1, 1) == "|") { i++; continue }
      rest = substr(l, i + 1); sub(/^&?[ \t]*/, "", rest)
      # A reader on a later line, after a trailing | (or "| \\").
      if (rest == "" || rest ~ /^\\[ \t]*$/) { rest = nx; sub(/^[ \t]+/, "", rest) }
      # A group or a path in front of the reader.
      sub(/^[({][ \t]*/, "", rest); sub(/^[^ \t;|&]*\//, "", rest)
      reader = ""
      if (rest ~ /^head([ \t;)\047"]|$)/) reader = "head"
      else if (rest ~ /^[ef]?grep([ \t]|$)/) {
        args = rest; sub(/^[ef]?grep/, "", args); gsub(/"[^"]*"/, "\"\"", args); gsub(/\047[^\047]*\047/, "\"\"", args)
        # The arguments up to the next separator; options come first.
        if (match(args, /(\||&&|;|\)|\047)/)) args = substr(args, 1, RSTART - 1)
        ntok = split(args, toks, /[ \t]+/); hit = 0
        for (k = 1; k <= ntok; k++) {
          tok = toks[k]
          if (tok ~ /^-[A-Za-z0-9]*[qlLm]/ || tok ~ /^--(quiet|silent|max-count|files-with)/) hit = 1
        }
        if (hit) reader = "grep"
      }
      if (reader == "") continue
      # The writer: back to the previous separator.
      prod = substr(l, 1, i - 1)
      for (j = length(prod); j >= 1; j--) {
        c = substr(prod, j, 1)
        if (c == "|" || c == ";" || c == "(" || c == "{" || c == "\047" || c == "`" || c == "!" || (c == "&" && substr(prod, j - 1, 1) == "&")) break
      }
      prod = substr(prod, j + 1); sub(/^[ \t]+/, "", prod)
      if (prod ~ /^last[ \t]/ || prod ~ /^tail[ \t]+(-n[ \t]*1|-1)([ \t]|$)/) continue
      t = l; sub(/^[ \t]+/, "", t); if (length(t) > 100) t = substr(t, 1, 100) "..."
      cnt[f]++
      out[f] = out[f] norm(f) ":" n ": " t "\n    a pipe into " reader " under pipefail: SIGPIPE (141) can turn it red, or green under ! -- read it whole: " \
        (reader == "head" ? "cmd | sed -n 1p" : "grep -q PAT <<<\"$(cmd)\", or cmd > file; grep -q PAT file") "\n"
    }
  }
  END {
    allow = ENVIRON["ALLOW"]
    if (allow != "") while ((getline a < allow) > 0) {
      if (a == "" || a ~ /^#/) continue
      k = a; sub(/ [0-9]+$/, "", k); al[k] = substr(a, length(k) + 2) + 0; inal[k] = 1
    }
    for (fi = 1; fi <= nf; fi++) {
      f = file[fi]; seen[norm(f)] = 1
      if (!(f in pf_of)) continue
      term = ""
      for (n = 1; n <= last[f]; n++) {
        l = lines[f, n]
        if (term != "") { t = l; sub(/^[ \t]+/, "", t); if (t == term) term = ""; continue }
        if (l ~ /^[ \t]*#/) continue
        if (l ~ /sigpipe-ok:/) { heredoc(l); continue }
        # The next line that is not blank or a comment: a reader after a trailing |.
        for (j = n + 1; j <= last[f] && lines[f, j] ~ /^[ \t]*(#.*)?$/; j++) ;
        scan(f, n, l, lines[f, j])
        heredoc(l)
      }
      if (term != "") { printf "sigpipe-scan: ERROR (%s: a here-document (<<%s) that never ends -- the rest of the file was not scanned)\n", norm(f), term; exit 3 }
    }
    for (fi = 1; fi <= nf; fi++) {
      f = file[fi]; k = norm(f); h = cnt[f] + 0; a = al[k] + 0; total += h
      if (h > a) { if (a > 0) print k ": " h " pipes, " a " allowed"; printf "%s", out[f]; over += h - a; bad = 1 }
      else if (h < a) { print k ": " h " pipes, " a " allowed -- lower the allowance to " h; bad = 1 }
      else ok_total += h
    }
    for (k in inal) if (!(k in seen)) { print k ": in the allowance but not scanned -- stale, remove it"; bad = 1 }
    if (bad) { printf "sigpipe-scan: FAILED (%d pipes into a reader that stops early, over the allowance; %d in all)\n", over, total; exit 1 }
    if (total == 0) printf "sigpipe-scan: OK (%d files, 0 pipes)\n", nf
    else printf "sigpipe-scan: OK (%d files, %d pipes allowed)\n", nf, ok_total
  }
' "${ops[@]}"
rc=$?
case "$rc" in 0|1) exit "$rc" ;; 3) exit 2 ;; *) echo "sigpipe-scan: ERROR (awk ended rc $rc)"; exit 2 ;; esac
