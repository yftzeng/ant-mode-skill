#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# sigpipe-scan.sh: a pipe into a reader that stops early, in a suite under
# pipefail, is named; what cannot be cut short is not.
#
# Runs against the script beside this file, so it proves the kit AS SHIPPED.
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
# Read inside the eval strings below.
# shellcheck disable=SC2034
S="$SRC/sigpipe-scan.sh"
cd "$T" || exit 2

# @S-sigpipe-scan-001
cat > a.test.sh <<'F'
set -uo pipefail
x=1
printf 'a\nb\n' | grep -q a
"$ANT" status | head -1
F
check "a pipe into grep -q and one into head are named, with the fix" \
  '! bash "$S" a.test.sh > o1 2>&1 && grep -q "^a.test.sh:3: " o1 && grep -q "^a.test.sh:4: " o1 && grep -q "<<<" o1 && grep -q "sed -n 1p" o1 && last o1 | grep -q "^sigpipe-scan: FAILED (2 pipes"'
cat > m.test.sh <<'F'
set -o pipefail
check "x" '"$ANT" doctor 2>&1 | grep -qE "ok" && cat f | grep -m1 x && cat f | grep -l x && cat f | grep -L x && cat f | grep --quiet x'
F
check "-qE, -m1, -l, -L and --quiet are readers that stop early" \
  '! bash "$S" m.test.sh > o2 2>&1 && last o2 | grep -q "^sigpipe-scan: FAILED (5 pipes"'

# Review round 1: forms that hid a pipe.
cat > r1.test.sh <<'F'
set -uo pipefail
# build it with cat <<EOF later
n=$((1 << shift))
cmd |
  grep -q foo
cmd | grep -E "a|b" -q
cmd | (head -1)
cmd | { head -1; }
cmd | /usr/bin/head -1
F
check "a << in a comment or in arithmetic, a reader on the next line, a quoted | in grep's pattern, a group and a path are named" \
  '! bash "$S" r1.test.sh > r1 2>&1 && last r1 | grep -q "^sigpipe-scan: FAILED (5 pipes"'
printf 'set -uo pipefail\ncat <<EOF\ncmd | head -1\n' > r2.test.sh # sigpipe-ok: fixture text
check "a here-document that never ends is an error, not a clean file" \
  'bash "$S" r2.test.sh > r2 2>&1; [ $? -eq 2 ] && grep -q "never ends" r2'
# Review round 2: << that opens no here-document is no error, and three
# more ways a pipe hid (a \ continuation, a comment before the reader, a
# single-quoted pattern before an option).
cat > r5.test.sh <<'F'
set -uo pipefail
(( v = a<<b ))
x=$(( (n+1) << n ))
y=$[a<<b]
x=1 # build with cat <<EOF later
cmd | head -1
F
check "<< in (( )), nested \$(( )), \$[ ] or a trailing comment is no here-document" \
  'bash "$S" r5.test.sh > r5 2>&1; [ $? -eq 1 ] && last r5 | grep -q "FAILED (1 pipes"'
cat > r6.test.sh <<'F'
set -uo pipefail
cmd | \
  head -1
cmd |
# note

  head -1
cmd | grep 'x|y' -q
F
check "a \\ continuation, a comment or blank line before the reader, and a single-quoted pattern are named" \
  '! bash "$S" r6.test.sh > r6 2>&1 && last r6 | grep -q "FAILED (3 pipes"'
printf 'set +o pipefail\ncmd | head -1\n' > r3.test.sh # sigpipe-ok: fixture text
check "set +o pipefail is not pipefail" 'bash "$S" r3.test.sh > r3 2>&1 && last r3 | grep -q "OK (1 files, 0 pipes)"'
printf 'set -o pipefail\ncmd | head -1\n' > "x=y.test.sh" # sigpipe-ok: fixture text
check "a file named like an awk assignment is still scanned" '! bash "$S" "x=y.test.sh" > r4 2>&1 && grep -q "^x=y.test.sh:2: " r4'

# @S-sigpipe-scan-002
cat > ok.test.sh <<'F'
set -euo pipefail
last "$T/o" | grep -qx "done"
tail -n 1 "$T/o" | grep -q done
tail -n1 "$T/o" | head -1
tail -1 "$T/o" | grep -q done
[ -f x ] || grep -q y f
grep -q y <<<"$(cat f)"
cat f | grep y >/dev/null
cat f | grep -c y
cat f | grep -q y   # sigpipe-ok: f is one line
# cat f | grep -q y  (a comment)
cat > x <<-'EOF'
	printf 'a\nb\n' | grep -q a
	EOF
F
cat > nopf.test.sh <<'F'
set -u
cat f | grep -q y
F
check "one-line writers, ||, here-strings, a reading grep, a marked line, a comment, a here-document and a file without pipefail pass" \
  'bash "$S" ok.test.sh nopf.test.sh > o3 2>&1 && last o3 | grep -qx "sigpipe-scan: OK (2 files, 0 pipes)"'

# @S-sigpipe-scan-003
printf 'a.test.sh 2\n' > allow
check "--allow: a file with exactly its count passes" \
  'bash "$S" --allow allow a.test.sh ok.test.sh > o4 2>&1 && last o4 | grep -q "^sigpipe-scan: OK (2 files, 2 pipes allowed)"'
printf 'a.test.sh 1\n' > allow
check "--allow: more than the count fails, naming the pipes" \
  '! bash "$S" --allow allow a.test.sh > o5 2>&1 && grep -q "^a.test.sh:3: " o5 && grep -q "2 pipes, 1 allowed" o5 && last o5 | grep -q "^sigpipe-scan: FAILED"'
printf 'a.test.sh 3\n' > allow
check "--allow: fewer than the count fails, asking to lower it" \
  '! bash "$S" --allow allow a.test.sh > o6 2>&1 && grep -q "lower" o6 && last o6 | grep -q "^sigpipe-scan: FAILED"'
printf 'a.test.sh 2\ngone.test.sh 1\n' > allow
check "--allow: a path not in the scan is stale" \
  '! bash "$S" --allow allow a.test.sh > o7 2>&1 && grep -q "gone.test.sh.*stale" o7 && last o7 | grep -q "^sigpipe-scan: FAILED"'
printf 'a.test.sh two\n' > allow
check "--allow: a line that is not <path> <count> is refused (exit 2)" \
  'bash "$S" --allow allow a.test.sh > o8 2>&1; [ $? -eq 2 ] && last o8 | grep -q "^sigpipe-scan: ERROR"'
check "no file to scan is refused (exit 2)" \
  'bash "$S" > o9 2>&1; [ $? -eq 2 ] && bash "$S" missing.test.sh > o10 2>&1; [ $? -eq 2 ]'
# @N-sigpipe-scan-001
check "the scan edits nothing" \
  'cp a.test.sh a.copy && bash "$S" a.test.sh >/dev/null 2>&1; cmp -s a.test.sh a.copy'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
