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
# line per action, which walk.md lists. The directory is
# .ant/work/<name>/ui/<UTC stamp>-<journey>/ (with --out, <dir>/<stamp>-<journey>/).
#
# A walk passes when the command exits 0, saved a screenshot or a video, and
# printed a route and a step. With --change the journey's line in
# .ant/work/<name>/walk is written (an earlier line for the same journey is
# replaced): "VERIFIED <journey> -- <n> step(s) on <routes> as <role>: <dir>/
# (<k> screenshot(s), <v> video(s))" on a pass, "INCONCLUSIVE <journey> --
# needs: a passing walk (<why>; <dir>/run.log)" otherwise -- a failed walk
# verifies nothing, and ant evidence lists it as debt (S-evidence-034).
#
# Exit 0 PASS, 1 FAILED (the walk ran and did not pass), 2 not run (usage, no
# such change, no repository).
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ui-walk: not run (not in a git repository)"; exit 2; }
cd "$ROOT" || exit 2
usage="--change <name> | --out <dir>, --journey <journey>, --base-url <url>, --role <role>, then -- <command>"
change="" out="" journey="" base_url="" role=""
while [ $# -gt 0 ]; do
  case "$1" in
    --change|--out|--journey|--base-url|--role)
      [ $# -ge 2 ] || { echo "ui-walk: not run ($1 needs a value; $usage)"; exit 2; }
      case "$1" in
        --change) change="$2" ;; --out) out="$2" ;; --journey) journey="$2" ;;
        --base-url) base_url="$2" ;; --role) role="$2" ;;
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
[ -n "$base_url" ] && [ -n "$role" ] && [ $# -gt 0 ] || { echo "ui-walk: not run (--base-url, --role and a command after -- are required)"; exit 2; }
case "$base_url$role" in *[[:cntrl:]]*) echo "ui-walk: not run (a control character in --base-url or --role)"; exit 2 ;; esac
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
UI_WALK_BASE_URL="$base_url" UI_WALK_DIR="$abs" UI_WALK_ROLE="$role" UI_WALK_JOURNEY="$journey" \
  "$@" < /dev/null > "$dir/run.log" 2>&1
rc=$?
finished="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# What the command printed is its own text: no control character, no " -- "
# (the walk line's separator), and a bounded length.
clean() { LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/ -- / - /g'; }
routes="$(sed -n 's/^route: *//p' "$dir/run.log" | clean | awk 'NF' | head -20 | paste -sd, - | sed 's/,/, /g' | cut -c1-200)"
steps="$(sed -n 's/^step: *//p' "$dir/run.log" | clean | awk 'NF' | head -50 | paste -sd';' - | sed 's/;/; /g' | cut -c1-1000)"
nsteps="$(grep -c '^step: ' "$dir/run.log")"
shots="$(find "$dir" -maxdepth 1 -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \) | wc -l | tr -d ' ')"
videos="$(find "$dir" -maxdepth 1 -type f \( -iname '*.webm' -o -iname '*.mp4' \) | wc -l | tr -d ' ')"
why=""
if [ "$rc" -ne 0 ]; then why="the walk exited $rc"
elif [ "$((shots + videos))" -eq 0 ]; then why="no screenshot or video in UI_WALK_DIR"
elif [ -z "$routes" ] || [ "$nsteps" -eq 0 ]; then why="no \"route: <path>\" or no \"step: <text>\" line"
fi
{
  echo "# UI walk: $journey ($stamp)"
  echo
  echo "- journey: $journey"
  echo "- route: ${routes:-none}"
  echo "- role: $role"
  echo "- steps: $nsteps: ${steps:-none}"
  echo "- base url: $base_url"
  echo "- started: $started"
  echo "- finished: $finished"
  printf -- '- command:'; printf ' %q' "$@"; echo
  echo "- artifacts: $shots screenshot(s), $videos video(s)"
  if [ -z "$why" ]; then echo "- result: pass"; else echo "- result: fail ($why)"; fi
} > "$dir/walk.md"

if [ -n "$change" ]; then
  wf=".ant/work/$change/walk"
  if [ -z "$why" ]; then line="VERIFIED $journey -- $nsteps step(s) on $routes as $(printf '%s' "$role" | clean): $dir/ ($shots screenshot(s), $videos video(s))"
  else line="INCONCLUSIVE $journey -- needs: a passing walk ($why; $dir/run.log)"; fi
  # One line per journey: an earlier line for it is replaced.
  { [ -f "$wf" ] && awk -v j="$journey" '{ s = $0; sub(/^(VERIFIED|NOT VERIFIED|INCONCLUSIVE) /, "", s); if (index(s, j " -- ") == 1) next; print }' "$wf"
    printf '%s\n' "$line"; } > "$wf.tmp" && mv "$wf.tmp" "$wf"
fi
if [ -n "$why" ]; then
  tail -n 10 "$dir/run.log" | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/^/  /'
  echo "ui-walk: FAILED ($why) -> $dir"; exit 1
fi
echo "ui-walk: PASS ($shots screenshot(s), $videos video(s), $nsteps step(s)) -> $dir"
