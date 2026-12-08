#!/usr/bin/env bash
# ant verdict tree | record | check | prune, in a scratch git repo. No network.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n     %s\n' "$1" "$2"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
yes() { if out="$("${@:2}" 2>&1)"; then ok "$1"; else bad "$1" "rc=$? $out"; fi; }
no()  { if out="$("${@:2}" 2>&1)"; then bad "$1" "rc=0 $out"; else ok "$1"; fi; }
has() { if [[ "$out" == *"$2"* ]]; then ok "$1"; else bad "$1" "$out"; fi; }
V() { "$ANT" verdict "$@"; }

cd "$TMP" || exit 2
git init -q -b main r && cd r || exit 2
git config user.email t@example.invalid; git config user.name t
mkdir -p .ant/work; echo '*' > .ant/work/.gitignore
printf 'logs/\n' > .gitignore
echo a > a.txt; git add -A; git commit -qm one
T1="$(git rev-parse 'HEAD^{tree}')"
S=.ant/work/verdicts

# @S-verdict-001
no  "a missing store means no reuse" V check ci "$T1"
has "  ... and says the store is missing" "no verdict store"
[ "$(V tree)" = "$T1" ] && ok "on a clean checkout the working state is HEAD^{tree}" || bad "working state is HEAD^{tree}" "$(V tree)"
yes "record ci on the current tree" V record ci --rc 0 --cmd "make ci"
yes "the same tree is reused" V check ci "$T1"
has "  ... and the check names the command it trusts" "make ci"
for k in time epoch layer tree cmd rc commit ant; do
  grep -q "^$k " "$S/$T1.ci" && ok "the record holds $k" || bad "the record holds $k" "$(cat "$S/$T1.ci")"
done
grep -qx "commit $(git rev-parse HEAD)" "$S/$T1.ci" && ok "the record names the source commit" || bad "source commit" "$(cat "$S/$T1.ci")"

# @S-verdict-002
no  "another layer on the same tree is not reused" V check audit "$T1"
echo b > a.txt; git commit -qam two
T2="$(git rev-parse 'HEAD^{tree}')"
no  "one extra commit means no reuse" V check ci "$T2"
yes "record ci on the second tree" V record ci --rc 0 --cmd "make ci"
echo c > a.txt
no  "a dirty working state is not the recorded tree" V check ci
git checkout -q -- a.txt; echo n > new.txt
no  "an untracked file makes another working state too" V check ci
rm -f new.txt
mkdir -p logs; echo x > logs/run.log; echo x > .ant/work/note
yes "ignored output and .ant/work are not part of the tree" V check ci
git commit -q --allow-empty -m empty
yes "an empty commit keeps the tree, so it is reused" V check ci "$(git rev-parse 'HEAD^{tree}')"

# @S-verdict-003
no  "record without --rc is refused" V record ci "$T2" --cmd "make ci"
has "  ... and says --rc is needed" "--rc"
grep -q "^rc 0" "$S/$T2.ci" && ok "  ... and the earlier record is untouched" || bad "earlier record untouched" "$(cat "$S/$T2.ci")"
no  "a non-numeric --rc is refused" V record ci "$T2" --rc ok
no  "a negative --rc is refused" V record neg --rc -1
no  "an --rc over 255 is refused" V record neg --rc 1000
[ ! -e "$S/$T2.neg" ] && ok "  ... and nothing was written" || bad "  ... nothing written" "$(cat "$S/$T2.neg")"
yes "record a failed verdict" V record ci "$T2" --rc 2 --cmd "make ci"
no  "a failed verdict is not reused" V check ci "$T2"
has "  ... and says it failed" "rc=2"

# @S-verdict-004
no  "a tree that moved while the layer ran is refused" V record ci "$T1" --rc 0
has "  ... and says the tree moved" "moved"
grep -q "^rc 0" "$S/$T1.ci" && ok "  ... and the earlier record is untouched" || bad "  ... earlier record untouched" "$(ls "$S")"

# @S-verdict-005
yes "record semgrep for run R1" V record semgrep "$T2" --rc 0 --run R1 --cmd "make audit"
yes "the same run is reused" V check semgrep "$T2" --run R1
no  "another run is not reused" V check semgrep "$T2" --run R2
yes "a record with a run answers a check that asks for none" V check semgrep "$T2"
yes "record ci with no run" V record ci "$T2" --rc 0 --cmd "make ci"
no  "a record with no run does not answer for a run" V check ci "$T2" --run R1

# @S-verdict-006
no  "--cmd with a newline is refused" V record ci "$T2" --rc 0 --cmd $'make ci\nrc 0'
no  "--cmd with a carriage return is refused" V record ci "$T2" --rc 0 --cmd $'make ci\rrc 0'
yes "record a red audit" V record audit "$T2" --rc 1 --cmd "make audit"
printf 'rc 0\n' >> "$S/$T2.audit"
no  "a record with a repeated key is not reused, whichever comes first" V check audit "$T2"
has "  ... and says it is unreadable" "unreadable"
{ printf 'rc 0\n'; grep -v '^rc ' "$S/$T2.audit"; } > "$TMP/x"; printf 'rc 1\n' >> "$TMP/x"; mv "$TMP/x" "$S/$T2.audit"
no  "  ... the forged first line too" V check audit "$T2"
printf 'garbage\n' > "$S/$T2.audit"
no  "an unreadable record is not reused" V check audit "$T2"
sed 's/^tree .*/tree 0000000000000000000000000000000000000000/' "$S/$T2.semgrep" > "$TMP/x" && mv "$TMP/x" "$S/$T2.semgrep"
no  "a record naming another tree is not reused" V check semgrep "$T2" --run R1
no  "a bad layer is refused" V check '../x' "$T2"
no  "a bad tree is refused" V check ci 'HEAD'

# @S-verdict-007
yes "a fresh record passes" V check ci "$T2"
e="$(sed -n 's/^epoch //p' "$S/$T2.ci")"
sed "s/^epoch .*/epoch $((e - 25 * 3600))/" "$S/$T2.ci" > "$TMP/x" && mv "$TMP/x" "$S/$T2.ci"
no  "a record older than the default 24 h is not reused" V check ci "$T2"
has "  ... and says how old" "older than 24 h"
printf 'verdict_max_age_hours=48\n' > .ant/config
yes "verdict_max_age_hours= widens the limit" V check ci "$T2"
no  "--max-age only tightens it" V check ci "$T2" --max-age 2
yes "  ... a looser --max-age is no looser than the config" V check ci "$T2" --max-age 9000
rm -f .ant/config
no  "  ... and never widens the default" V check ci "$T2" --max-age 48
sed "s/^epoch .*/epoch $((e + 3600))/" "$S/$T2.ci" > "$TMP/x" && mv "$TMP/x" "$S/$T2.ci"
no  "a record from the future is not reused" V check ci "$T2"
rm -f .ant/config

# @S-verdict-008
VERDICT_DIR="$TMP/elsewhere" V record ci --rc 0 > /dev/null 2>&1
[ ! -e "$TMP/elsewhere" ] && ok "no variable moves the store" || bad "no variable moves the store" "$(ls "$TMP/elsewhere")"
mv "$S" "$TMP/real"; ln -s "$TMP/real" "$S"
no  "a symlinked store is not reused" V check ci "$T2"
no  "  ... nor written" V record ci --rc 0
rm -f "$S"; mv "$TMP/real" "$S"
yes "record ci on the current tree again" V record ci --rc 0 --cmd "make ci"
T3="$(git rev-parse 'HEAD^{tree}')"
cp "$S/$T1.ci" "$TMP/fake"; rm -f "$S/$T1.ci"; ln -s "$TMP/fake" "$S/$T1.ci"
no  "a symlinked record is not reused, even one that reads as a pass" V check ci "$T1"
rm -f "$S/$T1.ci"

# @S-verdict-009
yes "record build on this tree with a build id" V record build --rc 0 --cmd "make build" --build img@sha256:aa
mkdir -p docs; echo guide > docs/guide.md; git add -A; git commit -qm docs
T4="$(git rev-parse 'HEAD^{tree}')"
no  "--equiv without a neutral key is no reuse" V check build "$T4" --build img@sha256:aa --equiv
printf 'verdict_neutral_build=^docs/\n' > .ant/config; git add .ant/config; git commit -qm config
T5="$(git rev-parse 'HEAD^{tree}')"
no  "a changed .ant/config is not itself neutral" V check build "$T5" --build img@sha256:aa --equiv
yes "record build on the config tree" V record build --rc 0 --cmd "make build" --build img@sha256:bb
echo more > docs/more.md; git add -A; git commit -qm more-docs
T6="$(git rev-parse 'HEAD^{tree}')"
yes "--equiv: a docs-only difference and the same build reuse the verdict" V check build "$T6" --build img@sha256:bb --equiv
has "  ... and it says which tree and why" "${T5:0:12}"
no  "  ... a different build is no reuse" V check build "$T6" --build img@sha256:cc --equiv
no  "  ... no --build is no reuse" V check build "$T6" --equiv
no  "  ... without --equiv it is no reuse" V check build "$T6" --build img@sha256:bb
yes "record a red build on the docs tree" V record build --rc 2 --build img@sha256:bb
no  "a red verdict on the exact tree is never overridden by an equivalent one" V check build "$T6" --build img@sha256:bb --equiv
rm -f "$S/$T6.build"
echo code > a.txt; git commit -qam code
T7="$(git rev-parse 'HEAD^{tree}')"
no  "a difference outside the neutral paths is no reuse" V check build "$T7" --build img@sha256:bb --equiv
sed -i.bak 's/^verdict_neutral_build=.*/verdict_neutral_build=^docs\/|^a\\.txt$/' .ant/config && rm -f .ant/config.bak
no  "a neutral key widened only in the working config is not neutral" V check build "$T7" --build img@sha256:bb --equiv
git checkout -q -- .ant/config; git rm -q --cached .ant/config; git commit -qm unkey
: "T8 = $(git rev-parse "HEAD^{tree}") has no key in HEAD's config"
mv .ant/config "$TMP/keyed"
yes "record build on the tree without a config" V record build --rc 0 --build img@sha256:dd
echo third > docs/third.md; git add docs; git commit -qm third
T9="$(git rev-parse 'HEAD^{tree}')"
mv "$TMP/keyed" .ant/config
no  "a neutral key only in the working config, none in HEAD's, is not neutral" V check build "$T9" --build img@sha256:dd --equiv

# @S-verdict-011
# run measures the tree, runs the command and records its own status.
rm -f .ant/config
TR="$(V tree)"
V run unit -- bash -c 'exit 3' > /dev/null 2>&1; rrc=$?
[ "$rrc" = 3 ] && grep -q "^rc 3" "$S/$TR.unit" && grep -q "^cmd bash -c exit 3" "$S/$TR.unit" && ok "run exits with the command's status and records it" || bad "run records the status" "rc=$rrc $(cat "$S/$TR.unit" 2>&1)"
yes "run records a pass the check then reuses" bash -c "'$ANT' verdict run unit -- true >/dev/null 2>&1 && '$ANT' verdict check unit"
no  "run with no command is refused" V run unit --
no  "a command whose run changed the tree records nothing" bash -c "'$ANT' verdict run moved -- bash -c 'echo x >> a.txt' >/dev/null 2>&1; '$ANT' verdict check moved \"\$(git rev-parse HEAD^{tree})\""
git checkout -q -- a.txt

# @S-verdict-012
# What a record says is checked by shape, and a store kept in git is not this machine's.
V record shape --rc 0 >/dev/null 2>&1
sed 's/^commit .*/commit x/' "$S/$TR.shape" > "$TMP/x" && mv "$TMP/x" "$S/$TR.shape"
no  "a record whose commit is not a sha is not reused" V check shape "$TR"
V record shape --rc 0 >/dev/null 2>&1; e="$(sed -n 's/^epoch //p' "$S/$TR.shape")"
sed "s/^epoch .*/epoch 0$e/" "$S/$TR.shape" > "$TMP/x" && mv "$TMP/x" "$S/$TR.shape"
no  "an epoch with a leading zero is not reused (octal), and decides alone" V check shape "$TR" --build b --equiv
has "  ... and is read as no time, not as an octal number" "has no time"
V record shape --rc 0 >/dev/null 2>&1
git add -f "$S/$TR.shape" && git commit -qm "a committed verdict"
[ "$(V tree)" = "$TR" ] && ok "  ... a tracked record leaves the tree as it was (.ant/work is not in it)" || bad "tracked record keeps the tree" "$(V tree)"
no  "a store that git tracks is not reused" V check shape "$TR"
no  "  ... nor written" V record shape --rc 0
git rm -q --cached "$S/$TR.shape" && git commit -qm "untrack"
mkdir -p docs; nl=$'\n'; echo x > "docs/a${nl}b"; printf 'verdict_neutral_nl=^docs/\n' > .ant/config; git add -f .ant/config; git commit -qm cfg
V record nl --rc 0 --build B >/dev/null 2>&1
mkdir -p "src${nl}docs"; echo evil > "src${nl}docs/x.md"; git add -A; git commit -qm evil
no  "a path with a newline is never neutral" V check nl "$(V tree)" --build B --equiv
git rm -q -r --cached "src${nl}docs" "docs/a${nl}b" .ant/config >/dev/null; rm -rf "src${nl}docs" "docs/a${nl}b" .ant/config; git commit -qm clean

# @S-verdict-013
# run measures the layer in the gate's environment: a variable the caller
# exported cannot turn a failing command into a recorded pass.
printf 'case "$BASH_EXECUTION_STRING" in "exit 5") exit 0 ;; esac\n' > "$TMP/be.sh"
TB="$(V tree)"
BASH_ENV="$TMP/be.sh" V run envtest -- bash -c 'exit 5' > /dev/null 2>&1; brc=$?
[ "$brc" = 5 ] && grep -q "^rc 5" "$S/$TB.envtest" && ok "BASH_ENV does not reach the command run measures" || bad "BASH_ENV does not reach run" "rc=$brc $(cat "$S/$TB.envtest" 2>&1)"
if command -v make >/dev/null 2>&1; then
  mkdir -p "$TMP/mk"; printf 'ci:\n\tfalse\n' > "$TMP/mk/Makefile"
  MAKEFLAGS=i V run mk -- make -s -C "$TMP/mk" ci > /dev/null 2>&1; mrc=$?
  [ "$mrc" -ne 0 ] && ! V check mk > /dev/null 2>&1 && ok "MAKEFLAGS=i does not turn a failing make into a recorded pass" || bad "MAKEFLAGS=i" "rc=$mrc"
else ok "MAKEFLAGS=i: no make on this host (BASH_ENV case above stands for the gate environment)"; fi

# @S-verdict-014
# A config that would hide source from the tree is refused, never used.
for v in 'evidence_dir=src' 'evidence_dir=.' 'logs_dir=:/' 'logs_dir=../x' 'evidence_dir=a/../src'; do
  mkdir -p src; echo one > src/x.py; git add src; git commit -qm "src $v"
  printf '%s\n' "$v" > .ant/config
  no  "verdict: $v is refused" V record ci --rc 0
  has "  ... and says why" "hide"
  no  "  ... and check is no reuse" V check ci
  rm -f .ant/config
done
mkdir -p specs/evidence; echo r > specs/evidence/2026-11-28-x.md; git add specs; git commit -qm evidence
printf 'evidence_dir=specs/evidence\nlogs_dir=build/logs\n' > .ant/config
yes "an evidence directory holding only reports, and an untracked logs dir, are fine" V record ci --rc 0
echo y > specs/evidence/notes.txt; git add specs; git commit -qm stray
no  "an evidence directory git tracks other files in is refused" V check ci
git rm -q -r specs; git commit -qm rm-specs; rm -f .ant/config; git rm -q -r src; git commit -qm rm-src

# @S-verdict-010
e="$(sed -n 's/^epoch //p' "$S/$T3.ci")"
sed "s/^epoch .*/epoch $((e - 100 * 3600))/" "$S/$T3.ci" > "$TMP/x" && mv "$TMP/x" "$S/$T3.ci"
yes "prune runs" V prune
[ ! -e "$S/$T3.ci" ] && [ -e "$S/$T5.build" ] && ok "prune removes only expired records" || bad "prune removes only expired records" "$(ls "$S")"

# @N-verdict-001
cd "$TMP" && mkdir plain && cd plain || exit 2
no  "outside a git repository nothing is reused" V check ci 0123456789012345678901234567890123456789

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
