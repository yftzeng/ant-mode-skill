#!/usr/bin/env bash
# ant backlog [show] [--pri P0,P1] [--today YYYY-MM-DD]   the counts, drift, time-gated entries, candidates, plans
# ant backlog show --plans                               one "PLAN <json>" line per plan, then the verdict
# ant backlog table [--lang L] [<rows.json>|-]           the ranked table, drawn (4-6 rows, plain cells)
# ant backlog timeline [--lang L] <rows.json> <plan.json>   the Optimal plan as a timeline
# ant backlog check [--deployed <sha>]                    drift, dangling commit citations, stale "not deployed"
# ant backlog config                                      every backlog key, set or default
#
# No subcommand writes the backlog or any other file. check runs one command:
# deployed_sha_cmd= from .ant/config, as ant stale does, bounded to 20 s
# (ANT_BOUND_SECONDS=<n> changes it), and says that it ran -- only in a
# repository you trusted (git config --global --add ant.trustedRepo <its
# top-level directory>; ant status --help says how trust is judged). In one
# you have not, .ant/config is not read at all -- no backlog= path, no
# pattern, no command: the defaults apply, and one line says how to trust it
# (the method runs these on "what next", in whatever repository the session
# is in). Ranking is judgment (skills/ant-mode/references/backlog.md); the
# numbers are not -- they come from the kit's scripts/_backlog_ranking.py,
# never from counting by hand, and the table and timeline are drawn by
# libexec/render_table.py and render_timeline.py, which count display columns
# by East Asian Width.
#
# show     counts per priority, every drift between the summary / ranking
#          tables and the entries (report it first: the table you are reading
#          is wrong), the time-gated entries (clock mark, latest date still
#          ahead: keep them off the table and name them under it), and the
#          open entries of --pri (default the top two of the scale) with their
#          line numbers, and each declared plan by rank with its open
#          counts (untagged entries are in default). Exit 1 on drift; a
#          plan tag naming no declared plan is drift. --plans prints only
#          one line per plan, "PLAN " + ASCII JSON {name, rank (null: the
#          undeclared default), state open|clear, open, done (closed entries
#          still in the file), next {line, pri, text} or null, file}, rank
#          order, default last; then the verdict (an untrusted repository's
#          notice line comes first: read the PLAN lines by their prefix).
# table    rows.json = [{"n","item","why","size","cost"}, ...], optionally
#          "route" (ready + "check" | checks-first + "owner" | owner-decision:
#          a Route column); a cell with
#          markdown is refused (it renders shorter than it was padded).
#          table and timeline print the drawing and nothing else, so it can
#          be pasted as it is; a refusal goes to stderr with exit 1.
# timeline rows.json (the same file) + plan.json (milestones done / ready /
#          wait, "wait" names on whom, "fastest" {"order": [...], "why": ...});
#          every row exactly once in the milestones and in the order; the
#          first line is Optimal, derived. "kind": "schedule" is the antchup
#          form (ETA ranges, no sizes, no Optimal or Fastest line).
# check    the counts as in show; every cited commit (`<7-40 hex>`) git
#          resolves and HEAD cannot reach (a rebase left it behind: a
#          staleness check on it answers "not in", which reads like "not
#          fixed"); lines still saying "not deployed" whose commits are all
#          deployed (a warning), and such claims that name no commit (a
#          notice). The deployed commit: --deployed, else deployed_sha_cmd=.
#          Exit 1 on drift, on dangling citations over the baseline, on
#          unreadable citations (a shallow clone), or on a backlog= that names
#          no file; a repo with no backlog at the default path is SKIPPED.
#
# Keys in .ant/config (each optional; `ant backlog config` prints them):
#   backlog=                    the file (default docs/backlog.md); a file git tracks
#                               (read up to 8 MiB, UTF-8)
#   backlog_priorities=         the scale, highest first (default P0 P1 P2 P3 P4)
#   backlog_item_re=            an entry line: group 1 priority, group 2 the rest
#                               (default: "- `P1` ..." from the scale)
#   backlog_closed_re=          in the rest of an entry: a match is not open
#                               (default: struck through "~", or "(fixed" / "(done")
#   backlog_summary_re=         the summary line, group n the total (default
#                               "Open items: 42"); per-priority counts follow it
#   backlog_summary_item_re=    one per-priority count (default "`P1` 5", bold allowed)
#   backlog_tables=             ranking tables: <id>=count|bands|top:<prio>[,<prio>] ...
#   backlog_count_re=           the count in a count/bands heading (default "15 items")
#   backlog_top_re=             a top heading: groups covered, universe ("180 of 470")
#   backlog_band_re=            a band row: group 1 its count ("| A | topic | 8 |")
#   backlog_clock=              the time-gate mark (default ⏰)
#   backlog_deployed_re=        a deploy record: group 1 the commit ("deployed `abc1234`")
#   backlog_undeployed_re=      a "not deployed" claim
#   backlog_quote_re=           quoted text, ignored when reading a claim
#   backlog_dangling_baseline=  dangling citations tolerated (default 0; lower only)
#   backlog_lang=               table and timeline language: en, zh-TW, zh-CN (default en)
#   backlog_plan_re=            a plan tag on an entry line: group 1 the names (default
#                               "`plan:billing,onprem`"); none = the plan default
#   backlog_plan_decl_re=       a plan declaration: groups name, rank, file (default
#                               "- plan `billing` rank 1 -- docs/plans/billing.md")
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

usage() { sed -n '2,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
have python3 || { echo "ant backlog: needs python3"; exit 2; }
# No __pycache__ written next to the plugin's scripts: one in kit/scripts/
# would read as a kit file to ant init and ant doctor.
export PYTHONDONTWRITEBYTECODE=1
# The plugin's copy of the counter, so ant backlog and the kit agree by
# construction; the repo's vendored copy is what its own gate runs, and
# ant doctor says when the two differ.
RANK="$ANT_HOME/kit/scripts/_backlog_ranking.py"
# S-backlog-012: a repository you have not trusted gets the defaults only.
# S-antchup-013: a trusted repository's .ant/config is its policy; one not read stops here.
trusted="" nc=--no-config; if repo_trusted; then conf_guard; trusted=1 nc=""; fi
untrusted_line() {
  [ -n "$trusted" ] || echo "  - not trusted: .ant/config is not read here (backlog keys, deployed_sha_cmd=), the defaults apply -- to trust this repository (your call, never the repo's): $(trust_hint)"
}
# Through the filter ant status uses: the backlog's lines are the repo's text
# (review B r7: an untrusted clone's default backlog is still read).
rank() {
  python3 "$RANK" --root "$ROOT" --name "ant backlog${1:+ $1}" ${nc:+"$nc"} "${@:2}" 2>&1 | strip_unsafe
  return "${PIPESTATUS[0]}"
}

# --lang from the argument, else backlog_lang= (in a trusted repository), else en.
lang_args() {
  local l=""; [ -z "$trusted" ] || l="$(conf backlog_lang | tr -d '[:space:]')"
  printf '%s\n' "${l:-en}"
}

cmd="${1:-show}"; [ $# -gt 0 ] && shift
case "$cmd" in
  show) untrusted_line; rank "" facts "$@" ;;
  check|lint)
    untrusted_line
    dep=""
    if [ "${1:-}" = "--deployed" ]; then
      [ -n "${2:-}" ] || { echo "ant backlog: --deployed needs a commit"; exit 2; }
      dep="$2"; shift 2
    elif [ -n "$trusted" ] && [ -n "$(conf deployed_sha_cmd)" ]; then
      # As ant stale reads it, bounded. Not a commit id: said, and judged without it.
      b="${ANT_BOUND_SECONDS:-20}"; [[ "$b" =~ ^[1-9][0-9]{0,2}$ ]] || b=20
      have_bound || echo "  - deployed_sha_cmd runs unbounded: no timeout(1) or gtimeout here"
      d="$(bounded_first "$b" "$(conf deployed_sha_cmd)")"; drc=$?
      d="$(printf '%s\n' "$d" | head -1 | tr -d '[:space:]')"
      if [ "$drc" = 124 ]; then echo "  - deployed_sha_cmd did not finish in ${b}s: the deployed state is unknown"
      elif [[ "$d" =~ ^[0-9a-f]{7,40}$ ]]; then dep="$d"; echo "  - the deployed commit: ${d:0:12}, from deployed_sha_cmd= in .ant/config"
      else echo "  - deployed_sha_cmd printed '$(printf '%s' "${d:0:40}" | LC_ALL=C tr -cd '[:alnum:] ._/:-')', not a commit id: the deployed state is unknown"; fi
    fi
    [ $# -eq 0 ] || { echo "ant backlog: unknown argument '$1'"; exit 2; }
    rank check check ${dep:+--deployed "$dep"} ;;
  table)
    l="$(lang_args)"
    if [ "${1:-}" = "--lang" ]; then l="${2:-}"; shift 2 || usage; fi
    python3 "$ANT_HOME/libexec/render_table.py" --lang "$l" "$@" ;;
  timeline)
    l="$(lang_args)"
    if [ "${1:-}" = "--lang" ]; then l="${2:-}"; shift 2 || usage; fi
    [ $# -eq 2 ] || usage
    python3 "$ANT_HOME/libexec/render_timeline.py" --lang "$l" "$@" ;;
  config) untrusted_line; rank config config ;;
  -h|--help|help) sed -n '2,/^set -uo/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  *) echo "ant backlog: unknown subcommand '$cmd'" >&2; usage ;;
esac
