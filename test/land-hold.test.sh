#!/usr/bin/env bash
# The heavy slot held from a land-bound pass until its land (S-evidence-052..055):
# ant evidence --hold-to-land keeps the slot on a pass, others wait on the hold,
# the holder's own rerun does not, ant slot release / show, and a hold past its
# deadline is taken over. No test waits for a real deadline: holds are seeded
# with the deadline the case needs.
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
unset ANT_HEAVY_HELD
L="$ANT_HEAVY_DIR/lock" Q="$ANT_HEAVY_DIR/queue"
EV=.ant/work/slot/EVIDENCE.md
starttime() { local l; [ -r "/proc/$1/stat" ] || { echo -; return; }; l="$(cat "/proc/$1/stat")"; l="${l##*) }"; set -- $l; echo "${20}"; }
bg_run(){ exec perl -e '$SIG{INT}=$SIG{QUIT}=q(DEFAULT); setpgrp(0,0); exec @ARGV' "$@"; }
wait_for() {  # <test command> -- up to 15 s
  local n=0; until eval "$1"; do n=$((n + 1)); [ "$n" -lt 150 ] || return 1; sleep 0.1; done
}
owner() { sed -n "s/^$1=//p" "$L/owner"; }
# The repository's identity as ant records it: its git common dir, absolute
# (the same in every worktree of one repository).
rid() { ( cd "$1" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P ) || echo "$1/.git"; }
# A land hold as ant writes it: <change> <repo> <deadline epoch> [pid] [repo_id]
seed_hold() {
  sleep 0 & local dp=$!; wait "$dp"
  mkdir -p "$L"
  printf 'hold=land\npid=%s\nstart=1\nsince=2026-12-28T01:02:03Z\nrepo=%s\nrepo_id=%s\nchange=%s\nheld=%s\ndeadline=%s\nuntil=2026-12-28T09:09:09Z\nbatch=\n' \
    "${4:-$dp}" "$2" "${5:-$(rid "$2")}" "$1" "$(date +%s)" "$3" > "$L/owner"
}
# A clock for hold_live: date +%s prints FAKE_NOW when it is set.
REAL_DATE="$(command -v date)"
mkdir -p "$T/fakebin"
printf '#!/usr/bin/env bash\nif [ "$*" = "+%%s" ] && [ -n "${FAKE_NOW:-}" ]; then echo "$FAKE_NOW"; else exec %s "$@"; fi\n' "$REAL_DATE" > "$T/fakebin/date"
chmod +x "$T/fakebin/date"
fake_holder() {
  sleep 120 & hp=$!; holders+=("$hp")
  mkdir -p "$L"
  printf 'pid=%s\nstart=%s\nsince=2026-12-25T01:02:03Z\nrepo=/elsewhere/repo\nchange=other-change\n' "$hp" "$(starttime "$hp")" > "$L/owner"
}
fixture() {  # <dir>
  mkdir -p "$1" && cd "$1" || exit 2
  git init -q . && git config user.email t@example.invalid && git config user.name t
  "$ANT" init >/dev/null 2>&1
  printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
  git add -A; git commit -q --no-verify -m init
  "$ANT" change new slot --outcome "a user sees slot work" >/dev/null 2>&1
  printf 'Outcome: VERIFIED ran slot in the fixture [outcome %s]\n' "$(git hash-object .ant/work/slot/outcome)" > .ant/work/slot/walk
}
setconf() { cat > .ant/gauntlet.conf; "$ANT" change approve slot --by "approved again" >/dev/null 2>&1; }
fixture "$T/repo2"; "$ANT" change approve slot --by "approved" >/dev/null 2>&1
R="$T/repo"; fixture "$R"
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf
future() { echo $(( $(date +%s) + 600 )); }

# @S-evidence-052
check "hold: a land-bound pass keeps the slot as a land hold naming the change, repo and a 30-minute deadline" \
  '"$ANT" evidence slot --tier 1 --hold-to-land > "$T/h1" 2>&1 && [ -d "$L" ] && [ "$(owner hold)" = land ] && [ "$(owner change)" = slot ] && [ "$(owner repo)" = "$R" ] && [ $(( $(owner deadline) - $(owner held) )) = 1800 ] && [ -n "$(owner until)" ] || { cat "$T/h1"; cat "$L/owner"; false; }'
check "hold: the run says so before its PASS verdict line" \
  'grep -qxF "  - the heavy slot is kept as a land hold of slot until $(owner until): ant slot release slot when the land ends" "$T/h1" && [ "$(last "$T/h1" | cut -c1-18)" = "ant evidence: PASS" ] || { cat "$T/h1"; false; }'
rm -rf "$L"
check "hold: a pass without --hold-to-land gives the slot back (off by default)" \
  '"$ANT" evidence slot --tier 1 > "$T/h2" 2>&1 && [ ! -e "$L" ] || { cat "$T/h2"; false; }'
printf 'red | 1 | pass | false\n' | setconf
check "hold: a red land-bound run gives the slot back" \
  '! "$ANT" evidence slot --tier 1 --hold-to-land > "$T/h3" 2>&1 && [ ! -e "$L" ] && ! grep -q "land hold of" "$T/h3" || { cat "$T/h3"; false; }'
printf 'long | 1 | pass | touch %s/long.started; sleep 60\n' "$T" | setconf
rm -f "$T/long.started"
bg_run "$ANT" evidence slot --tier 1 --hold-to-land > "$T/h4" 2>&1 & ep=$!
wait_for '[ -e "$T/long.started" ]'
kill -TERM "$ep"; wait "$ep"
check "hold: an interrupted land-bound run gives the slot back" \
  '[ ! -e "$L" ] && grep -q "FAILED (interrupted during long)" "$T/h4" || { cat "$T/h4"; false; }'
fake_holder
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf
check "hold: a run inside a layer of the holder holds nothing, says so, and leaves the holder's lock" \
  'ANT_HEAVY_HELD="$L $hp $(starttime "$hp")" "$ANT" evidence slot --tier 1 --hold-to-land > "$T/h5" 2>&1 && grep -qF "  ! --hold-to-land: no land hold (held by the run this one is a layer of (ANT_HEAVY_HELD))" "$T/h5" && grep -qx "pid=$hp" "$L/owner" && ! grep -q "^hold=" "$L/owner" || { cat "$T/h5"; false; }'
kill "$hp" 2>/dev/null; rm -rf "$L"
printf 'land_hold_minutes=5\n' >> .ant/config; git add .ant/config; git commit -q --no-verify -m "hold 5"
check "hold: land_hold_minutes= at HEAD sets the deadline" \
  '"$ANT" evidence slot --tier 1 --hold-to-land > "$T/h6" 2>&1 && [ $(( $(owner deadline) - $(owner held) )) = 300 ] || { cat "$T/h6"; cat "$L/owner"; false; }'
rm -rf "$L"
printf 'land_hold_minutes=7\n' > .ant/config.new; sed '/^land_hold_minutes=/d' .ant/config >> .ant/config.new; mv .ant/config.new .ant/config
check "hold: a working edit of land_hold_minutes= does not count" \
  '"$ANT" evidence slot --tier 1 --hold-to-land > "$T/h7" 2>&1 && [ $(( $(owner deadline) - $(owner held) )) = 300 ] || { cat "$T/h7"; cat "$L/owner"; false; }'
rm -rf "$L"; git checkout -q -- .ant/config
sed -i.bak 's/^land_hold_minutes=.*/land_hold_minutes=999/' .ant/config; rm -f .ant/config.bak; git add .ant/config; git commit -q --no-verify -m "hold 999"
check "hold: a land_hold_minutes= out of 1-240 is the default, 30, and says so" \
  '"$ANT" evidence slot --tier 1 --hold-to-land > "$T/h8" 2>&1 && [ $(( $(owner deadline) - $(owner held) )) = 1800 ] && grep -q "land_hold_minutes=999 at HEAD is not a whole number 1-240 -- the default, 30" "$T/h8" || { cat "$T/h8"; false; }'
sethold() { sed -i.bak '/^land_hold_minutes=/d' .ant/config; rm -f .ant/config.bak; printf 'land_hold_minutes=%s\n' "$1" >> .ant/config; git add .ant/config; git commit -q --no-verify -m "hold $1"; }
for m in 1 240; do
  rm -rf "$L"; sethold "$m"
  check "hold: land_hold_minutes=$m at HEAD is taken as it is (a bound of 1-240)" \
    '"$ANT" evidence slot --tier 1 --hold-to-land > "$T/hb$m" 2>&1 && [ $(( $(owner deadline) - $(owner held) )) = $((m * 60)) ] && ! grep -q "is not a whole number" "$T/hb$m" || { cat "$T/hb$m"; cat "$L/owner"; false; }'
done
for m in 0 241; do
  rm -rf "$L"; sethold "$m"
  check "hold: land_hold_minutes=$m at HEAD is out of 1-240: the default, 30, and says so" \
    '"$ANT" evidence slot --tier 1 --hold-to-land > "$T/hb$m" 2>&1 && [ $(( $(owner deadline) - $(owner held) )) = 1800 ] && grep -q "land_hold_minutes=$m at HEAD is not a whole number 1-240 -- the default, 30" "$T/hb$m" || { cat "$T/hb$m"; false; }'
done
rm -rf "$L"; sed -i.bak '/^land_hold_minutes=/d' .ant/config; rm -f .ant/config.bak; git add .ant/config; git commit -q --no-verify -m "hold default"
# An interrupt right after the hold is written (review r1): the hold goes too.
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf
rm -f "$ANT_HEAVY_DIR/stall" "$ANT_HEAVY_DIR/stall.held"
( export ANT_HEAVY_TEST_STALL=hold; bg_run "$ANT" evidence slot --tier 1 --hold-to-land ) > "$T/h9" 2>&1 & ep=$!
wait_for '[ -e "$ANT_HEAVY_DIR/stall.held" ]'
kill -TERM "$ep"; wait "$ep"
check "hold: an interrupt after the hold is written gives the slot back" \
  '[ -e "$ANT_HEAVY_DIR/stall.held" ] && [ ! -e "$L" ] && grep -q "FAILED (interrupted" "$T/h9" || { cat "$T/h9"; ls -la "$L" 2>&1; false; }'
rm -f "$ANT_HEAVY_DIR/stall.held"; rm -rf "$L"
# An owner file rewritten by another process during the run (review r1): no hold, the foreign owner kept.
printf '#!/usr/bin/env bash\nprintf "pid=1\\nstart=1\\nsince=x\\nrepo=/foreign/repo\\nchange=foreign\\n" > "%s/owner"\n' "$L" > "$T/swap.sh"
printf 'swap | 1 | pass | bash %s/swap.sh\n' "$T" | setconf
check "hold: an owner file that is not this run's is not rewritten as a hold" \
  '"$ANT" evidence slot --tier 1 --hold-to-land > "$T/h10" 2>&1 && grep -qF "  ! --hold-to-land: no land hold (the slot'"'"'s owner file is not this run'"'"'s)" "$T/h10" && grep -qx "change=foreign" "$L/owner" && ! grep -q "^hold=" "$L/owner" || { cat "$T/h10"; cat "$L/owner"; false; }'
rm -rf "$L"
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf

# @S-evidence-053
# Released below from this repository: its repo_id is this one's.
seed_hold other-change /elsewhere/repo "$(future)" "" "$(rid "$R")"
rm -f "$T/mark.ran"
check "wait: another change's land hold is busy for --no-wait, exit 75, its last line naming the hold" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/w1" 2>&1; [ $? = 75 ] && [ ! -e "$T/mark.ran" ] && [ "$(last "$T/w1")" = "ant evidence: BUSY (the heavy slot is held by other-change in /elsewhere/repo until its land (since 2026-12-28T01:02:03Z, until 2026-12-28T09:09:09Z); --no-wait)" ] || { cat "$T/w1"; false; }'
check "wait: a land hold's pid is never checked (a hold has no live process)" \
  '[ -d "$L" ] && ! grep -q "took over" "$T/w1"'
rm -f "$T/w2"; ( wait_for 'grep -q "waiting for the heavy slot" "$T/w2" 2>/dev/null'; "$ANT" slot release other-change > "$T/rel1" 2>&1 ) &
check "wait: a land hold is waited for with one line naming it, and the run goes once it is released" \
  '"$ANT" evidence slot --tier 1 > "$T/w2" 2>&1 && [ "$(grep -c "waiting for the heavy slot" "$T/w2")" = 1 ] && grep -qxF "ant evidence: waiting for the heavy slot: other-change in /elsewhere/repo holds it until its land (since 2026-12-28T01:02:03Z, until 2026-12-28T09:09:09Z)" "$T/w2" && [ -e "$T/mark.ran" ] && [ "$(last "$T/w2" | cut -c1-18)" = "ant evidence: PASS" ] || { cat "$T/w2" "$T/rel1"; false; }'
wait
# Two waiters behind a hold; released once both wait: the better rank goes first.
setconf2() { ( cd "$T/repo2" && cat > .ant/gauntlet.conf && "$ANT" change approve slot --by "approved again" >/dev/null 2>&1 ); }
printf 'order | 1 | pass | echo A >> %s/order.log\n' "$T" | setconf2
printf 'order | 1 | pass | echo B >> %s/order.log\n' "$T" | setconf
rm -f "$T/order.log"; seed_hold other-change /elsewhere/repo "$(future)" "" "$(rid "$R")"
( cd "$T/repo2" && exec "$ANT" evidence slot --tier 1 --rank 5 ) > "$T/q1" 2>&1 & qa=$!
wait_for 'grep -q "waiting for the heavy slot" "$T/q1"'
"$ANT" evidence slot --tier 1 --rank 1 > "$T/q2" 2>&1 & qb=$!
wait_for 'grep -q "waiting for the heavy slot" "$T/q2"'
"$ANT" slot release other-change > "$T/rel2" 2>&1
wait "$qa"; ra=$?; wait "$qb"; rb=$?
check "wait: once a hold is released the waiters go by rank" \
  '[ $ra = 0 ] && [ $rb = 0 ] && [ "$(tr "\n" " " < "$T/order.log")" = "B A " ] || { cat "$T/order.log" "$T/q1" "$T/q2" "$T/rel2"; false; }'
# The holding change's rerun, with a better live ticket queued behind the hold.
printf 'mark | 1 | pass | touch %s/mark.ran\n' "$T" | setconf
seed_hold slot "$R" "$(future)"
sleep 120 & wp=$!; holders+=("$wp")
mkdir -p "$Q"; printf 'rank=1\narrival=%s\npid=%s\nstart=%s\nrepo=/elsewhere/repo\nchange=queued-change\n' "$(date +%s)" "$wp" "$(starttime "$wp")" > "$Q/t.$wp"
rm -f "$T/mark.ran"
check "wait: the holding change's own rerun takes its hold over at once, ahead of a better queued ticket" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/w3" 2>&1 && [ -e "$T/mark.ran" ] && [ "$(grep -c "took over the heavy slot" "$T/w3")" = 1 ] && grep -qxF "ant evidence: took over the heavy slot from slot in $R (its own land hold)" "$T/w3" && [ ! -e "$L" ] || { cat "$T/w3"; false; }'
rm -f "$Q/t.$wp"
seed_hold slot "$T/repo2" "$(future)"
check "wait: the same change name from another repository is another holder" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/w4" 2>&1; [ $? = 75 ] || { cat "$T/w4"; false; }'
seed_hold slot "$R" "$(future)" "" "$T/repo2/.git"
check "wait: the repository is told by its identity (repo_id), not the path it names" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/w5" 2>&1; [ $? = 75 ] || { cat "$T/w5"; false; }'
rm -rf "$L"

# @S-evidence-054
check "release: a free slot is FREE, exit 0" \
  '"$ANT" slot release slot > "$T/r1" 2>&1 && [ "$(last "$T/r1")" = "ant slot: FREE (nothing to release)" ] || { cat "$T/r1"; false; }'
check "release: a slot directory that is not there is FREE and named on the verdict line" \
  'ANT_HEAVY_DIR="$T/nodir" "$ANT" slot release slot > "$T/r1b" 2>&1 && [ "$(last "$T/r1b")" = "ant slot: FREE (nothing to release: no slot directory $T/nodir)" ] || { cat "$T/r1b"; false; }'
seed_hold slot "$R" "$(future)"
check "release: the holder releases its land hold, exit 0" \
  '"$ANT" slot release slot > "$T/r2" 2>&1 && [ "$(last "$T/r2")" = "ant slot: RELEASED (the land hold of slot in $R, since 2026-12-28T01:02:03Z)" ] && [ ! -e "$L" ] || { cat "$T/r2"; false; }'
seed_hold slot "$T/repo2" "$(future)"
check "release: the same change name from another repository releases nothing, exit 0" \
  '"$ANT" slot release slot > "$T/r2b" 2>&1 && [ "$(last "$T/r2b")" = "ant slot: NOT HELD by slot (the heavy slot is held by slot in $T/repo2 until its land (since 2026-12-28T01:02:03Z, until 2026-12-28T09:09:09Z); nothing released)" ] && [ -d "$L" ] || { cat "$T/r2b"; false; }'
seed_hold slot "$R" "$(future)" "" "$T/repo2/.git"
check "release: a hold naming this repository's path under another identity releases nothing" \
  '"$ANT" slot release slot > "$T/r2c" 2>&1 && grep -q "^ant slot: NOT HELD by slot" "$T/r2c" && [ -d "$L" ] || { cat "$T/r2c"; false; }'
( cd "$R" && git worktree add -q "$T/wt-r" 2>/dev/null )
seed_hold slot "$R" "$(future)"
check "release: another worktree of the holding repository releases its hold" \
  '( cd "$T/wt-r" && "$ANT" slot release slot ) > "$T/r2d" 2>&1 && [ "$(last "$T/r2d")" = "ant slot: RELEASED (the land hold of slot in $R, since 2026-12-28T01:02:03Z)" ] && [ ! -e "$L" ] || { cat "$T/r2d"; false; }'
seed_hold other-change "$R" "$(future)"
check "release: another change of the holding repository releases nothing, exit 0" \
  '"$ANT" slot release slot > "$T/r2e" 2>&1 && [ "$(last "$T/r2e")" = "ant slot: NOT HELD by slot (the heavy slot is held by other-change in $R until its land (since 2026-12-28T01:02:03Z, until 2026-12-28T09:09:09Z); nothing released)" ] && grep -qx "change=other-change" "$L/owner" || { cat "$T/r2e"; false; }'
seed_hold other-change /elsewhere/repo "$(future)"
check "release: another change's release removes nothing, exit 0" \
  '"$ANT" slot release slot > "$T/r3" 2>&1 && [ "$(last "$T/r3")" = "ant slot: NOT HELD by slot (the heavy slot is held by other-change in /elsewhere/repo until its land (since 2026-12-28T01:02:03Z, until 2026-12-28T09:09:09Z); nothing released)" ] && grep -qx "change=other-change" "$L/owner" || { cat "$T/r3"; false; }'
check "release: --force needs a one-line reason" \
  '"$ANT" slot release slot --force "" > "$T/r4" 2>&1; [ $? = 2 ] && [ -d "$L" ] || { cat "$T/r4"; false; }'
check "release: --force releases another change's land hold, naming the reason" \
  '"$ANT" slot release slot --force "land script crashed" > "$T/r5" 2>&1 && [ "$(last "$T/r5")" = "ant slot: RELEASED by force (the land hold of other-change in /elsewhere/repo, since 2026-12-28T01:02:03Z: land script crashed)" ] && [ ! -e "$L" ] || { cat "$T/r5"; false; }'
fake_holder
check "release: --force never removes a live run's lock, exit 1" \
  '"$ANT" slot release other-change --force "why" > "$T/r6" 2>&1; [ $? = 1 ] && [ "$(last "$T/r6")" = "ant slot: REFUSED (a live run holds the heavy slot, other-change in /elsewhere/repo (pid $hp): stop that run; --force releases only a land hold)" ] && grep -qx "pid=$hp" "$L/owner" || { cat "$T/r6"; false; }'
check "release: a live run of the named change is not a land hold: nothing removed" \
  '"$ANT" slot release other-change > "$T/r7" 2>&1 && grep -q "^ant slot: NOT HELD by other-change (the heavy slot is held by other-change in /elsewhere/repo since " "$T/r7" && grep -qx "pid=$hp" "$L/owner" || { cat "$T/r7"; false; }'
check "show: a live holder" \
  '"$ANT" slot show > "$T/s1" 2>&1 && [ "$(last "$T/s1")" = "ant slot: HELD (by other-change in /elsewhere/repo since 2026-12-25T01:02:03Z (pid $hp))" ] && grep -qxF "  - slot $ANT_HEAVY_DIR" "$T/s1" || { cat "$T/s1"; false; }'
kill "$hp" 2>/dev/null; rm -rf "$L"
check "show: a free slot" '"$ANT" slot show > "$T/s2" 2>&1 && [ "$(last "$T/s2")" = "ant slot: FREE" ] || { cat "$T/s2"; false; }'
seed_hold other-change /elsewhere/repo "$(future)"
check "show: a land hold" \
  '"$ANT" slot show > "$T/s3" 2>&1 && [ "$(last "$T/s3")" = "ant slot: LAND HOLD (other-change in /elsewhere/repo until its land (since 2026-12-28T01:02:03Z, until 2026-12-28T09:09:09Z))" ] || { cat "$T/s3"; false; }'
seed_hold other-change /elsewhere/repo 1000
check "show: a hold past its deadline is STALE" \
  '"$ANT" slot show > "$T/s4" 2>&1 && [ "$(last "$T/s4")" = "ant slot: STALE (other-change in /elsewhere/repo: its land hold passed its deadline 2026-12-28T09:09:09Z; the next run takes it over)" ] || { cat "$T/s4"; false; }'
# A taker that made a new lock between the release's judgement and its removal.
seed_hold slot "$R" "$(future)"
ANT_HEAVY_TEST_STALL=1 "$ANT" slot release slot > "$T/r8" 2>&1 & rp=$!
wait_for '[ -e "$ANT_HEAVY_DIR/stall.judged" ]'
rm -rf "$L"; mkdir "$L"; printf 'pid=1\nstart=1\nsince=x\nrepo=/new/taker\nchange=newcomer\n' > "$L/owner"
touch "$ANT_HEAVY_DIR/stall"; wait "$rp"; rr=$?
check "release: a lock a taker made meanwhile is left alone" \
  '[ $rr = 0 ] && grep -qx "change=newcomer" "$L/owner" && grep -q "^ant slot: NOT HELD by slot" "$T/r8" || { echo "rr=$rr"; cat "$T/r8"; false; }'
rm -f "$ANT_HEAVY_DIR/stall" "$ANT_HEAVY_DIR/stall.judged"; rm -rf "$L"
seed_hold slot "$R" "$(future)"; mkdir "$ANT_HEAVY_DIR/takeover"
check "release: a takeover lock held throughout is BUSY, exit 75, and nothing removed" \
  '"$ANT" slot release slot > "$T/r9" 2>&1; [ $? = 75 ] && [ "$(last "$T/r9")" = "ant slot: BUSY (another taker holds the takeover lock; try again)" ] && [ -d "$L" ] || { cat "$T/r9"; false; }'
rmdir "$ANT_HEAVY_DIR/takeover"; rm -rf "$L"
mkdir -p "$T/elsewhere"; ln -s "$T/elsewhere" "$T/linkdir"
check "release: a slot directory that is a link is refused" \
  '! ANT_HEAVY_DIR="$T/linkdir" "$ANT" slot release slot > "$T/r10" 2>&1 && grep -q "is a link or not a directory of this user" "$T/r10" || { cat "$T/r10"; false; }'

# @S-evidence-055
seed_hold other-change /elsewhere/repo 1900000000
check "stale: a hold whose deadline is now is STALE" \
  'FAKE_NOW=1900000000 PATH="$T/fakebin:$PATH" "$ANT" slot show > "$T/t0" 2>&1 && [ "$(last "$T/t0")" = "ant slot: STALE (other-change in /elsewhere/repo: its land hold passed its deadline 2026-12-28T09:09:09Z; the next run takes it over)" ] || { cat "$T/t0"; false; }'
check "stale: a hold whose deadline is one second ahead holds" \
  'FAKE_NOW=1899999999 PATH="$T/fakebin:$PATH" "$ANT" slot show > "$T/t0b" 2>&1 && grep -q "^ant slot: LAND HOLD (other-change" "$T/t0b" || { cat "$T/t0b"; false; }'
# A leading zero is not read as octal (review r1): such a number is no number.
for d in 02000000000 01799999999; do
  seed_hold other-change /elsewhere/repo "$d"
  check "stale: deadline=$d (a leading zero) is shown STALE, no readable deadline" \
    '"$ANT" slot show > "$T/tz$d" 2>&1 && [ "$(last "$T/tz$d")" = "ant slot: STALE (other-change in /elsewhere/repo: its land hold has no readable deadline; the next run takes it over)" ] && ! grep -q "value too great\|line [0-9]*:" "$T/tz$d" || { cat "$T/tz$d"; false; }'
  check "stale: deadline=$d (a leading zero) is taken over" \
    '"$ANT" evidence slot --tier 1 --no-wait > "$T/te$d" 2>&1 && grep -qF "(its land hold has no readable deadline)" "$T/te$d" && ! grep -q "value too great" "$T/te$d" || { cat "$T/te$d"; false; }'
done
seed_hold slot "$R" "0$(future)"
check "stale: the holder releases its hold with a leading-zero deadline, no shell error" \
  '"$ANT" slot release slot > "$T/tr0" 2>&1 && grep -q "^ant slot: RELEASED (the land hold of slot in" "$T/tr0" && [ ! -e "$L" ] && ! grep -q "value too great\|line [0-9]*:" "$T/tr0" || { cat "$T/tr0"; false; }'
# @S-evidence-041
fake_holder; sed -i.bak "s/^pid=.*/pid=0$hp/" "$L/owner"; rm -f "$L/owner.bak"
check "stale: a live run's owner file with a leading-zero pid is no readable pid, taken over" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/tp0" 2>&1 && grep -qF "took over the heavy slot from other-change in /elsewhere/repo (no readable pid)" "$T/tp0" || { cat "$T/tp0"; false; }'
kill "$hp" 2>/dev/null; rm -rf "$L"
sleep 120 & wp=$!; holders+=("$wp")
mkdir -p "$Q"; printf 'rank=1\narrival=0%s\npid=%s\nstart=%s\nrepo=/elsewhere/repo\nchange=queued-change\n' "$(date +%s)" "$wp" "$(starttime "$wp")" > "$Q/t.$wp"
check "stale: a queue ticket with a leading-zero arrival does not parse and is skipped" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/tq0" 2>&1 && grep -q "^ant evidence: PASS" "$T/tq0" || { cat "$T/tq0"; false; }'
kill "$wp" 2>/dev/null; rm -f "$Q/t.$wp"; rm -rf "$L"
seed_hold other-change /elsewhere/repo 1000
check "stale: a hold past its deadline is taken over in one line" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/t1" 2>&1 && grep -qxF "ant evidence: took over the heavy slot from other-change in /elsewhere/repo (its land hold passed its deadline 2026-12-28T09:09:09Z)" "$T/t1" && [ ! -e "$L" ] || { cat "$T/t1"; false; }'
seed_hold other-change /elsewhere/repo abc
check "stale: a hold with no readable deadline is taken over" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/t2" 2>&1 && grep -qF "(its land hold has no readable deadline)" "$T/t2" || { cat "$T/t2"; false; }'
seed_hold other-change /elsewhere/repo "$(( $(date +%s) + 20000 ))"
check "stale: a hold whose deadline is over 240 minutes ahead is taken over" \
  '"$ANT" evidence slot --tier 1 --no-wait > "$T/t3" 2>&1 && grep -qF "(its land hold'"'"'s deadline is more than 240 minutes ahead)" "$T/t3" || { cat "$T/t3"; false; }'

# A batch: a member holds nothing; the top's pass holds once, naming its members.
B="$T/batch"; mkdir -p "$B" && cd "$B" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
"$ANT" init >/dev/null 2>&1
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
"$ANT" spec index >/dev/null 2>&1
git add -A; git commit -q --no-verify -m init
mkchange() {
  "$ANT" change new "$1" --outcome "a user sees $1" >/dev/null 2>&1
  printf 'Outcome: VERIFIED ran %s [outcome %s]\n' "$1" "$(git hash-object ".ant/work/$1/outcome")" > ".ant/work/$1/walk"
  echo "$1" > "f-$1"; git add "f-$1"; git commit -q --no-verify -m "feat: $1"
  "$ANT" change approve "$1" --by "approved" >/dev/null 2>&1
}
mkchange a
check "batch: a member run holds nothing and says so" \
  '"$ANT" evidence a --tier 1 --batch-member --hold-to-land > "$T/b1" 2>&1 && [ ! -e "$L" ] && grep -qF "  ! --hold-to-land: no land hold (not needed (no layer ran))" "$T/b1" || { cat "$T/b1"; false; }'
mkchange top
check "batch: the top's pass holds once, naming its members" \
  '"$ANT" evidence top --tier 1 --batch .ant/work/a --hold-to-land > "$T/b2" 2>&1 && [ "$(owner change)" = top ] && [ "$(owner batch)" = a ] || { cat "$T/b2"; cat "$L/owner"; false; }'
"$ANT" slot release top >/dev/null 2>&1
check "batch: released by the top" '[ ! -e "$L" ]'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
