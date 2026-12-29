#!/usr/bin/env bash
# The UI walk: the kit's runner keeps what a walk saw and records the
# journey's outcome (scripts/ui-walk.sh), and ant evidence holds a change to
# user-visible paths to a walk, or to the recorded reason it was not walked.
# shellcheck disable=SC2016,SC2034 # the check strings, and the variables they read, are eval'd later
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
UW="$HOME_DIR/kit/scripts/ui-walk.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A heavy slot of this suite's own (S-evidence-039): its fixtures' ant evidence
# never waits on, or holds up, a real run on this host.
export ANT_HEAVY_DIR="$T/heavy"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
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
# S-evidence-035: what the walk printed is not read for the reason -- only its
# exit status and whether a step began.
printf '#!/bin/sh\necho "route: /login"\necho "Error: no browser installed"\nexit 77\n' > "$W/cannot77.sh"
printf '#!/bin/sh\necho "assertion failed at step 3: the total is wrong"\nexit 1\n' > "$W/beforestep.sh"
printf '#!/bin/sh\necho "step: open the cart"\necho "Error: no browser installed (connect ECONNREFUSED)"\nexit 1\n' > "$W/afterstep.sh"
printf 'echo "step: open"\n' > "$W/noexec.sh"
chmod +x "$W"/*.sh
chmod -x "$W/noexec.sh"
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
# @S-evidence-035
check "ui-walk: a walk that exits non-zero after a step ran and failed: FAILED, and the journey's line is FAILED citing the walk" \
  'rc 1 && last "$T/w" | grep -q "^ui-walk: FAILED (the walk exited 3 after 1 step(s))" && grep -qx "FAILED login -- the walk exited 3 after 1 step(s): $d3/ (run.log)" .ant/work/walk/walk && grep -qx -- "- result: fail (the walk exited 3 after 1 step(s))" "$d3/walk.md" || { cat "$T/w"; false; }'
check "ui-walk: one line per journey: the earlier line is replaced" '[ "$(grep -c " login -- " .ant/work/walk/walk)" = 1 ]'
walk signup noshot.sh
check "ui-walk: a walk that exited 0 and saved no screenshot or video ran and failed" 'rc 1 && last "$T/w" | grep -q "no screenshot or video" && grep -q "^FAILED signup -- no screenshot or video" .ant/work/walk/walk'
walk search nolines.sh
check "ui-walk: a walk that exited 0 and printed no route or step ran and failed" 'rc 1 && last "$T/w" | grep -q "no \"route: <path>\" or no \"step: <text>\" line" && grep -q "^FAILED search -- " .ant/work/walk/walk'
walk upload esc.sh
de="$(wdir upload)"
check "ui-walk: what the command printed reaches walk.md and the walk file without control characters or the line separator" \
  'rc 0 && grep -qx -- "- route: /a]52;c;eA==b - c" "$de/walk.md" && ! grep -q "$(printf "\033")" .ant/work/walk/walk "$de/walk.md" && grep -q "^VERIFIED upload -- 1 step(s) on /a]52;c;eA==b - c as member: " .ant/work/walk/walk'
check "ui-walk: the journeys walked so far are all in the walk file" '[ "$(grep -c . .ant/work/walk/walk)" = 4 ]'
cp .ant/work/walk/walk "$T/walk.keep"
"$UW" --out "$T/night/ui" --journey login --base-url http://localhost:3000 --role member -- "$W/good.sh" > "$T/w" 2>&1
check "ui-walk: --out keeps the walk under that directory and writes no walk file" \
  'ls "$T"/night/ui/*-login/login.png >/dev/null 2>&1 && cmp -s .ant/work/walk/walk "$T/walk.keep"'
cp "$T/walk.keep" .ant/work/walk/walk
walk cart cannot77.sh
dn="$(wdir cart)"
check "ui-walk: a walk that exits 77 could not run: NOT RUN (exit 2), INCONCLUSIVE debt naming what it needs, \"- result: not run\"" \
  'rc 2 && last "$T/w" | grep -q "^ui-walk: NOT RUN (the walk could not start (exit 77))" && grep -qx "INCONCLUSIVE cart -- needs: a walk that runs (the walk could not start (exit 77); $dn/run.log)" .ant/work/walk/walk && grep -qx -- "- result: not run (the walk could not start (exit 77))" "$dn/walk.md" || { cat "$T/w"; false; }'
walk cart beforestep.sh
dn="$(wdir cart)"
check "ui-walk: a walk that exits non-zero before its first step could not run, whatever its output says" \
  'rc 2 && grep -qx "INCONCLUSIVE cart -- needs: a walk that runs (the walk exited 1 before its first step; $dn/run.log)" .ant/work/walk/walk || { cat "$T/w"; false; }'
walk cart afterstep.sh
dn="$(wdir cart)"
check "ui-walk: a walk that exits non-zero after a step began ran and failed, whatever its output says" \
  'rc 1 && grep -qx "FAILED cart -- the walk exited 1 after 1 step(s): $dn/ (run.log)" .ant/work/walk/walk || { cat "$T/w"; false; }'
walk cart noexec.sh
check "ui-walk: a command that cannot be executed could not run" 'rc 2 && grep -q "^INCONCLUSIVE cart -- needs: a walk that runs (the command could not be executed (exit 126); " .ant/work/walk/walk || { cat "$T/w"; false; }'
walk cart nosuch-walk.sh
check "ui-walk: a command that is not found could not run" 'rc 2 && grep -q "^INCONCLUSIVE cart -- needs: a walk that runs (the command was not found (exit 127); " .ant/work/walk/walk || { cat "$T/w"; false; }'
check "ui-walk: still one line per journey" '[ "$(grep -c "^[A-Z ]* cart -- " .ant/work/walk/walk)" = 1 ]'
"$UW" --change nosuch --journey login --base-url u --role r -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: an unknown change exits 2 and creates nothing" 'rc 2 && grep -q "no change nosuch" "$T/w" && [ ! -e .ant/work/nosuch ]'
"$UW" --change walk --journey "a b" --base-url u --role r -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: a journey that is not a plain name exits 2" 'rc 2'
"$UW" --change walk --journey login --base-url u -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: no --role exits 2" 'rc 2'
"$UW" --change walk --out x --journey login --base-url u --role r -- true > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: --change and --out together exit 2" 'rc 2'

# @S-evidence-056
# The repository's own app commands: walk_up_cmd= / walk_seed_cmd= / walk_down_cmd=.
# Trust is the user's global git config (ant.trustedRepo), a file of this suite's.
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "$GIT_CONFIG_GLOBAL"
A="$T/app.calls"
cat > "$W/up.sh" <<'G'
#!/bin/sh
echo "up $*" >> "$FAKE_CALLS"
echo "starting the app"
echo "step: printed by up"
echo "up stderr" >&2
if read -r x; then echo "stdin: $x" >> "$FAKE_CALLS"; fi
printf '%s\n' "${FAKE_URL-http://127.0.0.1:3299}"
exit "${FAKE_UP_RC:-0}"
G
cat > "$W/seed.sh" <<'G'
#!/bin/sh
echo "seed $*" >> "$FAKE_CALLS"
echo "seeding" >&2
echo "admin=$FAKE_CRED_DIR/admin"
echo "member=$FAKE_CRED_DIR/member"
exit "${FAKE_SEED_RC:-0}"
G
cat > "$W/down.sh" <<'G'
#!/bin/sh
echo "down $*" >> "$FAKE_CALLS"
exit "${FAKE_DOWN_RC:-0}"
G
cat > "$W/appwalk.sh" <<'G'
#!/bin/sh
echo "walk" >> "$FAKE_CALLS"
echo "route: /login"
echo "step: sign in"
printf '%s|%s|%s\n' "$UI_WALK_BASE_URL" "${UI_WALK_CREDENTIALS-unset}" "${UI_WALK_SEED-unset}" > "$UI_WALK_DIR/env.txt"
[ -n "${FAKE_TERM_PID-}" ] && { kill -TERM "$FAKE_TERM_PID"; sleep 1; }
printf 'PNG' > "$UI_WALK_DIR/a.png"
G
chmod +x "$W"/*.sh
export FAKE_CALLS="$A" FAKE_CRED_DIR="$T/creds"
cp .ant/config "$T/config.keep"
printf 'walk_up_cmd=%s\nwalk_seed_cmd=%s\nwalk_down_cmd=%s\n' "$W/up.sh" "$W/seed.sh" "$W/down.sh" >> .ant/config
awalk() {  # <journey> [ui-walk args before --], walker appwalk.sh
  local j="$1"; shift
  rm -f "$A"
  echo typed | "$UW" --change walk --journey "$j" --role member "$@" -- "$W/appwalk.sh" > "$T/w" 2>&1
  echo $? > "$T/w.rc"
}
# The newest walk of journey app: many walks in one second end -2 ... -10, which ls sorts before -9.
awdir() { ls -td .ant/work/walk/ui/*-app* 2>/dev/null | sed -n 1p; }
calls() { [ "$(paste -sd'|' - < "$A" 2>/dev/null)" = "$1" ] || { echo "calls: $(paste -sd'|' - < "$A" 2>/dev/null)"; false; }; }
nd="$(ls -d .ant/work/walk/ui/* | wc -l)"
awalk app
check "ui-walk: walk_up_cmd= in a repository the user has not trusted is refused, exit 2, nothing run or created, naming how to trust it" \
  'rc 2 && [ ! -e "$A" ] && [ "$(ls -d .ant/work/walk/ui/* | wc -l)" = "$nd" ] && grep -qF "git config --global --add ant.trustedRepo $(cd -P "$R" && pwd -P)" "$T/w" && last "$T/w" | grep -q "^ui-walk: not run (.*not trusted" || { cat "$T/w"; false; }'
git config --global --add ant.trustedRepo "$(cd -P "$R" && pwd -P)"
awalk app
d="$(awdir)"
check "ui-walk: trusted, no --base-url: up, seed, the walk, down, in that order, each given the app's name (the change), stdin closed" \
  'rc 0 && calls "up walk|seed walk|walk|down walk" && last "$T/w" | grep -q "^ui-walk: PASS" || { cat "$T/w"; false; }'
check "ui-walk: up's last stdout line is the base URL; the walk sees the --role's credentials file and the seed's role lines" \
  '[ "$(cat "$d/env.txt")" = "http://127.0.0.1:3299|$T/creds/member|$(cd -P "$R" && pwd -P)/$d/seed.out" ] && grep -qx "member=$T/creds/member" "$d/seed.out"'
check "ui-walk: the app commands' output is in app.log, walk.md names the app and the URL, the journey is VERIFIED" \
  'grep -q "starting the app" "$d/app.log" && grep -q "up stderr" "$d/app.log" && grep -q "seeding" "$d/app.log" && grep -qx -- "- app: walk (walk_up_cmd)" "$d/walk.md" && grep -qx -- "- base url: http://127.0.0.1:3299" "$d/walk.md" && grep -q "^VERIFIED app -- " .ant/work/walk/walk'
awalk app --app other --seed logins --seed fair-use-audit
check "ui-walk: --app names the app; each --seed flag follows the name" 'rc 0 && calls "up other|seed other logins fair-use-audit|walk|down other" || { cat "$T/w"; false; }'
UI_WALK_CREDENTIALS=stale awalk app --role nobody
d="$(awdir)"
check "ui-walk: a role the seed printed no line for leaves UI_WALK_CREDENTIALS unset" 'rc 0 && [ "$(cut -d"|" -f2 "$d/env.txt")" = unset ]'
for u in "http://127.0.0.1:3299/x" "ftp://h:1" "http://h:1 rm" "" "http://"; do
  FAKE_URL="$u" awalk app
  d="$(awdir)"
  check "ui-walk: up's last line '$u' is no base URL: could not run, the walk not run, the app taken down" \
    'rc 2 && calls "up walk|down walk" && grep -q "^INCONCLUSIVE app -- needs: a walk that runs (walk_up_cmd printed no http(s)://<host>\[:<port>\] as its last stdout line" .ant/work/walk/walk && grep -qx -- "- result: not run (walk_up_cmd printed no http(s)://<host>\[:<port>\] as its last stdout line)" "$d/walk.md" || { cat "$T/w"; false; }'
done
FAKE_UP_RC=3 awalk app
d="$(awdir)"
check "ui-walk: an up that exits non-zero could not run, and down does not run: a failed up removes what it started, and may have refused because the app of that name runs (review r1 opus H1)" \
  'rc 2 && calls "up walk" && last "$T/w" | grep -q "^ui-walk: NOT RUN (walk_up_cmd exited 3)" || { cat "$T/w"; false; }'
check "ui-walk: a walk that did not run lists no step or route, whatever up printed (review r1 sonnet L1)" \
  'grep -qx -- "- steps: 0: none" "$d/walk.md" && grep -qx -- "- route: none" "$d/walk.md"'
FAKE_SEED_RC=4 awalk app
check "ui-walk: a seed that exits non-zero could not run; the walk not run, down runs" \
  'rc 2 && calls "up walk|seed walk|down walk" && last "$T/w" | grep -q "^ui-walk: NOT RUN (walk_seed_cmd exited 4)" || { cat "$T/w"; false; }'
FAKE_DOWN_RC=5 awalk app
d="$(awdir)"
check "ui-walk: a down that exits non-zero is a failed cleanup: exit 1, the last line says so, walk.md records it, the journey stays VERIFIED" \
  'rc 1 && last "$T/w" | grep -q "^ui-walk: FAILED (cleanup: walk_down_cmd exited 5; the app may still be up: " && grep -qx -- "- cleanup: failed (walk_down_cmd exited 5)" "$d/walk.md" && grep -q "^VERIFIED app -- " .ant/work/walk/walk || { cat "$T/w"; false; }'
rm -f "$A"
"$UW" --change walk --journey app --role member -- "$W/appwalk.sh" > "$T/w" 2>&1 &
upid=$!
FAKE_TERM_PID=$upid wait "$upid"; echo $? > "$T/w.rc"
check "ui-walk: a walk whose ui-walk gets TERM still takes the app down" 'calls "up walk|seed walk|walk|down walk" || { cat "$T/w"; false; }'
awalk app --base-url http://localhost:3000
check "ui-walk: --base-url given: none of the keys runs" 'rc 0 && calls "walk" || { cat "$T/w"; false; }'
sed -i.bak '/^walk_down_cmd=/d;/^walk_seed_cmd=/d' .ant/config && rm -f .ant/config.bak
awalk app
d="$(awdir)"
check "ui-walk: only walk_up_cmd=: up and the walk run, no credentials, a line says the app was left up" \
  'rc 0 && calls "up walk|walk" && grep -q "walk_down_cmd= is not set: the app walk is left up" "$T/w" && [ "$(cat "$d/env.txt")" = "http://127.0.0.1:3299|unset|unset" ] || { cat "$T/w"; false; }'
"$UW" --out "$T/night2" --journey app --role member -- "$W/appwalk.sh" > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: --out with walk_up_cmd= and no --app is refused, exit 2" 'rc 2 && grep -q "\-\-app" "$T/w" && [ ! -e "$T/night2" ]'
git worktree add -q "$T/lwt" >/dev/null 2>&1; cp .ant/config "$T/lwt/.ant/config"
rm -f "$A"
(cd "$T/lwt" && "$UW" --out "$T/night3" --app lwt --journey app --role member -- "$W/appwalk.sh") > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: a linked worktree is trusted through its trusted main checkout" 'rc 0 && calls "up lwt|walk" || { cat "$T/w"; false; }'
R2="$T/repo2"; mkdir -p "$R2"
{ git -C "$R2" init -q && git -C "$R2" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty --no-verify -m seed && git -C "$R2" worktree add -q "$T/lwt2"; } >/dev/null 2>&1
mkdir -p "$T/lwt2/.ant"; cp .ant/config "$T/lwt2/.ant/config"
rm -f "$A"
(cd "$T/lwt2" && "$UW" --out "$T/night4" --app lwt2 --journey app --role member -- "$W/appwalk.sh") > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: a linked worktree of a main checkout nobody trusted is refused" 'rc 2 && [ ! -e "$A" ] && [ ! -e "$T/night4" ] && grep -q "not trusted" "$T/w" || { cat "$T/w"; false; }'
mkdir -p "$T/forged/.ant"; cp .ant/config "$T/forged/.ant/config"
wtadm="$(git rev-parse --git-common-dir)/worktrees/lwt"
printf 'gitdir: %s\n' "$(cd -P "$wtadm" && pwd -P)" > "$T/forged/.git"
rm -f "$A"
(cd "$T/forged" && "$UW" --out "$T/night5" --app forged --journey app --role member -- "$W/appwalk.sh") > "$T/w" 2>&1; echo $? > "$T/w.rc"
check "ui-walk: a directory whose .git file names a trusted repository's worktree entry is refused (review r1 opus M1)" \
  'rc 2 && [ ! -e "$A" ] && [ ! -e "$T/night5" ] && grep -q "not trusted" "$T/w" || { cat "$T/w"; false; }'
cp .ant/config "$T/linked.config"; rm -f .ant/config; ln -s "$T/linked.config" .ant/config
rm -f "$A"
awalk app
check "ui-walk: a .ant/config that is a link is not read: no key runs (review r1 opus M1)" \
  'rc 2 && [ ! -e "$A" ] && grep -q "\-\-base-url, --role and a command after -- are required" "$T/w" || { cat "$T/w"; false; }'
rm -f .ant/config
cp "$T/config.keep" .ant/config
awalk app --base-url http://localhost:3000
check "ui-walk: no keys: as before, nothing else runs" 'rc 0 && calls "walk" || { cat "$T/w"; false; }'
unset GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM

# @S-evidence-032
ev() { "$ANT" change approve walk >/dev/null 2>&1; "$ANT" evidence walk --tier 1 > "$T/e" 2>&1; }
rm -rf .ant/work/walk/walk .ant/work/walk/ui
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
sed -i.bak 's/^VERIFIED login /VERIFIED checkout /' .ant/work/walk/walk && rm -f .ant/work/walk/walk.bak
check "evidence: a VERIFIED journey that cites another journey's walk fails (review CD r1)" \
  '! ev && grep -q "checkout: the walk in .* is of journey login" "$T/e" || { cat "$T/e"; false; }'
rm -f .ant/work/walk/walk
walk login good.sh
d="$(wdir login)"
echo "- result: fail (edited)" >> "$d/walk.md"
check "evidence: a cited walk whose last result is not pass fails" '! ev && grep -q "login: .*did not pass" "$T/e" || { cat "$T/e"; false; }'
rm -rf "$d"
check "evidence: a cited walk directory that does not exist fails" '! ev && grep -q "login: .*no walk.md" "$T/e" || { cat "$T/e"; false; }'
sed -i.bak '/^ui_paths=/d' .ant/config && rm -f .ant/config.bak
check "evidence: without ui_paths= a cited walk is still checked" '! ev && grep -q "login: .*no walk.md" "$T/e" || { cat "$T/e"; false; }'

# @S-evidence-035
rm -rf .ant/work/walk/walk .ant/work/walk/ui
walk login exit3.sh
check "evidence: a walk that ran and failed fails the run before any layer runs: the journey is broken" \
  '! ev && grep -q "UI walk failed: login" "$T/e" && grep -q "nothing ran" "$T/e" || { cat "$T/e"; false; }'
echo "NOT VERIFIED login -- needs: a seeded tenant" > .ant/work/walk/walk
check "evidence: the newest walk of a journey failed fails the run whatever the walk file says of it" \
  '! ev && grep -q "UI walk failed: login" "$T/e" || { cat "$T/e"; false; }'
walk login good.sh
check "evidence: walked again and passed, the journey is verified" 'ev || { cat "$T/e"; false; }'
walk cart cannot77.sh
check "evidence: a walk that could not run is INCONCLUSIVE debt: the run passes and lists it" \
  'ev && grep -q "INCONCLUSIVE: cart -- needs: a walk that runs (the walk could not start (exit 77)" .ant/work/walk/EVIDENCE.md || { cat "$T/e"; false; }'
# Two walks of one journey in one second: <stamp>-<journey>, then -2.
fake() {  # <dir name> <result>
  mkdir -p ".ant/work/walk/ui/$1"; printf 'PNG' > ".ant/work/walk/ui/$1/a.png"
  printf -- '- journey: login\n- result: %s\n' "$2" > ".ant/work/walk/ui/$1/walk.md"
}
rm -rf .ant/work/walk/ui; echo "NOT VERIFIED login -- needs: a seeded tenant" > .ant/work/walk/walk
fake 20250101T000000Z-login "fail (the walk exited 1 after 2 step(s))"; fake 20250101T000000Z-login-2 pass
check "evidence: the newest walk decides: the second walk of a journey in one second (-2) passed" 'ev || { cat "$T/e"; false; }'
rm -rf .ant/work/walk/ui
fake 20250101T000000Z-login pass; fake 20250101T000000Z-login-2 "fail (the walk exited 1 after 2 step(s))"
fake 20241231T235959Z-login pass
check "evidence: the newest walk decides: the second walk of a journey in one second (-2) failed" '! ev && grep -q "UI walk failed: login -- the newest walk (.ant/work/walk/ui/20250101T000000Z-login-2/)" "$T/e" || { cat "$T/e"; false; }'
rm -rf .ant/work/walk/ui
printf 'FAILED checkout -- the total was wrong\n' > .ant/work/walk/walk
check "evidence: a FAILED line in the walk file fails the run" '! ev && grep -q "UI walk failed: checkout" "$T/e" || { cat "$T/e"; false; }'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
