#!/usr/bin/env bash
# Every read of a repository path in libexec/ and hooks/ goes through lib.sh
# repo_file, or is listed in test/raw-read.allow with its reason (S-antchup-012).
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
scan() { python3 -I "$HOME_DIR/test/raw-read.py" "$@"; }

# @S-antchup-012
# @N-antchup-005
scan "$HOME_DIR" > "$T/out" 2>&1; rc=$?
check "libexec/ and hooks/: no raw read of a repository path outside repo_file and the allow list, and no stale entry" \
  '[ "$rc" -eq 0 ] || { grep -v "^raw reads" "$T/out" | head -20; false; }'

# The tripwire trips: each of these is a raw read, these are not. The second
# group are the forms review E round 2 found passing (OE2-M4, SE2-M2): a
# "$(...)" operand, grep on any repository path, a wrapper's arguments, an fd
# number before "<", $(< f), cp, tac, nl, git hash-object, and a line that
# also calls repo_file.
for l in 'cat .ant/x' 'x="$(head -1 "$ROOT/.ant/y")"' 'done < "$f"' 'grep -q x "$f"' '. "$ROOT/.ant/env"' 'awk -F"\t" "{print}" "$hl" | strip_unsafe' 'if ! cmp -s "$src" "scripts/$base"; then' \
  'last="$(tail -1 "$(logs_abs)/ant/last-gate")"' "grep -q '^\\.ant/work' .gitignore" 'v="$(timeout 5 cat "$ROOT/.ant/kit-version")"' \
  'repo_file_ok .ant/config && lane="$(cat "$(conf hotfix_lane)")"' 'exec 3< "$ROOT/.ant/queue.md"' \
  'repo_file_ok .ant/config; cat "$ROOT/.ant/other"' 'cp "$ROOT/.ant/secret" "$t"' 'tac "$f"' 'nl "$f"' 'git hash-object "$f"' \
  'cat "$(dirname "$x")/p"' 'x="$(< "$f")"' 'nice -n 15 cat "$f"' 'grep -qf .ant/patterns'; do
  [ "$(scan "$HOME_DIR" --line "$l")" = raw ] || { bad "the scanner calls a raw read clean: $l"; continue; }
  ok "the scanner flags: $l"
done
for l in 'grep -q "$pat" <<<"$t"' 'say_bad "trigger \"$trig\" is not periodic:<days>"' '. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"' \
  'n=$(( a < 3 ))' 'git hash-object --stdin' 'exec 3<&-' 'cut -f1 | sort -t "," -k2,2 | head -n 5' 'cp "$ANT_HOME/VERSION" "$dst"' \
  '_need deps-audit "periodic:<days>" "periodic:[0-9]+"'; do
  [ "$(scan "$HOME_DIR" --line "$l")" = clean ] && ok "the scanner passes: $l" || bad "the scanner flags a line that reads no file: $l"
done

# A new raw read in a copy of the tree fails the check, and names its line;
# so does an allow-list entry that matches nothing any more.
mkdir -p "$T/tree/test"
cp -R "$HOME_DIR/libexec" "$HOME_DIR/hooks" "$HOME_DIR/plugins" "$T/tree/" && cp "$HOME_DIR/test/raw-read.allow" "$T/tree/test/"
printf 'v="$(cat .ant/new-file)"\n' >> "$T/tree/libexec/ant-doctor.sh"
scan "$T/tree" > "$T/planted" 2>&1; rp=$?
check "a raw read added to ant-doctor.sh fails the check, named with its line" \
  '[ "$rp" -eq 1 ] && grep -q "^raw  libexec/ant-doctor.sh:[0-9]*: v=\"\$(cat .ant/new-file)\"" "$T/planted"'

# The five reads of OE2-M4's repro (rv/opus-sec-e2/repro/m4) and the two of
# SE2-M2's (a line that also calls repo_file; cp), appended to ant-doctor.sh:
# each is named with its line.
cp "$HOME_DIR/libexec/ant-doctor.sh" "$T/tree/libexec/"
cat >> "$T/tree/libexec/ant-doctor.sh" <<'X'
last="$(tail -1 "$(logs_abs)/ant/last-gate")"
grep -q '^\.ant/work' .gitignore && echo "  ✓ .ant/work ignored"
v="$(timeout 5 cat "$ROOT/.ant/kit-version")"
repo_file_ok .ant/config && lane="$(cat "$(conf hotfix_lane)")"
exec 3< "$ROOT/.ant/queue.md"
repo_file_ok .ant/config; cat "$ROOT/.ant/other"
cp "$ROOT/.ant/secret" "$t"
X
scan "$T/tree" > "$T/seven" 2>&1; r7=$?
check "the seven reads the round-2 reviews added to ant-doctor.sh each fail the check, named" \
  '[ "$r7" -eq 1 ] && [ "$(grep -c "^raw  libexec/ant-doctor.sh:" "$T/seven")" -eq 7 ] && grep -q "raw reads: 7 unlisted" "$T/seven"'

cp "$HOME_DIR/libexec/ant-doctor.sh" "$T/tree/libexec/"
printf 'libexec/ant-doctor.sh\tcat .ant/gone\tonce read\n' >> "$T/tree/test/raw-read.allow"
scan "$T/tree" > "$T/stale" 2>&1; rs=$?
check "an allow-list entry that matches no read any more fails the check" \
  '[ "$rs" -eq 1 ] && grep -q "^stale raw-read.allow entry .*cat .ant/gone" "$T/stale"'

# @S-review-setup-005
# A repository file piped into a reader that stops early (grep -q, head) dies
# of SIGPIPE under pipefail, and a found key reads as absent. Read it whole.
hits="$(grep -nE 'repo_file[^|]*\|[[:space:]]*grep[[:space:]]+-q' "$HOME_DIR"/libexec/*.sh "$HOME_DIR"/hooks/*.sh 2>/dev/null)"
check "no repo_file is piped into grep -q (SIGPIPE under pipefail reads a found key as absent)" '[ -z "$hits" ] || { printf "%s\n" "$hits"; false; }'
probe="$(grep -cE 'repo_file[^|]*\|[[:space:]]*grep[[:space:]]+-q' <<<'repo_file "$f" | grep -q "^k="')"
check "the scan matches the form it bans" '[ "$probe" = 1 ]'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
