#!/usr/bin/env bash
# Part of the ant-mode kit -- the last line is the verdict.
# Walk one UI journey with a script (Playwright or any other runner) and keep
# what it saw: screenshots or a video, the routes and the steps. It is the
# runner behind a change's walk file (S-evidence-027) and a nightly replay.
#
#   scripts/ui-walk.sh --change <name> --journey <journey> --base-url <url> --role <role> -- <command ...>
#   scripts/ui-walk.sh --out <dir>     --journey <journey> --base-url <url> --role <role> -- <command ...>
#
# The command runs from the repository root with stdin closed and
#   UI_WALK_BASE_URL  the app to walk (a disposable stack, never a shared one)
#   UI_WALK_DIR       where it must save its screenshots (.png .jpg .jpeg .webp)
#                     or video (.webm .mp4)
#   UI_WALK_ROLE      the role it signs in as
#   UI_WALK_JOURNEY   the journey's name
# and prints one "route: <path>" line per page it opens and one "step: <text>"
# line as each action begins, which walk.md lists. The directory is
# .ant/work/<name>/ui/<UTC stamp>-<journey>/ (with --out, <dir>/<stamp>-<journey>/).
#
# Three outcomes (S-evidence-034, S-evidence-035), told apart by the command's
# exit status and its step lines -- never by the wording of its output:
#   pass         exit 0, a screenshot or a video saved, a route and a step printed
#   could not run  exit 77 (the walk's own "cannot start": no browser, the app
#                not up, no account), 126/127 (not executable, not found), or a
#                non-zero exit before the first "step:" line
#   ran, failed  anything else: a non-zero exit after a step began, or exit 0
#                without a screenshot or video, a route or a step
# With --change the journey's line in .ant/work/<name>/walk is written (an
# earlier line for the same journey is replaced): "VERIFIED <journey> -- <n>
# step(s) on <routes> as <role>: <dir>/ (<k> screenshot(s), <v> video(s))",
# "FAILED <journey> -- <why>: <dir>/ (run.log)" -- the journey is broken and
# ant evidence fails -- or "INCONCLUSIVE <journey> -- needs: a walk that runs
# (<why>; <dir>/run.log)", walk debt ant evidence lists.
#
# Exit 0 PASS, 1 FAILED (the walk ran and did not pass), 2 not run (the walk
# could not run; or usage, no such change, no repository: nothing created).
#
# The app, from the repository's own commands (S-evidence-056). With no
# --base-url and walk_up_cmd= in .ant/config, the run is
#   <walk_up_cmd> <app>                    its last stdout line is the base URL,
#                                          http(s)://<host>[:<port>] and nothing else
#   <walk_seed_cmd> <app> [<flag>...]      optional; prints "<role>=<file>" lines,
#                                          never a secret; --seed <flag>, repeated
#   the walk, with UI_WALK_SEED (those lines) and UI_WALK_CREDENTIALS (the file
#                                          of the --role's line, if any) set
#   <walk_down_cmd> <app>                  on every exit after an up that did not
#                                          fail; exit 0 only when nothing is left
# <app> is --app <name>, else the --change name. Each value is split on blanks
# and run without a shell from the repository root, stdin closed, output in
# app.log. They are the repository's text, so they run only where the user
# trusted the repository (git config --global --add ant.trustedRepo <its
# top-level directory>, as ant status reads it); elsewhere the run is refused.
# An up or seed that fails is a walk that could not run; a failed up removes
# what it started itself (it may have refused because an app of that name
# runs: down is not run). A down that fails is a failed cleanup (exit 1). With --base-url, or without walk_up_cmd=, none runs.
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ui-walk: not run (not in a git repository)"; exit 2; }
cd "$ROOT" || exit 2
usage="--change <name> | --out <dir>, --journey <journey>, --base-url <url>, --role <role>, then -- <command>"
change="" out="" journey="" base_url="" role="" app="" seeds=()
while [ $# -gt 0 ]; do
  case "$1" in
    --change|--out|--journey|--base-url|--role|--app|--seed)
      [ $# -ge 2 ] || { echo "ui-walk: not run ($1 needs a value; $usage)"; exit 2; }
      case "$1" in
        --change) change="$2" ;; --out) out="$2" ;; --journey) journey="$2" ;;
        --base-url) base_url="$2" ;; --role) role="$2" ;;
        --app) app="$2" ;; --seed) seeds+=("$2") ;;
      esac
      shift 2 ;;
    --) shift; break ;;
    *) echo "ui-walk: not run (unknown argument '$1'; $usage)"; exit 2 ;;
  esac
done
{ [ -n "$change" ] && [ -z "$out" ]; } || { [ -z "$change" ] && [ -n "$out" ]; } ||
  { echo "ui-walk: not run (one of --change <name> or --out <dir>; $usage)"; exit 2; }
[ -z "$change" ] || [[ "$change" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "ui-walk: not run (--change takes a plain name: a-z, 0-9, -)"; exit 2; }
[[ "$journey" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "ui-walk: not run (--journey takes a plain name: letters, digits, . _ -)"; exit 2; }
# S-evidence-056: the app keys count only with no --base-url, and only from a
# regular .ant/config (a link is not read).
wconf() { [ -f .ant/config ] && [ ! -L .ant/config ] || return 0; sed -n "s/^$1=//p" .ant/config | head -1; }
up_cmd=""
[ -n "$base_url" ] || up_cmd="$(wconf walk_up_cmd)"
{ [ -n "$base_url" ] || [ -n "$up_cmd" ]; } && [ -n "$role" ] && [ $# -gt 0 ] || { echo "ui-walk: not run (--base-url, --role and a command after -- are required)"; exit 2; }
case "$base_url$role" in *[[:cntrl:]]*) echo "ui-walk: not run (a control character in --base-url or --role)"; exit 2 ;; esac
if [ -n "$up_cmd" ]; then
  seed_cmd="$(wconf walk_seed_cmd)" down_cmd="$(wconf walk_down_cmd)"
  read -r -a up_argv <<<"$up_cmd"; read -r -a seed_argv <<<"$seed_cmd"; read -r -a down_argv <<<"$down_cmd"
  [ "${#up_argv[@]}" -gt 0 ] || { echo "ui-walk: not run (walk_up_cmd= in .ant/config is blank)"; exit 2; }
  app="${app:-$change}"
  [ -n "$app" ] || { echo "ui-walk: not run (with --out, --app <name> names the app walk_up_cmd= starts)"; exit 2; }
  [[ "$app" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo "ui-walk: not run (--app takes a plain name: a-z, 0-9, _ -)"; exit 2; }
  for f in ${seeds[@]+"${seeds[@]}"}; do
    [[ "$f" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "ui-walk: not run (--seed takes a plain name: letters, digits, . _ -)"; exit 2; }
  done
  # Trusted as lib.sh repo_trusted judges it: the real top-level path listed
  # exactly under ant.trustedRepo in the user's global or system git config,
  # or a linked worktree whose main checkout is listed and lists it.
  walk_trusted() {
    local me gc main t w
    local -a ts=()
    me="$(cd -P "$ROOT" 2>/dev/null && pwd -P)" && [ -n "$me" ] || return 1
    case "$me" in *$'\n'*) return 1 ;; esac
    while IFS= read -r -d '' t; do
      while [ "${#t}" -gt 1 ] && [ "${t%/}" != "$t" ]; do t="${t%/}"; done
      ts+=("$t")
    done < <({ git config --system -z --path --get-all ant.trustedrepo; git config --global -z --path --get-all ant.trustedrepo; } 2>/dev/null)
    listed() { local x; for x in ${ts[@]+"${ts[@]}"}; do [ "$x" = "$1" ] && return 0; done; return 1; }
    listed "$me" && return 0
    gc="$(git rev-parse --git-common-dir 2>/dev/null)" && [ -n "$gc" ] || return 1
    case "$gc" in /*) ;; *) gc="$ROOT/$gc" ;; esac
    gc="$(cd -P "$gc" 2>/dev/null && pwd -P)" && [ "${gc##*/}" = .git ] || return 1
    main="${gc%/*}"
    [ "$main" != "$me" ] && listed "$main" || return 1
    while IFS= read -r w; do
      [ "$(cd -P "$w" 2>/dev/null && pwd -P)" = "$me" ] && return 0
    done < <(git -C "$main" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
    return 1
  }
  walk_trusted || { echo "ui-walk: not run (walk_up_cmd= in .ant/config is this repository's own command, and this repository is not trusted, so it is not run -- to trust it (your call, never the repo's): git config --global --add ant.trustedRepo $(LC_ALL=C printf '%q' "$(cd -P "$ROOT" && pwd -P)"); or walk a running app with --base-url)"; exit 2; }
fi
if [ -n "$change" ]; then
  [ -f ".ant/work/$change/base" ] || { echo "ui-walk: not run (no change $change -- ant change new $change)"; exit 2; }
  parent=".ant/work/$change/ui"
else
  parent="${out%/}"
fi

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
dir="$parent/$stamp-$journey"
n=1; while [ -e "$dir" ]; do n=$((n + 1)); dir="$parent/$stamp-$journey-$n"; done
mkdir -p "$dir" || { echo "ui-walk: not run (cannot create $dir)"; exit 2; }
case "$dir" in /*) abs="$dir" ;; *) abs="$ROOT/$dir" ;; esac
started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
app_why="" app_up="" cleanup=""
if [ -n "$up_cmd" ]; then
  # Down once, on every exit after up began; a failure is a failed cleanup.
  app_down() {
    [ -n "$app_up" ] || return 0
    app_up=""
    # A failed up removes what it started itself, and may have refused because
    # an app of this name runs (another walk's): never take that one down.
    [ -z "$urc" ] || [ "$urc" -eq 0 ] || return 0
    if [ "${#down_argv[@]}" -eq 0 ]; then cleanup_note="walk_down_cmd= is not set: the app $app is left up"; echo "ui-walk: $cleanup_note"; return 0; fi
    "${down_argv[@]}" "$app" < /dev/null >> "$dir/app.log" 2>&1
    local drc=$?
    [ "$drc" -eq 0 ] || cleanup="walk_down_cmd exited $drc"
  }
  cleanup_note=""
  down_shown="$(printf '%s' "$down_cmd" | LC_ALL=C tr -d '\000-\037\177')"
  trap 'app_down; [ -z "$cleanup" ] || echo "ui-walk: FAILED (cleanup: $cleanup; the app may still be up: $down_shown $app) -> $dir"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  unset UI_WALK_SEED UI_WALK_CREDENTIALS
  urc="" app_up=1
  "${up_argv[@]}" "$app" < /dev/null > "$dir/up.out" 2>> "$dir/app.log"
  urc=$?
  cat "$dir/up.out" >> "$dir/app.log"
  base_url="$(tail -n 1 "$dir/up.out")"
  rm -f "$dir/up.out"
  if [ "$urc" -ne 0 ]; then app_why="walk_up_cmd exited $urc"; base_url=""
  elif ! printf '%s\n' "$base_url" | LC_ALL=C grep -Eqx 'https?://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?'; then
    app_why="walk_up_cmd printed no http(s)://<host>[:<port>] as its last stdout line"; base_url=""
  elif [ "${#seed_argv[@]}" -gt 0 ]; then
    "${seed_argv[@]}" "$app" ${seeds[@]+"${seeds[@]}"} < /dev/null > "$dir/seed.out" 2>> "$dir/app.log"
    src=$?
    if [ "$src" -ne 0 ]; then app_why="walk_seed_cmd exited $src"
    else
      export UI_WALK_SEED="$abs/seed.out"
      creds="$(r="$role=" awk 'index($0, ENVIRON["r"]) == 1 { print substr($0, length(ENVIRON["r"]) + 1); exit }' "$dir/seed.out")"
      case "$creds" in ""|*[[:cntrl:]]*) ;; *) export UI_WALK_CREDENTIALS="$creds" ;; esac
    fi
  fi
fi
if [ -z "$app_why" ]; then
  UI_WALK_BASE_URL="$base_url" UI_WALK_DIR="$abs" UI_WALK_ROLE="$role" UI_WALK_JOURNEY="$journey" \
    "$@" < /dev/null > "$dir/run.log" 2>&1
  rc=$?
else
  { echo "ui-walk: $app_why"; tail -n 40 "$dir/app.log"; } > "$dir/run.log"
  rc=77
fi
finished="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# What the command printed is its own text: no control character, no " -- "
# (the walk line's separator), and a bounded length.
clean() { LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/ -- / - /g'; }
routes="$(sed -n 's/^route: *//p' "$dir/run.log" | clean | awk 'NF' | head -20 | paste -sd, - | sed 's/,/, /g' | cut -c1-200)"
steps="$(sed -n 's/^step: *//p' "$dir/run.log" | clean | awk 'NF' | head -50 | paste -sd';' - | sed 's/;/; /g' | cut -c1-1000)"
nsteps="$(grep -c '^step: ' "$dir/run.log")"
# A walk the app keys kept from running took no step, whatever up printed.
[ -z "$app_why" ] || { routes="" steps="" nsteps=0; }
shots="$(find "$dir" -maxdepth 1 -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) | wc -l | tr -d ' ')"
videos="$(find "$dir" -maxdepth 1 -type f \( -iname '*.webm' -o -iname '*.mp4' \) | wc -l | tr -d ' ')"
# Could it run? The command's own result: its exit status, and whether it
# began a step.
ran=yes
case "$rc" in
  77) ran=no why="the walk could not start (exit 77)" ;;
  126) ran=no why="the command could not be executed (exit 126)" ;;
  127) ran=no why="the command was not found (exit 127)" ;;
  0) ;;
  *) [ "$nsteps" -gt 0 ] || ran=no why="the walk exited $rc before its first step" ;;
esac
[ -z "$app_why" ] || { ran=no why="$app_why"; }
if [ "$ran" = yes ]; then
  why=""
  if [ "$rc" -ne 0 ]; then why="the walk exited $rc after $nsteps step(s)"
  elif [ "$((shots + videos))" -eq 0 ]; then why="no screenshot or video in UI_WALK_DIR"
  elif [ -z "$routes" ] || [ "$nsteps" -eq 0 ]; then why="no \"route: <path>\" or no \"step: <text>\" line"
  fi
fi
[ -z "$up_cmd" ] || app_down
{
  echo "# UI walk: $journey ($stamp)"
  echo
  echo "- journey: $journey"
  echo "- route: ${routes:-none}"
  echo "- role: $role"
  echo "- steps: $nsteps: ${steps:-none}"
  echo "- base url: $base_url"
  [ -z "$up_cmd" ] || echo "- app: $app (walk_up_cmd)"
  echo "- started: $started"
  echo "- finished: $finished"
  printf -- '- command:'; printf ' %q' "$@"; echo
  echo "- artifacts: $shots screenshot(s), $videos video(s)"
  if [ -z "$why" ]; then echo "- result: pass"
  elif [ "$ran" = yes ]; then echo "- result: fail ($why)"
  else echo "- result: not run ($why)"; fi
  if [ -n "$up_cmd" ]; then
    if [ -n "$cleanup" ]; then echo "- cleanup: failed ($cleanup)"
    elif [ -n "$cleanup_note" ]; then echo "- cleanup: none ($cleanup_note)"; fi
  fi
} > "$dir/walk.md"

if [ -n "$change" ]; then
  wf=".ant/work/$change/walk"
  if [ -z "$why" ]; then line="VERIFIED $journey -- $nsteps step(s) on $routes as $(printf '%s' "$role" | clean): $dir/ ($shots screenshot(s), $videos video(s))"
  elif [ "$ran" = yes ]; then line="FAILED $journey -- $why: $dir/ (run.log)"
  else line="INCONCLUSIVE $journey -- needs: a walk that runs ($why; $dir/run.log)"; fi
  # One line per journey: an earlier line for it is replaced.
  { [ -f "$wf" ] && awk -v j="$journey" '{ s = $0; sub(/^(VERIFIED|NOT VERIFIED|INCONCLUSIVE|FAILED) /, "", s); if (index(s, j " -- ") == 1) next; print }' "$wf"
    printf '%s\n' "$line"; } > "$wf.tmp" && mv "$wf.tmp" "$wf"
fi
if [ -n "$cleanup" ]; then
  [ -z "$why" ] || tail -n 10 "$dir/run.log" | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/^/  /'
  echo "ui-walk: the walk: ${why:-pass}"
  echo "ui-walk: FAILED (cleanup: $cleanup; the app may still be up: $down_shown $app) -> $dir"; cleanup=""; exit 1
fi
if [ -n "$why" ]; then
  tail -n 10 "$dir/run.log" | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/^/  /'
  [ "$ran" = yes ] || { echo "ui-walk: NOT RUN ($why) -> $dir"; exit 2; }
  echo "ui-walk: FAILED ($why) -> $dir"; exit 1
fi
echo "ui-walk: PASS ($shots screenshot(s), $videos video(s), $nsteps step(s)) -> $dir"
