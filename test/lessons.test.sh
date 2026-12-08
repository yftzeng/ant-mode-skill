#!/usr/bin/env bash
# The lessons record split in two: an index plus the loaded full text in one
# file, every full text in an archive. `ant record` keeps them in step.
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

mkrepo() {
  local r="$T/$1"
  mkdir -p "$r"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t \
      && echo seed > seed && git add seed && git commit -q --no-verify -m seed ) >/dev/null 2>&1
  echo "$r"
}
# The section of <id> in <file>: its heading up to the next lesson heading,
# without trailing blank and --- lines.
section() {  # <file> <id>
  awk -v id="$2" '/^## L-[0-9]+/ { on = ($2 == id) } on' "$1" |
    awk '{ l[NR] = $0 } END { n = NR; while (n > 0 && l[n] ~ /^(---)?[ \t]*$/) n--; for (i = 1; i <= n; i++) print l[i] }'
}
L=docs/LESSONS.md A=docs/lessons/_archive.md

# ---------------------------------------------------------------- one file, as before
# @N-lessons-001
O=$(mkrepo one)
cd "$O" || exit 2
mkdir -p .ant docs; printf 'lessons=docs/LESSONS.md\n' > .ant/config
printf '# LESSONS\n\n## L-001 one\n' > "$L"
"$ANT" record new lesson "Two" >/dev/null 2>&1
check "no lessons_archive: no index row, no archive" '! grep -q "^| \*\*L-" "$L" && [ ! -e "$A" ] && [ -z "$(find docs -name "*archive*")" ]'
check "no lessons_archive: lint checks ids and size only" '"$ANT" record lint > "$T/o1" 2>&1 && last "$T/o1" | grep -q "^ant record lint: OK"'

# ---------------------------------------------------------------- split
S=$(mkrepo split)
cd "$S" || exit 2
mkdir -p .ant docs/lessons
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_labels=here archived\n' > .ant/config
cat > "$L" <<'EOF'
# LESSONS

| ID | Rule | Full text |
|---|---|---|
| **L-001** | one | archived |
| **L-002** | two | here |

---

## L-002 two

Body of two, see [D-1](decisions/D-1.md) and [up](../README.md),
[web](https://example.com), [anchor](#x), [root](/abs).
See [[L-001]](a note), not a link.

---
EOF
cat > "$A" <<'EOF'
# Archive

## L-001 one

Body of one.

---

## L-002 two

Body of two, see [D-1](../decisions/D-1.md) and [up](../../README.md),
[web](https://example.com), [anchor](#x), [root](/abs).
See [[L-001]](a note), not a link.

---
EOF
git add -A; git commit -q --no-verify -m lessons
check "a consistent split passes lint" '"$ANT" record lint > "$T/s0" 2>&1 && last "$T/s0" | grep -q "^ant record lint: OK"'

# @S-lessons-001
"$ANT" record new lesson "Gates must be one command" > "$T/n1" 2>&1
check "new lesson: section, index row after the last row, archive copy" \
  'grep -q "^## L-003 Gates must be one command" "$L" && [ "$(grep -n "^| \*\*L-" "$L" | tail -1 | cut -d: -f2-)" = "| **L-003** | Gates must be one command | here |" ] && [ "$(section "$A" L-003)" = "$(section "$L" L-003)" ]'
check "new lesson: lint is green right after" '"$ANT" record lint > "$T/n2" 2>&1 || { cat "$T/n2"; false; }'

# @S-lessons-004
printf '\n**Cause**: edited later.\n' >> "$L"
check "lint: an edited section whose archive copy differs fails, naming it and sync" \
  '! "$ANT" record lint > "$T/l1" 2>&1 && grep -q "L-003" "$T/l1" && grep -q "ant record sync" "$T/l1"'

# @S-lessons-002 @N-lessons-002
cp "$A" "$T/a-before"
printf '\n## L-004 handwritten\n\nNo row yet.\n' >> "$L"
"$ANT" record sync > "$T/y1" 2>&1
check "sync: the edited text reaches the archive" '[ "$(section "$A" L-003)" = "$(section "$L" L-003)" ] && grep -q "edited later" "$A"'
check "sync: every other archive section is unchanged" '[ "$(section "$A" L-001)" = "$(section "$T/a-before" L-001)" ] && [ "$(section "$A" L-002)" = "$(section "$T/a-before" L-002)" ]'
check "sync: a section with no index row gets one" 'grep -qx "| \*\*L-004\*\* | handwritten | here |" "$L"'
check "sync: lint is green after" '"$ANT" record lint > "$T/y2" 2>&1 || { cat "$T/y2"; false; }'

# @S-lessons-005
# Measured on a real archive 2026-10-22: "[[L-010]](別主動偏離)" is a wikilink
# and a parenthetical, and was rebased as a link.
check "sync: relative links gain one ../ in the archive; http, # and / do not" \
  'section "$A" L-002 | grep -qF "[D-1](../decisions/D-1.md) and [up](../../README.md)" && section "$A" L-002 | grep -qF "[web](https://example.com), [anchor](#x), [root](/abs)" && section "$A" L-002 | grep -qF "[[L-001]](a note)"'

# @S-lessons-003
printf '\nOne more line before moving.\n' >> "$L"
"$ANT" record archive L-004 > "$T/m1" 2>&1
check "archive: the section leaves the loaded file" '! grep -q "^## L-004" "$L"'
check "archive: its index row says archived" 'grep -qx "| \*\*L-004\*\* | handwritten | archived |" "$L"'
check "archive: the archive holds its latest text" 'section "$A" L-004 | grep -q "One more line before moving"'
check "archive: lint is green after" '"$ANT" record lint > "$T/m2" 2>&1 || { cat "$T/m2"; false; }'

# @S-lessons-004: every other kind of drift. "Parsed nothing" is asserted by
# its own message: the per-lesson checks also fire here and say "index" and
# "archive", which hid both checks from their mutants (2026-10-22).
cp "$L" "$T/l-good"; cp "$A" "$T/a-good"
restore() { cp "$T/l-good" "$L"; cp "$T/a-good" "$A"; }
sed 's/^| \*\*L-002\*\* .*//' "$T/l-good" > "$L"
check "lint: a loaded section with no index row fails" '! "$ANT" record lint > "$T/d1" 2>&1 && grep -q "L-002" "$T/d1" && grep -q "ant record sync" "$T/d1"'
restore; sed 's/^| \*\*L-001\*\* | one | archived |/| **L-001** | one | here |/' "$T/l-good" > "$L"
check "lint: a row saying here with no loaded section fails" '! "$ANT" record lint > "$T/d2" 2>&1 && grep -q "L-001" "$T/d2"'
restore; printf '\n## L-001 one\n\nBody of one.\n' >> "$L"
check "lint: a row saying archived whose section is still loaded fails" '! "$ANT" record lint > "$T/d3" 2>&1 && grep -q "L-001" "$T/d3"'
restore; awk '/^## L-001/ { skip = 1 } /^## L-002/ { skip = 0 } !skip' "$T/a-good" > "$A"
check "lint: a row saying archived with no archive section fails" '! "$ANT" record lint > "$T/d4" 2>&1 && grep -q "L-001" "$T/d4"'
restore; sed 's/^| \*\*\(L-[0-9]*\)\*\*/| \1/' "$T/l-good" > "$L"
check "lint: an index it parses nothing from fails" '! "$ANT" record lint > "$T/d5" 2>&1 && grep -q "no index rows parsed" "$T/d5"'
restore; printf '# Archive\n' > "$A"
check "lint: an archive it parses nothing from fails" '! "$ANT" record lint > "$T/d6" 2>&1 && grep -q "no archive sections parsed" "$T/d6"'
restore

# ---------------------------------------------------------------- Enforced by, from the first correction
# @S-lessons-006 @S-lessons-007 @N-lessons-003
E=$(mkrepo enforce)
cd "$E" || exit 2
mkdir -p .ant docs tests
printf 'lessons=docs/LESSONS.md\n' > .ant/config
printf 'guard\n' > tests/guard.test.sh
cat > "$L" <<'EOF2'
# LESSONS

## L-001 old one

No line at all.

## L-002 old two

**Enforced by**: <script / test / guard, or "judgment" when nothing can>
EOF2
git add -A; git commit -q --no-verify -m lessons
"$ANT" record lint > "$T/e0" 2>&1
check "enforce: no list -- lint says Enforced-by is not checked and names grandfather" \
  'grep -q "^ant record lint: OK" <<<"$(tail -n 1 "$T/e0")" && grep -q "ant record grandfather" "$T/e0"'
"$ANT" record grandfather > "$T/e1" 2>&1
check "enforce: grandfather lists every lesson failing the rule, one id per line" \
  '[ -f .ant/lessons-unenforced ] && grep -qx "L-001" .ant/lessons-unenforced && grep -qx "L-002" .ant/lessons-unenforced'
check "enforce: grandfather refuses when the list exists" '! "$ANT" record grandfather > "$T/e2" 2>&1'
check "enforce: the listed lessons pass lint" '"$ANT" record lint > "$T/e3" 2>&1 || { cat "$T/e3"; false; }'
git add -A; git commit -q --no-verify -m list >/dev/null 2>&1
"$ANT" record new lesson "A new correction" > "$T/e4" 2>&1
check "enforce: a new lesson gets an empty Enforced-by line" 'grep -qE "^\*\*Enforced by\*\*: *$" "$L"'
check "enforce: a new lesson fails lint until it names its check" \
  '! "$ANT" record lint > "$T/e5" 2>&1 && grep -q "L-003" "$T/e5"'
cp "$L" "$T/e-new"
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: `tests/guard.test.sh::case_one`|' "$T/e-new" > "$L"
check "enforce: a path that exists passes (::name ignored)" '"$ANT" record lint > "$T/e6" 2>&1 || { cat "$T/e6"; false; }'
sed 's|^\*\*Enforced by\*\*: *$|- Enforced by: tests/guard.test.sh:12|' "$T/e-new" > "$L"
check "enforce: a plain label with a :line suffix passes" '"$ANT" record lint > "$T/e6b" 2>&1 || { cat "$T/e6b"; false; }'
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: tests/nope.test.sh|' "$T/e-new" > "$L"
check "enforce: a path that does not exist fails, naming the id" '! "$ANT" record lint > "$T/e7" 2>&1 && grep -q "L-003" "$T/e7"'
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: judgment: a reviewer must weigh the tone of a message|' "$T/e-new" > "$L"
check "enforce: judgment with a reason passes" '"$ANT" record lint > "$T/e8" 2>&1 || { cat "$T/e8"; false; }'
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: judgment|' "$T/e-new" > "$L"
check "enforce: judgment without a reason fails" '! "$ANT" record lint > "$T/e9" 2>&1 && grep -q "L-003" "$T/e9"'
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: <a test>|' "$T/e-new" > "$L"
check "enforce: a placeholder fails" '! "$ANT" record lint > "$T/e10" 2>&1 && grep -q "L-003" "$T/e10"'
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: tests/guard.test.sh|' "$T/e-new" > "$L"
cp .ant/lessons-unenforced "$T/list"
printf 'L-003\n' >> .ant/lessons-unenforced
check "enforce: an id added to the list fails -- the list only shrinks" \
  '! "$ANT" record lint > "$T/e11" 2>&1 && grep -q "L-003" "$T/e11" && grep -q "only shrinks" "$T/e11"'
cp "$T/list" .ant/lessons-unenforced; printf 'L-077\n' >> .ant/lessons-unenforced
check "enforce: an id no lesson has fails" '! "$ANT" record lint > "$T/e12" 2>&1 && grep -q "L-077" "$T/e12"'
# A listed id HEAD holds whose lesson is gone: named as such, not as an addition.
cp "$T/list" .ant/lessons-unenforced; cp "$L" "$T/l-keep"
awk '/^## L-002/ { skip = 1; next } /^## L-/ { skip = 0 } !skip' "$T/l-keep" > "$L"
check "enforce: a listed id whose lesson is gone fails: remove it from the list" \
  '! "$ANT" record lint > "$T/e12b" 2>&1 && grep -q "L-002: listed in .*no lesson has that id" "$T/e12b"'
cp "$T/l-keep" "$L"
cp "$T/list" .ant/lessons-unenforced
awk '{ print } /^## L-001/ { print ""; print "Enforced by: tests/guard.test.sh" }' "$L" > "$T/l1" && cp "$T/l1" "$L"
check "enforce: a listed lesson that now names its check fails: remove it from the list" \
  '! "$ANT" record lint > "$T/e13" 2>&1 && grep -q "L-001" "$T/e13" && grep -q "remove it from the list" "$T/e13"'
grep -vx L-001 "$T/list" > .ant/lessons-unenforced
check "enforce: removing it from the list is green" '"$ANT" record lint > "$T/e14" 2>&1 || { cat "$T/e14"; false; }'
rm -f .ant/lessons-unenforced
check "enforce: deleting the list HEAD holds fails" '! "$ANT" record lint > "$T/e15" 2>&1 && grep -q "lessons-unenforced: HEAD holds it and it was deleted" "$T/e15"'
check "enforce: lint never edits a lesson body" 'grep -q "^Enforced by: tests/guard.test.sh" "$L" && grep -q "^No line at all." "$L"'
cp "$T/list" .ant/lessons-unenforced; grep -vx L-001 "$T/list" > .ant/lessons-unenforced
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: ../enforce/tests/guard.test.sh|' "$T/e-new" > "$L"
awk '{ print } /^## L-001/ { print ""; print "Enforced by: tests/guard.test.sh" }' "$L" > "$T/l2" && cp "$T/l2" "$L"
check "enforce: a path through .. never counts" '! "$ANT" record lint > "$T/e16" 2>&1 && grep -q "L-003" "$T/e16"'
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: '"$E"'/tests/guard.test.sh|' "$T/e-new" > "$L"
awk '{ print } /^## L-001/ { print ""; print "Enforced by: tests/guard.test.sh" }' "$L" > "$T/l2" && cp "$T/l2" "$L"
check "enforce: an absolute path never counts" '! "$ANT" record lint > "$T/e17" 2>&1 && grep -q "L-003" "$T/e17"'
sed 's|^\*\*Enforced by\*\*: *$|**Enforced by**: tests/guard.test.sh|' "$T/e-new" > "$L"
awk '{ print } /^## L-001/ { print ""; print "Enforced by: tests/guard.test.sh" }' "$L" > "$T/l2" && cp "$T/l2" "$L"
check "enforce: the OK line counts named and listed lessons" \
  '"$ANT" record lint > "$T/e18" 2>&1 && grep -q "Enforced by: 2 named, 1 listed before the rule" <<<"$(tail -n 1 "$T/e18")" || { cat "$T/e18"; false; }'
# ant init writes the list when there is none, and never over one.
I=$(mkrepo enforce-init)
cd "$I" || exit 2
mkdir -p docs; printf '# LESSONS\n\n## L-001 old\n\nNo line.\n' > docs/LESSONS.md
git add -A; git commit -q --no-verify -m lessons
"$ANT" init > "$T/e19" 2>&1
check "enforce: ant init writes the list when there is none" 'grep -qx "L-001" .ant/lessons-unenforced && grep -q "lessons-unenforced" "$T/e19" || { cat "$T/e19"; false; }'
printf '# kept\n' > .ant/lessons-unenforced
"$ANT" init > "$T/e20" 2>&1
check "enforce: ant init never writes over a list" '[ "$(cat .ant/lessons-unenforced)" = "# kept" ]'

# ---------------------------------------------------------------- index only (lessons_loaded=index)
# @S-lessons-008
X=$(mkrepo indexonly)
cd "$X" || exit 2
mkdir -p .ant docs/lessons
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_loaded=index\n' > .ant/config
printf '# LESSONS\n\n| ID | Rule |\n|---|---|\n| L-001 | one |\n' > "$L"
printf '# Archive\n\n## L-001 one\n\nBody of one.\n' > "$A"
git add -A; git commit -q --no-verify -m lessons
check "index only: a plain index passes lint" '"$ANT" record lint > "$T/x0" 2>&1 || { cat "$T/x0"; false; }'
# shellcheck disable=SC2034 # rc is read by the eval'd check below
{ "$ANT" record new lesson "Gates must be one command" > "$T/x1" 2>&1; rc=$?; }
check "index only: new writes the full text to the archive and only a plain index row to the loaded file" \
  '[ "$rc" = 0 ] && ! grep -q "^## L-002" "$L" && [ "$(grep "^| L-" "$L" | tail -1)" = "| L-002 | Gates must be one command |" ] && ! grep -q "\*\*L-" "$L" && section "$A" L-002 | head -1 | grep -q "^## L-002 Gates must be one command (" && section "$A" L-002 | grep -q "^\*\*Enforced by\*\*:" || { cat "$T/x1" "$L" "$A"; false; }'
check "index only: new says where the full text went" 'grep -q "^ant record: L-002 -> $A (full text; index row in $L)" "$T/x1"'
check "index only: lint is green right after" '"$ANT" record lint > "$T/x2" 2>&1 || { cat "$T/x2"; false; }'
# @S-lessons-012
check "index only: lint counts the lessons in the index and the archive" 'last "$T/x2" | grep -q "OK (2 lessons," || { cat "$T/x2"; false; }'
F=$(mkrepo indexfresh)
cd "$F" || exit 2
mkdir -p .ant docs; printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_loaded=index\n' > .ant/config
printf '# LESSONS\n' > "$L"
"$ANT" record new lesson "First" >/dev/null 2>&1
check "index only: a new table is headed | ID | Rule |" \
  '[ "$(grep "^|" "$L")" = "$(printf "| ID | Rule |\n|---|---|\n| L-0001 | First |")" ] || { cat "$L"; false; }'
cd "$X" || exit 2
printf '\n## L-003 loaded\n\nBody.\n' >> "$L"
"$ANT" record sync >/dev/null 2>&1
check "index only: sync gives a loaded text a plain row" 'grep -qx "| L-003 | loaded |" "$L" || { cat "$L"; false; }'
check "index only: lint names a full text in the loaded file, and the way out" \
  '! "$ANT" record lint > "$T/x3" 2>&1 && grep -q "L-003: lessons_loaded=index, and its full text is in $L -- ant record archive L-003" "$T/x3" || { cat "$T/x3"; false; }'
"$ANT" record archive L-003 >/dev/null 2>&1
check "index only: archived, the row stays plain and lint is green again" \
  'grep -qx "| L-003 | loaded |" "$L" && "$ANT" record lint > "$T/x4" 2>&1 || { cat "$T/x4" "$L"; false; }'
check "index only: an archived lesson is counted once" 'last "$T/x4" | grep -q "OK (3 lessons," || { cat "$T/x4"; false; }'
cp "$L" "$T/x-plain"; cp "$A" "$T/x-plain-a"
awk '/^## L-001/ { skip = 1; next } /^## L-/ { skip = 0 } !skip' "$T/x-plain-a" > "$A"
check "index only: lint fails for a plain row whose full text is not in the archive" '! "$ANT" record lint > "$T/x4c" 2>&1 && grep -q "L-001: index says" "$T/x4c" || { cat "$T/x4c"; false; }'
cp "$T/x-plain-a" "$A"
printf 'lessons=docs/LESSONS.md\nlessons_loaded=index\n' > .ant/config
check "index only: lint names lessons_loaded=index without lessons_archive=" \
  '! "$ANT" record lint > "$T/x5" 2>&1 && grep -q "lessons_loaded=index needs lessons_archive=" "$T/x5" || { cat "$T/x5"; false; }'
# @S-lessons-012
# Each part of the count union, alone: a lesson only the archive holds, only
# the index holds, only the loaded file holds.
P=$(mkrepo countparts)
cd "$P" || exit 2
mkdir -p .ant docs/lessons
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_loaded=index\n' > .ant/config
printf '# LESSONS\n\n| ID | Rule |\n|---|---|\n| L-001 | one |\n' > "$L"
printf '# Archive\n\n## L-001 one\n\nBody of one.\n\n## L-002 only archived\n\nBody of two.\n' > "$A"
check "count: a lesson only the archive holds is counted" '"$ANT" record lint > "$T/cp1" 2>&1 && last "$T/cp1" | grep -q "OK (2 lessons," || { cat "$T/cp1"; false; }'
printf 'lessons=docs/LESSONS.md\n' > .ant/config; rm -f "$A"
printf '# LESSONS\n\n| ID | Rule | Where |\n|---|---|---|\n| **L-001** | one | here |\n| **L-003** | only indexed | here |\n\n## L-001 one\n\nBody of one.\n' > "$L"
check "count: a lesson only the index holds is counted" '"$ANT" record lint > "$T/cp2" 2>&1 && last "$T/cp2" | grep -q "OK (2 lessons," || { cat "$T/cp2"; false; }'
printf '# LESSONS\n\n| ID | Rule | Where |\n|---|---|---|\n| **L-001** | one | here |\n\n## L-001 one\n\nBody of one.\n\n## L-004 only loaded\n\nBody of four.\n' > "$L"
check "count: a lesson only the loaded file holds is counted" '"$ANT" record lint > "$T/cp3" 2>&1 && last "$T/cp3" | grep -q "OK (2 lessons," || { cat "$T/cp3"; false; }'
cd "$X" || exit 2
check "index only: new refuses without lessons_archive=, and writes nothing" \
  'cp "$L" "$T/L.before"; ! "$ANT" record new lesson "Three" > "$T/x6" 2>&1 && grep -q "lessons_loaded=index needs lessons_archive=" "$T/x6" && cmp -s "$L" "$T/L.before"'
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_loaded=some\n' > .ant/config
check "index only: lint names a lessons_loaded= that is neither full nor index" \
  '! "$ANT" record lint > "$T/x7" 2>&1 && grep -q "lessons_loaded=some: full or index" "$T/x7" || { cat "$T/x7"; false; }'

# The old form, read and written as it is until migrated.
OF=$(mkrepo oldform)
cd "$OF" || exit 2
mkdir -p .ant docs/lessons
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_labels=here gone\nlessons_loaded=index\n' > .ant/config
printf '# LESSONS\n\n| ID | Rule | Full text |\n|---|---|---|\n| **L-001** | one | gone |\n' > "$L"
printf '# Archive\n\n## L-001 one\n\nBody of one.\n' > "$A"
git add -A; git commit -q --no-verify -m lessons
check "old form: lint reads it and fails naming the migration" \
  '! "$ANT" record lint > "$T/o2" 2>&1 && grep -q "ant record migrate-index" "$T/o2" && ! grep -q "no index rows parsed" "$T/o2" || { cat "$T/o2"; false; }'
"$ANT" record new lesson "Two" > /dev/null 2>&1
check "old form: new writes its row in the old form, so the table never mixes" \
  '[ "$(grep "^| \*\*L-\|^| L-" "$L" | tail -1)" = "| **L-002** | Two | gone |" ] || { cat "$L"; false; }'

# @S-lessons-009 @N-lessons-002
B=$(mkrepo blank)
cd "$B" || exit 2
mkdir -p .ant docs/lessons
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_labels=本檔 封存\nlessons_loaded=index\n' > .ant/config
printf '# LESSONS\n\n| ID | 規則 | 全文 |\n|---|---|---|\n| **L-001** | 一 | 封存 |\n| **L-002** | 二 | 封存 |\n' > "$L"
cat > "$A" <<'EOF3'
# Archive

## L-001 一

根因 one.

**Enforced by**: judgment: tone

---

## L-002 二

Body two, [link](../x.md).
EOF3
git add -A; git commit -q --no-verify -m lessons
cp "$L" "$T/b-l"; cp "$A" "$T/b-a"
# shellcheck disable=SC2034
{ "$ANT" record sync > "$T/b1" 2>&1; brc=$?; }
check "sync, index only, old form: archive and loaded file byte for byte unchanged" \
  '[ "$brc" = 0 ] && cmp -s "$A" "$T/b-a" && cmp -s "$L" "$T/b-l" || { cat "$T/b1"; diff "$T/b-a" "$A"; false; }'
printf '# LESSONS\n\n| ID | Rule |\n|---|---|\n| L-001 | 一 |\n| L-002 | 二 |\n' > "$L"; cp "$L" "$T/b-l2"
"$ANT" record sync > "$T/b2" 2>&1
check "sync, index only, plain form: archive and loaded file byte for byte unchanged" \
  'cmp -s "$A" "$T/b-a" && cmp -s "$L" "$T/b-l2" || { cat "$T/b2"; diff "$T/b-a" "$A"; false; }'
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\n' > .ant/config
printf '# LESSONS\n\nNo lesson here yet.\n' > "$L"
"$ANT" record sync > "$T/b3" 2>&1
check "sync, full mode, no loaded text: the archive is unchanged" 'cmp -s "$A" "$T/b-a" || { cat "$T/b3"; diff "$T/b-a" "$A"; false; }'

# @S-lessons-010
U=$(mkrepo unknown)
cd "$U" || exit 2
mkdir -p .ant docs/lessons
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\n' > .ant/config
printf '# LESSONS\n\n| ID | Rule | Full text |\n|---|---|---|\n| **L-001** | one | here |\n\n## L-001 one\n\nBody.\n' > "$L"
printf '# Archive\n\n## L-001 one\n\nOld body.\n' > "$A"
git add -A; git commit -q --no-verify -m lessons
for args in "sync --check" "lint --fix" "grandfather x" "archive L-001 extra" "new lesson t extra" "new decision t --because" "migrate-index --dry" "sync -- x"; do
  # shellcheck disable=SC2086,SC2034 # word splitting is the point; urc is read by the eval'd check
  { "$ANT" record $args > "$T/u1" 2>&1; urc=$?; }
  check "unknown argument: ant record $args exits 2 naming it, and changes nothing" \
    '[ "$urc" = 2 ] && grep -q "ant record:.*usage\|ant record: new lesson" "$T/u1" && [ -z "$(git status --porcelain)" ] || { echo "rc=$urc"; cat "$T/u1"; git status --porcelain; false; }'
done

# @S-lessons-011
M=$(mkrepo migrate)
cd "$M" || exit 2
mkdir -p .ant docs/lessons
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_labels=本檔 封存\nlessons_loaded=index\n' > .ant/config
cat > "$L" <<'EOF4'
# LESSONS

Intro | with a pipe.

| ID | 規則 | 全文 |
|---|---|---|
| **L-001** | 一 `a \| b` | 封存 |
| **L-002** | 二 | 封存 |

Tail.
EOF4
printf '# Archive\n\n## L-001 一\n\nBody.\n\n## L-002 二\n\nBody.\n' > "$A"
git add -A; git commit -q --no-verify -m lessons
cp "$L" "$T/m-before"
# shellcheck disable=SC2034 # mrc is read by the eval'd check below
{ "$ANT" record migrate-index > "$T/mi1" 2>&1; mrc=$?; }
check "migrate: dry run prints - old / + new for every line, and writes nothing" \
  '[ "$mrc" = 0 ] && cmp -s "$L" "$T/m-before" && grep -qxF -- "- | **L-001** | 一 \`a \\| b\` | 封存 |" "$T/mi1" && grep -qxF -- "+ | L-001 | 一 \`a \\| b\` |" "$T/mi1" && grep -qxF -- "+ | ID | 規則 |" "$T/mi1" && grep -qxF -- "+ |---|---|" "$T/mi1" && grep -q "dry run: 4 line(s) would change -- ant record migrate-index --apply" "$T/mi1" || { cat "$T/mi1"; false; }'
"$ANT" record migrate-index --apply > "$T/mi2" 2>&1
check "migrate: --apply rewrites header, separator and rows; nothing else changes" \
  '[ "$(cat "$L")" = "$(printf "# LESSONS\n\nIntro | with a pipe.\n\n| ID | 規則 |\n|---|---|\n| L-001 | 一 \`a \\\\| b\` |\n| L-002 | 二 |\n\nTail.")" ] || { cat "$L"; false; }'
check "migrate: lint is green after" '"$ANT" record lint > "$T/mi3" 2>&1 || { cat "$T/mi3"; false; }'
"$ANT" record migrate-index > "$T/mi4" 2>&1
check "migrate: an index already plain is nothing to migrate" 'grep -q "nothing to migrate" "$T/mi4"'
cp "$T/m-before" "$L"; sed -i.bak 's/^| \*\*L-002\*\* | 二 | 封存 |/| **L-002** | 二 | 本檔 |/' "$L"; rm -f "$L.bak"; cp "$L" "$T/m-here"
check "migrate: refuses while a row says here, writing nothing" \
  '! "$ANT" record migrate-index --apply > "$T/mi5" 2>&1 && grep -q "L-002.*ant record archive L-002" "$T/mi5" && cmp -s "$L" "$T/m-here" || { cat "$T/mi5"; false; }'
cp "$T/m-before" "$L"
printf 'lessons=docs/LESSONS.md\nlessons_archive=docs/lessons/_archive.md\nlessons_labels=本檔 封存\n' > .ant/config
check "migrate: refuses without lessons_loaded=index, writing nothing" \
  '! "$ANT" record migrate-index --apply > "$T/mi6" 2>&1 && grep -q "lessons_loaded=index" "$T/mi6" && cmp -s "$L" "$T/m-before" || { cat "$T/mi6"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
