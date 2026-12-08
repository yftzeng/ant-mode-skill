#!/usr/bin/env bash
# Formal verification in the gauntlet: model-check layers that state a floor
# and carry a negative control (ant gauntlet lint), formal and property layers
# suggested only where their artefacts are (ant gauntlet suggest), and the
# reference that says when they pay and how they read green without looking.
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
mkrepo() {
  local r="$T/$1"
  mkdir -p "$r"
  ( cd "$r" && git init -q . && git config user.email t@example.invalid && git config user.name t \
      && echo seed > seed && git add seed && git commit -q --no-verify -m seed ) >/dev/null 2>&1
  echo "$r"
}

# ---------------------------------------------------------------- lint
G=$(mkrepo lint)
cd "$G" || exit 2
mkdir -p .ant
base_conf='suite | 1 | pass | true'
setconf() { cat > .ant/gauntlet.conf; }
# @S-gauntlet-021: a model-check layer states its floor and has a negative control on the same spec.
mc_ok='mc      | 3 | pass | scripts/modelcheck.sh --min-states 100 --config m/r_fixed.cfg m/r.tla
mc-bug  | 3 | fail:Invariant [A-Za-z]+ is violated | scripts/modelcheck.sh --min-states 10 --config m/r_buggy.cfg m/r.tla'
printf '%s\n%s\n' "$base_conf" "$mc_ok" | setconf
check "gauntlet lint: a model-check layer with a floor and a control on its spec passes" '"$ANT" gauntlet lint > "$T/m1" 2>&1 || { cat "$T/m1"; false; }'
printf '%s\nmc | 3 | pass | scripts/modelcheck.sh m/r.tla\nmc-bug | 3 | fail:is violated | scripts/modelcheck.sh --min-states 10 m/r.tla\n' "$base_conf" | setconf
check "gauntlet lint: a model-check layer without --min-states is refused" '! "$ANT" gauntlet lint > "$T/m2" 2>&1 && grep -qE "line [0-9]+, mc: .*--min-states" "$T/m2"'
printf '%s\nmc | 3 | pass | scripts/modelcheck.sh --min-states 0 m/r.tla\nmc-bug | 3 | fail:is violated | scripts/modelcheck.sh --min-states 10 m/r.tla\n' "$base_conf" | setconf
check "gauntlet lint: --min-states 0 is no floor" '! "$ANT" gauntlet lint > "$T/m3" 2>&1 && grep -qE "mc: .*--min-states" "$T/m3"'
printf '%s\nmc | 3 | pass | scripts/modelcheck.sh --min-states 99999999999999999999999 m/r.tla\nmc-bug | 3 | fail:is violated | scripts/modelcheck.sh --min-states 10 m/r.tla\n' "$base_conf" | setconf
check "gauntlet lint: a floor past 15 digits is no floor (review CD r1)" '! "$ANT" gauntlet lint > "$T/m3b" 2>&1 && grep -qE "mc: .*--min-states" "$T/m3b"'
printf '%s\nmc | 3 | pass | scripts/modelcheck.sh --min-states 100 m/r.tla\n' "$base_conf" | setconf
check "gauntlet lint: a passing model-check layer with no negative control is refused" '! "$ANT" gauntlet lint > "$T/m4" 2>&1 && grep -qE "mc: .*negative control.*m/r.tla" "$T/m4"'
printf '%s\nmc | 3 | pass | scripts/modelcheck.sh --min-states 100 m/r.tla\nmc-bug | 3 | fail:is violated | scripts/modelcheck.sh --min-states 10 m/other.tla\n' "$base_conf" | setconf
check "gauntlet lint: a control on another spec does not count" '! "$ANT" gauntlet lint > "$T/m5" 2>&1 && grep -qE "mc: .*negative control" "$T/m5"'
printf '%s\nmc | 3 | pass | scripts/modelcheck.sh --min-states 100 m/r.tla\nmc-bug | 3 | fail:modelcheck | scripts/modelcheck.sh --min-states 10 m/r.tla\n' "$base_conf" | setconf
check "gauntlet lint: a control whose ERE would match a broken check is refused" '! "$ANT" gauntlet lint > "$T/m6" 2>&1 && grep -qE "mc-bug: .*BROKEN" "$T/m6"'
printf '%s\nmc | 3 | pass | scripts/modelcheck.sh --min-states 100\nmc-bug | 3 | fail:is violated | scripts/modelcheck.sh --min-states 10 m/r.tla\n' "$base_conf" | setconf
check "gauntlet lint: a model-check layer that names no .tla spec is refused" '! "$ANT" gauntlet lint > "$T/m7" 2>&1 && grep -qE "line [0-9]+, mc: .*names its .tla spec" "$T/m7"'
printf '%s\nlint | 1 | pass | shellcheck kit/scripts/modelcheck.sh.bak\n' "$base_conf" | setconf
check "gauntlet lint: a layer that only mentions a file named like the runner is not a model-check layer" '"$ANT" gauntlet lint > "$T/m8" 2>&1 || { cat "$T/m8"; false; }'

# ---------------------------------------------------------------- suggest
# @S-gauntlet-020: formal-verification layers only where their artefacts are.
V=$(mkrepo suggest-formal)
cd "$V" || exit 2
mkdir -p models drafts quint proofs dfy core/src plain/src cmodel clib
printf -- '---- MODULE r ----\n====\n' > models/r.tla; printf 'INIT Init\n' > models/r.cfg
printf -- '---- MODULE d ----\n====\n' > drafts/d.tla
printf 'module q { val x = 1 }\n' > quint/q.qnt
printf 'import Lake\n' > proofs/lakefile.lean
printf 'method M() {}\n' > dfy/m.dfy
printf '[package]\nname = "core"\n' > core/Cargo.toml
printf '#[cfg(kani)]\n#[kani::proof]\nfn check() {}\n' > core/src/lib.rs
printf '[package]\nname = "plain"\n' > plain/Cargo.toml; printf 'pub fn f() {}\n' > plain/src/lib.rs
printf 'cmake_minimum_required(VERSION 3.20)\n' > cmodel/CMakeLists.txt
printf 'int main(void) { int x; __CPROVER_assume(x > 0); return 0; }\n' > cmodel/h.c
printf 'cmake_minimum_required(VERSION 3.20)\n' > clib/CMakeLists.txt; printf 'int f(void) { return 1; }\n' > clib/f.c
git add -A -- models drafts quint proofs dfy core plain cmodel clib; git commit -q --no-verify -m formal
"$ANT" gauntlet suggest > "$T/g4" 2>&1
check "gauntlet suggest: TLC only where the spec has a .cfg, through modelcheck.sh with a floor to fill in" \
  'grep -qE "^tla-models-tlc .*\| 3 \|.*scripts/modelcheck.sh --min-states <n> models/r.tla" "$T/g4" && ! grep -q "^tla-drafts" "$T/g4"'
check "gauntlet suggest: quint, lake build and dafny verify where their files are" \
  'grep -qE "^quint-run .*quint run .*quint/q.qnt" "$T/g4" && grep -qE "^lean-build .*lake build" "$T/g4" && grep -qE "^dafny-verify .*dafny verify" "$T/g4"'
check "gauntlet suggest: cargo kani only for the crate with a proof harness" \
  'grep -qE "^rust-core-kani .*cargo kani" "$T/g4" && ! grep -q "^rust-plain-kani" "$T/g4"'
check "gauntlet suggest: cbmc only where __CPROVER is" 'grep -qE "^c-cmodel-cbmc .*\| 3 \|.*cbmc .*--unwinding-assertions" "$T/g4" && ! grep -q "^c-clib-cbmc" "$T/g4"'
# @S-gauntlet-025: Gobra only where Go code carries Gobra contracts.
W=$(mkrepo suggest-gobra)
cd "$W" || exit 2
mkdir -p verified loose
printf 'module verified\n' > verified/go.mod; printf 'package v\n\n//@ requires x >= 0\n//@ ensures r >= 0\nfunc Abs(x int) (r int) { return x }\n' > verified/abs.go
printf 'module loose\n' > loose/go.mod; printf 'package l\n\n// requires nothing\nfunc F() {}\n' > loose/f.go
git add -A -- verified loose; git commit -q --no-verify -m go
"$ANT" gauntlet suggest > "$T/g5" 2>&1
check "gauntlet suggest: Gobra only for the module with Gobra contract comments" \
  'grep -qE "^go-verified-gobra .*\| 3 \|.*gobra" "$T/g5" && ! grep -q "^go-loose-gobra" "$T/g5"'
# @S-gauntlet-026: Bombadil only where the project uses it, at a pinned version.
B=$(mkrepo suggest-bombadil)
cd "$B" || exit 2
mkdir -p web/specs admin plainweb
printf '{"devDependencies":{"@antithesishq/bombadil":"0.7.10"}}\n' > web/package.json
printf '{"name":"admin"}\n' > admin/package.json
printf 'import { always } from "@antithesishq/bombadil/browser";\nexport const ok = always(() => true);\n' > admin/ui.spec.ts
printf '{"name":"plain"}\n' > plainweb/package.json
git add -A -- web admin plainweb; git commit -q --no-verify -m js
"$ANT" gauntlet suggest > "$T/g6" 2>&1
check "gauntlet suggest: Bombadil where package.json or a spec names it, pinned, and nowhere else" \
  'grep -qE "^javascript-web-bombadil .*@antithesishq/bombadil@[0-9]+\.[0-9]+\.[0-9]+ browser test" "$T/g6" && grep -q "^javascript-admin-bombadil" "$T/g6" && ! grep -q "^javascript-plainweb-bombadil" "$T/g6"'
# @S-gauntlet-027: Schemathesis, Porcupine and Elle where their artefacts are.
A=$(mkrepo suggest-api)
cd "$A" || exit 2
mkdir -p api svc kv hist bare
printf 'openapi: 3.1.0\ninfo: {title: t, version: "1"}\npaths: {}\n' > api/openapi.yaml
printf '[project]\nname = "svc"\n' > svc/pyproject.toml; printf 'from fastapi import FastAPI\napp = FastAPI()\n' > svc/main.py
printf '[project]\nname = "bare"\n' > bare/pyproject.toml; printf 'print(1)\n' > bare/main.py
printf 'module kv\n' > kv/go.mod; printf 'package kv\n\nimport "github.com/anishathalye/porcupine"\n' > kv/lin_test.go
printf '{:index 0 :type :invoke :f :txn :value [[:r :x nil]]}\n' > hist/rotation.history.edn
git add -A -- api svc kv hist bare; git commit -q --no-verify -m api
"$ANT" gauntlet suggest > "$T/g7" 2>&1
check "gauntlet suggest: Schemathesis, pinned, seeded, on a disposable URL without DELETE, for the schema and the FastAPI app only" \
  'grep -qE "^openapi-schemathesis .*schemathesis==[0-9]+\.[0-9]+\.[0-9]+ run api/openapi.yaml .*--seed .*--exclude-method DELETE" "$T/g7" && grep -qE "^python-svc-schemathesis .*schemathesis==" "$T/g7" && ! grep -q "^python-bare-schemathesis" "$T/g7"'
check "gauntlet suggest: Porcupine for the Go module that imports it, Elle for the history file" \
  'grep -qE "^go-porcupine .*-race" "$T/g7" && grep -qE "^history-elle .*elle-cli.*hist/rotation.history.edn" "$T/g7"'

# ---------------------------------------------------------------- the reference
# shellcheck disable=SC2034 # read inside the eval strings below
REF="$HOME_DIR/skills/ant-mode/references/gauntlet.md"
# @S-gauntlet-024
fv_section() { sed -n '/^## Formal verification/,/^## [A-Z]/p' "$REF" | sed '$d'; }
check "the Formal verification section: when, the kinds, the three anti-vacuity rules, cost, limits, drift, trace validation" \
  '( f="$(fv_section)"; [ -n "$f" ] || { echo "     no section"; exit 1; }; for w in "failure model" "concurrency" "state machine" "Model checking" "Bounded code verification" "Proofs" "distinct states" "--min-states" "negative control" "fail:" "Abstraction:" "Cost" "Cannot" "drift" "Trace validation"; do grep -qF -- "$w" <<<"$f" || { echo "     missing: $w"; exit 1; }; done )'
check "the language rows: CrossHair, Kani, CBMC, JBMC, Gobra; Go has no mature bounded checker; TypeScript has no CI-grade verifier" \
  'grep -q CrossHair <<<"$(sed -n "/^## Python/,/^## /p" "$REF")" && grep -q Kani <<<"$(sed -n "/^## Rust/,/^## /p" "$REF")" && grep -q CBMC <<<"$(sed -n "/^## C \/ C++/,/^## /p" "$REF")" && grep -q JBMC <<<"$(sed -n "/^## Java/,/^## /p" "$REF")" && grep -q Gobra <<<"$(sed -n "/^## Go/,/^## /p" "$REF")" && grep -qi "none mature" <<<"$(sed -n "/^## Go/,/^## /p" "$REF")" && grep -qi "no CI-grade verifier" <<<"$(sed -n "/^## JavaScript/,/^## /p" "$REF")" && grep -q "never" <<<"$(sed -n "/^## JavaScript/,/^## /p" "$REF")" && grep -q "Zod" <<<"$(sed -n "/^## JavaScript/,/^## /p" "$REF")"'
check "the Any-ecosystem table has rows for model checking and for proofs" \
  'grep -qE "^\| Model checking \| .*TLA\+.*Quint.*Alloy" <<<"$(sed -n "/^## Any ecosystem/,/^## /p" "$REF")" && grep -qE "^\| Proofs \| .*Lean.*Dafny" <<<"$(sed -n "/^## Any ecosystem/,/^## /p" "$REF")"'
# @S-gauntlet-026
check "Bombadil: in the JavaScript table and the UI row, with the borrowed concepts and the destructive-action warning" \
  'grep -q Bombadil <<<"$(sed -n "/^## JavaScript/,/^## /p" "$REF")" && grep -q Bombadil <<<"$(grep -E "^\| UI \|" "$REF")" && ( for w in "temporal" "eventually" "default properties" "shrink" "seed" "coverage" "disposable" "delete"; do grep -qi -- "$w" <<<"$(sed -n "/^### Bombadil/,/^##/p" "$REF")" || { echo "     missing: $w"; exit 1; }; done )'
# @S-gauntlet-027
check "API property testing, history checking, fault injection; RESTler, Quickstrom and deterministic simulation named" \
  'any="$(sed -n "/^## Any ecosystem/,/^## /p" "$REF")"; grep -qE "^\| API property testing \| .*Schemathesis" <<<"$any" && grep -qE "^\| History checking \| .*Porcupine.*Elle" <<<"$any" && grep -qE "^\| Fault injection \| .*Toxiproxy" <<<"$any" && grep -q Schemathesis <<<"$(sed -n "/^## Python/,/^## /p" "$REF")" && ( for w in RESTler Quickstrom "deterministic simulation" madsim turmoil linearizab "G0" "disposable"; do grep -qi -- "$w" "$REF" || { echo "     missing: $w"; exit 1; }; done )'
# @S-gauntlet-025
check "model-based testing: a row per language, a mutant must be caught, sequences and length are reported" \
  '( for w in "RuleBasedStateMachine" "fc.commands" "fc.modelRun" "rapid" "proptest-state-machine" "jqwik"; do grep -qF "$w" "$REF" || { echo "     missing: $w"; exit 1; }; done ) && ( f="$(fv_section)"; grep -qi "mutant of the implementation" <<<"$f" && grep -qi "command sequences" <<<"$f" && grep -qi "maximum length" <<<"$f" )'
check "every ecosystem in gauntlet-tools.tsv has a section in the reference (TLA+, Quint, Lean, Dafny, OpenAPI, History checking included)" \
  '( for e in tla quint lean dafny openapi history; do grep -qiE "^## $e([^a-z]|$)" "$REF" || { echo "     missing: $e"; exit 1; }; done )'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
