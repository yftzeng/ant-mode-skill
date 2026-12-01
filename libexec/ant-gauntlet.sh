#!/usr/bin/env bash
# ant gauntlet lint     -- refuse a .ant/gauntlet.conf whose layers cannot fail
# ant gauntlet suggest  -- print candidate layers for the languages in this repo
#
# lint runs before `ant evidence` runs anything. It reads the conf text, not
# the scripts a layer calls: a wrapper script that swallows its own failure is
# out of its sight, and a negative control is how that shows.
#
# suggest prints and never writes. Languages are data (libexec/
# gauntlet-tools.tsv), not per-language scripts: the command that works is
# the project's own (its Makefile, its CI, its container), so suggest lists
# those first and the generic tool lines after, for a human or agent to copy
# into .ant/gauntlet.conf and adapt.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

# A command that cannot fail, or hides why it failed. Each entry is an ERE.
SWALLOW='[|][|][[:space:]]*(true|:|exit[[:space:]]+0)([[:space:]]|;|$)|;[[:space:]]*(true|:)[[:space:]]*($|;|#)|[0-9]*&?>[[:space:]]*/dev/null[[:space:]]+2>&1|2>[[:space:]]*/dev/null|&>[[:space:]]*/dev/null|2>&-|set[[:space:]]+\+e'
# A coverage layer, by its name or its command; and what a threshold looks like.
COVERAGE='(^|[^a-z])cov([^a-z]|erage|$)|coverage|llvm-cov|jacoco|scoverage'
THRESHOLD='fail[-_]under|threshold|check-coverage|minimum'
# S-gauntlet-021: a layer that runs the kit's model checker.
MODELCHECK='(^|[[:space:]/])modelcheck\.sh([[:space:]]|$)'

problems=0 n=0 l_name=""
bad() { echo "  ✗ line $n, $l_name: $*"; problems=$((problems + 1)); }

lint() {
  local conf_file="$ROOT/.ant/gauntlet.conf"
  local ctext crc=0
  # S-antchup-012: ant doctor runs lint in any repository -- read through lib.sh repo_file.
  ctext="$(repo_file "$conf_file")" || crc=$?
  [ "$crc" -ne 1 ] || { echo "ant gauntlet lint: FAILED (no .ant/gauntlet.conf -- ant init writes one)"; return 1; }
  [ "$crc" -ne 2 ] || { echo "ant gauntlet lint: FAILED (.ant/gauntlet.conf $REPO_FILE_NOTREAD)"; return 1; }
  local layers=0 seen=" " line l_tier l_expect l_cmd hit re err rc
  local mc_spec mc_pass="" mc_ctrl=" "
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    IFS='|' read -r l_name l_tier l_expect l_cmd <<< "$line"
    l_name="$(trim "$l_name")"
    case "$l_name" in \#*) continue ;; esac
    if [ -z "$l_name" ]; then
      [ -z "$(trim "$line")" ] && continue
      l_name="(no name)"; bad "a layer without a name is skipped by every reader -- name it"; continue
    fi
    layers=$((layers + 1))
    l_tier="$(trim "$l_tier")" l_expect="$(trim "$l_expect")" l_cmd="$(trim "$l_cmd")"
    [[ "$l_name" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || bad "a layer name is letters, digits, . _ - (it names the log file)"
    case "$l_name" in review|cross-vendor) bad "$l_name is reserved: it is a key of the tier 3-4 model review in the skip file and the report" ;; esac
    case " $seen " in *" $l_name "*) bad "the name is used more than once (two layers, one log)" ;; esac
    seen="$seen$l_name "
    # A range lo-hi stops a layer at hi: the layer a higher tier's layer covers.
    case "$l_tier" in
      1|2|3|4) ;;
      [1-4]-[1-4]) [ "${l_tier%-*}" -le "${l_tier#*-}" ] || bad "a tier range is lowest-highest (got '$l_tier')" ;;
      *) bad "tier must be 1, 2, 3 or 4, or a range like 2-2 (got '$l_tier')" ;;
    esac
    case "$l_expect" in
      pass) ;;
      fail) bad "a negative control names the failure it expects: fail:<ERE> (the log must match it; a control that fails for any reason proves nothing)" ;;
      fail:?*)
        # grep: 0 or 1 is a pattern that compiled; 2 is one that did not.
        re="${l_expect#fail:}"; err="$(grep -qE -- "$re" < /dev/null 2>&1)"; rc=$?
        [ "$rc" -le 1 ] || bad "'$re' is not an extended regex: $err" ;;
      *) bad "expect must be pass or fail:<ERE> (got '$l_expect')" ;;
    esac
    [ -n "$l_cmd" ] || bad "no command"
    hit="$(grep -oE -- "$SWALLOW" <<< "$l_cmd" | head -1)"
    [ -z "$hit" ] || bad "'$(trim "$hit")' lets the layer pass whatever the command did -- handle the status, or move it into a script that does"
    # Here-strings, not `printf | grep -q`: under pipefail a reader that exits
    # early can SIGPIPE the writer, and the pipeline's status is then a race.
    if grep -qiE -- "$COVERAGE" <<< "$l_name
$l_cmd"; then
      grep -qiE -- "$THRESHOLD" <<< "$l_cmd" ||
        bad "a coverage layer without a threshold prints a number and exits 0 -- add --cov-fail-under=<n> (or the tool's equivalent), or name where it lives with '# threshold: <file and key>'"
    fi
    # S-gauntlet-021: a floor, a spec, and (for a pass) a control on that spec.
    if grep -qE -- "$MODELCHECK" <<< "$l_cmd"; then
      grep -qE -- '--min-states[[:space:]=]+[1-9][0-9]{0,14}([[:space:]]|$)' <<< "$l_cmd" ||
        bad "a model-check layer states its floor, --min-states <n> (n >= 1, at most 15 digits): a model that explores nothing passes without one"
      mc_spec="$(grep -oE '[^[:space:]]+\.tla([[:space:]]|$)' <<< "$l_cmd" | tail -1 | tr -d '[:space:]')"
      if [ -z "$mc_spec" ]; then bad "a model-check layer names its .tla spec"
      else
        case "$l_expect" in
          pass) mc_pass="$mc_pass$n|$l_name|$mc_spec"$'\n' ;;
          fail:?*)
            mc_ctrl="$mc_ctrl$mc_spec "
            re="${l_expect#fail:}"
            if grep -qE -- "$re" <<< "modelcheck: BROKEN (TLC did not finish)
modelcheck: TOO SMALL (3 distinct states < floor 10)"; then
              bad "'$re' also matches a BROKEN or TOO SMALL verdict -- pin the violation line (fail:Invariant <Name> is violated), or a control whose spec stopped parsing counts as a catch"
            fi ;;
        esac
      fi
    fi
  done <<<"$ctext"
  while IFS='|' read -r n l_name mc_spec; do
    [ -n "$n" ] || continue
    case "$mc_ctrl" in *" $mc_spec "*) ;; *)
      bad "no negative control for $mc_spec: add a layer with expect fail:<the invariant-violation line> that runs modelcheck.sh on the same spec (a buggy config of it), so the model is shown able to fail" ;;
    esac
  done <<< "$mc_pass"
  [ "$layers" -gt 0 ] || { echo "ant gauntlet lint: FAILED (no layers in .ant/gauntlet.conf)"; return 1; }
  if [ "$problems" -eq 0 ]; then echo "ant gauntlet lint: OK ($layers layers)"; return 0; fi
  echo "ant gauntlet lint: FAILED ($problems problem(s) in $layers layers)"
  return 1
}

# The project's own commands: what CI already trusts. Make, just and the root
# package.json's scripts, filtered to the names gates go by.
GATE_NAMES='^(test|tests|check|lint|ci|ci-fast|precommit|pre-commit|typecheck|types|tsc|coverage|cov|audit|audits|verify|build)$'
own_commands() {
  local f t inc
  for f in Makefile makefile GNUmakefile; do
    [ -f "$f" ] || continue
    # The targets of the Makefile and of what it includes (a root Makefile is
    # often only `include make/*.mk`). Read, never run: `make -p` would.
    inc="$(sed -n 's/^-\{0,1\}include[[:space:]][[:space:]]*//p' "$f")"
    # shellcheck disable=SC2086
    { cat "$f"; for i in $inc; do [ -f "$i" ] && cat "$i"; done; } |
      sed -n 's/^\([A-Za-z0-9_.-][A-Za-z0-9_.-]*\):.*/\1/p' | grep -E "$GATE_NAMES" | sort -u |
      while IFS= read -r t; do echo "make $t"; done
    break
  done
  if [ -f justfile ]; then
    sed -n 's/^\([A-Za-z0-9_-][A-Za-z0-9_-]*\)[^=]*:.*/\1/p' justfile | grep -E "$GATE_NAMES" | sort -u |
      while IFS= read -r t; do echo "just $t"; done
  fi
  if [ -f package.json ]; then
    sed -n '/"scripts"[[:space:]]*:/,/}/s/^[[:space:]]*"\([^"]*\)"[[:space:]]*:.*/\1/p' package.json |
      grep -vx scripts | grep -E "$GATE_NAMES" | sort -u | while IFS= read -r t; do echo "npm run $t"; done
  fi
  return 0
}

suggest() {
  local tools="$ANT_HOME/libexec/gauntlet-tools.tsv" found="" count=0 out
  out="$(mktemp)"
  local own; own="$(own_commands)"
  if [ -n "$own" ]; then
    echo "# The project's own commands -- prefer these: they are what its CI already trusts."
    printf '%s\n' "$own" | sed 's/^/#   /'
    echo
  fi
  # Tracked files only: an untracked node_modules or build output is not a project.
  local files; files="$(git ls-files | grep -vE '(^|/)(node_modules|vendor|target|dist|build|\.next|\.venv)/')"
  local eco globs dirs_seen m dir slug name tier cmd cond base rc missing=""
  while IFS="$(printf '\t')" read -r eco kind globs; do
    [ "$kind" = marker ] || continue
    dirs_seen=" "
    while IFS= read -r m; do
      base="${m##*/}"
      local matched=""
      for g in $globs; do
        # shellcheck disable=SC2254
        case "$base" in $g) matched="$g" ;; esac
      done
      [ -n "$matched" ] || continue
      dir="$(dirname "$m")"
      case "$dirs_seen" in *" $dir "*) continue ;; esac
      dirs_seen="$dirs_seen$dir "
      echo "$eco"$'\t'"$dir"$'\t'"$m"$'\t'"$base" >> "$out"
    done <<< "$files"
  done < <(grep -v '^#' "$tools")

  local ecos; ecos="$(cut -f1 "$out" | awk '!seen[$0]++')"
  for eco in $ecos; do
    count=$((count + 1)); found="${found:+$found, }$eco"
    local per; per="$(awk -F'\t' -v e="$eco" '$1 == e' "$out" | wc -l | tr -d ' ')"
    while IFS="$(printf '\t')" read -r _ dir m base; do
      echo "# $eco ($m)"
      # One directory: <eco>-<layer>. Several: add the directory's name, or
      # its whole path when two share a name (backend/ and x/backend/).
      slug=""
      if [ "$per" -gt 1 ]; then
        slug="-$(basename "$dir")"
        [ "$(awk -F'\t' -v e="$eco" -v b="${dir##*/}" '$1 == e { n = split($2, p, "/"); if (p[n] == b) c++ } END { print c + 0 }' "$out")" -gt 1 ] &&
          slug="-$(printf '%s' "$dir" | tr '/' '-')"
      fi
      while IFS="$(printf '\t')" read -r _ _ name tier cmd cond; do
        case "$cond" in
          "") ;;
          unsafe)
            # git grep: 0 found, 1 none, anything else the search broke.
            git grep -qw unsafe -- "$dir/*.rs"; rc=$?
            [ "$rc" -eq 1 ] && continue
            [ "$rc" -eq 0 ] || { echo "# ($eco $dir: could not search for unsafe, rc $rc -- miri left out)"; continue; } ;;
          file:*)
            # A tracked file in the marker's directory (a glob): the tool's own config.
            local want="${cond#file:}" pre hit=""
            pre="$dir/"; [ "$dir" = . ] && pre=""
            while IFS= read -r f; do
              # shellcheck disable=SC2254
              case "$f" in $pre$want) hit=1; break ;; esac
            done <<< "$files"
            [ -n "$hit" ] || continue ;;
          grep:*)
            # grep:<glob>:<ERE> -- code of that kind under the directory. Same three
            # outcomes as unsafe: a broken search is said, never read as "none".
            local rest="${cond#grep:}"
            git grep -qE -- "${rest#*:}" -- "$dir/${rest%%:*}" 2>/dev/null; rc=$?
            [ "$rc" -eq 1 ] && continue
            [ "$rc" -eq 0 ] || { echo "# ($eco $dir: could not search for ${rest#*:}, rc $rc -- $name left out)"; continue; } ;;
          *) # shellcheck disable=SC2254
             case "$base" in $cond) ;; *) continue ;; esac ;;
        esac
        cmd="${cmd//\{dir\}/$dir}"; cmd="${cmd//\{manifest\}/$m}"
        local note=""
        [ "$cond" = unsafe ] && note="   # unsafe code here: miri finds UB the tests cannot; nightly + slow, so tier 3"
        printf '%-20s | %s | pass | %s%s\n' "$eco$slug-$name" "$tier" "$cmd" "$note"
        local tool; tool="$(printf '%s' "$cmd" | sed 's/^cd [^&]*&& //' | awk '{print $1}')"
        case "$tool" in npx) tool=node ;; ./*|vendor/bin/*|bin/*|scripts/*) tool="" ;; esac
        if [ -n "$tool" ] && ! command -v "$tool" >/dev/null 2>&1; then
          case " $missing " in *" $tool "*) ;; *) missing="${missing:+$missing }$tool" ;; esac
        fi
      done < <(awk -F'\t' -v e="$eco" '$1 == e && $2 == "layer"' "$tools")
      echo
    done < <(awk -F'\t' -v e="$eco" '$1 == e' "$out")
  done
  rm -f "$out"
  echo "# any ecosystem"
  awk -F'\t' '$1 == "any" && $2 == "layer" { printf "%-20s | %s | pass | %s\n", $3, $4, $5 }' "$tools"
  echo
  [ -z "$missing" ] || echo "# not on PATH here: $missing -- use the project's own target, a container, or install them"
  echo "# Copy what applies into .ant/gauntlet.conf; a layer that cannot run here goes in .ant/work/<name>/skip with its reason."
  echo "ant gauntlet suggest: $count ecosystems${found:+ ($found)} -- nothing was written"
}

case "${1:-}" in
  lint) lint ;;
  suggest) suggest ;;
  *) echo "ant gauntlet: lint | suggest" >&2; exit 2 ;;
esac
