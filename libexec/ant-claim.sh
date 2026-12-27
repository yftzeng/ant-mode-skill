#!/usr/bin/env bash
# ant claim take|release|show <name> -- the writer of the claim ant status reads
# (features claim, antchup). The claim is the directory <detach dir>/<name>.d,
# its first owner-file line says by whom. mkdir is the atomic test-and-set, so
# two takers cannot both win. No waiting, no queue, no taking over a stale
# claim: a person decides that, with the command `show` prints.
#
#   ant claim take <name> [--owner <line>]      exit 0 taken (prints the owner line), 1 held
#   ant claim release <name> --owner <line>     exit 0 released, 1 not held / not yours
#   ant claim show <name>                       exit 0 held, 1 not held
#
# <detach dir>: DETACH_DIR, else <logs_dir>/detach of the MAIN checkout, so
# every worktree of the repository sees one claim. Last line: the verdict.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

me="ant claim"
die() { echo "$me: $*" >&2; exit 2; }
sub="${1:-}"
case "$sub" in
  take|release|show) shift ;;
  *) die "usage: ant claim take <name> [--owner <line>] | release <name> --owner <line> | show <name>" ;;
esac
name="${1:-}"
[[ "$name" =~ ^[a-z0-9_-]+$ ]] || die "'$name' is not a claim name (a-z, 0-9, _ and - only)"
shift
owner="" have_owner=0
while [ $# -gt 0 ]; do
  case "$1" in
    --owner) [ "$sub" != show ] && [ $# -ge 2 ] || die "--owner takes a line (and not for show)"; owner="$2"; have_owner=1; shift 2 ;;
    *) die "unknown argument '$1'" ;;
  esac
done
if [ "$have_owner" = 1 ]; then
  [ -n "$owner" ] || die "--owner is empty"
  [ "${#owner}" -le 200 ] || die "--owner is over 200 bytes"
  [[ "$owner" =~ ^[\ -~]+$ ]] || die "--owner holds a byte but printable ASCII"
fi
[ "$sub" != release ] || [ "$have_owner" = 1 ] || die "release needs --owner <the line take printed>"

# Where: DETACH_DIR, else the main checkout's logs dir. Never through a link.
if [ -n "${DETACH_DIR:-}" ]; then
  case "$DETACH_DIR" in /*) dd="$DETACH_DIR" ;; *) dd="$ROOT/$DETACH_DIR" ;; esac
else
  main="$(git worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | head -1)"
  [ -n "$main" ] || main="$ROOT"
  ld="$(logs_dir)"; case "$ld" in /*) ;; *) ld="$main/$ld" ;; esac
  dd="$ld/detach"
  # logs_dir= is the repository's own text: it stays inside a checkout of it, before anything is made.
  case "$dd" in *"/../"*|*/..) die "logs_dir= holds '..' -- not written" ;; esac
  case "$dd/" in "$main"/*|"$ROOT"/*) ;; *) die "$dd is outside this repository -- not written (logs_dir= in .ant/config)" ;; esac
fi
[ ! -L "$dd" ] || die "$dd is a link -- not written"
c="$dd/$name.d"
[ ! -L "$c" ] || die "$c is a link -- not touched"
case "$dd" in */..|*/../*|*/.) die "$dd is not a plain path" ;; esac

held_by() {  # -> prints the owner line or "(no owner file)"
  local t="" r1 r2
  r1="$(real_dir "$dd" 2>/dev/null)" || r1=""; r2="$(real_dir "${main:-$ROOT}" 2>/dev/null)" || r2=""
  # repo_file: never a link, a special file or a big one; the roots are this checkout, the main one, the user's DETACH_DIR
  t="$(repo_file "$c/owner" 4096 "$r1" "$r2" | head -1 | LC_ALL=C tr -cd ' -~')" || t=""
  [ -n "$t" ] && printf '%s' "$t" || printf '%s' "(no owner file)"
}
age_of() {
  local m now s; now="$(date +%s)"
  m="$(stat -c %Y "$c" 2>/dev/null || stat -f %m "$c" 2>/dev/null)" || m="$now"
  s=$((now - m)); [ "$s" -ge 0 ] || s=0
  if [ "$s" -lt 120 ]; then echo "${s}s"; elif [ "$s" -lt 7200 ]; then echo "$((s / 60))m"
  elif [ "$s" -lt 172800 ]; then echo "$((s / 3600))h"; else echo "$((s / 86400))d"; fi
}
# A default-format owner ("<user>@<host> pid <N> ...") from this host whose pid is gone.
gone_hint() {
  local o="$1" h pid
  [[ "$o" =~ ^[^\ ]+@([^\ ]+)\ pid\ ([0-9]+)\  ]] || return 0
  h="${BASH_REMATCH[1]}"; pid="${BASH_REMATCH[2]}"
  [ "$h" = "$(hostname)" ] || return 0
  kill -0 "$pid" 2>/dev/null && return 0
  echo "$me: owner process gone: ant claim release $name --owner '$o'"
}
ownerless_hint() { echo "$me: no owner line to give release; if the taker is gone: rmdir '$c' (after removing '$c/owner' if empty)"; }

case "$sub" in
  take)
    [ "$have_owner" = 1 ] || owner="$(whoami)@$(hostname) pid $PPID $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    mkdir -p -- "$dd" 2>/dev/null || die "cannot create $dd"
    [ ! -L "$dd" ] || die "$dd is a link -- not written"
    # a committed link inside it must not lead out (DETACH_DIR is the user's own environment, exempt)
    if [ -z "${DETACH_DIR:-}" ]; then
      rd="$(real_dir "$dd")" || die "cannot resolve $dd"
      case "$rd/" in "$(real_dir "$main")"/*|"$(real_dir "$ROOT")"/*) ;; *) die "$dd resolves outside this repository -- not written (logs_dir= in .ant/config)" ;; esac
    fi
    if ! mkdir -- "$c" 2>/dev/null; then
      [ -d "$c" ] || die "cannot create $c"
      echo "$me: $name is held by: $(held_by) ($(age_of))" >&2
      exit 1
    fi
    printf '%s\n' "$owner" > "$c/owner" || { rmdir "$c" 2>/dev/null; die "cannot write the owner file"; }
    echo "$me: $name taken by: $owner"
    ;;
  show)
    if [ ! -d "$c" ]; then echo "$me: $name is not held"; exit 1; fi
    o="$(held_by)"
    gone_hint "$o"
    [ "$o" != "(no owner file)" ] || ownerless_hint
    echo "$me: $name held by: $o ($(age_of))"
    ;;
  release)
    if [ ! -d "$c" ]; then echo "$me: $name is not held" >&2; exit 1; fi
    o="$(held_by)"
    [ "$o" = "$owner" ] || { echo "$me: $name is held by: $o -- not yours; nothing released" >&2; exit 1; }
    # Only the owner file and the directory itself, and rmdir: another file in it is not ours.
    others="$(find "$c" -mindepth 1 -maxdepth 1 ! -name owner 2>/dev/null)"
    [ -z "$others" ] || { echo "$me: $c holds a file besides owner -- not released" >&2; exit 1; }
    rm -f -- "$c/owner"
    rmdir -- "$c" 2>/dev/null || { echo "$me: cannot remove $c" >&2; exit 1; }
    echo "$me: $name released"
    ;;
esac
