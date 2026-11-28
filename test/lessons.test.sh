#!/usr/bin/env bash
# The lessons record split in two: an index plus the loaded full text in one
# file, every full text in an archive. `ant record` keeps them in step.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(mktemp -d)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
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

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
