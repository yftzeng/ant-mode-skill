#!/usr/bin/env bash
# ant upstream lint | status, against a throwaway copy of the layout.
# shellcheck disable=SC2016 # the check strings are eval'd later
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

U="$T/ant"
mkdir -p "$U/skills/references"
printf 'Rules.\n\nAdapted from pstack'"'"'s `interrogate` (MIT).\n' > "$U/skills/references/review.md"
printf '# ant\n\nInspired by [old-coder](https://github.com/AmazingAng/old-coder).\n' > "$U/README.md"
SHA=0123456789abcdef0123456789abcdef01234567
H=$'local\tsource\trepo\tpath\tcommit\tbasis\trecorded\tlicense'
row1=$'skills/references/review.md\tinterrogate\thttps://github.com/michael-denyer/pstack-claude\tplugins/pstack/skills/interrogate/SKILL.md\t'"$SHA"$'\tinferred\t2026-10-24\tMIT'
row2=$'README.md\told-coder\thttps://github.com/AmazingAng/old-coder\t-\t'"$SHA"$'\tinferred\t2026-10-24\tMIT'
put() { printf '%s\n' "$H" "$@" > "$U/UPSTREAM.tsv"; }
lint() { ANT_UPSTREAM_ROOT="$U" "$ANT" upstream lint > "$T/out" 2>&1; }
export ANT_UPSTREAM_ROOT="$U"

# @S-upstream-001
put "$row1" "$row2"
check "every adapted line has its row: OK with the row count" 'lint && last "$T/out" | grep -qx "ant upstream lint: OK (2 rows)"'
put "$row1"
check "an Inspired-by credit without a row fails, naming file and source" '! lint && grep -q "README.md" "$T/out" && grep -q "old-coder" "$T/out"'
put "$row2"
check "an Adapted-from line without a row fails" '! lint && grep -q "skills/references/review.md" "$T/out"'

# @S-upstream-002
for bad_row in \
  $'skills/references/review.md\tinterrogate\thttps://github.com/x/y\t-\tabc123\tinferred\t2026-10-24\tMIT' \
  $'skills/references/review.md\tinterrogate\thttps://github.com/x/y\t-\t'"$SHA"$'\tguessed\t2026-10-24\tMIT' \
  $'skills/references/review.md\tinterrogate\thttps://github.com/x/y\t-\t'"$SHA"$'\tinferred\t24/10/2026\tMIT' \
  $'skills/references/review.md\tinterrogate\tgit@github.com:x/y\t-\t'"$SHA"$'\tinferred\t2026-10-24\tMIT' \
  $'skills/references/gone.md\tinterrogate\thttps://github.com/x/y\t-\t'"$SHA"$'\tinferred\t2026-10-24\tMIT' \
  $'skills/references/review.md\thillclimb\thttps://github.com/x/y\t-\t'"$SHA"$'\tinferred\t2026-10-24\tMIT' \
  $'skills/references/review.md\tinterrogate\thttps://github.com/x/y'; do
  put "$bad_row" "$row2" "$row1"
  check "a malformed or untrue row fails: ${bad_row:28:40}" '! lint && grep -q "UPSTREAM.tsv" "$T/out"'
done

# @N-upstream-001
rm -f "$U/UPSTREAM.tsv"
check "a missing record fails" '! lint && grep -q "UPSTREAM.tsv" "$T/out"'
printf '%s\n' "$H" > "$U/UPSTREAM.tsv"
check "an empty record fails" '! lint'

# @S-upstream-003
UP="$T/upstream"
git init -q "$UP" && git -C "$UP" config user.email t@example.invalid && git -C "$UP" config user.name t
git -C "$UP" commit -q --allow-empty -m one && OLD="$(git -C "$UP" rev-parse HEAD)"
printf '%s\n' "$H" $'skills/references/review.md\tinterrogate\tfile://'"$UP"$'\t-\t'"$OLD"$'\tinferred\t2026-10-24\tMIT' > "$U/UPSTREAM.tsv"
st() { "$ANT" upstream status "$@" > "$T/st" 2>&1; }
check "an unchanged upstream says so and exits 0" 'st && grep -q "unchanged ${OLD:0:7}" "$T/st"'
git -C "$UP" commit -q --allow-empty -m two && NEW="$(git -C "$UP" rev-parse HEAD)"
check "a moved upstream is named, exit 0 without --strict" 'st && grep -q "moved ${OLD:0:7} -> ${NEW:0:7}" "$T/st"'
check "a moved upstream exits 1 under --strict" 'st --strict; [ $? -eq 1 ]'
printf '%s\n' "$H" $'skills/references/review.md\tinterrogate\thttps://github.com/AmazingAng/old-coder\t-\t'"$OLD"$'\tinferred\t2026-10-24\tMIT' > "$U/UPSTREAM.tsv"
mkdir -p "$T/bin"
printf '#!/usr/bin/env bash\nif [ "$1" = ls-remote ]; then echo "%s\tHEAD"; exit 0; fi\nexec /usr/bin/git "$@"\n' "$NEW" > "$T/bin/git"; chmod +x "$T/bin/git"
check "a GitHub repo gets a compare URL" 'PATH="$T/bin:$PATH" st && grep -qF "https://github.com/AmazingAng/old-coder/compare/$OLD...$NEW" "$T/st"'
printf '%s\n' "$H" $'skills/references/review.md\tinterrogate\tfile://'"$T"$'/nowhere\t-\t'"$OLD"$'\tinferred\t2026-10-24\tMIT' > "$U/UPSTREAM.tsv"
check "an unreachable repo is named and exits 2 under --strict" 'st --strict; rc=$?; [ $rc -eq 2 ] && grep -q "unreachable" "$T/st"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
