#!/usr/bin/env bash
# ant evidence and the host's one heavy slot (S-evidence-039..043): taken
# before the first layer runs, given back on every way out, waited for in
# silence or refused with --no-wait, taken over from a dead holder, and off
# only by the committed heavy_slot=off.
# Variables read inside the check strings, which shellcheck does not see.
# shellcheck disable=SC2034
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
holders=()
cleanup() { local p; for p in ${holders[@]+"${holders[@]}"}; do kill "$p" 2>/dev/null; done; rm -rf "$T" 2>/dev/null || :; }
trap cleanup EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

export ANT_HEAVY_DIR="$T/heavy"
# A run of this suite inside ant evidence inherits the outer holder.
unset ANT_HEAVY_HELD
L="$ANT_HEAVY_DIR/lock"
EV=.ant/work/slot/EVIDENCE.md
# A process start time as the slot records it: /proc/<pid>/stat field 22.
starttime() { local l; [ -r "/proc/$1/stat" ] || { echo -; return; }; l="$(cat "/proc/$1/stat")"; l="${l##*) }"; set -- $l; echo "${20}"; }
# A live holder that is not this test: a sleep of its own, owner file written as ant does.
fake_holder() {  # [start override] -> sets hp
  sleep 120 & hp=$!; holders+=("$hp")
  mkdir -p "$L"
  printf 'pid=%s\nstart=%s\nsince=2026-12-25T01:02:03Z\nrepo=/elsewhere/repo\nchange=other-change\n' "$hp" "${1:-$(starttime "$hp")}" > "$L/owner"
}
# Its own process group with INT and QUIT trappable, as a terminal gives it
# (test/workflow.test.sh says why not set -m). exec: $! is the run itself.
bg_run(){ exec perl -e '$SIG{INT}=$SIG{QUIT}=q(DEFAULT); setpgrp(0,0); exec @ARGV' "$@"; }
wait_for() {  # <test command> -- up to 15 s
  local n=0; until eval "$1"; do n=$((n + 1)); [ "$n" -lt 150 ] || return 1; sleep 0.1; done
}

# A repository with the change "slot" in it, walked; cd's into it.
fixture() {  # <dir>
  mkdir -p "$1" && cd "$1" || exit 2
  git init -q . && git config user.email t@example.invalid && git config user.name t
  "$ANT" init >/dev/null 2>&1
  printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
  git add -A; git commit -q --no-verify -m init
  "$ANT" change new slot --outcome "a user sees slot work" >/dev/null 2>&1
  printf 'Outcome: VERIFIED ran slot in the fixture [outcome %s]\n' "$(git hash-object .ant/work/slot/outcome)" > .ant/work/slot/walk
}
# The second repository of the two-taker case: two runs in one checkout
# rewrite its generated spec index under each other (not this change's case).
fixture "$T/repo2"
printf 'pair | 1 | pass | echo in >> %s/pair.log; sleep 2; echo out >> %s/pair.log\n' "$T" "$T" > .ant/gauntlet.conf
"$ANT" change approve slot --by "approved" >/dev/null 2>&1
R="$T/repo"; fixture "$R"
setconf() { cat > .ant/gauntlet.conf; "$ANT" change approve slot --by "approved again" >/dev/null 2>&1; }

# @S-evidence-039
printf 'seen | 1 | pass | cat %s/owner > %s/owner.seen; env > %s/env.seen\n' "$L" "$T" "$T" | setconf
check "slot: a run that executes a layer holds the lock, its owner file naming pid, start, since, repo and change" \
  '"$ANT" evidence slot --tier 1 > "$T/o1" 2>&1 && grep -qE "^pid=[0-9]+$" "$T/owner.seen" && grep -qE "^start=([0-9]+|-)$" "$T/owner.seen" && grep -qE "^since=[0-9-]+T[0-9:]+Z$" "$T/owner.seen" && grep -qxF "repo=$R" "$T/owner.seen" && grep -qx "change=slot" "$T/owner.seen" || { cat "$T/o1" "$T/owner.seen"; false; }'
check "slot: given back after a pass" '[ ! -e "$L" ] && [ -d "$ANT_HEAVY_DIR" ]'
check "slot: the layers are told who holds it (ANT_HEAVY_HELD)" 'grep -qE "^ANT_HEAVY_HELD=$L [0-9]+ ([0-9]+|-)$" "$T/env.seen" || { grep HEAVY "$T/env.seen"; false; }'
printf 'red | 1 | pass | false\n' | setconf
check "slot: given back after a red layer" '! "$ANT" evidence slot --tier 1 > "$T/o2" 2>&1 && [ ! -e "$L" ] || { cat "$T/o2"; false; }'
printf 'long | 1 | pass | touch %s/long.started; sleep 60\n' "$T" | setconf
for sig in TERM INT HUP; do
  rm -f "$T/long.started"
  bg_run "$ANT" evidence slot --tier 1 > "$T/o3" 2>&1 & ep=$!
  wait_for '[ -e "$T/long.started" ]'
  kill -"$sig" "$ep"; wait "$ep"
  check "slot: given back when $sig stops a run mid-layer" '[ ! -e "$L" ] && grep -q "FAILED (interrupted during long)" "$T/o3" || { cat "$T/o3"; ls -la "$ANT_HEAVY_DIR"; false; }'
done
rm -f "$T/long.started"
fake_holder
bg_run "$ANT" evidence slot --tier 1 > "$T/o4" 2>&1 & ep=$!
wait_for 'grep -q "waiting for the heavy slot" "$T/o4"'
kill -TERM "$ep"; wait "$ep"
check "slot: TERM while waiting stops the run and leaves the holder's lock alone" \
  '[ ! -e "$T/long.started" ] && grep -qx "pid=$hp" "$L/owner" && grep -q "FAILED (interrupted)" "$T/o4" || { cat "$T/o4"; false; }'
printf 'later | 3 | pass | touch %s/later.ran\n' "$T" | setconf
check "slot: a run that executes no layer never takes it (no wait, no BUSY)" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/o5" 2>&1; [ $? -ne 75 ] && ! grep -q "heavy slot held" "$T/o5" && grep -q "nothing ran at tier 1" "$T/o5" && grep -qx "pid=$hp" "$L/owner" || { cat "$T/o5"; false; }'
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf
check "slot: a run inside a layer of the holder (ANT_HEAVY_HELD names the lock's owner) does not wait on it" \
  'ANT_HEAVY_HELD="$L $hp $(starttime "$hp")" "$ANT" evidence slot --tier 1 --no-wait > "$T/o6" 2>&1 && [ -e "$T/mark.ran" ] && grep -q "^- heavy slot: held by the run this one is a layer of" "$EV" && grep -qx "pid=$hp" "$L/owner" || { cat "$T/o6"; false; }'
# Review r2 (opus L1): with the default directory, a run started from a layer
# (no XDG_RUNTIME_DIR there) finds the holder's slot through ANT_HEAVY_HELD.
printf 'nest | 1 | pass | cd %s/repo2 && %s evidence slot --tier 1 --no-wait > %s/nested.out 2>&1\n' "$T" "$ANT" "$T" | setconf
mkdir -p "$T/xdg"; chmod 700 "$T/xdg"
check "slot: a run started from a layer of the holder, default directory, is seen as nested" \
  'env -u ANT_HEAVY_DIR XDG_RUNTIME_DIR="$T/xdg" "$ANT" evidence slot --tier 1 > "$T/n1" 2>&1 && grep -q "^- heavy slot: held by the run this one is a layer of (ANT_HEAVY_HELD) -- slot $T/xdg/ant-heavy-$(id -u)$" "$T/repo2/.ant/work/slot/EVIDENCE.md" && grep -qxF -- "- heavy slot: taken at once -- slot $T/xdg/ant-heavy-$(id -u)" "$EV" || { cat "$T/n1" "$T/nested.out"; grep "heavy slot" "$T/repo2/.ant/work/slot/EVIDENCE.md"; false; }'
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf
rm -f "$T/mark.ran"
check "slot: an ANT_HEAVY_HELD that names another owner is no pass" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/o6b" 2>&1; rc=$?; ANT_HEAVY_HELD="$L 1 1" "$ANT" evidence slot --tier 1 --no-wait > "$T/o6c" 2>&1; rc2=$?; [ $rc = 75 ] && [ $rc2 = 75 ] && [ ! -e "$T/mark.ran" ] || { cat "$T/o6b" "$T/o6c"; false; }'

# @S-evidence-040
check "slot: --no-wait on a busy slot runs no layer, exit 75, its last line names the holder" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/w1" 2>&1; [ $? = 75 ] && [ ! -e "$T/mark.ran" ] && [ "$(last "$T/w1")" = "ant evidence: BUSY (the heavy slot is held by other-change in /elsewhere/repo since 2026-12-25T01:02:03Z (pid $hp); --no-wait)" ] || { cat "$T/w1"; false; }'
# The holder gives it back after about 2 s: the run waits, says so once, then runs.
( sleep 2; rm -rf "$L" ) &
check "slot: a busy slot is waited for with one line, and taken when given back" \
  '"$ANT" evidence slot --tier 1 > "$T/w2" 2>&1 && [ "$(grep -c "waiting for the heavy slot" "$T/w2")" = 1 ] && grep -qxF "ant evidence: waiting for the heavy slot held by other-change in /elsewhere/repo since 2026-12-25T01:02:03Z (pid $hp)" "$T/w2" && [ -e "$T/mark.ran" ] && [ "$(last "$T/w2" | cut -c1-18)" = "ant evidence: PASS" ] || { cat "$T/w2"; false; }'
# @S-evidence-042
check "slot: the wait is in the report, and in no layer's time" \
  'grep -qE "^- heavy slot: waited ([2-9]|[1-9][0-9]+)s for other-change in /elsewhere/repo \(pid $hp\) -- slot $ANT_HEAVY_DIR$" "$EV" && grep -qE "^\| mark \| 1 \| pass \| pass \| 0 \| [01]s \|" "$EV" && [ "$(tail -n 1 .ant/work/slot/runs.tsv | cut -f6)" -le 1 ] || { grep -E "heavy|mark" "$EV"; tail -n 1 .ant/work/slot/runs.tsv; false; }'
check "slot: free at once, the report says so" \
  '"$ANT" evidence slot --tier 1 > "$T/w3" 2>&1 && grep -qxF -- "- heavy slot: taken at once -- slot $ANT_HEAVY_DIR" "$EV" && ! grep -q waiting "$T/w3" || { cat "$T/w3"; false; }'

# @S-evidence-041
sleep 0 & dp=$!; wait "$dp"
mkdir -p "$L"; printf 'pid=%s\nstart=1\nsince=2026-12-25T01:02:03Z\nrepo=/elsewhere/repo\nchange=dead-change\n' "$dp" > "$L/owner"
check "slot: a holder whose pid is gone is taken over in one line" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/s1" 2>&1 && [ "$(grep -c "took over the heavy slot" "$T/s1")" = 1 ] && grep -qF "took over the heavy slot from dead-change in /elsewhere/repo (pid $dp is gone)" "$T/s1" && grep -q "^- heavy slot: taken over from dead-change" "$EV" && [ ! -e "$L" ] || { cat "$T/s1"; false; }'
if [ -r /proc/self/stat ]; then
  fake_holder 1
  check "slot: a live pid with another start time (a reused pid) is taken over" \
    '"$ANT" evidence slot --tier 1 --no-wait > "$T/s2" 2>&1 && grep -qF "(pid $hp is another process now)" "$T/s2" && [ ! -e "$L" ] || { cat "$T/s2"; false; }'
else
  ok "slot: no /proc here -- the reused-pid case is checked where /proc exists (kill -0 alone elsewhere)"
fi
mkdir -p "$L"
check "slot: a lock with no owner file yet (being taken) is busy" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/s3" 2>&1; [ $? = 75 ] && grep -q "BUSY (the heavy slot is held by an unnamed run" "$T/s3" || { cat "$T/s3"; false; }'
touch -t "$(date -d '-2 minutes' +%Y%m%d%H%M.%S 2>/dev/null || date -v-2M +%Y%m%d%H%M.%S)" "$L"
check "slot: a lock with no owner file for over a minute is taken over" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/s4" 2>&1 && grep -q "took over the heavy slot from an unnamed run (no owner file for over a minute)" "$T/s4" && [ ! -e "$L" ] || { cat "$T/s4"; false; }'
# Two takers of one stale lock: each layer logs in/out; the slot is held by one at a time.
printf 'pair | 1 | pass | echo in >> %s/pair.log; sleep 2; echo out >> %s/pair.log\n' "$T" "$T" | setconf
rm -f "$T/pair.log"
mkdir -p "$L"; printf 'pid=%s\nstart=1\nsince=x\nrepo=r\nchange=c\n' "$dp" > "$L/owner"
"$ANT" evidence slot --tier 1 > "$T/p1" 2>&1 & p1=$!
( cd "$T/repo2" && exec "$ANT" evidence slot --tier 1 ) > "$T/p2" 2>&1 & p2=$!
wait "$p1"; r1=$?; wait "$p2"; r2=$?
check "slot: two takers of one stale lock never hold it together" \
  '[ $r1 = 0 ] && [ $r2 = 0 ] && [ "$(tr "\n" " " < "$T/pair.log")" = "in out in out " ] && [ ! -e "$L" ] && [ ! -e "$ANT_HEAVY_DIR/takeover" ] || { cat "$T/pair.log" "$T/p1" "$T/p2"; false; }'
# The same race made certain: B judges the lock stale and holds (the test
# seam) while A takes it over; B, under the takeover lock, finds A's owner
# and leaves A's lock alone.
printf 'hold | 1 | pass | touch %s/a.in; sleep 3\n' "$T" | setconf
mkdir -p "$L"; printf 'pid=%s\nstart=1\nsince=x\nrepo=r\nchange=c\n' "$dp" > "$L/owner"
( cd "$T/repo2" && ANT_HEAVY_TEST_STALL=1 exec "$ANT" evidence slot --tier 1 --no-wait ) > "$T/b1" 2>&1 & bp=$!
wait_for '[ -e "$ANT_HEAVY_DIR/stall.judged" ]'
"$ANT" evidence slot --tier 1 > "$T/a1" 2>&1 & ap=$!
wait_for '[ -e "$T/a.in" ]'
touch "$ANT_HEAVY_DIR/stall"; wait "$bp"; br=$?
grep -qx "pid=$ap" "$L/owner"; aheld=$?
wait "$ap"; ar=$?
check "slot: a taker that judged the lock stale leaves the lock another taker made meanwhile" \
  '[ $br = 75 ] && [ $aheld = 0 ] && [ $ar = 0 ] && grep -q "BUSY (the heavy slot is held by slot in $R" "$T/b1" && ! grep -q "took over" "$T/b1" && grep -q "took over" "$T/a1" || { echo "br=$br aheld=$aheld ar=$ar"; cat "$T/b1" "$T/a1"; false; }'
rm -f "$ANT_HEAVY_DIR/stall" "$ANT_HEAVY_DIR/stall.judged"
# Review r1 (opus L1): a pid or start that is not a number reaches neither
# the screen nor the report.
mkdir -p "$L"; printf 'pid=1x\033[31mRED\033]0;t\007\nstart=\033[2J\nsince=x\nrepo=r\nchange=c\n' > "$L/owner"
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf
check "slot: an owner file whose pid is not a number is stale, and its text reaches neither screen nor report" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/x1" 2>&1 && grep -qF "took over the heavy slot from c in r (pid  is gone)" "$T/x1" && ! LC_ALL=C grep -q "$(printf "\033")" "$T/x1" "$EV" || { cat -v "$T/x1"; false; }'

# The slot's directory is this user's own, never a link.
mkdir -p "$T/elsewhere"; chmod 755 "$T/elsewhere"; ln -s "$T/elsewhere" "$T/linkdir"
check "slot: a slot directory that is a link is refused before any layer runs" \
  'rm -f "$T/mark.ran"; ! ANT_HEAVY_DIR="$T/linkdir" "$ANT" evidence slot --tier 1 > "$T/d1" 2>&1 && grep -q "is a link or not a directory of this user" "$T/d1" && [ ! -e "$T/mark.ran" ] && [ ! -e "$T/elsewhere/lock" ] || { cat "$T/d1"; false; }'
check "slot: the link test is not passed by a trailing slash" \
  '! ANT_HEAVY_DIR="$T/linkdir/" "$ANT" evidence slot --tier 1 > "$T/d3" 2>&1 && grep -q "is a link or not a directory of this user" "$T/d3" && [ ! -e "$T/elsewhere/lock" ] || { cat "$T/d3"; false; }'
mkdir -p "$T/open"; chmod 777 "$T/open"
check "slot: a directory others can write in is refused (review r1 opus L2)" \
  '! ANT_HEAVY_DIR="$T/open" "$ANT" evidence slot --tier 1 > "$T/d4" 2>&1 && grep -q "others can write in it" "$T/d4" && [ ! -e "$T/open/lock" ] || { cat "$T/d4"; false; }'
chmod 755 "$T/open"
check "slot: a directory of this user's that others cannot write in is taken" \
  'ANT_HEAVY_DIR="$T/open" "$ANT" evidence slot --tier 1 > "$T/d5" 2>&1 || { cat "$T/d5"; false; }'
if [ "$(id -u)" != 0 ] && [ -d /var/tmp ] && [ ! -O /var/tmp ]; then
  check "slot: a directory of another user's is refused" \
    '! ANT_HEAVY_DIR=/var/tmp "$ANT" evidence slot --tier 1 > "$T/d6" 2>&1 && grep -q "not a directory of this user" "$T/d6" || { cat "$T/d6"; false; }'
fi
check "slot: a relative ANT_HEAVY_DIR is refused" \
  '! ANT_HEAVY_DIR="rel/dir" "$ANT" evidence slot --tier 1 > "$T/d2" 2>&1 && grep -q "ANT_HEAVY_DIR must be an absolute path" "$T/d2" || { cat "$T/d2"; false; }'

# @S-evidence-043
fake_holder
echo heavy_slot=off >> .ant/config
check "slot: heavy_slot=off in the working config alone does not turn it off" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/c1" 2>&1; [ $? = 75 ] && grep -q "heavy_slot=off in the working .ant/config is not committed -- the committed value counts" "$T/c1" || { cat "$T/c1"; false; }'
git add .ant/config; git commit -q --no-verify -m "heavy slot off"
check "slot: heavy_slot=off at HEAD takes no slot, and the report says so" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/c2" 2>&1 && [ -e "$T/mark.ran" ] && grep -qx -- "- heavy slot: off (heavy_slot=off at HEAD)" "$EV" && grep -qx "pid=$hp" "$L/owner" || { cat "$T/c2"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
