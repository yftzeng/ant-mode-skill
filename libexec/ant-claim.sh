#!/usr/bin/env bash
# ant claim take|release|show <name> -- the writer of the claim ant status reads
# (features claim, antchup). The claim is the directory <detach dir>/<name>.d,
# its first owner-file line says by whom. mkdir is the atomic test-and-set, so
# two takers cannot both win. No waiting, no queue, no taking over a stale
# claim: a person decides that, with the command `show` prints.
#
#   ant claim take <name> [--owner <line> | --pid <N>]   exit 0 taken (prints the owner line), 1 held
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
owner="" have_owner=0 pid=""
while [ $# -gt 0 ]; do
  case "$1" in
    --owner) [ "$sub" != show ] && [ $# -ge 2 ] || die "--owner takes a line (and not for show)"; owner="$2"; have_owner=1; shift 2 ;;
    --pid) [ "$sub" = take ] && [ $# -ge 2 ] || die "--pid takes a process id (take only)"; pid="$2"; shift 2 ;;
    *) die "unknown argument '$1'" ;;
  esac
done
if [ "$have_owner" = 1 ]; then
  [ -n "$owner" ] || die "--owner is empty"
  [ "${#owner}" -le 200 ] || die "--owner is over 200 bytes"
  [[ "$owner" =~ ^[\ -~]+$ ]] || die "--owner holds a byte but printable ASCII"
  case "$owner" in "("*) die "--owner may not start with '(' (that is how a missing owner is shown)" ;; esac
fi
[ -z "$pid" ] || [ "$have_owner" = 0 ] || die "--pid and --owner do not go together"
[ -z "$pid" ] || [[ "$pid" =~ ^[0-9]{1,10}$ ]] || die "--pid is a process id"
[ "$sub" != release ] || [ "$have_owner" = 1 ] || die "release needs --owner <the line take printed>"

# Where: lib.sh claim_detach_dir (DETACH_DIR, else the main checkout's logs dir).
# The repository's logs_dir= is its own text, so an untrusted one is not read;
# a trusted one stays inside a checkout, and nothing is read, made or removed
# through a link, for every subcommand, before anything is made.
if [ -z "${DETACH_DIR:-}" ]; then
  repo_trusted || die "this repository is not trusted -- its .ant/config is not read; set DETACH_DIR, or: $(trust_hint)"
  conf_guard
fi
dd="$(claim_detach_dir)"
main="$(claim_main)"
c="$dd/$name.d"
case "$dd" in */..|*/../*|*/.|*/./*) die "$dd is not a plain path -- not touched" ;; esac
[ ! -L "$dd" ] || die "$dd is a link -- not touched"
[ ! -L "$c" ] || die "$c is a link -- not touched"
# A relative DETACH_DIR names a path in the repository's own tree, so the
# repository's links apply to it as to logs_dir=; only an absolute one is the
# user's own path, which may cross links (macOS /tmp).
own_path=1; case "${DETACH_DIR:-}" in /*) own_path=0 ;; esac
if [ "$own_path" = 1 ]; then
  # the deepest part that exists resolves, links above it included, inside a checkout
  p="$dd"; while [ ! -e "$p" ] && [ ! -L "$p" ]; do p="${p%/*}"; [ -n "$p" ] || p=/; done
  rp="$(real_dir "$p")" || die "cannot resolve $p -- not touched"
  inside=0
  for r in "$(real_dir "$main" 2>/dev/null)" "$(real_dir "$ROOT" 2>/dev/null)"; do
    [ -n "$r" ] || continue  # a checkout that does not resolve is no root (an empty one matched every path)
    case "$rp/" in "${r%/}"/*) inside=1 ;; esac
  done
  [ "$inside" = 1 ] || die "$dd resolves outside this repository -- not touched (a link above it, logs_dir= in .ant/config, or a relative DETACH_DIR)"
fi

held_by() {  # -> prints the owner line, rc 0; rc 1 when there is none (missing, empty, a link, over the cap)
  local t="" r1=""
  # repo_file: never a link, a special file or a big one; roots: the checkouts, and the user's own DETACH_DIR
  [ "$own_path" = 1 ] || r1="$(real_dir "$dd" 2>/dev/null)" || r1=""
  t="$(repo_file "$c/owner" 4096 "$r1" "$(real_dir "$main" 2>/dev/null)" | sed -n 1p | LC_ALL=C tr -cd ' -~')" || t=""
  [ -n "$t" ] || return 1
  printf '%s' "$t"
}
age_of() {
  local m now s; now="$(date +%s)"
  m="$(stat -c %Y "$c" 2>/dev/null || stat -f %m "$c" 2>/dev/null)" || m="$now"
  s=$((now - m)); [ "$s" -ge 0 ] || s=0
  if [ "$s" -lt 120 ]; then echo "${s}s"; elif [ "$s" -lt 7200 ]; then echo "$((s / 60))m"
  elif [ "$s" -lt 172800 ]; then echo "$((s / 3600))h"; else echo "$((s / 86400))d"; fi
}
# An owner "<user>@<host> pid <N> ..." (take --pid) of this user on this host whose pid is gone.
# A default owner holds no pid: the shell that ran take is no sign of the holder.
gone_hint() {
  local o="$1" u h pid
  [[ "$o" =~ ^([^\ ]+)@([^\ ]+)\ pid\ ([0-9]+)\  ]] || return 0
  u="${BASH_REMATCH[1]}"; h="${BASH_REMATCH[2]}"; pid="${BASH_REMATCH[3]}"
  [ "$h" = "$(hostname)" ] && [ "$u" = "$(whoami)" ] || return 0
  kill -0 "$pid" 2>/dev/null && return 0
  echo "$me: owner process gone: ant claim release $name --owner '$o'"
}
ownerless_hint() { echo "$me: no owner line to give release; if the taker is gone: rmdir '$c' (after removing its empty owner and any .owner.<pid> file)"; }

case "$sub" in
  take)
    if [ "$have_owner" = 0 ]; then
      owner="$(whoami)@$(hostname) ${pid:+pid $pid }$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    fi
    # the deepest existing part was checked above, so this makes plain directories only
    mkdir -p -- "$dd" 2>/dev/null || die "cannot create $dd"
    if ! mkdir -- "$c" 2>/dev/null; then
      [ -d "$c" ] || die "cannot create $c"
      echo "$me: $name is held by: $(held_by || echo '(no owner file)') ($(age_of))" >&2
      exit 1
    fi
    # The line goes to a file of this process, then a hard link names it owner:
    # ln fails when owner exists, so a writer that comes late never replaces
    # another's line, and a write that fails leaves no owner file behind.
    tmp="$c/.owner.$$"
    if ! ( set -C; printf '%s\n' "$owner" > "$tmp" ) 2>/dev/null; then
      rm -f -- "$tmp"; rmdir -- "$c" 2>/dev/null
      die "cannot write the owner file -- $name not taken"
    fi
    if ! ln -- "$tmp" "$c/owner" 2>/dev/null; then
      rm -f -- "$tmp"
      if [ -e "$c/owner" ] || [ -L "$c/owner" ]; then
        echo "$me: $name is held by: $(held_by || echo '(no owner file)') ($(age_of)) -- it was taken while this wrote" >&2
        exit 1
      fi
      rmdir -- "$c" 2>/dev/null; die "cannot write the owner file -- $name not taken"
    fi
    rm -f -- "$tmp"
    echo "$me: $name taken by: $owner"
    ;;
  show)
    if [ ! -d "$c" ]; then echo "$me: $name is not held"; exit 1; fi
    if o="$(held_by)"; then gone_hint "$o"; else o="(no owner file)"; ownerless_hint; fi
    echo "$me: $name held by: $o ($(age_of))"
    ;;
  release)
    if [ ! -d "$c" ]; then echo "$me: $name is not held" >&2; exit 1; fi
    o="$(held_by)" || { echo "$me: $name has no owner line to match -- nothing released; rmdir '$c' by hand if its taker is gone" >&2; exit 1; }
    [ "$o" = "$owner" ] || { echo "$me: $name is held by: $o -- not yours; nothing released" >&2; exit 1; }
    # Only the owner file and the directory itself, and rmdir: another file in it is not ours.
    others="$(find "$c" -mindepth 1 -maxdepth 1 ! -name owner 2>/dev/null)"
    [ -z "$others" ] || { echo "$me: $c holds a file besides owner -- not released" >&2; exit 1; }
    rm -f -- "$c/owner"
    rmdir -- "$c" 2>/dev/null || { echo "$me: cannot remove $c" >&2; exit 1; }
    echo "$me: $name released"
    ;;
esac
