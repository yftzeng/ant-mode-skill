#!/usr/bin/env bash
# Every check ant-mode must pass before it ships, in one command.
#
#   bash ci.sh          run from anywhere; it cd's to the plugin root
#
# One implementation, two consumers: a standalone checkout runs it, and so
# does the authoring repo's own gate. Two copies of a check drift, and the copy
# that drifts is the one nobody runs.
#
# Three outcomes, three last lines: `ant-mode ci: ALL PASS`, `ant-mode ci: PASS,
# <x> SKIPPED`, `ant-mode ci: FAILED`. A skipped check and a passing one must
# not read alike, and that has to reach the LAST line.
set -Eeuo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Private to this run: two gates at once (two sessions committing) must not
# share a sink.
out="$(mktemp -d)"
trap 'rm -rf "$out" 2>/dev/null || :' EXIT

fail=0 skipped=""
step() { echo; echo "== $* =="; }
die() { echo; echo "$*"; echo; echo "ant-mode ci: FAILED"; exit 1; }
# set -E makes this fire inside functions too: an abort outside a `||` must
# still end on the verdict line, not on a diagnostic.
trap 'die "aborted unexpectedly -- the line above is the reason"' ERR

# The directories that exist: `find` on a missing one exits 1, and inside a
# process substitution that fires the ERR trap above, whose message then reads
# as a file name.
dirs() { local d; for d in "$@"; do [ -d "$d" ] && printf '%s\n' "$d"; done; return 0; }

# A job that runs this gate through logged.sh or detach.sh with an override
# exports LOGGED_DIR or DETACH_DIR; the probe and the suites would inherit it
# and write where they do not look (S-runtime-dirs-006). Unset here, not in
# each suite: the suites are the pin payload, and the next one would forget.
unset LOGGED_DIR DETACH_DIR

step "the platform probe -- end to end, not a version string"
# A hard precondition: if detach.sh cannot work here, the suites below come
# from a machine that could not have run them.
bash kit/scripts/probe.sh || die "the platform probe failed -- nothing below it could be trusted"

step "the suites"
# Suites call timeout(1) themselves. Where there is none (a stock macOS before
# 27), they get libexec/within.pl under that name -- the stand-in ant-mode
# itself uses there -- and the run says so.
if ! command -v timeout >/dev/null 2>&1 && ! command -v gtimeout >/dev/null 2>&1 && command -v perl >/dev/null 2>&1; then
  mkdir -p "$out/shim"
  printf '#!/bin/sh\nPERL_BADLANG=0 exec perl "%s/libexec/within.pl" "$@"\n' "$PWD" > "$out/shim/timeout"
  chmod +x "$out/shim/timeout"
  PATH="$out/shim:$PATH"; export PATH
  echo "  (no timeout(1) here: the suites get libexec/within.pl under that name)"
fi
# Derived, not listed: a new *.test.sh needs no edit here. The floor says
# "found nothing" is a broken scan, not a clean repo.
suites=()
while IFS= read -r t; do suites+=("$t"); done < <(dirs kit test | xargs -I{} find {} -name '*.test.sh' | sort)
[ "${#suites[@]}" -ge 3 ] || die "found ${#suites[@]} suites, expected at least 3 -- the scan is broken"
# As on a CI runner: no git identity of the person running this, and none guessed
# from the host's name. A suite that commits sets its own. ANT_HOME is Apache
# Ant's there, and must mean nothing here.
mkdir -p "$out/home"; printf '[user]\n\tuseConfigOnly = true\n' > "$out/home/.gitconfig"
for t in "${suites[@]}"; do
  name="$(basename "$t" .test.sh)"
  # Redirect, never `| tee`: a pipeline's status is the last command's.
  # A heavy slot of this run's own (S-evidence-039): a suite's ant evidence
  # never waits on another run on this host, nor on the run this one is in.
  if HOME="$out/home" ANT_HOME="$out/home/apache-ant" ANT_HEAVY_DIR="$out/heavy" bash "$t" > "$out/$name.txt" 2>&1; then
    echo "  ✓ $t -- $(tail -1 "$out/$name.txt")"
  else
    # The failing checks by name, with what they printed around them (a check
    # prints its evidence before its FAIL line), then the tail: a
    # suite of hundreds of "ok" lines would otherwise show only its last ok
    # lines, and a red would have no name.
    echo "  ✗ $t"
    if grep -qE '^(FAIL|not ok)' "$out/$name.txt"; then
      grep -E -B8 -A3 '^(FAIL|not ok)' "$out/$name.txt" | grep -vE '^ok ' | head -80 | sed 's/^/    /'
      echo "    ..."
    else echo "    (no FAIL line: the suite stopped early -- its last lines follow)"; fi
    tail -5 "$out/$name.txt" | sed 's/^/    /'; fail=1
  fi
done

step "every adapted reference names the upstream commit it was read at"
# UPSTREAM.tsv (feature: upstream). Offline: whether an upstream has MOVED is
# `ant upstream status`, which needs the network and so never gates.
if bin/ant upstream lint > "$out/upstream.txt" 2>&1; then
  echo "  ✓ $(tail -1 "$out/upstream.txt")"
else
  sed 's/^/    /' "$out/upstream.txt"; fail=1
fi

step "ant-mode's own feature specs lint"
# .ant/config here names the layout; test/self.test.sh says why the kit's own
# tests count (S-spec-lint-006).
if bin/ant spec lint > "$out/speclint.txt" 2>&1; then
  echo "  ✓ $(tail -1 "$out/speclint.txt")"
else
  sed 's/^/    /' "$out/speclint.txt"; fail=1
fi

step "every kit script is executable"
# `ant init` copies with cp -p, so a mode missing here is missing in every repo
# that vendors the kit -- and a repo that runs `scripts/x.sh` gets a
# permission error instead of the script.
noexec="$(find kit -type f \( -name '*.sh' -o -name '*.hook' -o -name ant \) ! -perm -u+x | sort)"
if [ -z "$noexec" ]; then echo "ok    $(find kit -type f \( -name '*.sh' -o -name '*.hook' -o -name ant \) | wc -l | tr -d ' ') files"
else echo "$noexec" | sed 's/^/  not executable: /'; fail=1; fi

step "no new pipe into a reader that stops early, in a suite under pipefail"
# SIGPIPE (141) under pipefail reads a passing check as red, or a failing one
# as green under !, and only under load. test/sigpipe.allow holds the pipes
# the suites had when the scan came in; its counts only go down.
if bash kit/scripts/sigpipe-scan.sh --allow test/sigpipe.allow "${suites[@]}" > "$out/sigpipe" 2>&1; then echo "ok    $(tail -n 1 "$out/sigpipe")"
else sed 's/^/  /' "$out/sigpipe"; fail=1; fi

step "shellcheck"
shell_files=()
while IFS= read -r f; do shell_files+=("$f"); done < <(
  { dirs kit bin libexec hooks test plugins | xargs -I{} find {} -type f \( -name '*.sh' -o -name '*.hook' \)
    dirs bin | xargs -I{} find {} -type f -perm -u+x
    dirs kit | xargs -I{} find {} -type f -name ant
    echo ci.sh; } | sort -u)
if command -v shellcheck >/dev/null 2>&1; then
  # An `if`, not `&& echo clean`: set -e exempts the left operand of an AND
  # list, so a red shellcheck there reads as green.
  if shellcheck -x --severity=warning "${shell_files[@]}"; then
    echo "clean (${#shell_files[@]} files)"
  else
    fail=1
  fi
else
  echo "SKIPPED -- shellcheck is not installed here"
  skipped="${skipped:+$skipped, }shellcheck"
fi

step "the manifests, as Claude Code reads them"
# The runtime tolerates what --strict rejects; a tolerated manifest is one
# release away from an ignored field.
if command -v claude >/dev/null 2>&1; then
  bash test/validate-manifests.sh . || fail=1
  bash test/validate-manifests.sh plugins/ant-usage || fail=1
else
  echo "SKIPPED -- the claude CLI is not installed here"
  skipped="${skipped:+$skipped, }claude plugin validate"
fi

step "every code detach.sh can return is written in its own header"
# Derived from the file, not listed here. One direction only: codes leaving
# through `return` inside functions can be scanned, the converse cannot.
doc="$(sed -n '/Everything this script says itself/,/^# Those are small/p' kit/scripts/detach.sh \
         | sed -n 's/^#   \([0-9][0-9]*\)  *.*/\1/p' | tr '\n' ' ')"
[ -n "$doc" ] || die "the header's code list could not be read -- the pattern is broken"
emitted="$(grep -oE '(exit|return) [0-9]+' kit/scripts/detach.sh | grep -oE '[0-9]+' | sort -un | grep -v '^0$' | tr '\n' ' ')"
[ -n "$emitted" ] || die "no exit/return codes found in detach.sh -- the pattern is broken"
undocumented=0
for c in $emitted; do
  case " $doc " in
    *" $c "*) ;;
    *) echo "detach.sh can return $c and its own header does not say so"; fail=1; undocumented=$((undocumented + 1)) ;;
  esac
done
[ "$undocumented" -ne 0 ] || echo "ok    codes emitted [$emitted] all documented [$doc]"

echo
if [ "$fail" -ne 0 ]; then echo "ant-mode ci: FAILED"
elif [ -n "$skipped" ]; then echo "ant-mode ci: PASS, $skipped SKIPPED"
else echo "ant-mode ci: ALL PASS"; fi
exit "$fail"
