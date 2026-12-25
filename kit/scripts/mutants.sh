#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# Manual mutation testing for code no mutation tool covers: apply each mutant
# from a list kept in the repo, run the tests, undo it, and count a kill only
# for a mutant it can prove it ran.
#
#   scripts/mutants.sh [-f <list>] [--kill-rc <codes>] [--kill-match <ERE>] [--copy]
#                      { -- <test command ...> | --case '<command>' ... }
#                                                            default list: .ant/mutants
#
# --case '<command>', repeated: the suite as cases that run alone (each by
# `bash -c`, one test file each, say). A mutant runs the cases nearest the
# line it changes first -- nearest by a bash trace (BASH_ENV, set -x) of
# each case taken during the baseline -- and stops at the first case that
# kills it. A mutant no case kills has run every case, so the score is the
# one the whole suite would give: the trace orders the cases, it never
# leaves one out. A case red under the trace is run again without it, and
# its order is then unknown (after the cases that reach the line).
#
# Under a mutant, and only then, the test command sees MUTANTS_FAIL_FAST=1:
# a suite may stop at its first failing test (pytest -x; this kit's bash
# suites exit 1 from bad()). The kill is still the runner's own exit status.
#
# --copy: run in a copy of the checkout (HEAD plus every tracked and
# untracked, not ignored file) made when the run starts, so review fixes can
# land in the checkout meanwhile: no file of the checkout is written, and
# none is read mid-run. The last line names that source state ("on tree
# <id>"), and says when the checkout has moved since: that run's score is
# for the copy, and the final check is a run on the final state.
# Before any mutant a canary proves the test command reads the copy: the
# first listed file is replaced there by a line no source parses, the suite
# runs once, and the original is put back from its backup (proven by cmp).
# A status 1-125 counts as seen -- a setup error too (pytest's collection
# error, rc 2): the baseline was green and the canary is the only change;
# 126/127 (could not run) and 128+ (a signal) prove nothing: exit 2. A
# green canary is a test command that runs against the checkout (a
# container mounting it, an absolute path): the run stops, exit 3.
#
# A kill is the test runner saying "tests failed": an exit status in
# --kill-rc (comma-separated, default 1 -- pytest, jest, go test, a bash
# suite; cargo test is 101) and, with --kill-match, a log that matches the
# ERE (pytest: 'FAILED' to tell a failed test from rc 1 of a setup error).
# Any other status -- pytest's 2-5 (interrupted, internal error, usage, no
# tests), a crash, a signal -- under a mutant is an ERROR, never a kill.
#
# The list, one mutant per -/+ pair, under the file it changes:
#
#   # comment
#   @@ src/clamp.py
#   - if x < 0:
#   + if x <= 0:
#
# The text after "- " must occur exactly once in the file; it is replaced
# literally (no regex) by the text after "+ ". Paths are relative to the
# directory this runs in.
#
# Exit 0 = every mutant killed ("mutants: N/N killed"), 1 = a mutant survived,
# 2 = it could not prove the run: a bad list, an anchor that is absent or not
# unique, a mutant that changes nothing, a suite red before mutating or after
# restoring, a test command that could not run (rc 126/127), a status under a
# mutant that is not a test failure (see --kill-rc); 3 = under --copy the
# canary survived: the test command did not read the copy.
#
# Reach for the language's mutation tool first (mutmut, Stryker, PIT,
# cargo-mutants): it mutates the syntax tree, so it cannot apply a mutant to
# code that moved. This list is a second copy of the code and goes stale on a
# refactor -- which is why a missing anchor is an error, never a skip.
#
# Why it proves execution. A hand-rolled runner fails in the one direction no
# gauntlet sees: old-coder's demo counted kills for mutants it never ran (two
# same-size mutants written in the same second shared a bytecode cache). So:
#   - each mutant's content hash must differ from the original before the run;
#   - every write is a second after the last, so no two versions of a file
#     share an mtime (the cache key of Python's .pyc and most build tools),
#     and PYTHONDONTWRITEBYTECODE=1 is set;
#   - a test command that could not run (126/127) aborts the run instead of
#     scoring a kill.
# It cannot prove the tests import the file; a survivor is how that shows.
#
# The original is restored by a trap on exit, INT and TERM, and the restore
# is proven with cmp. Tests run in the background so an interrupt is handled
# at once rather than after the test finishes.
#
# The body is one brace group ending in exit, so bash reads it whole before it
# runs: an edit made meanwhile must not be read at the old byte offset.
{
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1

say_error() { echo "mutants: ERROR ($*)"; }
list=.ant/mutants kill_rc=1 kill_match="" copy=0 cases=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    -f) list="${2:-}"; shift 2 || { say_error "-f needs a file"; exit 2; } ;;
    --kill-rc) kill_rc="${2:-}"; shift 2 || { say_error "--kill-rc needs codes"; exit 2; }
      [[ "$kill_rc" =~ ^[0-9]{1,3}(,[0-9]{1,3})*$ ]] || { say_error "--kill-rc takes exit codes, comma-separated"; exit 2; }
      k=""
      for c in ${kill_rc//,/ }; do c=$((10#$c)); [ "$c" -ge 1 ] && [ "$c" -le 125 ] || { say_error "--kill-rc $c: a test failure is 1-125 (0 passes, 126/127 could not run, 128+ is a signal)"; exit 2; }; k="${k:+$k,}$c"; done
      kill_rc="$k" ;;
    --kill-match) kill_match="${2:-}"; shift 2 || { say_error "--kill-match needs an ERE"; exit 2; }
      [ -n "$kill_match" ] || { say_error "--kill-match needs an ERE"; exit 2; }
      c=0; grep -qE -- "$kill_match" </dev/null 2>/dev/null || c=$?
      [ "$c" -lt 2 ] || { say_error "--kill-match '$kill_match' does not compile"; exit 2; } ;;
    --case) [ "$#" -ge 2 ] && [ -n "$2" ] || { say_error "--case needs a command"; exit 2; }
      cases+=("$2"); shift 2 ;;
    --copy) copy=1; shift ;;
    --) shift; break ;;
    *) say_error "usage: scripts/mutants.sh [-f <list>] [--kill-rc <codes>] [--kill-match <ERE>] [--copy] { -- <test command ...> | --case '<command>' ... }"; exit 2 ;;
  esac
done
if [ "${#cases[@]}" -gt 0 ]; then
  [ "$#" -eq 0 ] || { say_error "--case and a test command after -- are two suites: give one"; exit 2; }
else
  [ "$#" -gt 0 ] || { say_error "no test command after -- (or --case)"; exit 2; }
fi
[ -f "$list" ] || { say_error "no mutant list at $list"; exit 2; }

T="$(mktemp -d)" || { say_error "cannot create a temp directory"; exit 2; }
files=() olds=() news=() originals=()
child=""

# Occurrences of $2 in file $1, literal. ENVIRON, not -v: -v interprets
# backslash escapes and would count a different string.
count() { PAT="$2" awk 'BEGIN { p = ENVIRON["PAT"]; n = 0 }
  { s = $0; while ((i = index(s, p)) > 0) { n++; s = substr(s, i + length(p)) } }
  END { print n }' "$1"; }

# Replace the one occurrence of $2 in file $1 with $3, literally.
apply() { OLD="$2" NEW="$3" awk 'BEGIN { o = ENVIRON["OLD"]; r = ENVIRON["NEW"]; done = 0 }
  { if (!done && (i = index($0, o)) > 0) { $0 = substr($0, 1, i - 1) r substr($0, i + length(o)); done = 1 } print }' \
  "$1" > "$T/apply" && cat "$T/apply" > "$1"; }

backup_of() {  # <file> -> the path of its backup
  local i
  # bash 3.2 under set -u calls an empty array unbound.
  [ "${#originals[@]}" -gt 0 ] || return 1
  for i in "${!originals[@]}"; do [ "${originals[$i]}" = "$1" ] && { echo "$T/orig.$i"; return 0; }; done
  return 1
}

restore_all() {  # every file back to its backup; 1 when one could not be proven restored
  local i rc=0
  [ "${#originals[@]}" -gt 0 ] || return 0
  for i in "${!originals[@]}"; do
    # Never write without the backup in hand: `cat <missing> > file` would
    # truncate the original to nothing.
    [ -f "$T/orig.$i" ] || { echo "  ✗ no backup of ${originals[$i]} -- left as it is"; rc=1; continue; }
    cmp -s "$T/orig.$i" "${originals[$i]}" || cat "$T/orig.$i" > "${originals[$i]}"
    cmp -s "$T/orig.$i" "${originals[$i]}" || { echo "  ✗ ${originals[$i]} could not be restored -- the original is in $T/orig.$i"; rc=1; }
  done
  return "$rc"
}

on_signal() {
  [ -n "$child" ] && kill "$child" 2>/dev/null
  restore_all || { echo "mutants: ERROR (interrupted, and a file was not restored)"; exit 2; }
  echo "mutants: ERROR (interrupted; every file restored)"
  exit 2
}
trap on_signal INT TERM
# The temp directory holds the backups, so only this last trap removes it, and
# only once every file is proven restored.
trap 'restore_all >/dev/null && rm -rf "$T"' EXIT

run_tests() {  # <log> <command ...> -> the command's exit status
  local log="$1"; shift
  "$@" < /dev/null > "$log" 2>&1 &
  child=$!
  wait "$child"
  local rc=$?
  child=""
  return "$rc"
}

# The suite: the cases given with --case, or the one command after --.
ncase="${#cases[@]}"
argv=("$@")
# <i> <log> plain|trace|mutant -> the case's exit status. Only a mutant's run
# sees MUTANTS_FAIL_FAST=1; only a traced run gets the tracer as BASH_ENV
# (which sources the caller's own BASH_ENV first).
run_case() {
  local ff="" be="${BASH_ENV:-}"
  [ "$3" = mutant ] && ff=1
  [ "$3" = trace ] && { : > "$T/trace.$1"; be="$T/trace.env"; }
  if [ "$ncase" -eq 0 ]; then
    run_tests "$2" env MUTANTS_FAIL_FAST="$ff" MUTANTS_TRACE="$T/trace.$1" MUTANTS_BASH_ENV="${BASH_ENV:-}" BASH_ENV="$be" "${argv[@]}"
  else
    run_tests "$2" env MUTANTS_FAIL_FAST="$ff" MUTANTS_TRACE="$T/trace.$1" MUTANTS_BASH_ENV="${BASH_ENV:-}" BASH_ENV="$be" bash -c "${cases[$1]}"
  fi
}
# xtrace needs BASH_XTRACEFD (bash 4.1+); an older bash traces nothing, and
# a case with no marker line has no known order.
cat > "$T/trace.env" <<'E'
[ -z "${MUTANTS_BASH_ENV:-}" ] || . "$MUTANTS_BASH_ENV"
if [ -n "${MUTANTS_TRACE:-}" ] && { [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 1 ]; }; } \
   && eval 'exec {__mutants_fd}>>"$MUTANTS_TRACE"' 2>/dev/null; then
  printf '+\001MUTANTS-TRACE\001on\001\n' >&"$__mutants_fd"
  BASH_XTRACEFD=$__mutants_fd
  PS4=$'+\001${BASH_SOURCE}\001${LINENO}\001 '
  set -x
fi
E
# <file> <line> -> the case indices, the case whose trace reached the
# nearest line of that file first; then cases with no trace; then the cases
# that never reached the file. Ties keep the order given.
order_cases() {
  local c d
  for c in $(seq 0 $((ncase - 1))); do
    if [ -s "$T/cov.$c" ]; then
      d="$(F="$1" L="$2" LC_ALL=C awk -F'\t' 'BEGIN { f = ENVIRON["F"]; l = ENVIRON["L"] + 0 }
        $1 == f { x = $2 - l; if (x < 0) x = -x; if (best == "" || x < best) best = x }
        END { print (best == "" ? 2000000000 : best) }' "$T/cov.$c")"
    else d=1000000000; fi
    printf '%s\t%s\n' "$d" "$c"
  done | sort -n -k1,1 -k2,2 | cut -f2
}
# Did a run end as "tests failed"? 0 = a kill, 1 = it passed; anything else
# is no kill and ends the run (exit 2). <rc> <log> <label>
classify() {
  case "$1" in
    0) return 1 ;;
    126|127) say_error "the test command could not run (rc $1) under $3"; exit 2 ;;
  esac
  case ",$kill_rc," in *",$1,"*) ;; *)
    say_error "the test command ended rc $1 under $3, which --kill-rc ($kill_rc) does not count as tests failing -- a setup error, a crash or an interrupted run is no kill"
    tail -5 "$2" | sed 's/^/    /'; exit 2 ;; esac
  if [ -n "$kill_match" ] && ! grep -qE -- "$kill_match" "$2"; then
    say_error "the test command ended rc $1 under $3, but its output does not match --kill-match '$kill_match' -- no kill"
    tail -5 "$2" | sed 's/^/    /'; exit 2
  fi
  return 0
}

# ---------------------------------------------------------------- the copy
# <dir> -> the tree of HEAD plus every tracked and untracked, not ignored file
# there, through an index of this run's own (the checkout's is not touched).
tree_of() {
  local idx="$T/index" t rc
  rm -f "$idx"; mkdir -p "$T/objects"
  # Objects go to this run's own store, the checkout's read as an alternate:
  # nothing of the checkout is written, its object store included. The
  # alternate goes in a file: the variable is a ':' list (review round 2).
  t="$(cd "$1" && alt="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)/objects" \
       && mkdir -p "$T/objects/info" && printf '%s\n' "$alt" > "$T/objects/info/alternates" \
       && export GIT_INDEX_FILE="$idx" GIT_OBJECT_DIRECTORY="$T/objects" \
       && git read-tree HEAD 2>/dev/null && git add -A . 2>/dev/null && git write-tree 2>/dev/null)"
  rc=$?; rm -f "$idx"
  [ "$rc" -eq 0 ] && [ -n "$t" ] && printf '%s\n' "$t"
}
src_root="" src_tree=""
if [ "$copy" = 1 ]; then
  # An exported GIT_DIR (a hook, a wrapper) would point every git call below,
  # and the cases, at the checkout's repository (review round 1).
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR
  src_root="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$src_root" ] || { say_error "--copy needs a git checkout with a commit"; exit 2; }
  rel="$(git rev-parse --show-prefix 2>/dev/null)"
  # Physical, as git's top level is, so a checkout reached through a link
  # still finds its list in the copy (review round 2).
  case "$list" in /*) ;; *) list="$PWD/$list" ;; esac
  d="$(cd "$(dirname "$list")" 2>/dev/null && pwd -P)" && list="$d/$(basename "$list")"
  src_tree="$(tree_of "$src_root")" || { say_error "--copy could not read the checkout's source state"; exit 2; }
  # No checkout of HEAD: its files (a directory link the index dropped, say)
  # would be written through. The work tree is built from the listing alone.
  git clone -q --shared --no-checkout "$src_root" "$T/copy" >/dev/null 2>&1 \
    && git -C "$T/copy" update-ref --no-deref HEAD "$(git -C "$src_root" rev-parse HEAD)" >/dev/null 2>&1 \
    && git -C "$T/copy" read-tree HEAD >/dev/null 2>&1 \
    || { say_error "--copy could not set up a copy at HEAD"; exit 2; }
  copy_real="$(cd "$T/copy" && pwd -P)"
  ( cd "$src_root" && git ls-files -z -c -o --exclude-standard ) > "$T/files" || { say_error "--copy could not list the checkout"; exit 2; }
  while IFS= read -r -d '' p; do
    [ -e "$src_root/$p" ] || [ -L "$src_root/$p" ] || continue
    # No directory is made through a link an earlier entry put in the copy
    # (mkdir -p follows it, before the check below can stop it). Expansion,
    # not $(dirname) or read: a name may end in or hold a newline (round 3).
    case "$p" in */*) d="${p%/*}" ;; *) d=. ;; esac
    if [ "$d" != . ]; then
      rest="$d" pre=""
      while :; do
        part="${rest%%/*}"; pre="$pre/$part"
        [ ! -L "$T/copy$pre" ] || { say_error "--copy: $p would be written outside the copy"; exit 2; }
        [ "$rest" = "$part" ] && break
        rest="${rest#*/}"
      done
    fi
    mkdir -p "$T/copy/$d" || { say_error "--copy could not copy $p"; exit 2; }
    case "$(cd "$T/copy/$d" && pwd -P)/" in "$copy_real"/*) ;; *) say_error "--copy: $p would be written outside the copy"; exit 2 ;; esac
    rm -rf "$T/copy/$p" && cp -P -p "$src_root/$p" "$T/copy/$p" || { say_error "--copy could not copy $p"; exit 2; }
  done < "$T/files"
  # The copy is the source state it was taken from, or there is no run: a
  # file the checkout changed while it was copied would mix two states.
  [ "$(tree_of "$T/copy")" = "$src_tree" ] || { say_error "the checkout changed while it was copied -- run again"; exit 2; }
  # A list inside the checkout is read from the copy: one source state.
  case "$list" in "$src_root"/*) [ -f "$T/copy/${list#"$src_root"/}" ] && list="$T/copy/${list#"$src_root"/}" ;; esac
  cd "$T/copy/$rel" || { say_error "--copy could not enter $rel in the copy"; exit 2; }
fi
on_tree() {  # the last line's source state, and whether the checkout moved
  [ "$copy" = 1 ] || return 0
  local now; now="$(tree_of "$src_root")"
  printf ' on tree %s' "${src_tree:0:12}"
  [ "$now" = "$src_tree" ] || printf ' (the checkout has moved since: this score is for the copy; run again on the final state)'
}

# ---------------------------------------------------------------- the list
n=0 cur="" pending=0 old=""
while IFS= read -r line || [ -n "$line" ]; do
  n=$((n + 1))
  case "$line" in
    ""|\#*) continue ;;
    "@@ "*)
      [ "$pending" -eq 0 ] || { say_error "$list:$n: a '- ' line has no '+ ' line"; exit 2; }
      cur="${line#@@ }"
      [ -f "$cur" ] || { say_error "$list:$n: no file $cur"; exit 2; }
      # Under --copy a mutant is written only inside the copy: never through
      # a link, never to an absolute path (review round 1).
      if [ "$copy" = 1 ]; then
        case "$cur" in /*) say_error "$list:$n: $cur is outside the copy (an absolute path)"; exit 2 ;; esac
        [ ! -L "$cur" ] || { say_error "$list:$n: $cur is a link, so a mutant could land outside the copy"; exit 2; }
        case "$(cd "$(dirname "$cur")" && pwd -P)/" in "$copy_real"/*) ;; *) say_error "$list:$n: $cur is outside the copy"; exit 2 ;; esac
      fi
      backup_of "$cur" >/dev/null || {
        i="${#originals[@]}"; originals+=("$cur"); cp -p "$cur" "$T/orig.$i" || { say_error "cannot back up $cur"; exit 2; }; } ;;
    "- "*)
      [ -n "$cur" ] || { say_error "$list:$n: a mutant before any '@@ <file>' line"; exit 2; }
      [ "$pending" -eq 0 ] || { say_error "$list:$n: a '- ' line has no '+ ' line"; exit 2; }
      old="${line#- }"; pending=1
      [ -n "$old" ] || { say_error "$list:$n: an empty anchor"; exit 2; } ;;
    "+ "*|"+")
      [ "$pending" -eq 1 ] || { say_error "$list:$n: a '+ ' line with no '- ' line before it"; exit 2; }
      new="${line#+}"; new="${new# }"
      [ "$new" != "$old" ] || { say_error "$list:$n: the mutant changes nothing"; exit 2; }
      files+=("$cur"); olds+=("$old"); news+=("$new"); pending=0 ;;
    *) say_error "$list:$n: expected '@@ <file>', '- <text>' or '+ <text>'"; exit 2 ;;
  esac
done < "$list"
[ "$pending" -eq 0 ] || { say_error "$list: the last '- ' line has no '+ ' line"; exit 2; }
total="${#files[@]}"
[ "$total" -gt 0 ] || { say_error "$list has no mutants"; exit 2; }
for i in "${!files[@]}"; do
  c="$(count "${files[$i]}" "${olds[$i]}")"
  [ "$c" = 1 ] || { say_error "'${olds[$i]}' occurs $c times in ${files[$i]}, need exactly 1 -- the list is stale or the anchor too short"; exit 2; }
done

# ---------------------------------------------------------------- baseline
# With two or more cases each is traced once, here: the trace orders the
# cases for each mutant.
if [ "$ncase" -ge 2 ]; then mode=trace; else mode=plain; fi
nrun=$((ncase > 0 ? ncase : 1))
for c in $(seq 0 $((nrun - 1))); do
  run_case "$c" "$T/baseline.log" "$mode"; rc=$?
  if [ "$rc" -ne 0 ] && [ "$mode" = trace ]; then
    rm -f "$T/trace.$c"; run_case "$c" "$T/baseline.log" plain; rc=$?
  fi
  case "$rc" in
    0) ;;
    126|127) say_error "the test command could not run (rc $rc): $(tail -1 "$T/baseline.log")"; exit 2 ;;
    *) say_error "the suite is red before any mutant (rc $rc)${cases:+ in case $((c + 1)): ${cases[$c]}} -- a red suite kills every mutant"; tail -5 "$T/baseline.log" | sed 's/^/    /'; exit 2 ;;
  esac
  if [ -f "$T/trace.$c" ]; then
    ROOT="$PWD/" REAL="$(pwd -P)/" LC_ALL=C awk -F'\001' 'BEGIN { root = ENVIRON["ROOT"]; real = ENVIRON["REAL"] }
      NF >= 4 && $2 == "MUTANTS-TRACE" { on = 1; next }
      NF >= 4 { f = $2; if (index(f, root) == 1) f = substr(f, length(root) + 1)
                else if (index(f, real) == 1) f = substr(f, length(real) + 1); sub(/^\.\//, "", f)
                k = f "\t" $3; if (!(k in s)) { s[k] = 1; out[++n] = k } }
      END { if (on) { print "MUTANTS-TRACE\t0"; for (i = 1; i <= n; i++) print out[i] } }' "$T/trace.$c" > "$T/cov.$c"
    rm -f "$T/trace.$c"
  fi
done

# ---------------------------------------------------------------- canary
# --copy only: the first listed file, in the copy, replaced whole; the suite
# must not stay green. Written and restored as a mutant is.
if [ "$copy" = 1 ]; then
  f="${files[0]}"; b="$(backup_of "$f")"
  sleep 1; printf ')( mutants.sh --copy canary: the tests must not pass with this file )(\n' > "$f" || { say_error "could not write the canary to $f"; exit 2; }
  if cmp -s "$b" "$f"; then say_error "$f: the canary did not change it"; exit 2; fi
  rc=0
  for c in $(seq 0 $((nrun - 1))); do
    run_case "$c" "$T/canary.log" mutant; rc=$?
    [ "$rc" -eq 0 ] || break
  done
  sleep 1; cat "$b" > "$f"
  cmp -s "$b" "$f" || { say_error "$f was not restored after the canary"; exit 2; }
  case "$rc" in
    0) say_error "canary survived: the test command did not read the copy at $copy_real; it may run against $src_root instead"; exit 3 ;;
    126|127) say_error "the test command could not run (rc $rc) under the canary"; exit 2 ;;
  esac
  # A signal (128 and up) is no test result: a killed wrapper may never have
  # read the copy (review round 1; --kill-rc holds the same line).
  [ "$rc" -lt 128 ] || { say_error "the canary run ended by a signal (rc $rc): it proves nothing about the copy -- run again"; exit 2; }
  echo "  canary   seen (rc $rc) $f replaced in the copy -- the test command reads the copy"
fi

# ---------------------------------------------------------------- mutants
killed=0 survivors="" case_runs=0
for i in "${!files[@]}"; do
  f="${files[$i]}" o="${olds[$i]}" w="${news[$i]}"
  b="$(backup_of "$f")"
  label="$f: '$o' -> '$w'"
  if [ "$ncase" -ge 2 ]; then
    at="$(OLD="$o" LC_ALL=C awk 'BEGIN { o = ENVIRON["OLD"] } index($0, o) { print NR; exit }' "$b")"
    order="$(order_cases "${f#./}" "${at:-0}")"
  else order=0; fi
  sleep 1; apply "$f" "$o" "$w" || { say_error "could not write $f"; exit 2; }
  if cmp -s "$b" "$f"; then say_error "$label: the file did not change"; exit 2; fi
  by="" rcs=()
  for c in $order; do
    run_case "$c" "$T/m$i.log" mutant; rcs+=("$?" "$c"); case_runs=$((case_runs + 1))
    [ "${rcs[${#rcs[@]}-2]}" -eq 0 ] || { by="$c"; break; }
  done
  sleep 1; cat "$b" > "$f"
  cmp -s "$b" "$f" || { say_error "$f was not restored after $label"; exit 2; }
  rc="${rcs[${#rcs[@]}-2]}"
  if classify "$rc" "$T/m$i.log" "$label"; then
    echo "  killed   (rc $rc)  $label${by:+${cases:+ [case $((by + 1))]}}"; killed=$((killed + 1))
  else
    echo "  SURVIVED          $label"; survivors="${survivors:+$survivors; }$label"
  fi
done

# ---------------------------------------------------------------- after
restore_all || { echo "mutants: ERROR (a file was not restored)"; exit 2; }
for c in $(seq 0 $((nrun - 1))); do
  run_case "$c" "$T/after.log" plain || { say_error "the suite is red after restoring every file"; exit 2; }
done
[ "$ncase" -lt 2 ] || echo "  case runs: $case_runs, against $((total * ncase)) for every case under every mutant (the nearest case first, stopping at a kill)"

if [ "$killed" -eq "$total" ]; then
  echo "mutants: $killed/$total killed (each applied by content hash, a distinct mtime per write, suite green before and after)$(on_tree)"
  exit 0
fi
echo "mutants: FAILED ($killed/$total killed; survivors: $survivors)$(on_tree)"
exit 1
}
