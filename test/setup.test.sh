#!/usr/bin/env bash
# ant setup -- the interactive walk over the settings a person decides, and
# its --show / --set forms -- in a throwaway repo. ANT_TTY=1 stands in for a
# terminal on stdin; --available stands in for what this host can reach.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/repo"
mkdir -p "$R/.ant"
cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
base() { printf 'gate=true\nreview_tier1=\nreview_tier2=\nreview_tier3=fable\nreview_tier4=fable\n' > .ant/config; }
key() { sed -n "s/^$1=//p" .ant/config; }
# Answers: approval, evidence, tier 1-4 checklists (each ends with an empty
# line), rounds 3, rounds 4, budget 3, budget 4, then the y/N confirmation.
walk() { printf '%b' "$1" | ANT_TTY=1 "$ANT" setup --author opus --available claude > "$2" 2>&1; }

# @S-review-setup-017
base; cp .ant/config "$T/before"
walk '\n\n\n\n\n\n\n\n\n\n' "$T/w0"
check "setup: every question shows its current value in brackets" \
  'grep -q "\[auto\]" "$T/w0" && grep -q "\[trailer\]" "$T/w0" && grep -q "\[2\]" "$T/w0" && grep -q "\[3\]" "$T/w0" && [ "$(grep -c "\[none\]" "$T/w0")" -ge 2 ] || { cat "$T/w0"; false; }'
check "setup: keeping every answer writes nothing and says so" \
  'cmp -s .ant/config "$T/before" && grep -q "^ant setup: no change" <<<"$(last "$T/w0")" || { cat "$T/w0"; false; }'
printf 'gate=true\nreview_tier1=\nreview_tier2=\nreview_tier3=sonnet\nreview_tier4=fable\n' > .ant/config
walk '\n\n\n\n\n\n\n\n\n\n' "$T/w0s"
check "setup: the reviewer checklist starts from the current choice, not the defaults" \
  'grep -q "\[x\] sonnet" <<<"$(grep -A8 "^Tier 3" "$T/w0s")" && grep -q "\[ \] fable" <<<"$(grep -A8 "^Tier 3" "$T/w0s")"'

base
walk 'human\n\n\n\n3\n\n\n4\n\n\n\ny\n' "$T/w1"
check "setup: changes are listed as old -> new and written after y" \
  '[ "$(key approval)" = human ] && [ "$(key review_tier3)" = fable,sonnet ] && [ "$(key review_rounds_min_tier3)" = 4 ] && grep -q "approval: auto -> human" "$T/w1" && grep -q "review_tier3: fable -> fable,sonnet" "$T/w1" && grep -q "^ant setup: OK (3 change" <<<"$(last "$T/w1")" || { cat "$T/w1"; false; }'
check "setup: an unchanged setting is not written" '! grep -q "^evidence=" .ant/config && ! grep -q "^review_budget_tier3=" .ant/config'

base
walk 'maybe\nhuman\n\n\n\n\n\n0\n\n\n\n\ny\n' "$T/w2"
check "setup: an answer outside the form is refused and asked again" \
  'grep -q "auto or human" "$T/w2" && grep -q "1-999" "$T/w2" && [ "$(key approval)" = human ] && ! grep -q "^review_rounds_min_tier3=" .ant/config || { cat "$T/w2"; false; }'

base; cp .ant/config "$T/before"
walk 'human\n\n\n\n\n\n\n\n\n\nn\n' "$T/w3"
check "setup: anything but y at the end writes nothing" 'cmp -s .ant/config "$T/before" && grep -q "nothing written" "$T/w3"'

base; cp .ant/config "$T/before"
check "setup: input that ends early writes nothing and fails" \
  '! walk "human\n\n" "$T/w4" && cmp -s .ant/config "$T/before"'

# The questions, not the tier descriptions (tier 4's names "secrets" as scope).
check "setup: repo wiring is not asked" '! grep -qiE "gate|floor|path|secret|lessons|glossary" <<<"$(grep -E "\[[^]]*\]: " "$T/w0")"'

# @S-review-setup-018
base
check "setup: no terminal and no --show/--set fails and names both" \
  '! "$ANT" setup --author opus < /dev/null > "$T/n1" 2>&1 && grep -q -- "--show" "$T/n1" && grep -q -- "--set" "$T/n1"'
"$ANT" setup --show < /dev/null > "$T/s1" 2>&1
# shellcheck disable=SC2034  # read inside the check string
rc=$?
check "setup --show: each setting, its value and where it comes from" \
  '[ $rc -eq 0 ] && grep -qE "^  approval=auto +\(default\)" "$T/s1" && grep -qE "^  review_tier3=fable +\(.ant/config\)" "$T/s1" && grep -qE "^  review_rounds_min_tier3=2 +\(default\)" "$T/s1" && grep -qE "^  review_budget_tier4=none +\(default\)" "$T/s1" || { cat "$T/s1"; false; }'
printf 'gate=true\n' > .ant/config
"$ANT" setup --show < /dev/null > "$T/s2" 2>&1
check "setup --show: a reviewer default without --author says it needs one" 'grep -qE "^  review_tier3=.*needs --author" "$T/s2"'
"$ANT" setup --show --author opus --available claude < /dev/null > "$T/s3" 2>&1
check "setup --show --author: the reviewer default is computed" 'grep -qE "^  review_tier3=fable +\(default\)" "$T/s3" || { cat "$T/s3"; false; }'

base
check "setup --set: valid values are written" \
  '"$ANT" setup --set approval=human --set review_rounds_min_tier4=5 < /dev/null > "$T/t1" 2>&1 && [ "$(key approval)" = human ] && [ "$(key review_rounds_min_tier4)" = 5 ] || { cat "$T/t1"; false; }'
check "setup --set: a budget is none or a number of tokens" \
  '"$ANT" setup --set review_budget_tier3=none --set review_budget_tier4=800000 < /dev/null > "$T/t1b" 2>&1 && [ "$(key review_budget_tier3)" = none ] && [ "$(key review_budget_tier4)" = 800000 ] && ! "$ANT" setup --set review_budget_tier3=lots < /dev/null > "$T/t1c" 2>&1 && grep -q "none, or" "$T/t1c" || { cat "$T/t1b" "$T/t1c"; false; }'
base; cp .ant/config "$T/before"
check "setup --set: one bad value writes nothing" \
  '! "$ANT" setup --set approval=human --set review_rounds_min_tier3=0 < /dev/null > "$T/t2" 2>&1 && cmp -s .ant/config "$T/before" && grep -q "1-999" "$T/t2"'
check "setup --set: a key it does not ask about is refused, naming the keys it does" \
  '! "$ANT" setup --set gate=false < /dev/null > "$T/t3" 2>&1 && cmp -s .ant/config "$T/before" && grep -q "review_budget_tier3" "$T/t3"'
check "setup --set: an unknown reviewer model is refused" \
  '! "$ANT" setup --set review_tier3=gpt-7 < /dev/null > "$T/t4" 2>&1 && cmp -s .ant/config "$T/before"'

# @S-review-setup-001
printf 'gate=true\nreview_tier3=sonnet\n' > .ant/config
printf '\n\n\n\n' | ANT_TTY=1 "$ANT" review setup --author opus --available claude > "$T/r1" 2>&1
check "review setup: accepting again keeps the current choice" '[ "$(key review_tier3)" = sonnet ] || { cat "$T/r1"; false; }'
printf 'gate=true\nreview_tier3=sonnet\n' > .ant/config; cp .ant/config "$T/before"
"$ANT" review setup --author opus --available claude --yes --out "$T/out" > "$T/r2" 2>&1
check "review setup --out: the choice goes to the file, not .ant/config" \
  'cmp -s .ant/config "$T/before" && grep -qx "review_tier3=sonnet" "$T/out" && grep -qx "review_tier4=fable" "$T/out" || { cat "$T/r2"; false; }'

# Round 1 review (fable, security lens).
base; cp .ant/config "$T/before"
check "setup --set: a key made of two setting names is refused" \
  '! "$ANT" setup --set "review_tier3 review_tier4=fable" < /dev/null > "$T/k1" 2>&1 && cmp -s .ant/config "$T/before"'
printf 'gate=true\nreview_tier3=gpt-7,fable\n' > .ant/config
printf '\n\n\n\n' | ANT_TTY=1 "$ANT" review setup --author opus --available claude > "$T/k2" 2>&1
check "review setup: a model it does not know is dropped and named, not written back" \
  '[ "$(key review_tier3)" = fable ] && grep -q "gpt-7" "$T/k2" || { cat "$T/k2"; false; }'
printf 'gate=true\nreview_tier3=x\\ngate=false\n' > .ant/config
printf '\n\n1\n\n\n' | ANT_TTY=1 "$ANT" review setup --author opus --available claude > "$T/k3" 2>&1
check "review setup: a backslash in a config value never becomes a new line" \
  '[ "$(grep -c "^gate=" .ant/config)" = 1 ] || { cat .ant/config; false; }'
base; : > "$T/exists"; ln -sf "$T/exists" "$T/link"
check "review setup --out: an existing file or a symlink is refused" \
  '! "$ANT" review setup --author opus --available claude --yes --out "$T/exists" > "$T/k4" 2>&1 && ! "$ANT" review setup --author opus --available claude --yes --out "$T/link" > "$T/k5" 2>&1 && [ ! -s "$T/exists" ]'
printf 'gate=true\nreview_rounds_min_tier3=abc\napproval=\n' > .ant/config
"$ANT" setup --show < /dev/null > "$T/k6" 2>&1
check "setup --show: an invalid config value shows the value in force and says why" \
  'grep -qE "^  review_rounds_min_tier3=2 +\(default; .ant/config has .abc., not valid\)" "$T/k6" && grep -qE "^  approval=auto +\(default; .ant/config has .., not valid\)" "$T/k6" || { cat "$T/k6"; false; }'
check "setup --show: tier 1 and 2 need no --author (their default is none)" \
  'printf "gate=true\n" > .ant/config; grep -qE "^  review_tier1= +\(default\)" <<<"$("$ANT" setup --show < /dev/null 2>&1)"'

# Round 2 review (fable).
printf 'gate=true\nreview_tier3=sonnet,gpt-7\nreview_tier4=FABLE\n' > .ant/config; cp .ant/config "$T/before"
walk '\n\n\n\n\n\n\n\n\n\n' "$T/m1"
check "setup: the reviewers in force are read one way -- Enter on a mixed line is no change" \
  'grep -q "^ant setup: no change" <<<"$(last "$T/m1")" && ! grep -q "review_tier3: fable" "$T/m1" || { cat "$T/m1"; false; }'
"$ANT" setup --show --author opus --available claude < /dev/null > "$T/m2" 2>&1
check "setup --show: a mixed reviewer line shows the models in force" \
  'grep -qE "^  review_tier3=sonnet +\(.ant/config" "$T/m2" && grep -qE "^  review_tier4=fable +\(.ant/config" "$T/m2" || { cat "$T/m2"; false; }'
"$ANT" setup --show < /dev/null > "$T/m3" 2>&1
printf 'gate=true\nreview_tier3=gpt-7\n' > .ant/config
"$ANT" setup --show < /dev/null > "$T/m3" 2>&1
check "setup --show without --author still names an ignored config value" 'grep -qE "^  review_tier3=.*gpt-7" "$T/m3" || { cat "$T/m3"; false; }'
check "conf_set: a backslash in a value is written as is, never as a new line" \
  '( ROOT="$T/cs"; mkdir -p "$ROOT/.ant"; printf "gate=true\n" > "$ROOT/.ant/config"; cd "$ROOT" && git init -q . && . "$HOME_DIR/libexec/lib.sh" && conf_set review_tier3 "x\\ngate=false" && [ "$(grep -c "^gate=" "$ROOT/.ant/config")" = 1 ] && grep -qF "review_tier3=x\\ngate=false" "$ROOT/.ant/config" )'
base; cp .ant/config "$T/before"
check "setup: a temp directory that cannot be made fails, it does not report OK" \
  '! TMPDIR=/nonexistent "$ANT" setup --set approval=human < /dev/null > "$T/m4" 2>&1 && cmp -s .ant/config "$T/before"'

echo "setup.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
