#!/usr/bin/env bash
# ant upstream lint                 every adapted reference has a row in UPSTREAM.tsv, and each row is true
# ant upstream status [--strict]    which upstreams moved since the commit a row records
#
# ant-mode adapts text from other projects. UPSTREAM.tsv records, per adapted
# source, the upstream commit it was read at, so a moved upstream can be diffed
# against exactly what was read (feature: upstream). Columns, tab separated,
# after a header line:
#   local  source  repo  path  commit  basis  recorded  license
# ANT_UPSTREAM_ROOT points the commands at another tree (tests); the default is
# the plugin itself.
set -uo pipefail
ANT_HOME="${ANT_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ROOT="${ANT_UPSTREAM_ROOT:-$ANT_HOME}"
REC="$ROOT/UPSTREAM.tsv"
# The two phrases a credit is written with. Spelled in pieces so this script
# and its test do not credit anything themselves.
ADAPTED="Adapted"" from"
INSPIRED="Inspired"" by \\["

rows() { [ -f "$REC" ] && tail -n +2 "$REC" | grep -v '^[[:space:]]*$'; }

cmd_lint() {
  local problems=0 n=0 line f rest text
  say() { echo "  ✗ $*"; problems=$((problems + 1)); }
  if [ ! -f "$REC" ]; then
    say "UPSTREAM.tsv is missing at ${REC#"$ROOT"/} -- a lost record is not a clean one"
  else
    while IFS= read -r line; do
      n=$((n + 1))
      local IFS=$'\t' fields
      read -r -a fields <<< "$line"
      unset IFS
      local where="UPSTREAM.tsv row $n (${fields[0]:-?} / ${fields[1]:-?})"
      if [ "${#fields[@]}" -ne 8 ]; then say "$where: ${#fields[@]} fields, need 8"; continue; fi
      [[ "${fields[4]}" =~ ^[0-9a-f]{40}$ ]] || say "$where: commit '${fields[4]}' is not a full 40-character sha"
      case "${fields[5]}" in at-adoption | inferred | followed) ;; *) say "$where: basis '${fields[5]}' is not at-adoption, inferred or followed" ;; esac
      [[ "${fields[6]}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || say "$where: recorded '${fields[6]}' is not YYYY-MM-DD"
      [[ "${fields[2]}" == https://* ]] || say "$where: repo '${fields[2]}' is not an https URL"
      if [ ! -f "$ROOT/${fields[0]}" ]; then
        say "$where: ${fields[0]} does not exist"
      elif ! grep -qF -- "${fields[1]}" "$ROOT/${fields[0]}"; then
        say "$where: ${fields[0]} no longer mentions '${fields[1]}'"
      fi
    done < <(rows)
    [ "$n" -gt 0 ] || say "UPSTREAM.tsv has no rows -- an empty record is not a clean one"
  fi
  # Every credit line needs a row naming its file and a source the line contains.
  # test/ and specs/ quote the pattern as fixtures and scenario text, not credits.
  while IFS= read -r line; do
    f="${line%%:*}"; rest="${line#*:}"; text="${rest#*:}"
    if ! rows 2> /dev/null | awk -F'\t' -v f="$f" -v t="$text" '$1 == f && index(t, $2) { found = 1 } END { exit !found }'; then
      say "$f: '$(sed 's/^[[:space:]]*//' <<< "$text" | cut -c1-80)' has no row in UPSTREAM.tsv"
    fi
  done < <(cd "$ROOT" && grep -rnE --include='*.md' --include='*.sh' -- "$ADAPTED|$INSPIRED" . 2> /dev/null \
    | sed 's|^\./||' | grep -vE '^(test|specs)/')
  if [ "$problems" -gt 0 ]; then
    echo "ant upstream lint: $problems problem(s)"
    return 1
  fi
  echo "ant upstream lint: OK ($n rows)"
}

# A command under a time limit where there is one to be had (stock macOS has
# neither timeout nor gtimeout): without it every upstream read as unreachable.
within() {  # <seconds> <command...>
  local s="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"; elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$s" "$@"
  elif command -v perl >/dev/null 2>&1; then PERL_BADLANG=0 perl "$(dirname "${BASH_SOURCE[0]}")/within.pl" "$s" "$@"; else "$@"; fi
}

cmd_status() {
  local strict=0 moved=0 same=0 gone=0 repo recorded head
  [ "${1:-}" = "--strict" ] && strict=1
  [ -f "$REC" ] || { echo "ant upstream status: no UPSTREAM.tsv"; return 2; }
  while IFS=$'\t' read -r repo recorded; do
    head="$(within 30 git ls-remote "$repo" HEAD 2> /dev/null | cut -f1)"
    if [ -z "$head" ]; then
      echo "  ? $repo: unreachable"
      gone=$((gone + 1))
    elif [ "$head" = "$recorded" ]; then
      echo "  ✓ $repo: unchanged ${recorded:0:7}"
      same=$((same + 1))
    else
      echo "  ↑ $repo: moved ${recorded:0:7} -> ${head:0:7}"
      case "$repo" in https://github.com/*) echo "      ${repo%.git}/compare/$recorded...$head" ;; esac
      moved=$((moved + 1))
    fi
  done < <(rows | awk -F'\t' '{ print $3 "\t" $5 }' | sort -u)
  echo "ant upstream status: $moved moved, $same unchanged, $gone unreachable"
  if [ "$strict" = 1 ]; then
    [ "$gone" -eq 0 ] || return 2
    [ "$moved" -eq 0 ] || return 1
  fi
  return 0
}

case "${1:-}" in
  lint) shift; cmd_lint "$@" ;;
  status) shift; cmd_status "$@" ;;
  *) echo "usage: ant upstream lint | status [--strict]" >&2; exit 2 ;;
esac
