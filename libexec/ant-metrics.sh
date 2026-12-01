#!/usr/bin/env bash
# ant metrics [--days N] [--fixup-days N] [--branch <ref>]
#
# How often the work comes back, from the history alone: commits reverted (a
# "This reverts commit <sha>" trailer, or a subject starting "revert:" or
# 'Revert "'), fix commits that touch a file another commit changed within
# --fixup-days before them (an estimate, reported apart), and the hotfix
# ledger's rows in the window. Read-only: it writes nothing and never fails a
# gate (N-metrics-001); a rate has no threshold here. Exit 0, or 2 outside a
# repository or on a bad argument.
set -uo pipefail
git rev-parse --git-dir >/dev/null 2>&1 || { echo "ant metrics: not in a git repository" >&2; exit 2; }
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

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
US="$(printf '\037')" RS_="$(printf '\036')"

rate() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b > 0 ? 100 * a / b : 0) }'; }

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
