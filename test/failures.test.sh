#!/usr/bin/env bash
# The failure ledger: what could not be done, append-only, rerun only by a
# named and approved command.
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
# @S-failures-001 @S-failures-002 @S-failures-003 @S-failures-004 @N-failures-001
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
today="$(date -u +%Y-%m-%d)"

R="$T/repo"; mkdir -p "$R"; cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo seed > seed && git add seed && git commit -q --no-verify -m seed
F=docs/failures.md
# Fill the empty fields of the entry ant record new wrote last.
fill() {
  sed -i.bak -e 's/^- Task:$/- Task: read rotated scans/' -e 's/^- Prompt and context:$/- Prompt and context: model m1, fixture set A/' \
    -e 's/^- Check:$/- Check: `make ocr-rotated`/' -e 's/^- Observed:$/- Observed: 3 of 12 pages read/' \
    -e 's/^- Rerun when:$/- Rerun when: a model that reads rotated text/' "$F" && rm -f "$F.bak"
}

# @S-failures-001
"$ANT" record new failure "OCR of rotated scans" > "$T/n1" 2>&1
check "new failure: the default path, the next id at four digits" 'grep -q "^## I-0001 OCR of rotated scans ($today)$" "$F" && grep -q "I-0001" "$T/n1"'
check "new failure: the five empty fields" '( for f in "Task" "Prompt and context" "Check" "Observed" "Rerun when"; do grep -qx -- "- $f:" "$F" || exit 1; done )'
# @S-failures-002
"$ANT" record lint > "$T/l1" 2>&1; rc=$?
check "lint: an empty field fails, naming the id and the field" '[ $rc -eq 1 ] && grep -q "I-0001: \"Check\" is empty" "$T/l1"'
fill
check "lint: a full entry passes and is counted" '"$ANT" record lint > "$T/l2" 2>&1 && last "$T/l2" | grep -q "1 failures"'
git add "$F" && git commit -q --no-verify -m "ledger"
"$ANT" record new failure "Second" >/dev/null 2>&1
check "new failure: the next id" 'grep -q "^## I-0002 Second" "$F"'
fill; git add "$F" && git commit -q --no-verify -m "ledger 2"
printf '\n## I-0002 again (%s)\n' "$today" >> "$F"
check "lint: an id used twice fails" '! "$ANT" record lint > "$T/l3" 2>&1 && grep -q "failure id used twice: I-0002" "$T/l3"'
git show HEAD:"$F" > "$F"
mkdir -p .ant; printf 'failures_max_kb=0\n' > .ant/config
head -c 2048 /dev/zero | tr '\0' 'x' >> "$F"
check "lint: a ledger over its cap fails" '! "$ANT" record lint > "$T/l4" 2>&1 && grep -q "cap 0 KB" "$T/l4"'
git show HEAD:"$F" > "$F"; rm .ant/config

# @S-failures-003 @N-failures-001
check "rerun: refused without --by" '"$ANT" record rerun I-0001 --outcome still-failing --note x >/dev/null 2>&1; [ $? -eq 2 ]'
check "rerun: refused with an unknown outcome" '"$ANT" record rerun I-0001 --by "go" --outcome fixed --note x >/dev/null 2>&1; [ $? -eq 2 ]'
check "rerun: refused without --note" '"$ANT" record rerun I-0001 --by "go" --outcome still-failing >/dev/null 2>&1; [ $? -eq 2 ]'
check "rerun: evolved without --check is refused" '"$ANT" record rerun I-0001 --by "go" --outcome evolved --note x >/dev/null 2>&1; [ $? -eq 2 ]'
check "rerun: an id with no entry is refused" '"$ANT" record rerun I-0099 --by "go" --outcome still-failing --note x >/dev/null 2>&1; [ $? -eq 2 ]'
check "refusals left the ledger as HEAD holds it" '[ -z "$(git status --porcelain -- "$F")" ]'
"$ANT" record rerun I-0001 --by "rerun it on m2" --outcome evolved --note "m2 reads 12 of 12, the task now wants tables too" --check '`make ocr-rotated-tables`' > "$T/r1" 2>&1; rc=$?
check "rerun: appends a dated, approved outcome at the entry's end" \
  '[ $rc -eq 0 ] && awk "/^## I-0001/{on=1} /^## I-0002/{on=0} on" "$F" | grep -qx -- "- Rerun $today (approved: rerun it on m2): evolved -- m2 reads 12 of 12, the task now wants tables too"'
check "rerun: evolved keeps the original check beside the new one" \
  'awk "/^## I-0001/{on=1} /^## I-0002/{on=0} on" "$F" > "$T/e1"; grep -qx -- "- Check: \`make ocr-rotated\`" "$T/e1" && grep -qx -- "  - New check: \`make ocr-rotated-tables\`" "$T/e1"'
check "rerun: the other entry is untouched" '! awk "/^## I-0002/{on=1} on" "$F" | grep -q "^- Rerun [0-9]"'
check "lint: an appended outcome passes against HEAD" '"$ANT" record lint > "$T/l5" 2>&1 || { cat "$T/l5"; false; }'
git add "$F" && git commit -q --no-verify -m "rerun"
"$ANT" record rerun I-0001 --by "after the fixture fix" --outcome now-possible --note "passes on m3" >/dev/null 2>&1
check "rerun: a later success leaves the original failure readable" \
  'grep -qx -- "- Observed: 3 of 12 pages read" "$F" && grep -q "): now-possible -- passes on m3" "$F" && "$ANT" record lint >/dev/null 2>&1'
git show HEAD:"$F" > "$F"

# @S-failures-004
cp "$F" "$T/keep"
sed -i.bak 's/^- Observed: 3 of 12 pages read$/- Observed: 11 of 12 pages read/' "$F"; rm -f "$F.bak"
check "append-only: a reworded field fails, naming the id" \
  '! "$ANT" record lint > "$T/a1" 2>&1 && grep -q "I-0001: rewrites or deletes what HEAD holds" "$T/a1"'
cp "$T/keep" "$F"; grep -v "^- Rerun " "$F" > "$T/f2"; cat "$T/f2" > "$F"
check "append-only: a removed outcome fails" '! "$ANT" record lint > "$T/a2" 2>&1 && grep -q "I-0001: rewrites or deletes" "$T/a2"'
cp "$T/keep" "$F"; awk '/^## I-0002/{exit} {print}' "$F" > "$T/f3"; cat "$T/f3" > "$F"
check "append-only: a deleted entry fails" '! "$ANT" record lint > "$T/a3" 2>&1 && grep -q "I-0002: rewrites or deletes" "$T/a3"'
cp "$T/keep" "$F"; sed -i.bak 's/(approved: rerun it on m2): evolved/(approved: rerun it on m2): now-possible/' "$F"; rm -f "$F.bak"
check "append-only: a changed outcome fails" '! "$ANT" record lint > "$T/a4" 2>&1 && grep -q "I-0001: rewrites or deletes" "$T/a4"'
cp "$T/keep" "$F"; printf -- '- Rerun %s: now-possible -- it just worked\n' "$today" >> "$F"
check "an outcome not in the form rerun writes (no approval) fails" '! "$ANT" record lint > "$T/a5" 2>&1 && grep -q "I-0002: an outcome line not in the form ant record rerun writes" "$T/a5"'
cp "$T/keep" "$F"; printf -- '- Rerun %s (approved: yes): evolved -- moved\n' "$today" >> "$F"
check "an evolved outcome with no new check fails" '! "$ANT" record lint > "$T/a6" 2>&1 && grep -q "I-0002: evolved names no new check" "$T/a6"'
cp "$T/keep" "$F"; "$ANT" record new failure "Third" >/dev/null 2>&1; fill
check "append-only: a new entry passes" '"$ANT" record lint > "$T/a7" 2>&1 && last "$T/a7" | grep -q "3 failures"'
cp "$T/keep" "$F"
mkdir -p .ant; printf 'failures=notes/impossible.md\n' > .ant/config
"$ANT" record new failure "Elsewhere" >/dev/null 2>&1
check "failures= moves the ledger" '[ -f notes/impossible.md ] && grep -q "^## I-0001 Elsewhere" notes/impossible.md'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
