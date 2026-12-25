#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# mutants.sh: every mutant is applied, run, and undone, and the score counts
# only mutants it can prove it ran.
#
# Runs in a throwaway repo against the script beside this file, so it proves
# the kit AS SHIPPED.
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# Each case is a string evaluated at check time.
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/repo"
mkdir -p "$R/scripts" "$R/src"
cp "$SRC/mutants.sh" "$R/scripts/"; chmod +x "$R/scripts/mutants.sh"
cd "$R" || exit 2
git init -q . >/dev/null 2>&1
# The subject: a clamp, and a test that checks both edges.
cat > src/clamp.sh <<'S'
clamp() { if [ "$1" -lt 0 ]; then echo 0; elif [ "$1" -gt 9 ]; then echo 9; else echo "$1"; fi; }
S
cat > test.sh <<'S'
. src/clamp.sh
[ "$(clamp -1)" = 0 ] && [ "$(clamp 10)" = 9 ] && [ "$(clamp 5)" = 5 ]
S
cp src/clamp.sh "$T/orig"
# Read inside the eval strings below.
# shellcheck disable=SC2034
M=scripts/mutants.sh

cat > "$T/killed.list" <<'L'
# both edges are tested, so both mutants die. (-lt 0 -> -le 0 would live:
# clamp 0 is 0 either way -- an equivalent mutant at every tested point.)
@@ src/clamp.sh
- -lt 0
+ -gt 0
- echo 9
+ echo 8
L
# @S-mutants-001
check "every mutant killed: N/N, exit 0" '"$M" -f "$T/killed.list" -- bash test.sh > "$T/o1" 2>&1 && last "$T/o1" | grep -q "^mutants: 2/2 killed"'
check "every mutant is named with its outcome" '[ "$(grep -c "killed" "$T/o1")" -ge 3 ]'
# @N-mutants-001
check "the file is byte-identical afterwards" 'cmp -s src/clamp.sh "$T/orig"'

cat > "$T/survivor.list" <<'L'
@@ src/clamp.sh
- echo 9
+ echo 8
# 0 maps to 0 either way, so this one lives: the test has no case at 0
- -lt 0
+ -lt 1
L
# @S-mutants-002
check "a survivor fails it: exit 1, named, score on the last line" \
  '! "$M" -f "$T/survivor.list" -- bash test.sh > "$T/o2" 2>&1 && grep -q "SURVIVED.*-lt 1" "$T/o2" && last "$T/o2" | grep -q "^mutants: FAILED (1/2 killed"'
check "a survivor run still restores the file" 'cmp -s src/clamp.sh "$T/orig"'

printf '@@ src/clamp.sh\n- not in the file\n+ x\n' > "$T/absent.list"
# @S-mutants-003
check "an anchor that is absent is refused (exit 2)" '"$M" -f "$T/absent.list" -- bash test.sh > "$T/o3" 2>&1; [ $? -eq 2 ] && grep -q "occurs 0 times" "$T/o3"'
printf '@@ src/clamp.sh\n- echo\n+ printf\n' > "$T/twice.list"
check "an anchor that occurs twice is refused (exit 2)" '"$M" -f "$T/twice.list" -- bash test.sh > "$T/o4" 2>&1; [ $? -eq 2 ] && grep -qE "occurs [2-9] times" "$T/o4"'
check "a refused list leaves the file untouched" 'cmp -s src/clamp.sh "$T/orig"'
printf '@@ src/clamp.sh\n- echo 9\n+ echo 9\n' > "$T/same.list"
check "a mutant that changes nothing is refused (exit 2)" '"$M" -f "$T/same.list" -- bash test.sh > "$T/o9" 2>&1; [ $? -eq 2 ] && grep -q "changes nothing" "$T/o9"'
printf '@@ src/clamp.sh\n- echo 9\n' > "$T/half.list"
check "a - line without its + line is refused (exit 2)" '"$M" -f "$T/half.list" -- bash test.sh >/dev/null 2>&1; [ $? -eq 2 ]'
check "a suite that is red before mutating is refused (exit 2)" \
  '"$M" -f "$T/killed.list" -- false > "$T/o5" 2>&1; [ $? -eq 2 ] && grep -q "red before any mutant" "$T/o5"'
check "a test command that cannot run (127) is not a kill (exit 2)" \
  '"$M" -f "$T/killed.list" -- no-such-test-runner > "$T/o6" 2>&1; [ $? -eq 2 ] && cmp -s src/clamp.sh "$T/orig"'
# Green on the first run, red on every later one: the mutant "dies", and the
# suite is red after restoring -- a state no score should come out of.
cat > "$T/flaky.sh" <<'S'
n=$(cat "$1" 2>/dev/null || echo 0); echo $((n + 1)) > "$1"; [ "$n" -eq 0 ]
S
# @S-mutants-005
check "a suite red after restoring is refused (exit 2)" \
  '"$M" -f "$T/killed.list" -- bash "$T/flaky.sh" "$T/count" > "$T/o8" 2>&1; [ $? -eq 2 ] && grep -q "red after restoring" "$T/o8"'
check "no list is refused (exit 2)" '"$M" -f "$T/nope.list" -- bash test.sh >/dev/null 2>&1; [ $? -eq 2 ]'

# @S-mutants-006
# A runner that exits 4 (pytest: usage error) or 2 (interrupted) under a
# mutant did not say "tests failed": no kill, and the run proves nothing.
cat > "$T/rc.sh" <<'S'
. src/clamp.sh
[ "$(clamp 10)" = 9 ] || exit "${FAIL_RC:-1}"
S
printf '@@ src/clamp.sh\n- echo 9\n+ echo 8\n' > "$T/one.list"
check "a status outside --kill-rc under a mutant is an error, not a kill (exit 2)" \
  'FAIL_RC=4 "$M" -f "$T/one.list" -- bash "$T/rc.sh" > "$T/k1" 2>&1; [ $? -eq 2 ] && grep -q "ended rc 4" "$T/k1" && ! grep -q "killed   (rc 4)" "$T/k1" && cmp -s src/clamp.sh "$T/orig"'
check "--kill-rc names the runner's failure code (cargo test: 101)" \
  'FAIL_RC=101 "$M" -f "$T/one.list" --kill-rc 1,101 -- bash "$T/rc.sh" > "$T/k2" 2>&1 && last "$T/k2" | grep -q "^mutants: 1/1 killed"'
check "--kill-rc reads 007 as 7" \
  'FAIL_RC=7 "$M" -f "$T/one.list" --kill-rc 007 -- bash "$T/rc.sh" > "$T/k2b" 2>&1 && last "$T/k2b" | grep -q "^mutants: 1/1 killed"'
check "--kill-rc refuses 0, 126-255 and words" \
  '! "$M" -f "$T/one.list" --kill-rc 0 -- bash test.sh >/dev/null 2>&1 && ! "$M" -f "$T/one.list" --kill-rc 1,127 -- bash test.sh >/dev/null 2>&1 && ! "$M" -f "$T/one.list" --kill-rc any -- bash test.sh >/dev/null 2>&1'
cat > "$T/setup.sh" <<'S'
. src/clamp.sh
if [ "$(clamp 10)" != 9 ]; then echo "${SAY:-ERROR collecting tests}"; exit 1; fi
S
check "--kill-match: rc 1 whose output does not say a test failed is an error" \
  '"$M" -f "$T/one.list" --kill-match "FAILED" -- bash "$T/setup.sh" > "$T/k3" 2>&1; [ $? -eq 2 ] && grep -q "does not match --kill-match" "$T/k3"'
check "--kill-match: rc 1 with the failure line is a kill" \
  'SAY="FAILED test_clamp" "$M" -f "$T/one.list" --kill-match "FAILED" -- bash "$T/setup.sh" > "$T/k4" 2>&1 && last "$T/k4" | grep -q "^mutants: 1/1 killed"'

# @S-mutants-007
# Two cases: a.sh never reaches src/clamp.sh, test.sh does. Each case notes
# that it ran, so the count says which ran under a mutant.
cd "$R" || exit 2
printf 'echo a >> "$RUNS"\ntrue\n' > a.sh
printf 'echo b >> "$RUNS"\n. src/clamp.sh\n[ "$(clamp -1)" = 0 ] && [ "$(clamp 10)" = 9 ] && [ "$(clamp 5)" = 5 ]\n' > b.sh
export RUNS="$T/runs"
check "--case: the case that reaches the line runs first, and a kill stops there" \
  'rm -f "$RUNS"; "$M" -f "$T/killed.list" --case "bash a.sh" --case "bash b.sh" > "$T/c1" 2>&1 && last "$T/c1" | grep -q "^mutants: 2/2 killed" && [ "$(grep -c "killed   (rc 1) .*\[case 2\]" "$T/c1")" = 2 ] && grep -q "case runs: 2, against 4" "$T/c1" && [ "$(grep -c "^a$" "$RUNS")" = 2 ] && [ "$(grep -c "^b$" "$RUNS")" = 4 ]'
check "--case: a survivor has run every case" \
  'rm -f "$RUNS"; ! "$M" -f "$T/survivor.list" --case "bash a.sh" --case "bash b.sh" > "$T/c2" 2>&1 && grep -q "SURVIVED.*-lt 1" "$T/c2" && grep -q "case runs: 3, against 4" "$T/c2" && [ "$(grep -c "^a$" "$RUNS")" = 3 ] && last "$T/c2" | grep -q "^mutants: FAILED (1/2 killed"'
check "--case: the file is byte-identical afterwards" 'cmp -s src/clamp.sh "$T/orig"'
check "--case with a command after -- is refused (exit 2)" \
  '"$M" -f "$T/killed.list" --case "bash b.sh" -- bash test.sh > "$T/c3" 2>&1; [ $? -eq 2 ] && grep -q "two suites" "$T/c3"'
check "--case: a case red before any mutant is named (exit 2)" \
  '"$M" -f "$T/killed.list" --case "bash a.sh" --case "false" > "$T/c4" 2>&1; [ $? -eq 2 ] && grep -q "red before any mutant (rc 1) in case 2: false" "$T/c4"'
printf '[ -z "${BASH_ENV:-}" ] || exit 1\n. src/clamp.sh\n[ "$(clamp -1)" = 0 ] && [ "$(clamp 10)" = 9 ]\n' > nobashenv.sh
check "--case: a case red under the trace runs without it, and still kills" \
  '"$M" -f "$T/killed.list" --case "bash a.sh" --case "bash nobashenv.sh" > "$T/c5" 2>&1 && last "$T/c5" | grep -q "^mutants: 2/2 killed"'

# @S-mutants-008
check "MUTANTS_FAIL_FAST=1 under a mutant only" \
  'rm -f "$T/ff"; "$M" -f "$T/one.list" -- bash -c "echo \"ff=\${MUTANTS_FAIL_FAST:-}\" >> \"$T/ff\"; . src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/f1" 2>&1 && [ "$(tr "\n" " " < "$T/ff")" = "ff= ff=1 ff= " ]'
check "a kit suite stops at its first failing check under MUTANTS_FAIL_FAST" \
  'MUTANTS_FAIL_FAST=1 bash -c "$(grep "^bad()" "$SRC/mutants.test.sh"); fail=0; bad first; echo after" > "$T/f2" 2>&1; [ $? -eq 1 ] && grep -q "FAIL first" "$T/f2" && ! grep -q after "$T/f2"'
# Beside this file in a repository that vendors the kit sit that
# repository's own suites too: only the kit's (the marker on line 2) are
# held to this. The plugin's test/ is the plugin's, all of it.
check "every kit suite beside this one (and the plugin's test/, when there) stops at its first failure" \
  'n=0 nf=""; for s in "$SRC"/*.test.sh "$SRC"/../../test/*.test.sh; do [ -f "$s" ] || continue; case "$s" in "$SRC"/*) grep -q "^# Part of the ant-mode kit" <<<"$(sed -n 2p "$s")" || continue ;; esac; n=$((n + 1)); grep -q "^bad() .*MUTANTS_FAIL_FAST:-}\" ] || exit 1; }" "$s" || nf="$nf $s"; done; [ -z "$nf" ] && [ "$n" -ge 3 ] || { echo "no fail-fast:$nf ($n suites)"; false; }'

# @S-mutants-009
C="$T/chk"
mkdir -p "$C/src" "$C/scripts"
cp "$SRC/mutants.sh" "$C/scripts/"; cp "$T/orig" "$C/src/clamp.sh"
( cd "$C" && git init -q . && git config user.email t@example.invalid && git config user.name t && git add -A && git commit -q -m seed ) >/dev/null 2>&1
# Under a mutant, the command (it runs in the copy) edits the checkout and
# notes whether the checkout ever showed the mutated text.
check "--copy: an edit to the checkout during the run stays, and no mutant reaches the checkout" \
  'cd "$C" && rm -f "$T/seen" && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c "if grep -q \"echo 8\" src/clamp.sh; then echo edit >> \"$C/notes.txt\"; grep -c \"echo 8\" \"$C/src/clamp.sh\" >> \"$T/seen\"; fi; . src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/p1" 2>&1; cd "$R" && grep -qx edit "$C/notes.txt" && [ "$(cat "$T/seen")" = 0 ] && cmp -s "$C/src/clamp.sh" "$T/orig" && last "$T/p1" | grep -qE "^mutants: 1/1 killed .* on tree [0-9a-f]{12} \(the checkout has moved since"'
check "--copy: with no edit, the last line names the tree alone" \
  'cd "$C" && rm -f notes.txt && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c ". src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/p2" 2>&1; cd "$R" && last "$T/p2" | grep -qE "^mutants: 1/1 killed .* on tree [0-9a-f]{12}$"'
# Review round 1 (security lens): three ways --copy reached the checkout.
check "--copy: a mutated file that is a link out of the copy is refused, the checkout untouched" \
  'cd "$C" && ln -s "$C/src/clamp.sh" link.sh && git add link.sh && git commit -q -m link && printf "@@ link.sh\n- echo 9\n+ echo 8\n" > "$T/link.list" && scripts/mutants.sh --copy -f "$T/link.list" -- true > "$T/p4" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 2 ] && grep -q "outside the copy" "$T/p4" && cmp -s "$C/src/clamp.sh" "$T/orig"'
mkdir -p "$T/victim"; echo precious > "$T/victim/x"
check "--copy: a directory link in HEAD the index dropped is never written through" \
  'cd "$C" && ln -s "$T/victim" d && git add d && git commit -q -m d && git rm -q --cached d && rm d && mkdir d && echo new > d/x && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c ". src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/p5" 2>&1; cd "$R"; [ "$(cat "$T/victim/x")" = precious ]'
check "--copy: an exported GIT_DIR does not move the checkout's HEAD" \
  'cd "$C" && rm -rf d && git checkout -q -- . 2>/dev/null; GIT_DIR="$C/.git" scripts/mutants.sh --copy -f "$T/one.list" -- bash -c ". src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/p6" 2>&1; git symbolic-ref -q HEAD >/dev/null; rc=$?; cd "$R"; [ "$rc" -eq 0 ]'
# Review round 2 (security lens): a ':' in the checkout's path split the
# alternate list; a link an earlier entry put in the copy let mkdir -p
# create a directory outside it before the parent check.
check "--copy: a checkout whose path holds a colon runs" \
  'rm -rf "$T/c:olon" && cp -a "$C" "$T/c:olon" && cd "$T/c:olon" && rm -rf d && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c ". src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/p7" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 0 ] && grep -q "1/1 killed" "$T/p7" || { cat "$T/p7"; false; }'
check "--copy: no directory is made through a link an earlier entry put in the copy" \
  'C2="$T/l2/chk"; rm -rf "$T/l2" "$T/l2tmp" "$T/vic"; mkdir -p "$C2/a/b" "$T/l2tmp/vic" "$T/vic/b" && cp -a "$C/src" "$C/scripts" "$C2/" && echo c > "$C2/a/b/c" && echo c > "$T/vic/b/c" && ( cd "$C2" && git init -q . && git config user.email t@example.invalid && git config user.name t && git add -A && git commit -q -m seed && rm -rf a && ln -s ../../vic a ) && cd "$C2" && TMPDIR="$T/l2tmp" scripts/mutants.sh --copy -f "$T/one.list" -- true > "$T/p8" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 2 ] && grep -q "outside the copy" "$T/p8" && [ ! -e "$T/l2tmp/vic/b" ] || { echo "rc=$rc"; cat "$T/p8"; ls -R "$T/l2tmp/vic"; false; }'
# Review round 3 (security lens): a newline in a directory name slipped past
# both checks ($(dirname) drops trailing newlines, read takes one line).
check "--copy: a directory whose name ends in a newline is checked too, nothing outside the copy written" \
  'C3="$T/l3/chk"; nl="$(printf "L\nx")"; nl="${nl%x}"; rm -rf "$T/l3" "$T/l3tmp" "$T/vic3"; mkdir -p "$C3/$nl" "$T/l3tmp/vic3" "$T/vic3" && cp -a "$C/src" "$C/scripts" "$C3/" && echo c > "$C3/$nl/f" && echo payload > "$T/vic3/f" && echo precious > "$T/l3tmp/vic3/f" && ( cd "$C3" && git init -q . && git config user.email t@example.invalid && git config user.name t && git add -A && git commit -q -m seed && rm -rf "$nl" && ln -s ../../vic3 "$nl" ) && cd "$C3" && TMPDIR="$T/l3tmp" scripts/mutants.sh --copy -f "$T/one.list" -- true > "$T/p9" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 2 ] && grep -q "outside the copy" "$T/p9" && [ "$(cat "$T/l3tmp/vic3/f")" = precious ] || { echo "rc=$rc"; cat "$T/p9"; cat "$T/l3tmp/vic3/f"; false; }'
check "--copy: a link deeper than the first directory is checked too" \
  'C4="$T/l4/chk"; rm -rf "$T/l4" "$T/l4tmp" "$T/vic4"; mkdir -p "$C4/a/b/c" "$T/l4tmp/vic4" "$T/vic4/c" && cp -a "$C/src" "$C/scripts" "$C4/" && echo f > "$C4/a/b/c/f" && echo f > "$T/vic4/c/f" && ( cd "$C4" && git init -q . && git config user.email t@example.invalid && git config user.name t && git add -A && git commit -q -m seed && rm -rf a/b && ln -s ../../../vic4 a/b ) && cd "$C4" && TMPDIR="$T/l4tmp" scripts/mutants.sh --copy -f "$T/one.list" -- true > "$T/p10" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 2 ] && grep -q "outside the copy" "$T/p10" && [ ! -e "$T/l4tmp/vic4/c" ] || { echo "rc=$rc"; cat "$T/p10"; ls -R "$T/l4tmp/vic4"; false; }'
check "--copy outside a git checkout is refused (exit 2)" \
  'mkdir -p "$T/nogit/src" && cp "$T/orig" "$T/nogit/src/clamp.sh" && cd "$T/nogit" && GIT_CEILING_DIRECTORIES="$T" "$R/scripts/mutants.sh" --copy -f "$T/one.list" -- true > "$T/p3" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 2 ] && grep -q "needs a git checkout" "$T/p3"'
# @S-mutants-010
# A test command that reads the checkout by its absolute path (a container
# mounting the worktree, say) never sees the copy: the canary survives.
C5="$T/canary.chk"
mkdir -p "$C5/src" "$C5/scripts"
cp "$SRC/mutants.sh" "$C5/scripts/"; cp "$T/orig" "$C5/src/clamp.sh"
( cd "$C5" && git init -q . && git config user.email t@example.invalid && git config user.name t && git add -A && git commit -q -m seed ) >/dev/null 2>&1
check "--copy: a test command that reads the checkout, not the copy, stops before any mutant (exit 3)" \
  'cd "$C5" && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c ". \"$C5/src/clamp.sh\"; [ \"\$(clamp 10)\" = 9 ]" > "$T/q1" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 3 ] && last "$T/q1" | grep -qE "^mutants: ERROR \(canary survived: the test command did not read the copy at /.+; it may run against $C5 instead\)$" && ! grep -qE "^  (killed|SURVIVED)" "$T/q1" && cmp -s "$C5/src/clamp.sh" "$T/orig" || { echo "rc=$rc"; cat "$T/q1"; false; }'
check "--copy: a canary the suite sees is one line, counted apart from the score" \
  'cd "$C5" && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c ". src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/q2" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 0 ] && [ "$(grep -c "^  canary   seen (rc 1) src/clamp.sh" "$T/q2")" = 1 ] && last "$T/q2" | grep -q "^mutants: 1/1 killed" || { echo "rc=$rc"; cat "$T/q2"; false; }'
# A setup error the canary causes (pytest: a collection error, rc 2) shows
# the copy was read as well as a failed test does.
check "--copy: a canary that ends the suite in a setup error (rc 2) is seen too" \
  'cd "$C5" && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c "bash -n src/clamp.sh || exit 2; . src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/q3" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 0 ] && grep -q "^  canary   seen (rc 2) src/clamp.sh" "$T/q3" || { echo "rc=$rc"; cat "$T/q3"; false; }'
# A canary run ended by a signal proves nothing (review round 1): a wrapper
# reading the checkout, killed once under the canary, must not read as seen.
check "--copy: a canary run ended by a signal (rc 137) stops before any mutant (exit 2)" \
  'cd "$C5" && echo 0 > "$T/q5.n" && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c "n=\$(cat \"$T/q5.n\"); echo \$((n + 1)) > \"$T/q5.n\"; [ \"\$n\" != 1 ] || kill -KILL \$\$; . \"$C5/src/clamp.sh\"; [ \"\$(clamp 10)\" = 9 ]" > "$T/q5" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 2 ] && ! grep -qE "^  (canary   seen|killed|SURVIVED)" "$T/q5" && last "$T/q5" | grep -q "^mutants: ERROR (the canary run ended by a signal (rc 137)" && cmp -s "$C5/src/clamp.sh" "$T/orig" || { echo "rc=$rc"; cat "$T/q5"; false; }'
# Each run notes whether its copy of the file held the canary; only the
# first run under MUTANTS_FAIL_FAST (the canary) may.
check "--copy: the canary is restored before the first mutant runs" \
  'cd "$C5" && rm -f "$T/q4.seen" && scripts/mutants.sh --copy -f "$T/one.list" -- bash -c "[ -z \"\$MUTANTS_FAIL_FAST\" ] || grep -c canary src/clamp.sh >> \"$T/q4.seen\"; . src/clamp.sh; [ \"\$(clamp 10)\" = 9 ]" > "$T/q4" 2>&1; rc=$?; cd "$R"; [ "$rc" -eq 0 ] && [ "$(tr "\n" " " < "$T/q4.seen")" = "1 0 " ] || { echo "rc=$rc"; cat "$T/q4" "$T/q4.seen"; false; }'
check "no canary without --copy" '! grep -q canary "$T/o1"'
cd "$R" || exit 2

# Interrupted mid-run (the first mutant's test sleeps): the original is back
# and the run says it was interrupted. Without the INT/TERM trap bash's EXIT
# trap still restores the file, so the message is what proves on_signal ran.
# @S-mutants-004
check "an interrupt restores the file" \
  '( "$M" -f "$T/killed.list" -- bash -c "grep -q -- \"-gt 0\" src/clamp.sh && sleep 30; exit 0" > "$T/o7" 2>&1 & echo $! > "$T/pid"; wait ) & sleep 3; kill -TERM "$(cat "$T/pid")" 2>/dev/null; wait; cmp -s src/clamp.sh "$T/orig" && grep -q "interrupted; every file restored" "$T/o7"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
