#!/usr/bin/env bash
# ant hotfix start "<reason>" [--skipped "<checks>"]   record HEAD as a hotfix, open
# ant hotfix clear <sha>                                run hotfix_full_gate on HEAD; close it
# ant hotfix status                                     the open ones
#
# An emergency fix may skip part of the gate, but the skip is declared, recorded
# and paid back. The ledger is <logs_dir>/hotfix.tsv:
#   sha <TAB> started (UTC) <TAB> reason <TAB> skipped <TAB> open | closed <commit> <time>
# A row closes only when hotfix_full_gate= (from .ant/config) passes on a HEAD
# that contains the hotfix: a gate that ran on other code proves nothing about it.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

L="$(logs_abs)/hotfix.tsv"
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
die() { echo "ant hotfix: $*" >&2; exit 1; }
# S-antchup-012: the ledger is read through lib.sh hotfix_ledger and written
# only where it would be read -- never through a link, never a special file
# (an append through a committed link wrote to a file of the user's).
notread() { strip_unsafe <<<"the ledger ${L#"$ROOT"/} $HOTFIX_LEDGER_NOTREAD"; }
ledger_writable() {
  local d
  [ ! -L "$L" ] && { [ ! -e "$L" ] || [ -f "$L" ]; } || return 1
  d="$(real_dir "${L%/*}")" || return 1
  case "$d/" in "$REPO_TOP"/*) ;; *) repo_trusted || return 1 ;; esac
}

cmd="${1:-}"; shift || true
case "$cmd" in
  start)
    reason="${1:-}"; shift || true
    [ -n "$reason" ] || die "start needs a reason: ant hotfix start \"<what is broken for whom>\""
    skipped=""
    if [ "${1:-}" = "--skipped" ]; then skipped="${2:-}"; fi
    case "$reason$skipped" in *$'\t'*|*$'\n'*) die "the reason and --skipped are one line without tabs" ;; esac
    sha="$(git rev-parse HEAD)" || die "no HEAD"
    lrc=0; hotfix_ledger > /dev/null || lrc=$?
    # Its directory is made only where the ledger may be written: inside the
    # checkout (repo_mkdir), or anywhere in a repository the user trusted --
    # never first, through a committed link (review E r2, OE2-L1).
    [ "$lrc" -ne 2 ] && { [ -d "${L%/*}" ] || repo_mkdir "${L%/*}" || { repo_trusted && mkdir -p "${L%/*}"; }; } \
      && ledger_writable || die "$(notread) -- nothing recorded"
    printf '%s\t%s\t%s\t%s\topen\n' "$sha" "$(now)" "$reason" "$skipped" >> "$L"
    echo "ant hotfix: ${sha:0:7} open"
    ;;
  clear)
    want="${1:-}"
    [ -n "$want" ] || die "clear needs the hotfix's sha"
    full="$(git rev-parse -q --verify "$want^{commit}" 2>/dev/null)" || die "$want is not a commit here"
    lrc=0; lt="$(hotfix_ledger)" || lrc=$?
    [ "$lrc" -ne 2 ] || die "$(notread); ${full:0:7} stays open"
    awk -F'\t' -v s="$full" '$1 == s && $5 == "open"' <<<"$lt" | grep -q . \
      || die "no open hotfix ${full:0:7} in ${L#"$ROOT"/}"
    # S-hotfix-005: the security review a floored hotfix skipped is owed here.
    nrc=0; why="$(needs_security "$full")" || nrc=$?
    [ "$nrc" -lt 2 ] || die "${why#! } in .ant/config does not compile"
    crc=0
    if [ "$nrc" -eq 0 ] && ! grep -q '^Evidence-security: ' <<<"$(git log -1 --format=%B "$full")"; then
      crc=0; security_covered "$full" || crc=$?
      [ "$crc" -lt 2 ] || die ".ant/security-reviewed.tsv cannot be read at HEAD; ${full:0:7} stays open"
    fi
    if [ "$crc" -eq 1 ]; then
      die "${full:0:7} is tier 3-4 work ($why): its security review is owed -- review it and list the sha in .ant/security-reviewed.tsv with an Evidence-security commit (S-hotfix-005); it stays open"
    fi
    gate="$(conf hotfix_full_gate)"
    [ -n "$gate" ] || die "no hotfix_full_gate= in .ant/config -- name the full gate that pays a hotfix back; ${full:0:7} stays open"
    head="$(git rev-parse HEAD)"
    git merge-base --is-ancestor "$full" "$head" \
      || die "HEAD ${head:0:7} does not contain ${full:0:7} -- a gate on other code proves nothing about it; it stays open"
    log="$(logs_abs)/hotfix-gate.$$.log"
    echo "ant hotfix: running the full gate ($gate) on ${head:0:7} -> ${log#"$ROOT"/}"
    if ! gate_env_run bash -c "$gate" > "$log" 2>&1; then
      tail -15 "$log" >&2
      die "the full gate failed on ${head:0:7}; ${full:0:7} stays open"
    fi
    ledger_writable || die "$(notread); ${full:0:7} stays open"
    tmp="$(mktemp "${L%/*}/.hotfix.XXXXXX")" || die "cannot write beside ${L#"$ROOT"/}; ${full:0:7} stays open"
    awk -F'\t' -v OFS='\t' -v s="$full" -v c="closed $head $(now)" \
      '$1 == s && $5 == "open" { $5 = c } { print }' <<<"$lt" > "$tmp" && mv "$tmp" "$L"
    echo "ant hotfix: ${full:0:7} closed by ${head:0:7}"
    ;;
  status)
    n=0 lrc=0
    lt="$(hotfix_ledger)" || lrc=$?
    [ "$lrc" -ne 2 ] || { notread; echo "ant hotfix: ledger not read"; exit 1; }
    # Not IFS=tab: a tab is IFS whitespace, so read would merge the empty
    # "skipped" field of a row started with no --skipped and lose its state.
    while IFS=$'\037' read -r sha started reason; do
      # The ledger is a file a clone can bring: what ant status strips, this strips (lib.sh).
      n=$((n + 1)); printf '  %s open since %s: %s\n' "${sha:0:7}" "$started" "$reason" | strip_unsafe
    done < <(awk -F'\t' -v OFS='\037' '$5 == "open" { print $1, $2, $3 }' <<<"$lt")
    echo "ant hotfix: $n open"
    ;;
  *) echo "usage: ant hotfix start \"<reason>\" [--skipped \"<checks>\"] | clear <sha> | status" >&2; exit 2 ;;
esac
