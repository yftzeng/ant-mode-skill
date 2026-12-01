#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# Model-check a TLA+ spec with TLC, and tell a violation, a model too small to
# have looked, and a broken check apart (S-gauntlet-022, S-gauntlet-023).
#
#   scripts/modelcheck.sh --min-states N [--config X.cfg] [--log FILE [--rc N]] SPEC.tla
#
#   modelcheck: PASS (...)        exit 0  TLC finished, no error, distinct states >= N
#   modelcheck: VIOLATION (...)   exit 1  an invariant, action or temporal property, or an Assert
#   modelcheck: DEADLOCK (...)    exit 1
#   modelcheck: TOO SMALL (...)   exit 1  a pass under the floor: it did not look
#   modelcheck: BROKEN (...)      exit 2  TLC did not finish, no state count, wrong jar, no
#                                         docker, no "Abstraction:" line in the spec, bad usage
#
# --config defaults to the spec's name with .cfg, beside it (TLC's own rule).
# --log reads TLC output already captured (with --rc its exit status): no Java,
# no container -- how the parser is tested. Otherwise TLC runs in a container
# pinned by digest (ANT_TLC_IMAGE replaces it), with no network, from a
# tla2tools.jar pinned by version and sha256, fetched once into
# ${ANT_TLA_CACHE:-~/.cache/ant-mode} (ANT_TLA_JAR names one already here; it is
# still checked against the sha256).
set -uo pipefail

TLA_VERSION=1.7.4
TLA_SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
TLC_IMAGE="${ANT_TLC_IMAGE:-eclipse-temurin@sha256:18bb4a91a3dea3f03ee31d3755af34dfb40f904fc77ab56cdc2f092e32fff9c2}"

verdict() { echo "modelcheck: $1"; exit "$2"; }
broken() { verdict "BROKEN ($*)" 2; }
usage="usage: modelcheck.sh --min-states N [--config X.cfg] [--log FILE [--rc N]] SPEC.tla"

min="" cfg="" log="" log_rc="" spec=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --min-states) min="${2:-}"; shift 2 || broken "$usage" ;;
    --config) cfg="${2:-}"; shift 2 || broken "$usage" ;;
    --log) log="${2:-}"; shift 2 || broken "$usage" ;;
    --rc) log_rc="${2:-}"; shift 2 || broken "$usage" ;;
    -*) broken "unknown option $1 -- $usage" ;;
    *) [ -z "$spec" ] || broken "one spec per run -- $usage"; spec="$1"; shift ;;
  esac
done
# At most 15 digits: past what the shell compares, a test errors and would read as a pass (review CD r1).
[[ "$min" =~ ^[1-9][0-9]{0,14}$ ]] || broken "--min-states N (1 <= N, at most 15 digits) is required: without a floor a model that explores nothing passes -- $usage"
[ -n "$spec" ] || broken "no spec -- $usage"
[ -f "$spec" ] || broken "no such spec: $spec"
case "$spec" in *.tla) ;; *) broken "the spec is a .tla file: $spec" ;; esac
[ -n "$cfg" ] || cfg="${spec%.tla}.cfg"
[ -f "$cfg" ] || broken "no such config: $cfg"
[ -z "$log_rc" ] || [[ "$log_rc" =~ ^[0-9]+$ ]] || broken "--rc is a number"
# A spec states what it assumes: a model can abstract the bug away.
grep -qE '^[[:space:]]*(\(\*|\\\*)?[[:space:]]*Abstraction:' "$spec" ||
  broken "$spec does not state its abstraction: a header line 'Abstraction: <isolation, atomicity, fairness, what is not modelled>'"

spec_dir="$(cd "$(dirname "$spec")" && pwd)"
cfg_dir="$(cd "$(dirname "$cfg")" && pwd)"
[ "$cfg_dir" = "$spec_dir" ] || broken "the config sits beside the spec (TLC reads both from one directory): $cfg"

out="$(mktemp)"
trap 'rm -f "$out"' EXIT
start=$SECONDS
if [ -n "$log" ]; then
  [ -f "$log" ] || broken "no such log: $log"
  cat "$log" > "$out"
  rc="$log_rc"
else
  jar="${ANT_TLA_JAR:-}"
  if [ -z "$jar" ]; then
    cache="${ANT_TLA_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/ant-mode}"
    jar="$cache/tla2tools-$TLA_VERSION.jar"
    if [ ! -f "$jar" ]; then
      mkdir -p "$cache" || broken "cannot create $cache"
      command -v curl >/dev/null 2>&1 || broken "no curl to fetch tla2tools.jar $TLA_VERSION -- put it at $jar"
      curl -fsSL --max-time 300 -o "$jar.part" \
        "https://github.com/tlaplus/tlaplus/releases/download/v$TLA_VERSION/tla2tools.jar" ||
        { rm -f "$jar.part"; broken "could not download tla2tools.jar $TLA_VERSION"; }
      mv "$jar.part" "$jar"
    fi
  fi
  [ -f "$jar" ] || broken "no such jar: $jar"
  if command -v sha256sum >/dev/null 2>&1; then have="$(sha256sum "$jar" | cut -d' ' -f1)"
  else have="$(shasum -a 256 "$jar" | cut -d' ' -f1)"; fi
  [ "$have" = "$TLA_SHA256" ] || broken "$jar has sha256 $have, not the pinned $TLA_SHA256 (tla2tools $TLA_VERSION)"
  command -v docker >/dev/null 2>&1 || broken "no docker here: TLC runs in $TLC_IMAGE"
  jar_abs="$(cd "$(dirname "$jar")" && pwd)/$(basename "$jar")"
  docker run --rm --network none --user "$(id -u):$(id -g)" \
    -v "$spec_dir:/spec:ro" -v "$jar_abs:/opt/tla2tools.jar:ro" -w /spec "$TLC_IMAGE" \
    java -XX:+UseParallelGC -cp /opt/tla2tools.jar tlc2.TLC -workers auto -metadir /tmp/tlc \
    -config "$(basename "$cfg")" "$(basename "$spec")" > "$out" 2>&1
  rc=$?
fi
secs=$((SECONDS - start))
cat "$out"
echo

distinct="$(sed -n 's/^[0-9,]* states\{0,1\} generated, \([0-9,]*\) distinct states\{0,1\} found.*/\1/p' "$out" | tail -1 | tr -d ,)"
depth="$(sed -n 's/^The depth of the complete state graph search is \([0-9,]*\)\..*/\1/p' "$out" | tail -1 | tr -d ,)"
where="$(basename "$spec") / $(basename "$cfg")"
counted="${distinct:-no} distinct states"

line="$(grep -m1 -E '^Error: (Invariant [^ ]+ is violated|Action property [^ ]+ is violated|Temporal properties were violated|The first argument of Assert evaluated to FALSE)' "$out")"
[ -z "$line" ] || verdict "VIOLATION ($where: $line -- $counted, ${secs}s)" 1
line="$(grep -m1 -E '^Error: Deadlock reached' "$out")"
[ -z "$line" ] || verdict "DEADLOCK ($where: $line -- $counted, ${secs}s)" 1

if ! grep -q '^Model checking completed\. No error has been found\.' "$out"; then
  err="$(grep -E '^Error: ' "$out" | tail -1)"
  broken "TLC did not finish on $where: ${err:-no result in its output}${rc:+ (rc $rc)}"
fi
[ -z "$rc" ] || [ "$rc" -eq 0 ] || broken "TLC printed success on $where but exited rc $rc"
[ -n "$distinct" ] || broken "TLC printed success on $where but no state count: nothing says it explored anything"
[[ "$distinct" =~ ^[0-9]{1,18}$ ]] || broken "TLC printed success on $where but a state count the shell cannot compare: $distinct"
if [ "$distinct" -lt "$min" ]; then
  verdict "TOO SMALL ($where: $distinct distinct states < floor $min -- the model passed without exploring what the floor says it must)" 1
fi
verdict "PASS ($where: $distinct distinct states >= floor $min, depth ${depth:-?}, ${secs}s)" 0
