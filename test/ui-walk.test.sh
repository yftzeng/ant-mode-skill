#!/usr/bin/env bash
# The UI walk: the kit's runner keeps what a walk saw and records the
# journey's outcome (scripts/ui-walk.sh), and ant evidence holds a change to
# user-visible paths to a walk, or to the recorded reason it was not walked.
# shellcheck disable=SC2016,SC2034 # the check strings, and the variables they read, are eval'd later
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
UW="$HOME_DIR/kit/scripts/ui-walk.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/repo"; mkdir -p "$R"; cd "$R" || exit 2
{ git init -q . && git config user.email t@example.invalid && git config user.name t &&
  echo seed > seed && git add seed && git commit -q --no-verify -m seed; } >/dev/null 2>&1
"$ANT" init >/dev/null 2>&1
printf 'suite | 1 | pass | true\n' > .ant/gauntlet.conf
git add -A >/dev/null 2>&1; git commit -q --no-verify -m init >/dev/null 2>&1
"$ANT" change new walk >/dev/null 2>&1
# The walk scripts a runner would be: Playwright here is a shell script.
W="$T/walks"; mkdir -p "$W"
cat > "$W/good.sh" <<'G'
#!/bin/sh
echo "route: /login"
echo "step: open the login page"
echo "step: sign in as $UI_WALK_ROLE"
printf '%s|%s|%s\n' "$UI_WALK_BASE_URL" "$UI_WALK_ROLE" "$UI_WALK_JOURNEY" > "$UI_WALK_DIR/env.txt"
if read -r x; then echo "stdin: $x" > "$UI_WALK_DIR/stdin.txt"; fi
printf 'PNG' > "$UI_WALK_DIR/login.png"
G
printf '#!/bin/sh\necho "route: /login"\necho "step: open"\nexit 3\n' > "$W/exit3.sh"
printf '#!/bin/sh\necho "route: /login"\necho "step: open"\n' > "$W/noshot.sh"
printf '#!/bin/sh\nprintf PNG > "$UI_WALK_DIR/a.png"\n' > "$W/nolines.sh"
printf '#!/bin/sh\nprintf "route: /a\\033]52;c;eA==\\007b -- c\\n"\necho "step: open"\nprintf WEBM > "$UI_WALK_DIR/v.webm"\n' > "$W/esc.sh"
chmod +x "$W"/*.sh
walk() {  # <journey> <script> [more ui-walk args before --]
  local j="$1" s="$2"; shift 2
  echo "typed" | "$UW" --change walk --journey "$j" --base-url http://localhost:3000 --role member "$@" -- "$W/$s" > "$T/w" 2>&1
  echo $? > "$T/w.rc"
}
rc() { [ "$(cat "$T/w.rc")" = "$1" ]; }
wdir() { ls -d .ant/work/walk/ui/*-"$1"* 2>/dev/null | tail -1; }

# @S-evidence-034
walk login good.sh
d="$(wdir login)"
check "ui-walk: a walk that saved a screenshot and printed a route and a step passes; the last line is the verdict" \
  'rc 0 && last "$T/w" | grep -qE "^ui-walk: PASS \(1 screenshot\(s\), 0 video\(s\), 2 step\(s\)\)" || { cat "$T/w"; false; }'
check "ui-walk: its directory is .ant/work/<change>/ui/<UTC stamp>-<journey>/" '[[ "$d" =~ ^\.ant/work/walk/ui/[0-9]{8}T[0-9]{6}Z-login$ ]]'
check "ui-walk: the command saw the base URL, the role and the journey" '[ "$(cat "$d/env.txt")" = "http://localhost:3000|member|login" ]'
check "ui-walk: the command's stdin is closed" '[ ! -e "$d/stdin.txt" ]'
check "ui-walk: walk.md lists route, role, steps, artifacts and the result" \
  'grep -qx -- "- route: /login" "$d/walk.md" && grep -qx -- "- role: member" "$d/walk.md" && grep -qx -- "- steps: 2: open the login page; sign in as member" "$d/walk.md" && grep -qx -- "- artifacts: 1 screenshot(s), 0 video(s)" "$d/walk.md" && grep -qx -- "- result: pass" "$d/walk.md"'
check "ui-walk: the journey's line in the walk file is VERIFIED and cites the directory" \
  'grep -qx "VERIFIED login -- 2 step(s) on /login as member: $d/ (1 screenshot(s), 0 video(s))" .ant/work/walk/walk'
walk login exit3.sh
d3="$(wdir login)"
check "ui-walk: a walk that exits non-zero fails, and the journey's line becomes INCONCLUSIVE with what it needs" \
  'rc 1 && last "$T/w" | grep -q "^ui-walk: FAILED (the walk exited 3)" && grep -qx "INCONCLUSIVE login -- needs: a passing walk (the walk exited 3; $d3/run.log)" .ant/work/walk/walk && grep -qx -- "- result: fail (the walk exited 3)" "$d3/walk.md"'
check "ui-walk: one line per journey: the earlier line is replaced" '[ "$(grep -c " login -- " .ant/work/walk/walk)" = 1 ]'
walk signup noshot.sh
check "ui-walk: a walk that saved no screenshot or video fails" 'rc 1 && last "$T/w" | grep -q "no screenshot or video" && grep -q "^INCONCLUSIVE signup -- needs: a passing walk (no screenshot or video" .ant/work/walk/walk'
walk search nolines.sh
check "ui-walk: a walk that printed no route or step fails" 'rc 1 && last "$T/w" | grep -q "no \"route: <path>\" or no \"step: <text>\" line"'
walk upload esc.sh
de="$(wdir upload)"
check "ui-walk: what the command printed reaches walk.md and the walk file without control characters or the line separator" \
  'rc 0 && grep -qx -- "- route: /a]52;c;eA==b - c" "$de/walk.md" && ! grep -q "$(printf "\033")" .ant/work/walk/walk "$de/walk.md" && grep -q "^VERIFIED upload -- 1 step(s) on /a]52;c;eA==b - c as member: " .ant/work/walk/walk'
check "ui-walk: the journeys walked so far are all in the walk file" '[ "$(grep -c . .ant/work/walk/walk)" = 4 ]'
cp .ant/work/walk/walk "$T/walk.keep"
"$UW" --out "$T/night/ui" --journey login --base-url http://localhost:3000 --role member -- "$W/good.sh" > "$T/w" 2>&1
check "ui-walk: --out keeps the walk under that directory and writes no walk file" \
  'ls "$T"/night/ui/*-login/login.png >/dev/null 2>&1 && cmp -s .ant/work/walk/walk "$T/walk.keep"'
"$UW" --change nosuch --journey login --base-url u --role r -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: an unknown change exits 2" 'rc 2 && grep -q "no change nosuch" "$T/w"'
"$UW" --change walk --journey "a b" --base-url u --role r -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: a journey that is not a plain name exits 2" 'rc 2'
"$UW" --change walk --journey login --base-url u -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: no --role exits 2" 'rc 2'
"$UW" --change walk --out x --journey login --base-url u --role r -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: --change and --out together exit 2" 'rc 2'

# @S-evidence-032
ev() { "$ANT" change approve walk >/dev/null 2>&1; "$ANT" evidence walk --tier 1 > "$T/e" 2>&1; }
rm -f .ant/work/walk/walk
mkdir -p web/app docs
echo page > web/app/page.tsx
check "evidence: without ui_paths= a UI file needs no walk" 'ev || { cat "$T/e"; false; }'
printf 'ui_paths=web/**\n' >> .ant/config
check "evidence: a changed UI file and no walk fails before any layer runs, naming the file and the runner" \
  '! ev && grep -q "UI unverified: 1 changed UI file(s) (web/app/page.tsx)" "$T/e" && grep -q "scripts/ui-walk.sh" "$T/e" && grep -q "nothing ran" "$T/e" || { cat "$T/e"; false; }'
echo "VERIFIED login -- saw the dashboard" > .ant/work/walk/walk
check "evidence: under ui_paths= a VERIFIED journey that cites no walk fails" \
  '! ev && grep -q "UI unverified: VERIFIED login cites no walk" "$T/e" || { cat "$T/e"; false; }'
echo "NOT VERIFIED login -- needs: a seeded tenant with an invoice" > .ant/work/walk/walk
check "evidence: a NOT VERIFIED journey is the recorded waiver: the run passes and the journey is debt" \
  'ev && grep -q "NOT VERIFIED: login -- needs: a seeded tenant with an invoice" .ant/work/walk/EVIDENCE.md || { cat "$T/e"; false; }'
rm -f .ant/work/walk/walk
walk login good.sh
check "evidence: a ui-walk VERIFIED line after the change passes" 'ev || { cat "$T/e"; false; }'
sed -i.bak 's|^ui_paths=.*|ui_paths=web/*.tsx|' .ant/config && rm -f .ant/config.bak
rm -f .ant/work/walk/walk
check "evidence: * stays within one directory (web/*.tsx does not match web/app/page.tsx)" 'ev || { cat "$T/e"; false; }'
sed -i.bak 's|^ui_paths=.*|ui_paths=docs/*.txt web/**/*.tsx|' .ant/config && rm -f .ant/config.bak
check "evidence: **/ is any depth, and the globs are space separated" '! ev && grep -q "web/app/page.tsx" "$T/e" || { cat "$T/e"; false; }'

# @S-evidence-033
walk login good.sh
d="$(wdir login)"
check "evidence: a cited walk that passed, after the UI change, passes" 'ev || { cat "$T/e"; false; }'
touch -d '+2 seconds' web/app/page.tsx 2>/dev/null || { sleep 2; touch web/app/page.tsx; }
check "evidence: a walk older than a changed UI file fails, naming the journey" '! ev && grep -q "login: the walk .* is older than web/app/page.tsx" "$T/e" || { cat "$T/e"; false; }'
walk login good.sh
d="$(wdir login)"
rm -f "$d/login.png"
check "evidence: a cited walk with no screenshot or video fails" '! ev && grep -q "login: .*no screenshot or video" "$T/e" || { cat "$T/e"; false; }'
walk login good.sh
d="$(wdir login)"
echo "- result: fail (edited)" >> "$d/walk.md"
check "evidence: a cited walk whose last result is not pass fails" '! ev && grep -q "login: .*did not pass" "$T/e" || { cat "$T/e"; false; }'
rm -rf "$d"
check "evidence: a cited walk directory that does not exist fails" '! ev && grep -q "login: .*no walk.md" "$T/e" || { cat "$T/e"; false; }'
sed -i.bak '/^ui_paths=/d' .ant/config && rm -f .ant/config.bak
check "evidence: without ui_paths= a cited walk is still checked" '! ev && grep -q "login: .*no walk.md" "$T/e" || { cat "$T/e"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
