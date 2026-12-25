#!/usr/bin/env bash
# Where ant and its kit write what they run: one root (logs_dir=, default
# .ant/work/logs), a work directory that ignores itself, and none of the
# repo's own files touched.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A heavy slot of this suite's own (S-evidence-039): its fixtures' ant evidence
# never waits on, or holds up, a real run on this host.
export ANT_HEAVY_DIR="$T/heavy"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
mkrepo() {
  local r="$T/$1"
  mkdir -p "$r"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t \
      && echo seed > seed && git add seed && git commit -q --no-verify -m seed ) >/dev/null 2>&1
  echo "$r"
}

# ---------------------------------------------------------------- init
# @S-runtime-dirs-001
# @N-runtime-dirs-001
A=$(mkrepo no-gitignore); cd "$A" || exit 2
"$ANT" init >/dev/null 2>&1
check "init: .ant/work ignores itself" '[ "$(cat .ant/work/.gitignore)" = "*" ] && git check-ignore -q .ant/work/anything/at/all'
check "init: a repo without a .gitignore still has none" '[ ! -e .gitignore ]'
B=$(mkrepo with-gitignore); cd "$B" || exit 2
printf 'node_modules/\n# mine\n' > .gitignore; git add .gitignore; git commit -q --no-verify -m gi
cp .gitignore "$T/gi"
"$ANT" init >/dev/null 2>&1
check "init: the repo's .gitignore is byte-identical" 'cmp -s .gitignore "$T/gi"'

# ---------------------------------------------------------------- default sinks
# @S-runtime-dirs-002
cd "$A" || exit 2
printf 'suite | 1 | pass | echo layer-ran\n' > .ant/gauntlet.conf
scripts/detach.sh run dj -- true >/dev/null 2>&1; scripts/detach.sh wait dj 20 >/dev/null 2>&1
scripts/logged.sh lj -- echo logged-ran >/dev/null 2>&1
{ sed '/^gate=/d' .ant/config; echo gate=true; } > "$T/ga" && cat "$T/ga" > .ant/config
echo x > x; scripts/commit.sh -q -m "feat: x" -- x >/dev/null 2>&1
"$ANT" change new c1 >/dev/null 2>&1; "$ANT" evidence c1 --tier 1 >/dev/null 2>&1
check "default: detach and logged write under .ant/work/logs" '[ -f .ant/work/logs/detach/dj.rc ] && grep -q logged-ran .ant/work/logs/logged/lj.log'
check "default: the gate record and the layer logs too" '[ -f .ant/work/logs/ant/last-gate ] && grep -q layer-ran .ant/work/logs/ant/c1/suite.log'
check "default: nothing is written to logs/" '[ ! -e logs ]'
check "default: push-scope reads the gate record there" '"$ANT" push-scope HEAD~1 > "$T/ps" 2>&1 && ! grep -q "no record of a green gate" "$T/ps"'

# ---------------------------------------------------------------- logs_dir
# @S-runtime-dirs-003
C=$(mkrepo moved); cd "$C" || exit 2
"$ANT" init >/dev/null 2>&1
printf 'logs/\n' > .gitignore
sed '/^logs_dir=/d' .ant/config > "$T/c" && { cat "$T/c"; echo logs_dir=logs; } > .ant/config
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
scripts/detach.sh run dj -- true >/dev/null 2>&1; scripts/detach.sh wait dj 20 >/dev/null 2>&1
{ sed '/^gate=/d' .ant/config; echo gate=true; } > "$T/gb" && cat "$T/gb" > .ant/config
echo y > y; scripts/commit.sh -q -m "feat: y" -- y >/dev/null 2>&1
"$ANT" change new c2 >/dev/null 2>&1; "$ANT" evidence c2 --tier 1 >/dev/null 2>&1
check "logs_dir=logs: every sink moves, the paths below it stay" '[ -f logs/detach/dj.rc ] && [ -f logs/ant/last-gate ] && [ -f logs/ant/c2/suite.log ] && [ ! -e .ant/work/logs ]'
check "logs_dir=logs: push-scope and probe read it there" '"$ANT" push-scope HEAD~1 > "$T/ps2" 2>&1 && ! grep -q "no record" "$T/ps2" && bash scripts/probe.sh >/dev/null 2>&1'
check "DETACH_DIR still overrides" 'DETACH_DIR="$T/elsewhere" scripts/detach.sh run dk -- true >/dev/null 2>&1; DETACH_DIR="$T/elsewhere" scripts/detach.sh wait dk 20 >/dev/null 2>&1; [ -f "$T/elsewhere/dk.rc" ]'

# ---------------------------------------------------------------- doctor
# @S-runtime-dirs-004
sed '/^logs_dir=/d' .ant/config > "$T/c" && { cat "$T/c"; echo logs_dir=build-logs; } > .ant/config
check "doctor: a logs_dir git would commit is named" '! "$ANT" doctor > "$T/d" 2>&1 && grep -q "build-logs.*not ignored" "$T/d"'

# ---------------------------------------------------------------- the repo's own logs/
# @S-runtime-dirs-005
D=$(mkrepo own-logs); cd "$D" || exit 2
mkdir -p logs; echo keep > logs/keep.txt; git add logs; git commit -q --no-verify -m logs
"$ANT" init >/dev/null 2>&1
scripts/detach.sh run dj -- true >/dev/null 2>&1; scripts/detach.sh wait dj 20 >/dev/null 2>&1
check "a tracked logs/ is untouched and still tracked, nothing new under it" \
  '[ "$(cat logs/keep.txt)" = keep ] && git ls-files --error-unmatch logs/keep.txt >/dev/null 2>&1 && [ "$(ls logs)" = keep.txt ] && [ -z "$(git status --porcelain logs)" ]'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
