#!/usr/bin/env bash
# kit/scripts/modelcheck.sh: TLC's verdict, a model too small to have looked,
# and a broken check, told apart.
#
# The parser cases read real TLC 2.19 (tla2tools 1.7.4) output kept in
# test/fixtures/tlc/ (module names made generic) and need no Java. The live
# case runs TLC in its pinned container only when ANT_TEST_LIVE_TLC=1 and
# docker works here (it pulls an image and fetches the jar once); otherwise
# the last line says SKIPPED: a skip must never read as a pass.
# shellcheck disable=SC2016 # the check strings are eval'd later
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MC="$HOME_DIR/kit/scripts/modelcheck.sh"
FX="$HOME_DIR/test/fixtures/tlc"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0 skipped=""
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
lq() { local f="$1"; shift; grep "$@" <<<"$(tail -n 1 "$f")"; }

# A spec that states its abstraction, and its config, beside it.
mkdir -p "$T/m"
cat > "$T/m/counter.tla" <<'EOF'
---- MODULE counter ----
(* Abstraction: one process, atomic steps, no fairness. *)
EXTENDS Naturals
CONSTANTS Max, Bound
VARIABLE x
Init == x = 0
Next == \/ x < Max /\ x' = x + 1
        \/ x = Max /\ UNCHANGED x
Small == x <= Bound
====
EOF
printf 'CONSTANTS Max = 30 Bound = 30\nINIT Init\nNEXT Next\nINVARIANT Small\n' > "$T/m/counter.cfg"
printf 'CONSTANTS Max = 30 Bound = 10\nINIT Init\nNEXT Next\nINVARIANT Small\n' > "$T/m/counter_bad.cfg"
S="$T/m/counter.tla"
run() { "$MC" "$@" > "$T/out" 2>&1; echo $? > "$T/rc"; }
rc() { [ "$(cat "$T/rc")" = "$1" ]; }

# @S-gauntlet-022
run --min-states 100 --log "$FX/pass.out" --rc 0 "$S"
check "a pass: PASS with the distinct-state count and the floor, exit 0" \
  'rc 0 && lq "$T/out" -qE "^modelcheck: PASS .*125 distinct states >= floor 100"'
check "a pass: TLC's own output is printed above the verdict" 'grep -q "Model checking completed. No error has been found." "$T/out"'
run --min-states 500 --log "$FX/pass.out" --rc 0 "$S"
check "a pass under the floor: TOO SMALL naming count and floor, exit 1" \
  'rc 1 && lq "$T/out" -qE "^modelcheck: TOO SMALL .*125 distinct states < floor 500"'
run --min-states 10 --log "$FX/violation.out" --rc 12 "$S"
check "an invariant violation: VIOLATION quoting TLC's line, exit 1" \
  'rc 1 && lq "$T/out" -qE "^modelcheck: VIOLATION .*Invariant AtMostOneHolder is violated"'
run --min-states 10 --log "$FX/deadlock.out" --rc 11 "$S"
check "a deadlock: DEADLOCK, exit 1" 'rc 1 && lq "$T/out" -qE "^modelcheck: DEADLOCK .*Deadlock reached"'
run --min-states 10 --log "$FX/parse-error.out" --rc 150 "$S"
check "a parse error: BROKEN, exit 2" 'rc 2 && lq "$T/out" -qE "^modelcheck: BROKEN .*Parsing or semantic analysis failed"'
run --min-states 10 --log "$FX/semantic-error.out" --rc 150 "$S"
check "a semantic error: BROKEN, exit 2" 'rc 2 && lq "$T/out" -qE "^modelcheck: BROKEN"'
grep -v "distinct states found" "$FX/pass.out" > "$T/nocount.out"
run --min-states 10 --log "$T/nocount.out" --rc 0 "$S"
check "a success line with no state count: BROKEN, never PASS" 'rc 2 && lq "$T/out" -qE "^modelcheck: BROKEN .*state count"'
: > "$T/empty.out"
run --min-states 10 --log "$T/empty.out" "$S"
check "no output at all: BROKEN" 'rc 2 && lq "$T/out" -q "^modelcheck: BROKEN"'
run --min-states 10 --log "$FX/pass.out" --rc 150 "$S"
check "a success line under a failing exit status: BROKEN" 'rc 2 && lq "$T/out" -qE "^modelcheck: BROKEN .*rc 150"'
sed 's/^308 states generated, 125 distinct/1,308 states generated, 1,125 distinct/' "$FX/pass.out" > "$T/commas.out"
run --min-states 1000 --log "$T/commas.out" --rc 0 "$S"
check "counts printed with thousands separators are read" 'rc 0 && lq "$T/out" -q "1125 distinct states >= floor 1000"'
sed 's/Abstraction:/Assumes:/' "$S" > "$T/m/noabs.tla"; cp "$T/m/counter.cfg" "$T/m/noabs.cfg"
run --min-states 10 --log "$FX/pass.out" --rc 0 "$T/m/noabs.tla"
check "a spec that does not state its abstraction: BROKEN before TLC" 'rc 2 && lq "$T/out" -qE "^modelcheck: BROKEN .*Abstraction:"'
run --log "$FX/pass.out" --rc 0 "$S"
check "no --min-states: refused, exit 2" 'rc 2 && lq "$T/out" -q -- "--min-states"'
run --min-states 0 --log "$FX/pass.out" --rc 0 "$S"
check "--min-states 0 is no floor: refused" 'rc 2 && lq "$T/out" -q -- "--min-states"'
# A floor or a count past what the shell compares is refused, never read as a pass (review CD r1).
run --min-states 99999999999999999999999 --log "$FX/pass.out" --rc 0 "$S"
check "a floor past 15 digits: refused, never PASS" 'rc 2 && lq "$T/out" -q -- "--min-states" && ! grep -q "PASS" "$T/out"'
sed 's/^308 states generated, 125 distinct/308 states generated, 99999999999999999999999 distinct/' "$FX/pass.out" > "$T/huge.out"
run --min-states 10 --log "$T/huge.out" --rc 0 "$S"
check "a state count the shell cannot compare: BROKEN, never PASS" 'rc 2 && lq "$T/out" -q "^modelcheck: BROKEN" && ! grep -q "PASS" "$T/out"'
run --min-states 10 --config "$T/m/missing.cfg" --log "$FX/pass.out" --rc 0 "$S"
check "a config that does not exist: BROKEN" 'rc 2 && lq "$T/out" -qE "^modelcheck: BROKEN .*missing.cfg"'

# @S-gauntlet-023
printf 'not the jar\n' > "$T/fake.jar"
# A docker shim first on PATH: whatever the script does, no container runs here.
mkdir -p "$T/shim"; printf '#!/bin/sh\necho "docker shim: no container runs in this test" >&2\nexit 99\n' > "$T/shim/docker"; chmod +x "$T/shim/docker"
PATH="$T/shim:$PATH" ANT_TLA_JAR="$T/fake.jar" run --min-states 10 "$S"
check "a tla2tools.jar whose sha256 differs from the pin: BROKEN" 'rc 2 && lq "$T/out" -qE "^modelcheck: BROKEN .*sha256"'
check "the image and the jar are pinned: a digest and a sha256 in the script" \
  'grep -qE "eclipse-temurin@sha256:[0-9a-f]{64}" "$MC" && grep -qE "^TLA_SHA256=[0-9a-f]{64}$" "$MC" && grep -qE "^TLA_VERSION=[0-9]+\.[0-9]+\.[0-9]+$" "$MC"'
if [ "${ANT_TEST_LIVE_TLC:-}" != 1 ]; then
  skipped="live TLC: not asked for (ANT_TEST_LIVE_TLC=1 runs it: an image pull and a jar download)"
elif ! command -v docker >/dev/null 2>&1; then
  skipped="live TLC: docker is not installed here"
elif ! docker info >/dev/null 2>&1; then
  skipped="live TLC: docker is installed but its daemon does not answer"
else
  run --min-states 20 "$S"
  check "live: a known-good spec passes in the container (31 states)" \
    'rc 0 && lq "$T/out" -qE "^modelcheck: PASS .*31 distinct states >= floor 20" || { tail -5 "$T/out"; false; }'
  run --min-states 20 --config "$T/m/counter_bad.cfg" "$S"
  check "live: its buggy configuration ends VIOLATION" \
    'rc 1 && lq "$T/out" -qE "^modelcheck: VIOLATION .*Invariant Small is violated" || { tail -5 "$T/out"; false; }'
  run --min-states 40 "$S"
  check "live: the same pass under a floor above its 31 states is TOO SMALL" 'rc 1 && lq "$T/out" -q "^modelcheck: TOO SMALL"'
fi

if [ -n "$skipped" ]; then
  echo "SKIPPED $skipped"
  echo "$pass passed, $fail failed, 1 SKIPPED ($skipped)"
else
  echo "$pass passed, $fail failed"
fi
[ "$fail" -eq 0 ]
