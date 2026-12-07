#!/usr/bin/env bash
# ant record new lesson <title>     append "## L-<next> <title>" to the lessons file
# ant record new decision <title> [--because "<why>"]
#                                   create <decisions>/D-<next>-<slug>.md; refused
#                                   while related decisions exist, until --because
# ant record sync                   copy every loaded lesson into the archive,
#                                   add a missing index row (lessons_archive= set)
# ant record migrate-index [--apply]
#                                   rewrite an old-form index to the plain form
#                                   (lessons_loaded=index); without --apply a dry run
# ant record archive L-<n>          move a lesson's full text out of the loaded
#                                   file; its index row says archived
# ant record lint                   ids unique, lessons file under its cap,
#                                   glossary rows under their character cap, and
#                                   index, loaded file and archive in step, and
#                                   every lesson names its check (Enforced by:)
# ant record new failure <title>    append "## I-<next> <title>" and its five
#                                   empty fields to the failure ledger
# ant record rerun I-<n> --by "<approval>" --outcome still-failing|evolved|now-possible
#                    --note "<what ran, what it showed>" [--check "<new check>"]
#                                   append a dated outcome to an entry; runs nothing
# ant record grandfather            list the lessons written before that rule
#                                   (lessons_unenforced=); the list only shrinks
#
# A split lessons record (lessons_archive=<path>): the loaded file starts with
# an index of every lesson, `| **L-<n>** | <title> | <here|archived> |`
# (lessons_labels= renames the two), and keeps the full text of the "here"
# ones; the archive holds every full text, verbatim but for relative links,
# which gain the path from the archive's directory back. Without
# lessons_archive= there is one file and none of this applies.
#
# lessons_loaded=index (with lessons_archive=; default full) keeps the loaded
# file index-only: new writes the full text straight to the archive and only
# an index row to the loaded file, and lint fails a full text or a "here" row
# in the loaded file (S-lessons-008). Its index takes the plain form
# `| L-<n> | <title> |`: the third column could only ever say archived. An
# index still in the old form is read, written in its own form so a table
# never mixes the two, and failed by lint until `ant record migrate-index`.
#
# Ids are assigned in creation order and never reused: the next id is one past
# the highest ever seen -- in the files now AND in the lessons file's history,
# so an id whose text was removed stays taken. Reused ids shadow each other in
# every lookup by id.
#
# The failure ledger (failures=, default docs/failures.md; failures_max_kb=,
# default 64) keeps what could not be done: per entry the task, the prompt
# and context, the exact check, its observed output and the condition for a
# rerun. It is append-only against HEAD: lint fails an entry that no longer
# starts with every line HEAD's copy has, or that is gone (S-failures-004).
#
# Paths and caps come from .ant/config: lessons, decisions, glossary (space
# separated paths or globs), lessons_max_kb, glossary_row_max, and
# glossary_measure_drop (a string removed before counting, e.g. a relative
# link prefix a split into subdirectories added).
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

lessons="$(conf lessons)";   lessons="${lessons:-docs/LESSONS.md}"
decisions="$(decisions_dir)"
glossary="$(conf glossary)"; glossary="${glossary:-docs/GLOSSARY.md}"
max_kb="$(conf lessons_max_kb)"; max_kb="${max_kb:-64}"
row_max="$(conf glossary_row_max)"; row_max="${row_max:-400}"
drop="$(conf glossary_measure_drop)"
archive="$(conf lessons_archive)"
labels="$(conf lessons_labels)"; labels="${labels:-here archived}"
loaded="$(conf lessons_loaded)"; loaded="${loaded:-full}"
here_l="${labels%% *}"; arch_l="${labels##* }"
unenf="$(conf lessons_unenforced)"; unenf="${unenf:-.ant/lessons-unenforced}"
failures="$(conf failures)"; failures="${failures:-docs/failures.md}"
fmax_kb="$(conf failures_max_kb)"; fmax_kb="${fmax_kb:-64}"
FIELDS=("Task" "Prompt and context" "Check" "Observed" "Rerun when")
OUTCOME_ERE='^- Rerun [0-9]{4}-[0-9]{2}-[0-9]{2} [(]approved: .*[^ ].*[)]: (still-failing|evolved|now-possible) -- .*[^ ]'

# Highest number ever used with <prefix> in the record itself: the lessons
# file (its index lists archived ids too) or the decisions directory's file
# names, as they are now and in their history. Not the whole repo: an invoice
# number "LD-35475891" in a test once became decision D-35475892.
highest() {  # <prefix> <path>
  local ere="(^|[^A-Za-z0-9])$1-[0-9]{3,5}([^0-9]|\$)"
  { if [ -d "$2" ]; then
      ls "$2" 2>/dev/null
      git log --all --format= --name-only -- "$2" 2>/dev/null | sed 's|.*/||'
    else
      cat "$2" 2>/dev/null
      git log --all -p --format= -- "$2" 2>/dev/null
    fi
  } | grep -oE "$ere" | grep -oE "$1-[0-9]+" | sed "s/^$1-0*//" | grep -E '^[0-9]+$' | sort -n | tail -1
}
# The next id keeps the width the record already uses (L-041 -> L-042,
# D-0007 -> D-0008); a record with no ids starts at four digits.
next_id() {
  local h w
  h="$(highest "$1" "$2")"
  w="$({ if [ -d "$2" ]; then ls "$2" 2>/dev/null; else cat "$2" 2>/dev/null; fi; } | grep -oE "$1-[0-9]{3,5}" | head -1 | sed "s/^$1-//")"
  w="${#w}"; [ "$w" -ge 3 ] || w=4
  printf "%s-%0${w}d" "$1" "$(( ${h:-0} + 1 ))"
}
# Decisions whose titles share at least half the new title's words (three
# letters or more), as "<file>: <title line>".
related_decisions() {  # <title>
  [ -d "$decisions" ] || return 0
  local wl n need
  wl="$(mktemp)"
  printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9\n' ' ' | tr ' ' '\n' | grep -E '^[a-z0-9]{3,}$' |
    grep -vxE 'the|and|for|with|from|that|this|when|into|not|are|was' | sort -u > "$wl"
  n="$(wc -l < "$wl" | tr -d ' ')"; need=$(( (n + 1) / 2 )); [ "$need" -ge 1 ] || need=1
  find "$decisions" -name 'D-*.md' -type f | sort | while IFS= read -r f; do
    t="$(head -1 "$f")"
    h="$(awk -v t="$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]')" '{ if (index(t, $0)) h++ } END { print h + 0 }' "$wl")"
    [ "$h" -ge "$need" ] && echo "$f: $t"
  done
  rm -f "$wl"
}
slug() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-//' -e 's/-$//'; }
today="$(date -u +%Y-%m-%d)"

# ---------------------------------------------------------------- split lessons
# One file per lesson in <dir>, named by id: its heading up to the next lesson
# heading, without trailing blank and --- lines. A repeated id: the last wins.
split_sections() {  # <file> <dir>
  mkdir -p "$2"
  [ -f "$1" ] || return 0
  awk -v d="$2" '
    function flush(  i) {
      if (id != "") { while (n > 0 && l[n] ~ /^(---)?[ \t]*$/) n--
        printf "" > (d "/" id); for (i = 1; i <= n; i++) print l[i] > (d "/" id); close(d "/" id) }
      n = 0 }
    /^## L-[0-9]+/ { flush(); match($2, /^L-[0-9]+/); id = substr($2, 1, RLENGTH) }
    id != "" { l[++n] = $0 }
    END { flush() }' "$1"
}
# The path from the archive's directory back to the lessons file's ("../").
rel_prefix() {
  local a l
  a="$(dirname "$archive")/"; l="$(dirname "$lessons")/"
  [ "$a" = "./" ] && a=""; [ "$l" = "./" ] && l=""
  while [ -n "$a" ] && [ -n "$l" ] && [ "${a%%/*}" = "${l%%/*}" ]; do a="${a#*/}"; l="${l#*/}"; done
  printf '%s%s' "$(printf '%s' "$a" | sed 's|[^/]*/|../|g')" "$l"
}
# A section as the archive holds it: relative links rebased; scheme, # and /
# links unchanged, and so is "[[L-1]](a note)": a wikilink, then parentheses.
rebase_links() {  # < section
  awk -v p="$(rel_prefix)" '
    { s = $0; out = ""
      while ((i = index(s, "](")) > 0) {
        wiki = (i > 1 && substr(s, i - 1, 1) == "]")
        out = out substr(s, 1, i + 1); s = substr(s, i + 2)
        if (p != "" && !wiki && s !~ /^[#\/)]/ && s !~ /^[A-Za-z][A-Za-z0-9+.-]*:/) out = out p }
      print out s }'
}
# "<id> <label>" per index row of the loaded file: the old form
# `| **L-<n>** | <title> | <label> |`, and under lessons_loaded=index the plain
# form `| L-<n> | <title> |`, whose label is always the archived one.
OLD_ROW='^\| \*\*L-[0-9]+\*\* \|'
PLAIN_ROW='^\| L-[0-9]+ \|'
index_rows() {
  [ -f "$lessons" ] || return 0
  awk -v h="$here_l" -v a="$arch_l" -v plain="$([ "$loaded" = index ] && echo 1)" '
    /^\| \*\*L-[0-9]+\*\* \|/ { n = split($0, c, "|"); x = c[n - 1]; gsub(/^[ \t]+|[ \t]+$/, "", x)
      if (x != h && x != a) next
      id = $0; sub(/^\| \*\*/, "", id); sub(/\*\*.*/, "", id); print id, x; next }
    plain && /^\| L-[0-9]+ \|/ { print $2, a }' "$lessons"
}
# Old-form index rows in the loaded file (0 when none).
old_rows() { [ -f "$lessons" ] || { echo 0; return; }; grep -cE "$OLD_ROW" "$lessons"; }
# One index row in the form the index uses: plain under lessons_loaded=index
# unless the index is still old-form (S-lessons-008).
index_row() {  # <id> <title> <label>
  if [ "$loaded" = index ] && [ "$(old_rows)" -eq 0 ]; then printf '| %s | %s |\n' "$1" "$2"
  else printf '| **%s** | %s | %s |\n' "$1" "$2" "$3"; fi
}
# The title a heading gives an index row: no id, separator or trailing date.
heading_title() {  # <id> < heading line
  sed -E -e "s/^## $1//" -e 's/^[[:space:]]*([·:：—-][[:space:]]*)?//' \
    -e 's/[[:space:]]*[(（][0-9]{4}-[0-9]{2}-[0-9]{2}[)）][[:space:]]*$//' -e 's/\|/\\|/g'
}
# Copy every loaded lesson into the archive (replacing its section there, or
# appending it), then give every loaded lesson with no index row one. Nothing
# is removed from the archive.
sync_lessons() {
  local w id f
  w="$(mktemp -d)"
  split_sections "$lessons" "$w/here"
  mkdir -p "$w/new"
  for f in "$w"/here/L-*; do
    [ -f "$f" ] || continue
    rebase_links < "$f" > "$w/new/${f##*/}"
  done
  if [ ! -f "$archive" ]; then
    mkdir -p "$(dirname "$archive")"
    printf '# %s archive\n' "$(basename "$lessons")" > "$archive"
  fi
  grep -oE '^## L-[0-9]+' "$lessons" | sed 's/^## //' | awk '!s[$0]++' > "$w/order"
  # S-lessons-009: no loaded text, nothing to copy; the archive is not rewritten.
  if [ -s "$w/order" ]; then
  awk -v d="$w/new" -v of="$w/order" '
    function emit(  i, t, line, f) {
      if (id == "") { for (i = 1; i <= n; i++) print l[i]; n = 0; return }
      f = d "/" id
      if ((getline line < f) > 0) {
        t = n; while (t > 0 && l[t] ~ /^(---)?[ \t]*$/) t--
        print line; while ((getline line < f) > 0) print line; close(f)
        for (i = t + 1; i <= n; i++) print l[i]
        done[id] = 1
      } else for (i = 1; i <= n; i++) print l[i]
      n = 0 }
    BEGIN { while ((getline line < of) > 0) order[++k] = line; close(of) }
    /^## L-[0-9]+/ { emit(); match($2, /^L-[0-9]+/); id = substr($2, 1, RLENGTH) }
    { l[++n] = $0 }
    END { emit()
      for (j = 1; j <= k; j++) if (!(order[j] in done)) {
        f = d "/" order[j]; print ""; while ((getline line < f) > 0) print line; close(f) } }' \
    "$archive" > "$w/archive"
  # N-lessons-002: a section with no loaded text never loses a non-blank line.
  split_sections "$archive" "$w/was"; split_sections "$w/archive" "$w/will"
  for f in "$w"/was/L-*; do
    [ -f "$f" ] || continue
    id="${f##*/}"
    [ -f "$w/new/$id" ] && continue
    if [ "$(grep -c . "$w/will/$id" 2>/dev/null || :)" != "$(grep -c . "$f")" ]; then
      echo "ant record sync: refused -- $id in $archive would change, and $lessons holds no text for it; archive not written" >&2
      rm -rf "$w"; exit 1
    fi
  done
  cat "$w/archive" > "$archive"
  fi
  # Index rows for loaded lessons that have none, after the last row.
  index_rows | cut -d' ' -f1 > "$w/indexed"
  : > "$w/rows"
  while IFS= read -r id; do
    grep -qx "$id" "$w/indexed" && continue
    index_row "$id" "$(grep -m1 -E "^## $id([^0-9]|\$)" "$lessons" | heading_title "$id")" "$here_l" >> "$w/rows"
  done < "$w/order"
  [ ! -s "$w/rows" ] || insert_index_rows "$w/rows"
  rm -rf "$w"
}
# Index rows (a file of them) after the last index row of the loaded file, or
# in a new table before its first lesson (at its end when it has none).
insert_index_rows() {  # <rows file>
  local tmp
  tmp="$(mktemp)"
  local ere="$OLD_ROW" hd="| ID | Rule | Full text |" sep="|---|---|---|"
  if [ "$loaded" = index ]; then ere="$OLD_ROW|$PLAIN_ROW"; [ "$(old_rows)" -gt 0 ] || { hd="| ID | Rule |"; sep="|---|---|"; }; fi
  awk -v rows="$1" -v hd="$hd" -v sep="$sep" -v last="$(grep -nE "$ere" "$lessons" | tail -1 | cut -d: -f1)" '
    function put(  line) { while ((getline line < rows) > 0) print line; close(rows); put_done = 1 }
    last == "" && !put_done && /^## L-[0-9]+/ { print hd; print sep; put(); print "" }
    { print }
    last != "" && NR == last + 0 { put() }
    END { if (!put_done) { print ""; print hd; print sep; put() } }' \
    "$lessons" > "$tmp"
  cat "$tmp" > "$lessons"
  rm -f "$tmp"
}
# S-lessons-006: every lesson, loaded or archived, one file per id in <dir>/all
# (the loaded copy wins).
all_sections() {  # <dir>
  split_sections "$lessons" "$1/here"
  if [ -n "$archive" ]; then split_sections "$archive" "$1/arch"; else mkdir -p "$1/arch"; fi
  mkdir -p "$1/all"
  find "$1/arch" "$1/here" -type f -name 'L-*' | while IFS= read -r f; do cat "$f" > "$1/all/${f##*/}"; done
}
# What is wrong with a lesson's "Enforced by:" line, or nothing: it names a
# file that exists here (a "::<name>" or ":<line>" suffix and backticks
# ignored; never an absolute path or one through ..), or "judgment: <why>".
# Whether that check really sees the rule is review (N-lessons-003).
enforce_problem() {  # <lesson file>
  local line v lc r tok p
  local -a toks=()
  line="$(grep -m1 -E '^(- )?(\*\*)?Enforced by(\*\*)?:' "$1")"
  [ -n "$line" ] || { echo 'no "Enforced by:" line -- name the test, guard or lint that enforces it, or "judgment: <why>"'; return; }
  v="$(printf '%s' "$line" | sed -E 's/^(- )?(\*\*)?Enforced by(\*\*)?:(\*\*)?[[:space:]]*//; s/[[:space:]]+$//')"
  [ -n "$v" ] || { echo '"Enforced by:" is empty -- name the check, or "judgment: <why>"'; return; }
  case "$v" in "<"*) echo '"Enforced by:" is still the placeholder'; return ;; esac
  lc="$(printf '%s' "$v" | tr '[:upper:]' '[:lower:]')"
  case "$lc" in
    judgment*)
      r="${v:8}"
      case "$r" in :*) r="${r#:}"; [ -n "${r//[[:space:]]/}" ] && return ;; esac
      echo '"judgment" names no reason -- "Enforced by: judgment: <why it cannot be mechanised>"'; return ;;
  esac
  read -r -a toks <<<"$(printf '%s' "$v" | tr '`,;()[]' '       ')"
  for tok in ${toks[@]+"${toks[@]}"}; do
    p="${tok%%::*}"; p="$(printf '%s' "$p" | sed -E 's/:[0-9]+$//; s/[.:]+$//')"
    case "$p" in ""|/*|..|../*|*/..|*/../*) continue ;; esac
    [ -f "$p" ] && return
  done
  echo "\"Enforced by:\" names no file that exists ($(printf '%s' "$v" | cut -c1-80))"
}
# ---------------------------------------------------------------- failure ledger
# One file per entry in <dir>, named by id, without trailing blank lines.
split_failures() {  # <file> <dir>
  mkdir -p "$2"
  [ -f "$1" ] || return 0
  awk -v d="$2" '
    function flush(  i) {
      if (id != "") { while (n > 0 && l[n] ~ /^[ \t]*$/) n--
        printf "" > (d "/" id); for (i = 1; i <= n; i++) print l[i] > (d "/" id); close(d "/" id) }
      n = 0 }
    /^## I-[0-9]+/ { flush(); match($2, /^I-[0-9]+/); id = substr($2, 1, RLENGTH) }
    id != "" { l[++n] = $0 }
    END { flush() }' "$1"
}
# What is wrong with one entry: empty fields, outcome lines not in rerun's form.
failure_problems() {  # <entry file> <id>
  local f v
  for f in "${FIELDS[@]}"; do
    v="$(grep -m1 -F -- "- $f:" "$1" | sed "s/^- $f://; s/[[:space:]]//g")"
    [ -n "$v" ] || echo "$2: \"$f\" is empty -- the ledger keeps the task, prompt and context, check, observed output and rerun condition"
  done
  awk -v ere="$OUTCOME_ERE" -v id="$2" '
    pend { if ($0 !~ /^  - New check: .*[^ ]/) print id ": evolved names no new check -- ant record rerun --check"; pend = 0 }
    /^- Rerun/ && !/^- Rerun when:/ { if ($0 !~ ere) print id ": an outcome line not in the form ant record rerun writes: " substr($0, 1, 60)
                 else if ($0 ~ /[)]: evolved -- /) pend = 1 }
    END { if (pend) print id ": evolved names no new check -- ant record rerun --check" }' "$1"
}
list_ids() { sed -nE 's/^[[:space:]]*(L-[0-9]+)[[:space:]]*$/\1/p'; }
need_archive() {
  [ -n "$archive" ] || { echo "ant record: $1 needs lessons_archive= in .ant/config" >&2; exit 2; }
}

usage() { echo "ant record: new lesson|decision|failure <title> | rerun I-<n> | grandfather | sync | archive L-<n> | migrate-index [--apply] | lint" >&2; exit 2; }
# S-lessons-010: an argument a subcommand does not take is refused before
# anything runs; `sync --check` once ran a real sync.
extra=""
case "${1:-}" in
  sync|lint|grandfather) [ $# -le 1 ] || extra="$2" ;;
  archive) [ $# -le 2 ] || extra="$3" ;;
  migrate-index) if [ $# -ge 2 ] && [ "$2" != --apply ]; then extra="$2"; elif [ $# -gt 2 ]; then extra="$3"; fi ;;
  new)
    case "${2:-}" in
      lesson|failure) [ $# -le 3 ] || extra="$4" ;;
      decision) if [ $# -gt 3 ]; then
                  if [ "$4" != --because ]; then extra="$4"
                  elif [ $# -lt 5 ] || [ -z "${5//[[:space:]]/}" ]; then extra="--because (needs \"<why>\")"
                  elif [ $# -gt 5 ]; then extra="$6"; fi
                fi ;;
    esac ;;
esac
[ -z "$extra" ] || { echo "ant record ${1}: unknown argument '$extra'" >&2; usage; }

case "${1:-} ${2:-}" in
  "new lesson")
    title="${3:-}"; [ -n "$title" ] || { echo "ant record: a title is required" >&2; exit 2; }
    if [ "$loaded" = index ]; then  # S-lessons-008: the full text to the archive, a row to the loaded file
      [ -n "$archive" ] || { echo "ant record: lessons_loaded=index needs lessons_archive= in .ant/config (the full texts go there)" >&2; exit 2; }
      id="$(next_id L "$lessons")"
      if [ ! -f "$archive" ]; then mkdir -p "$(dirname "$archive")"; printf '# %s archive\n' "$(basename "$lessons")" > "$archive"; fi
      printf '\n## %s %s (%s)\n\n**Cause**: \n\n**Rule**: \n\n**Enforced by**: \n' "$id" "$title" "$today" >> "$archive"
      mkdir -p "$(dirname "$lessons")"; [ -f "$lessons" ] || printf '# %s\n' "$(basename "$lessons" .md)" > "$lessons"
      rows="$(mktemp)"
      index_row "$id" "$(printf '%s' "$title" | tr '|' '/')" "$arch_l" > "$rows"
      insert_index_rows "$rows"; rm -f "$rows"
      echo "ant record: $id -> $archive (full text; index row in $lessons)"
      exit 0
    fi
    id="$(next_id L "$lessons")"
    mkdir -p "$(dirname "$lessons")"
    printf '\n## %s %s (%s)\n\n**Cause**: \n\n**Rule**: \n\n**Enforced by**: \n' \
      "$id" "$title" "$today" >> "$lessons"
    if [ -n "$archive" ]; then
      sync_lessons
      echo "ant record: $id -> $lessons (index row, archive copy in $archive)"
    else
      echo "ant record: $id -> $lessons"
    fi
    ;;
  "grandfather "*)
    # S-lessons-007. ant init runs this in a clone, whose config names both
    # files (S-antchup-012, review E r2 OE2-H1): the lessons are read through
    # repo_file, and the list is written -- its directory made -- only where
    # repo_write_ok holds; never through a link, never out of the checkout.
    if [ -e "$unenf" ]; then echo "ant record grandfather: refused -- $unenf exists; the list only shrinks"; exit 1; fi
    w="$(mktemp -d)"
    for v in lessons archive; do
      [ -n "${!v}" ] || continue
      grc=0; repo_file "${!v}" > "$w/in-$v" || grc=$?
      [ "$grc" -ne 2 ] || { rm -rf "$w"; echo "ant record grandfather: ${!v} $REPO_FILE_NOTREAD -- $unenf not written"; exit 1; }
      printf -v "$v" '%s' "$w/in-$v"
    done
    all_sections "$w"
    repo_mkdir "$(dirname "$unenf")" && repo_write_ok "$unenf" \
      || { rm -rf "$w"; echo "ant record grandfather: $unenf is a link, not a regular file, or outside this repository -- not written"; exit 1; }
    { echo "# Lessons written before a lesson had to name its check (ant record grandfather, $today)."
      echo "# One id per line. The list only shrinks: ant record lint fails an id added here."
      for f in "$w"/all/L-*; do [ -f "$f" ] || continue; [ -z "$(enforce_problem "$f")" ] || echo "${f##*/}"; done | sort -t- -k2,2n
    } > "$unenf"
    rm -rf "$w"
    echo "ant record grandfather: OK ($(grep -c '^L-' "$unenf") lesson(s) listed in $unenf)"
    ;;
  "sync "*)
    need_archive sync
    [ -f "$lessons" ] || { echo "ant record: no $lessons" >&2; exit 2; }
    sync_lessons
    echo "ant record sync: OK ($(index_rows | wc -l | tr -d ' ') index rows, archive $archive)"
    ;;
  "archive "*)
    need_archive archive
    id="${2:-}"
    printf '%s' "$id" | grep -qE '^L-[0-9]+$' || { echo "ant record: archive L-<n>" >&2; exit 2; }
    grep -qE "^## $id([^0-9]|\$)" "$lessons" 2>/dev/null || { echo "ant record: $id has no full text in $lessons" >&2; exit 1; }
    sync_lessons
    w="$(mktemp)"
    awk -v id="$id" -v a="$arch_l" '
      /^## L-[0-9]+/ { match($2, /^L-[0-9]+/); skip = (substr($2, 1, RLENGTH) == id) }
      skip { next }
      index($0, "| **" id "** |") == 1 { n = split($0, c, "|"); x = c[n - 1]; sub(/[^ \t].*[^ \t]|[^ \t]/, a, x); c[n - 1] = x
        line = c[1]; for (i = 2; i <= n; i++) line = line "|" c[i]; print line; next }
      { print }' "$lessons" > "$w"
    cat "$w" > "$lessons"; rm -f "$w"
    echo "ant record archive: $id -> $archive"
    ;;
  "migrate-index "*)
    # S-lessons-011
    if [ "$loaded" != index ]; then
      echo "ant record migrate-index: refused -- needs lessons_loaded=index; without it the third column says where each full text is" >&2; exit 1
    fi
    [ -f "$lessons" ] || { echo "ant record: no $lessons" >&2; exit 2; }
    here_ids="$(index_rows | awk -v h="$here_l" '$2 == h { print $1 }' | tr '\n' ' ')"
    if [ -n "$here_ids" ]; then
      for id in $here_ids; do echo "  ✗ $id: its index row says $here_l -- ant record archive $id first" >&2; done
      echo "ant record migrate-index: refused -- $lessons not written" >&2; exit 1
    fi
    w="$(mktemp -d)"
    awk -v a="$arch_l" -v out="$w/new" -v ch="$w/changes" '
      function drop_last(s) { sub(/\|[^|]*\|[ \t]*$/, "|", s); return s }
      function conv(s,  x, n, c) {
        if (s !~ /^\| \*\*L-[0-9]+\*\* \|/) return s
        n = split(s, c, "|"); x = c[n - 1]; gsub(/^[ \t]+|[ \t]+$/, "", x)
        if (x != a) return s
        s = drop_last(s); match(s, /^\| \*\*L-[0-9]+\*\*/)
        return "| " substr(s, 5, RLENGTH - 6) substr(s, RLENGTH + 1) }
      function flush(  i, any, nl) {
        any = 0
        for (i = 1; i <= m; i++) { nb[i] = conv(b[i]); if (nb[i] != b[i]) any = 1 }
        if (any) { nb[1] = drop_last(b[1]); if (m >= 2 && b[2] ~ /^\|[ :|-]+$/) nb[2] = drop_last(b[2]) }
        for (i = 1; i <= m; i++) {
          print nb[i] > out
          if (nb[i] != b[i]) { print "- " b[i] > ch; print "+ " nb[i] > ch } }
        m = 0 }
      /^\|/ { b[++m] = $0; next }
      { flush(); print > out }
      END { flush(); printf "" > out; printf "" > ch }' "$lessons"
    cat "$w/changes"
    k=$(( $(wc -l < "$w/changes") / 2 ))
    if [ "$k" -eq 0 ]; then echo "ant record migrate-index: nothing to migrate ($lessons is in the plain form)"
    elif [ "${2:-}" = --apply ]; then
      cat "$w/new" > "$lessons"
      echo "ant record migrate-index: OK ($k line(s) rewritten in $lessons)"
    else echo "ant record migrate-index: dry run: $k line(s) would change -- ant record migrate-index --apply"; fi
    rm -rf "$w"
    ;;
  "new failure")
    title="${3:-}"; [ -n "$title" ] || { echo "ant record: a title is required" >&2; exit 2; }
    id="$(next_id I "$failures")"
    mkdir -p "$(dirname "$failures")"
    [ -f "$failures" ] || printf '# Failures\n\nWhat could not be done, append-only: ant record new failure, ant record rerun.\n' > "$failures"
    { printf '\n## %s %s (%s)\n\n' "$id" "$title" "$today"; for f in "${FIELDS[@]}"; do printf -- '- %s:\n' "$f"; done; } >> "$failures"
    echo "ant record: $id -> $failures (fill in the five fields before the commit)"
    ;;
  "rerun "*)
    id="${2:-}"; shift 2
    by="" outcome="" note="" newcheck=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --by) by="${2:-}" ;; --outcome) outcome="${2:-}" ;; --note) note="${2:-}" ;; --check) newcheck="${2:-}" ;;
        *) echo "ant record rerun: unknown argument '$1'" >&2; exit 2 ;;
      esac
      shift 2 || { echo "ant record rerun: $1 needs a value" >&2; exit 2; }
    done
    one() { printf '%s' "$1" | tr '\n\r' '  '; }
    [[ "$id" =~ ^I-[0-9]+$ ]] || { echo "ant record rerun: I-<n> first" >&2; exit 2; }
    [ -n "${by//[[:space:]]/}" ] || { echo "ant record rerun: --by \"<the words that approved it>\" is required -- a rerun is never automatic" >&2; exit 2; }
    case "$outcome" in still-failing|evolved|now-possible) ;; *) echo "ant record rerun: --outcome still-failing|evolved|now-possible" >&2; exit 2 ;; esac
    [ -n "${note//[[:space:]]/}" ] || { echo "ant record rerun: --note \"<what ran and what it showed>\" is required" >&2; exit 2; }
    [ "$outcome" != evolved ] || [ -n "${newcheck//[[:space:]]/}" ] || { echo "ant record rerun: evolved needs --check \"<the new check>\"; the original stays beside it" >&2; exit 2; }
    grep -qE "^## $id([^0-9]|\$)" "$failures" 2>/dev/null || { echo "ant record rerun: no entry $id in $failures" >&2; exit 2; }
    add="$(mktemp)"
    printf -- '- Rerun %s (approved: %s): %s -- %s\n' "$today" "$(one "$by")" "$outcome" "$(one "$note")" > "$add"
    [ "$outcome" != evolved ] || printf -- '  - New check: %s\n' "$(one "$newcheck")" >> "$add"
    # After the entry's last line that is not blank: before the next entry.
    end="$(awk -v id="$id" '/^## I-[0-9]+/ { match($2, /^I-[0-9]+/); on = (substr($2, 1, RLENGTH) == id) } on && $0 !~ /^[ \t]*$/ { e = NR } END { print e }' "$failures")"
    w="$(mktemp)"
    awk -v e="$end" -v add="$add" '{ print } NR == e + 0 { while ((getline l < add) > 0) print l }' "$failures" > "$w"
    cat "$w" > "$failures"; rm -f "$w" "$add"
    echo "ant record rerun: $id $outcome -> $failures"
    ;;
  "new decision")
    title="${3:-}"; [ -n "$title" ] || { echo "ant record: a title is required" >&2; exit 2; }
    because=""
    [ "${4:-}" = "--because" ] && because="${5:-}"
    related="$(related_decisions "$title")"
    if [ -n "$related" ] && [ -z "$because" ]; then
      echo "  related decisions -- extend or supersede one of these if it fits:"
      printf '%s\n' "$related" | sed 's/^/    /'
      echo "ant record: refused -- related decisions exist; to record a new one anyway: --because \"<why none of them covers it>\""
      exit 1
    fi
    id="$(next_id D "$decisions")"
    f="$decisions/$id-$(slug "$title").md"
    mkdir -p "$decisions"
    printf '# %s %s\n\n| | |\n|---|---|\n| Status | proposed |\n| Decided | %s |\n| Features | |\n| Glossary term | |\n| Authority | |\n| Guard | |\n| Migration | |\n| Related | |\n\n## Decision\n\n## Why not the alternative\n\n## Deliberately not done\n' \
      "$id" "$title" "$today" > "$f"
    [ -z "$because" ] || printf '\n## Why a new record\n\n%s\n' "$because" >> "$f"
    echo "ant record: $id -> $f"
    ;;
  "lint "*)
    problems=0
    say_bad() { echo "  ✗ $*"; problems=$((problems + 1)); }
    nl=0 nd=0 ng=0
    # S-lessons-012
    ids_here="" ids_arch=""
    [ ! -f "$lessons" ] || ids_here="$(grep -oE '^## L-[0-9]+' "$lessons" | sed 's/^## //')"
    ids_index="$(index_rows | cut -d' ' -f1)"
    [ -z "$archive" ] || [ ! -f "$archive" ] || ids_arch="$(grep -oE '^## L-[0-9]+' "$archive" | sed 's/^## //')"
    nl="$(printf '%s\n' "$ids_here" "$ids_index" "$ids_arch" | awk 'NF' | sort -u | wc -l | tr -d " ")"
    if [ -f "$lessons" ]; then
      dup="$(grep -oE '^## L-[0-9]+' "$lessons" | sort | uniq -d | sed 's/^## //' | tr '\n' ' ')"
      [ -z "$dup" ] || say_bad "$lessons: lesson id used twice: $dup"
      kb=$(( $(wc -c < "$lessons") / 1024 ))
      [ "$kb" -le "$max_kb" ] || say_bad "$lessons is ${kb} KB, cap ${max_kb} KB -- archive the entries that only bite in one subsystem"
    fi
    # S-lessons-008
    case "$loaded" in full|index) ;; *) say_bad "lessons_loaded=$loaded: full or index" ;; esac
    if [ "$loaded" = index ]; then
      if [ -z "$archive" ]; then say_bad "lessons_loaded=index needs lessons_archive= (the full texts go there)"
      elif [ -f "$lessons" ]; then
        for id in $(grep -oE '^## L-[0-9]+' "$lessons" | sed 's/^## //' | awk '!s[$0]++'); do
          say_bad "$id: lessons_loaded=index, and its full text is in $lessons -- ant record archive $id"
        done
        while read -r id where; do
          [ "$where" != "$here_l" ] || say_bad "$id: lessons_loaded=index, and its index row says $here_l -- ant record archive $id"
        done < <(index_rows)
        no="$(old_rows)"
        [ "$no" -eq 0 ] || say_bad "$lessons: $no index row(s) in the old form | **L-<n>** | <title> | <label> | -- ant record migrate-index (a dry run), then ant record migrate-index --apply"
      fi
    fi
    if [ -n "$archive" ] && [ -f "$lessons" ]; then
      w="$(mktemp -d)"
      split_sections "$lessons" "$w/here"; split_sections "$archive" "$w/arch"
      index_rows > "$w/index"
      ni="$(wc -l < "$w/index" | tr -d ' ')"
      na="$(find "$w/arch" -type f | wc -l | tr -d ' ')"
      # Parsing nothing passes like a clean record does: the format moved.
      if [ "$ni" -eq 0 ]; then
        if [ "$loaded" = index ]; then say_bad "$lessons: no index rows parsed (| L-<n> | <title> |)"
        else say_bad "$lessons: no index rows parsed (| **L-<n>** | <title> | $here_l|$arch_l |)"; fi
      elif [ "$na" -eq 0 ]; then say_bad "$archive: no archive sections parsed (## L-<n>)"
      else
        while read -r id where; do
          if [ "$where" = "$here_l" ] && [ ! -f "$w/here/$id" ]; then say_bad "$id: index says $here_l, $lessons has no full text"; fi
          if [ "$where" = "$arch_l" ] && [ -f "$w/here/$id" ]; then say_bad "$id: index says $arch_l, its full text is still in $lessons -- ant record archive $id"; fi
          if [ "$where" = "$arch_l" ] && [ ! -f "$w/arch/$id" ]; then say_bad "$id: index says $arch_l, $archive has no full text"; fi
        done < "$w/index"
        for f in "$w"/here/L-*; do
          [ -f "$f" ] || continue
          id="${f##*/}"
          grep -q "^$id " "$w/index" || say_bad "$id: full text in $lessons, no index row -- ant record sync"
          rebase_links < "$f" > "$w/want"
          cmp -s "$w/want" "$w/arch/$id" 2>/dev/null || say_bad "$id: the archive copy differs from $lessons -- ant record sync"
        done
      fi
      rm -rf "$w"
    fi
    # S-lessons-006 S-lessons-007
    ne=0 nu=0 enf_note=""
    head_list="$(git show "HEAD:$unenf" 2>/dev/null)"; head_has=$?
    if [ ! -f "$unenf" ] && [ "$head_has" -ne 0 ]; then
      enf_note="Enforced-by not checked: no $unenf -- ant record grandfather lists the lessons written before the rule"
      echo "  - $enf_note"
    else
      if [ -f "$unenf" ]; then listed="$(list_ids < "$unenf")"
      else say_bad "$unenf: HEAD holds it and it was deleted -- the list only shrinks"; listed="$(list_ids <<<"$head_list")"; fi
      w="$(mktemp -d)"; all_sections "$w"
      if [ "$head_has" -eq 0 ]; then
        for id in $listed; do
          grep -qx "$id" <<<"$(list_ids <<<"$head_list")" || say_bad "$id: added to $unenf -- the list only shrinks; name its check in the lesson instead"
        done
      fi
      for id in $listed; do
        if [ ! -f "$w/all/$id" ]; then say_bad "$id: listed in $unenf, but no lesson has that id -- remove it from the list"
        elif [ -z "$(enforce_problem "$w/all/$id")" ]; then say_bad "$id now names its check -- remove it from the list ($unenf)"
        fi
      done
      for f in "$w"/all/L-*; do
        [ -f "$f" ] || continue
        id="${f##*/}"
        if grep -qx "$id" <<<"$listed"; then nu=$((nu + 1)); continue; fi
        why="$(enforce_problem "$f")"
        if [ -n "$why" ]; then say_bad "$id: $why"; else ne=$((ne + 1)); fi
      done
      rm -rf "$w"
    fi
    nf=0
    if [ -f "$failures" ]; then
      nf="$(grep -cE '^## I-[0-9]+' "$failures")"
      dup="$(grep -oE '^## I-[0-9]+' "$failures" | sort | uniq -d | sed 's/^## //' | tr '\n' ' ')"
      [ -z "$dup" ] || say_bad "$failures: failure id used twice: $dup"
      kb=$(( $(wc -c < "$failures") / 1024 ))
      [ "$kb" -le "$fmax_kb" ] || say_bad "$failures is ${kb} KB, cap ${fmax_kb} KB -- move the entries whose rerun condition can no longer change to an archive file"
      w="$(mktemp -d)"
      split_failures "$failures" "$w/now"
      for f in "$w"/now/I-*; do [ -f "$f" ] || continue; while IFS= read -r p; do say_bad "$p"; done < <(failure_problems "$f" "${f##*/}"); done
      # S-failures-004: against HEAD's copy, every entry only grows at its end.
      if git cat-file -e "HEAD:$failures" 2>/dev/null; then
        git show "HEAD:$failures" > "$w/head.md" 2>/dev/null
        split_failures "$w/head.md" "$w/head"
        for f in "$w"/head/I-*; do
          [ -f "$f" ] || continue
          id="${f##*/}"
          if [ ! -f "$w/now/$id" ] || ! head -n "$(wc -l < "$f")" "$w/now/$id" | cmp -s - "$f"; then
            say_bad "$id: rewrites or deletes what HEAD holds -- the ledger is append-only: ant record rerun appends an outcome"
          fi
        done
      fi
      rm -rf "$w"
    fi
    if [ -d "$decisions" ]; then
      nd="$(find "$decisions" -name 'D-[0-9]*.md' | wc -l | tr -d ' ')"
      dup="$(find "$decisions" -name 'D-[0-9]*.md' -exec basename {} \; | grep -oE '^D-[0-9]+' | sort | uniq -d | tr '\n' ' ')"
      [ -z "$dup" ] || say_bad "$decisions: decision id used twice: $dup"
    fi
    # Characters, not bytes: a CJK character is 3 bytes. wc -m counts
    # characters only under a UTF-8 locale, so find one and prove it works.
    loc=""
    for l in C.UTF-8 en_US.UTF-8 UTF-8; do
      [ "$(printf '字' | LC_ALL=$l wc -m 2>/dev/null | tr -d ' ')" = 1 ] && { loc=$l; break; }
    done
    for g in $glossary; do
      [ -f "$g" ] || continue
      if [ -z "$loc" ]; then echo "  - glossary row cap SKIPPED: no UTF-8 locale here"; break; fi
      while IFS= read -r row; do
        case "$row" in "| Term "*|"|---"*|"| ---"*) continue ;; esac
        # Cells are trimmed and an escaped \| stays inside its cell; the
        # repo may name a string to drop before counting (glossary_measure_drop).
        # (\: is the same length as \|, so the count is unchanged.)
        r="$(printf '%s' "$row" | sed 's/\\|/\\:/g')"
        [ -n "$drop" ] && r="$(printf '%s' "$r" | awk -v d="$drop" '{ while ((i = index($0, d)) > 0) $0 = substr($0, 1, i - 1) substr($0, i + length(d)); print }')"
        def="$(printf '%s' "$r" | cut -d'|' -f3 | sed 's/^ *//; s/ *$//')"
        ctx="$(printf '%s' "$r" | cut -d'|' -f4 | sed 's/^ *//; s/ *$//')"
        n=$(printf '%s%s' "$def" "$ctx" | LC_ALL=$loc wc -m | tr -d ' ')
        ng=$((ng + 1))
        [ "$n" -le "$row_max" ] || say_bad "$g: row $(printf '%s' "$row" | cut -d'|' -f2 | sed 's/^ *//; s/ *$//') is $n characters, cap $row_max -- the rest is an ADR"
      done < <(grep -E '^\| ' "$g")
    done
    enf_sum=""; [ -n "$enf_note" ] || enf_sum="; Enforced by: $ne named, $nu listed before the rule"
    if [ "$problems" -eq 0 ]; then echo "ant record lint: OK ($nl lessons, $nd decisions, $ng glossary rows, $nf failures$enf_sum)"
    else echo "ant record lint: $problems problem(s)"; exit 1; fi
    ;;
  *) usage ;;
esac
