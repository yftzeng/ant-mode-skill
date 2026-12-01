#!/usr/bin/env bash
# Every read of a repository path in libexec/ and hooks/ goes through lib.sh
# repo_file, or is listed in test/raw-read.allow with its reason (S-antchup-012).
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
scan() { python3 -I "$HOME_DIR/test/raw-read.py" "$@"; }

# @S-antchup-012
# @N-antchup-005
scan "$HOME_DIR" > "$T/out" 2>&1; rc=$?
check "libexec/ and hooks/: no raw read of a repository path outside repo_file and the allow list, and no stale entry" \
  '[ "$rc" -eq 0 ] || { grep -v "^raw reads" "$T/out" | head -20; false; }'

# The tripwire trips: each of these is a raw read, these two are not.
for l in 'cat .ant/x' 'x="$(head -1 "$ROOT/.ant/y")"' 'done < "$f"' 'grep -q x "$f"' '. "$ROOT/.ant/env"' 'awk -F"\t" "{print}" "$hl" | strip_unsafe' 'if ! cmp -s "$src" "scripts/$base"; then'; do
  [ "$(scan "$HOME_DIR" --line "$l")" = raw ] || { bad "the scanner calls a raw read clean: $l"; continue; }
  ok "the scanner flags: $l"
done
for l in 'grep -q "$pat" <<<"$t"' 'say_bad "trigger \"$trig\" is not periodic:<days>"'; do
  [ "$(scan "$HOME_DIR" --line "$l")" = clean ] && ok "the scanner passes: $l" || bad "the scanner flags a line that reads no file: $l"
done

# A new raw read in a copy of the tree fails the check, and names its line;
# so does an allow-list entry that matches nothing any more.
mkdir -p "$T/tree/test"
cp -R "$HOME_DIR/libexec" "$HOME_DIR/hooks" "$T/tree/" && cp "$HOME_DIR/test/raw-read.allow" "$T/tree/test/"
printf 'v="$(cat .ant/new-file)"\n' >> "$T/tree/libexec/ant-doctor.sh"
scan "$T/tree" > "$T/planted" 2>&1; rp=$?
check "a raw read added to ant-doctor.sh fails the check, named with its line" \
  '[ "$rp" -eq 1 ] && grep -q "^raw  libexec/ant-doctor.sh:[0-9]*: v=\"\$(cat .ant/new-file)\"" "$T/planted"'
cp "$HOME_DIR/libexec/ant-doctor.sh" "$T/tree/libexec/"
printf 'libexec/ant-doctor.sh\tcat .ant/gone\tonce read\n' >> "$T/tree/test/raw-read.allow"
scan "$T/tree" > "$T/stale" 2>&1; rs=$?
check "an allow-list entry that matches no read any more fails the check" \
  '[ "$rs" -eq 1 ] && grep -q "^stale raw-read.allow entry .*cat .ant/gone" "$T/stale"'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
