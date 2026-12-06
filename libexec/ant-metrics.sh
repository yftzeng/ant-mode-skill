#!/usr/bin/env bash
# ant metrics [--days N] [--fixup-days N] [--branch <ref>]
# ant metrics revert-rate [--days N] [--scope <rule>] [--branch <ref>]
#
# How often the work comes back, from the history alone: commits reverted (a
# "This reverts commit <sha>" trailer, or a subject starting "revert:" or
# 'Revert "'), fix commits that touch a file another commit changed within
# --fixup-days before them (an estimate, reported apart), and the hotfix
# ledger's rows in the window. Read-only: it writes nothing and never fails a
# gate (N-metrics-001); a rate has no threshold here. Exit 0, or 2 outside a
# repository or on a bad argument.
#
# revert-rate compares the last N days (default 30) with the N days before:
# reverted in-scope originals over in-scope originals in each window, and the
# change in percentage points. An original is a commit that is neither a merge
# nor a revert; a revert is a commit whose message says "This reverts commit
# <sha>" (git revert's trailer), and it counts its target once however often
# it is reverted. The scope is the attribution rule, --scope or metrics_scope=
# (read only in a repository the user trusted): all | author:<ERE> (against
# "name <email>") | trailer:<Key> | message:<ERE>. No rule, or a window with
# no in-scope original, is "unavailable", never 0 (S-metrics-005..007).
set -uo pipefail
git rev-parse --git-dir >/dev/null 2>&1 || { echo "ant metrics: not in a git repository" >&2; exit 2; }
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

US="$(printf '\037')" RS_="$(printf '\036')"
rate() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b > 0 ? 100 * a / b : 0) }'; }

revert_rate() {
  local days=30 branch=HEAD scope="" src="--scope" note=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; shift 2 || shift ;;
      --scope) scope="${2:-}"; shift 2 || shift ;;
      --branch) branch="${2:-}"; shift 2 || shift ;;
      *) echo "ant metrics revert-rate: unknown argument '$1' -- ant metrics revert-rate [--days N] [--scope <rule>] [--branch <ref>]" >&2; exit 2 ;;
    esac
  done
  [[ "$days" =~ ^[1-9][0-9]{0,4}$ ]] || { echo "ant metrics revert-rate: --days takes a whole number of days, 1 or more" >&2; exit 2; }
  git rev-parse -q --verify "$branch^{commit}" >/dev/null || { echo "ant metrics revert-rate: no commit '$branch'" >&2; exit 2; }
  if [ -z "$scope" ]; then
    src="metrics_scope= in .ant/config"
    if repo_trusted; then scope="$(conf metrics_scope)"
    else note="metrics_scope= not read: this repository is not trusted -- $(trust_hint)"; fi
  fi
  local want="all|author:<ERE>|trailer:<Key>|message:<ERE>"
  echo "ant metrics revert-rate: $branch, two windows of $days days"
  [ -z "$note" ] || echo "  - $note" | strip_unsafe
  if [ -z "$scope" ]; then
    echo "ant metrics revert-rate: unavailable -- no attribution rule: --scope $want, or metrics_scope="
    exit 0
  fi
  [[ "$scope" =~ ^(all|author:.+|trailer:[A-Za-z0-9_-]+|message:.+)$ ]] || {
    echo "ant metrics revert-rate: scope '$scope' is not $want" | strip_unsafe >&2; exit 2; }
  local now cut1 cut2 w
  now="$(date -u +%s)"; cut1=$(( now - days * 86400 )); cut2=$(( now - 2 * days * 86400 ))
  w="$(mktemp -d)"
  # One line per commit: sha, time, revert targets (space separated, or -), in scope (1/0).
  git log --no-merges --format="%H${US}%ct${US}%an <%ae>${US}%(trailers:only,unfold)${US}%B${RS_}" "$branch" |
    RULE="$scope" awk -v RS="$RS_" -v FS="$US" '
      BEGIN { r = ENVIRON["RULE"]; kind = r; sub(/:.*/, "", kind); pat = r; sub(/^[a-z]+:/, "", pat) }
      { sub(/^\n+/, "") } NF >= 5 {
        t = ""; m = $5
        while (match(m, /This reverts commit [0-9a-fA-F]+/)) {
          h = substr(m, RSTART + 20, RLENGTH - 20); if (length(h) >= 7) t = t (t == "" ? "" : " ") h
          m = substr(m, RSTART + RLENGTH) }
        if (kind == "all") s = 1
        else if (kind == "author") s = ($3 ~ pat)
        else if (kind == "message") s = ($5 ~ pat)
        else { s = 0; n = split($4, L, "\n"); for (i = 1; i <= n; i++) if (tolower(L[i]) ~ ("^" tolower(pat) ":")) s = 1 }
        printf "%s\t%s\t%s\t%d\n", $1, $2, (t == "" ? "-" : t), s }' > "$w/c"
  awk -F'\t' '$3 != "-" { n = split($3, a, " "); for (i = 1; i <= n; i++) print a[i] }' "$w/c" | sort -u |
    while IFS= read -r h; do git rev-parse -q --verify "$h^{commit}" 2>/dev/null; done | sort -u > "$w/reverted"
  # Per window: originals in scope, and how many of them are reverted.
  frac() {  # <from> <to>
    awk -F'\t' -v a="$1" -v b="$2" 'FILENAME == ARGV[1] { r[$1] = 1; next }
      $3 == "-" && $4 == 1 && $2 + 0 >= a && $2 + 0 < b { n++; if ($1 in r) k++ }
      END { printf "%d %d\n", k, n }' "$w/reverted" "$w/c"
  }
  local cur prev
  read -r rc nc <<<"$(frac "$cut1" 9999999999)"
  read -r rp np <<<"$(frac "$cut2" "$cut1")"
  rm -rf "$w"
  show() { if [ "$2" -gt 0 ]; then printf '%d/%d (%s%%)' "$1" "$2" "$(rate "$1" "$2")"; else printf 'unavailable'; fi; }
  cur="$(show "$rc" "$nc")"; prev="$(show "$rp" "$np")"
  local change=unavailable
  [ "$nc" -gt 0 ] && [ "$np" -gt 0 ] && change="$(awk -v a="$rc" -v b="$nc" -v c="$rp" -v d="$np" 'BEGIN { printf "%+.1f pp", 100 * (a / b - c / d) }')"
  printf '  %-9s %s\n' "scope:" "$scope (from $src)" | strip_unsafe
  printf '  %-9s %s\n' "current:" "$cur$([ "$nc" -gt 0 ] || echo " -- no in-scope commits") -- the last $days days"
  printf '  %-9s %s\n' "previous:" "$prev$([ "$np" -gt 0 ] || echo " -- no in-scope commits") -- the $days days before"
  printf '  %-9s %s\n' "change:" "$change"
  echo "ant metrics revert-rate: current $cur, previous $prev, change $change; scope $scope" | strip_unsafe
  exit 0
}
if [ "${1:-}" = revert-rate ]; then shift; revert_rate "$@"; fi

days=30 fixdays=7 branch=HEAD
while [ $# -gt 0 ]; do
  case "$1" in
    --days) days="${2:-}"; shift 2 || shift ;;
    --fixup-days) fixdays="${2:-}"; shift 2 || shift ;;
    --branch) branch="${2:-}"; shift 2 || shift ;;
    *) echo "ant metrics: unknown argument '$1' -- ant metrics [--days N] [--fixup-days N] [--branch <ref>]" >&2; exit 2 ;;
  esac
done
[[ "$days" =~ ^[1-9][0-9]{0,4}$ ]] || { echo "ant metrics: --days takes a whole number of days, 1 or more" >&2; exit 2; }
[[ "$fixdays" =~ ^[0-9]{1,4}$ ]] || { echo "ant metrics: --fixup-days takes a whole number of days" >&2; exit 2; }
git rev-parse -q --verify "$branch^{commit}" >/dev/null || { echo "ant metrics: no commit '$branch'" >&2; exit 2; }

now="$(date -u +%s)"
cutoff=$(( now - days * 86400 ))
since="$(date -u -d "@$cutoff" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$cutoff" +%Y-%m-%dT%H:%M:%SZ)"

w="$(mktemp -d)"
trap 'rm -rf "$w"' EXIT
git log --no-merges --format="%H${US}%ct${US}%s${US}%b${RS_}" "$branch" |
  awk -v RS="$RS_" -v FS="$US" -v cut="$cutoff" '
    { sub(/^\n+/, "") } NF >= 3 && $2 + 0 >= cut {
      kind = "-"
      if ($4 ~ /This reverts commit [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]/) kind = "trailer"
      else if ($3 ~ /^([Rr]evert(\([^)]*\))?!?:|Revert ")/) kind = "subject"
      printf "%s\t%s\t%s\t%s\n", $1, $2, kind, $3 }' > "$w/commits"
n="$(wc -l < "$w/commits" | tr -d ' ')"
by_t="$(awk -F'\t' '$3 == "trailer"' "$w/commits" | wc -l | tr -d ' ')"
by_s="$(awk -F'\t' '$3 == "subject"' "$w/commits" | wc -l | tr -d ' ')"
reverted=$(( by_t + by_s ))

: > "$w/fixups"
while IFS="$(printf '\t')" read -r h ct _ subj; do
  [[ "$subj" =~ ^fix(\([^\)]*\))?!?: ]] || continue
  best="" best_ct=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    prev="$(git log -1 --no-merges --format="%H${US}%ct${US}%s" "$h^" -- "$f" 2>/dev/null)"
    [ -n "$prev" ] || continue
    pct="$(cut -d"$US" -f2 <<<"$prev")"
    if [ $(( ct - pct )) -le $(( fixdays * 86400 )) ] && [ "$pct" -gt "$best_ct" ]; then best="$prev" best_ct="$pct"; fi
  done < <(git show --no-renames --format= --name-only "$h" 2>/dev/null)
  [ -n "$best" ] && printf '%s %s  <- %s %s\n' "${h:0:12}" "$subj" "$(cut -c1-12 <<<"$best")" "$(cut -d"$US" -f3 <<<"$best")" >> "$w/fixups"
done < "$w/commits"
fixups="$(wc -l < "$w/fixups" | tr -d ' ')"

# The ledger at the repository's logs_dir= only where the user trusts it (lib.sh repo_trusted,
# as ant status reads it); its path is repository text, printed cleaned (review CD r1).
ledger="$(logs_abs)/hotfix.tsv"
if ! repo_trusted; then
  hot=0 hot_line="not read -- the hotfix ledger is read only in a repository you trusted: $(trust_hint)"
elif [ -f "$ledger" ]; then
  hot="$(awk -F'\t' -v s="$since" 'NF >= 5 && $2 >= s' "$ledger" | wc -l | tr -d ' ')"
  hot_open="$(awk -F'\t' -v s="$since" 'NF >= 5 && $2 >= s && $5 ~ /^open/' "$ledger" | wc -l | tr -d ' ')"
  hot_line="$hot ($hot_open open) -- ${ledger#"$ROOT"/}"
else
  hot=0 hot_line="no ledger (${ledger#"$ROOT"/})"
fi

echo "ant metrics: $branch, the last $days days (since $since); fixups within $fixdays days"
printf '  %-19s %s\n' "commits:" "$n"
printf '  %-19s %s\n' "reverted:" "$reverted ($(rate "$reverted" "$n")%) -- $by_t by trailer, $by_s by subject"
awk -F'\t' '$3 != "-" { printf "    %s %s\n", substr($1, 1, 12), $4 }' "$w/commits" | strip_unsafe
printf '  %-19s %s\n' "fixups (estimate):" "$fixups ($(rate "$fixups" "$n")%) -- fix commits touching a file a commit changed within $fixdays days before"
sed 's/^/    /' "$w/fixups" | strip_unsafe
echo "  hotfixes: $hot_line" | strip_unsafe
echo "ant metrics: $n commits in $days days; $reverted reverted ($(rate "$reverted" "$n")%), $fixups fixups est. ($(rate "$fixups" "$n")%), $hot hotfixes"
