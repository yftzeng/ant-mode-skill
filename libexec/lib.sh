# shellcheck shell=bash
# Shared by libexec/ant-*.sh. Sourced, never executed.

# Always from this file: an ANT_HOME in the environment is as a rule Apache Ant's.
ANT_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"

# shellcheck source=./have.sh
. "$ANT_HOME/libexec/have.sh"

# The repo the command runs in. Every subcommand needs one. A git that is only
# macOS's stub is not started: it would ask the user to install the tools.
have git || { echo "ant: git is not installed here" >&2; exit 2; }
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "ant: not inside a git repository" >&2; exit 2; }

# One value from .ant/config (`key=value`, first match wins). Empty if absent.
# Read through repo_file (S-antchup-012): a committed link to a file of the
# user's, or to a special file, is never read. And a .ant/config that is there
# and not read is never "no keys" (S-antchup-013): approval=human, gate=, the
# tier floor, unskippable= and the layers fell to the defaults unseen (review
# E r2). Every command stops on it as lib.sh is sourced (conf_guard, at the
# end of this file); conf stops too, should the file change during a run.
# ant doctor and ant init name it in their report and go on (CONF_NAMED=1);
# ant status, ant backlog and ant stale stop once they find the repository
# trusted (an untrusted one's config they do not read).
conf() {
  local t rc=0
  t="$(repo_file "$ROOT/.ant/config")" || rc=$?
  [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] || [ "$CONF_NAMED" = 1 ] || conf_refuse; return 0; }
  sed -n "s/^$1=//p" <<<"$t" | head -1
}
# Why .ant/config is not read, and the fix: "<why> -- <fix>".
conf_notread() {
  local f="$ROOT/.ant/config"
  if [ -L "$f" ]; then echo "it is a link -- replace the link with the file"
  elif [ ! -f "$f" ]; then echo "it is not a regular file -- replace it with one"
  elif ! repo_file_ok "$f"; then echo "its directory is outside this repository -- make .ant a directory of this repository"
  elif [ ! -r "$f" ]; then echo "it cannot be read -- make it readable"
  else echo "it is over 1 MiB -- cut it to 1 MiB or less"; fi
}
conf_refuse() {
  echo "ant: .ant/config is not read: $(conf_notread); no ant command takes the defaults in place of its policy (approval, gate=, the tier floor, unskippable=, the layers)" >&2
  exit 2
}
conf_guard() {
  local rc=0
  repo_file "$ROOT/.ant/config" > /dev/null || rc=$?
  [ "$rc" -ne 2 ] || conf_refuse
  CONF_NAMED=0
}
# S-antchup-008 / S-backlog-012: whether the user trusts this repository, as
# git's safe.directory does it. ant status, ant backlog and ant stale read a
# repository's own config and files (its .ant/config, queue, claims, jobs,
# ledger) and run its commands only in a trusted one, because the skills run them on a
# casual phrase ("done?", "what next") in whatever repository the session is
# in. Trusted: the user's global or system git config lists the real path of
# its top-level directory under ant.trustedRepo, exactly (`~/` expands; a
# trailing slash is ignored). No glob: one would trust whatever a later clone
# or download unpacks under it. Never the repository's own config: a clone
# brings no git config, but a tarball can bring .git/config, and .ant/config
# is the repository's own file. A linked worktree is trusted when its main
# checkout is listed and that checkout's own git lists the worktree: its .git
# file alone can name any repository's admin entry.
# Threat boundary (git's): what a clone delivers -- committed files and links,
# .ant/config, committed paths and keys, the history's shape, and committed
# content meeting the user's own git config -- is in scope. A .git directory the
# user unpacked or copied from elsewhere is not: git runs its config for any
# repository the user owns, and ant defends no further than git does there.
# Trusting is another matter: it makes the repository's .ant/config the
# user's own (its commands run), so trust only one whose config you would run.
# A directory's real path, or nothing: a path holding a newline is refused
# (it would read as two names wherever it is compared, and $(...) drops a
# trailing one).
real_dir() {
  local d
  [ -n "$1" ] || return 1
  d="$(cd -P "$1" 2>/dev/null && pwd -P && echo .)" || return 1
  d="${d%.}"; d="${d%$'\n'}"
  case "$d" in *$'\n'*) return 1 ;; esac
  printf '%s\n' "$d"
}
# The listed values, NUL-separated as git prints them (-z: a value may hold a
# newline), each compared whole -- never as a grep pattern list, where a
# newline in the path splits it into two patterns.
TRUSTED=()
read_trusted() {
  local t
  TRUSTED=()
  while IFS= read -r -d '' t; do
    while [ "${#t}" -gt 1 ] && [ "${t%/}" != "$t" ]; do t="${t%/}"; done
    TRUSTED+=("$t")
  done < <({ git config --system -z --path --get-all ant.trustedrepo; git config --global -z --path --get-all ant.trustedrepo; } 2>/dev/null)
}
listed() { local t; for t in ${TRUSTED[@]+"${TRUSTED[@]}"}; do [ "$t" = "$1" ] && return 0; done; return 1; }
git_common_real() {  # <checkout> -- the real path of its git common directory
  local c; c="$(cd "$1" 2>/dev/null && git rev-parse --git-common-dir 2>/dev/null)" && [ -n "$c" ] || return 1
  case "$c" in /*) ;; *) c="$1/$c" ;; esac
  real_dir "$c"
}
repo_trusted() {
  local me gc main w
  me="$(real_dir "$ROOT")" || return 1
  read_trusted
  listed "$me" && return 0
  gc="$(git_common_real "$ROOT")" || return 1
  [ "${gc##*/}" = .git ] || return 1
  main="${gc%/*}"
  [ "$main" != "$me" ] && listed "$main" || return 1
  while IFS= read -r w; do
    [ "$(real_dir "$w")" = "$me" ] && return 0
  done < <(git -C "$main" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  return 1
}
# The command that trusts this repository, its path quoted for a shell (a
# clone's directory is named after the repository, so it may hold a quote).
trust_hint() {
  local me
  if me="$(real_dir "$ROOT")"; then printf 'git config --global --add ant.trustedRepo %s\n' "$(LC_ALL=C printf '%q' "$me")"
  else echo "none: this directory's path holds a newline, and such a path is never trusted"; fi
}
# S-evidence-016 / S-review-setup-016: the review round minimum for tier $1,
# review_rounds_min_tier<N>= (1-999), else two at tier 3 and three at tier 4
# (operator, 2026-10-27). One place, so the plan and evidence agree.
round_min_default() { if [ "$1" = 4 ]; then echo 3; else echo 2; fi; }
round_min() {
  local m; m="$(conf "review_rounds_min_tier$1")"
  [[ "$m" =~ ^[1-9][0-9]{0,2}$ ]] || m="$(round_min_default "$1")"
  echo "$m"
}
# S-review-setup-016/017: the review token budget for tier $1,
# review_budget_tier<N>= (1-9999999999), else "none": no ceiling, the review
# ends when a round leads to no behavioural fix (operator 2026-11-20 -- the old
# 600000 / 650000 stopped a tier 4 review with medium findings still arriving).
# One place, for the plan and ant setup.
review_budget_default() { echo none; }
review_budget() {
  local b; b="$(conf "review_budget_tier$1")"
  [[ "$b" =~ ^[1-9][0-9]{0,9}$ ]] || b="$(review_budget_default "$1")"
  echo "$b"
}
# S-review-budget-001 / N-review-budget-001: a repo opts into the budget
# machinery (usage per round, park-and-ask, ant pending) with
# review_budget_tier<N>= or review_budget_tier<N>_base=; with neither there is
# no budget, and libexec/ant-review-budget.py (python3) is never run.
review_budget_set() {
  [[ "$(conf "review_budget_tier$1")" =~ ^[1-9][0-9]{0,9}$ ]] || [[ "$(conf "review_budget_tier${1}_base")" =~ ^[1-9][0-9]{0,9}$ ]]
}
# Anything parked or added to the backlog by a stop, for a reminder.
review_pending_any() {
  local f
  [ -s "$ROOT/.ant/work/.backlog-auto" ] && return 0
  for f in "$ROOT"/.ant/work/*/review-pending.md; do [ -f "$f" ] && return 0; done
  return 1
}
review_budget_py() { (cd "$ROOT" && python3 "$ANT_HOME/libexec/ant-review-budget.py" "$@"); }
# The reviewers in force for tier $1 as one reading for ant setup, ant review
# setup and plan: review_tier<N> lower-cased, models it does not know dropped,
# duplicates dropped, comma-separated. Dropped names go to stderr.
review_tier_models() {
  local m out=" "
  set -f
  for m in $(conf "review_tier$1" | tr ',' ' ' | tr '[:upper:]' '[:lower:]'); do
    case " $REVIEW_MODELS " in
      *" $m "*) case "$out" in *" $m "*) ;; *) out="$out$m " ;; esac ;;
      *) echo "  tier $1: '$m' in .ant/config is not a model ant review knows -- dropped" >&2 ;;
    esac
  done
  set +f
  tr ' ' '\n' <<<"$out" | grep . | paste -sd, -
}
# The reviewer models ant review and ant setup know.
# shellcheck disable=SC2034  # read by ant-review.sh, ant-setup.sh
REVIEW_MODELS="fable opus sonnet haiku sol astra gemini"
# The Cloudflare security-audit skill (S-review-setup-013/014): its directory,
# relative to the repo or under ~, when a SKILL.md there says "name:
# security-audit"; nothing when it is not installed. Using it is optional.
# shellcheck disable=SC2034  # read by ant-review.sh, ant-doctor.sh, ant-init.sh
SECURITY_SKILL_INSTALL="npx skills add https://github.com/cloudflare/security-audit-skill --skill security-audit"
# A directory holds the skill when its SKILL.md is a regular file (no symlink),
# its frontmatter says "name: security-audit", and its real path is inside the
# root it was looked for in.
skill_dir_ok() {  # <dir> <root>
  local real rr
  [ -f "$1/SKILL.md" ] && [ ! -L "$1/SKILL.md" ] || return 1
  real="$(cd "$1" 2>/dev/null && pwd -P)" || return 1
  rr="$(cd "$2" 2>/dev/null && pwd -P)" || return 1
  case "$real/" in "$rr"/*) ;; *) return 1 ;; esac
  awk 'NR == 1 && $0 != "---" { exit 1 }
       NR > 1 && $0 == "---" { exit }
       NR > 1 && /^name:[[:space:]]*security-audit[[:space:]]*$/ { f = 1 }
       END { exit !f }' <<<"$(repo_file "$1/SKILL.md" "" "$rr")"
}
security_skill_path() {
  local home="${HOME:-}" d f
  for d in "$ROOT/.claude/skills/security-audit" "$ROOT/.agents/skills/security-audit"; do
    skill_dir_ok "$d" "$ROOT" && { echo "repo copy: ${d#"$ROOT"/}"; return 0; }
  done
  [ -n "$home" ] || return 1
  for d in "$home/.claude/skills/security-audit" "$home/.agents/skills/security-audit"; do
    # shellcheck disable=SC2088  # a label for the reader, not a path to expand
    skill_dir_ok "$d" "$home" && { echo "your copy: ~/${d#"$home"/}"; return 0; }
  done
  while IFS= read -r f; do
    d="$(dirname "$f")"
    # shellcheck disable=SC2088  # a label for the reader, not a path to expand
    skill_dir_ok "$d" "$home/.claude/plugins" && { echo "your copy: ~/${d#"$home"/}"; return 0; }
  done < <(find "$home/.claude/plugins" -maxdepth 9 -path '*/security-audit/SKILL.md' 2>/dev/null | sort)
  return 1
}

# S-evidence-014 / S-review-setup-013: the repo's own security lens names in
# one security_lens_names= value, lower-cased, one per line; nothing when
# empty. Returns 1 on a value that is not a comma list of ASCII names, or that
# starts like security-audit or security-review once "._-" are dropped (a
# prefix, so security-auditor too; review r2, sonnet L2) -- a repo lens
# stands in for both, so naming one would let it pass a tier alone -- a word that means none, or a name starting "unavailable" (the
# unavailable line would read it). Matched in the C locale (review r1, opus L1).
lens_names_parse() {  # <value>
  local v n w out="" LC_ALL=C
  local -a parts=()
  v="$(tr -d '\r' <<<"$1")"
  [ -n "${v//[[:space:]]/}" ] || return 0
  # read -a drops a trailing empty field; an empty one elsewhere fails below.
  v="${v%"${v##*[![:space:]]}"}"; [ "${v: -1}" != , ] || return 1
  IFS=',' read -r -a parts <<<"$v"
  for n in "${parts[@]}"; do
    n="${n#"${n%%[![:space:]]*}"}"; n="${n%"${n##*[![:space:]]}"}"
    n="$(tr '[:upper:]' '[:lower:]' <<<"$n")"
    [[ "$n" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || return 1
    w="${n//[._-]/}"
    case "$w" in
      securityaudit*|securityreview*|unavailable*) return 1 ;;
      none|na|nothing|tbd|todo|nil|no|skipped|unchecked) return 1 ;;
    esac
    out="$out$n"$'\n'
  done
  printf '%s' "$out"
}
# The working .ant/config's names; returns 1 on a value lens_names_parse refuses.
security_lens_names_working() { lens_names_parse "$(conf security_lens_names)"; }
# The names that count: listed by the working .ant/config and HEAD's, and on a
# branch (FLOOR_BASE_REV) the base's too -- the key loosens the gate, so, as
# the tier floor's keys, a change on a branch with a recorded base cannot add
# the lens it is judged under (review r1, opus M1). Elsewhere this guards
# against accident only; scripts/commit.sh and ant push-scope flag the line
# change (S-commit-015, review r2). Returns 1 as security_lens_names_working.
security_lens_names() {
  local w h b="" n out=""
  w="$(security_lens_names_working)" || return 1
  [ -n "$w" ] || return 0
  h="$(lens_names_parse "$(sed -n 's/^security_lens_names=//p' <<<"$(git -C "$ROOT" show HEAD:.ant/config 2>/dev/null)" | head -1)")" || h=""
  if [ -n "$FLOOR_BASE_REV" ]; then
    b="$(lens_names_parse "$(sed -n 's/^security_lens_names=//p' <<<"$(git -C "$ROOT" show "$FLOOR_BASE_REV:.ant/config" 2>/dev/null)" | head -1)")" || b=""
  fi
  while IFS= read -r n; do
    [ -n "$n" ] && grep -qxF -- "$n" <<<"$h" || continue
    [ -z "$FLOOR_BASE_REV" ] || grep -qxF -- "$n" <<<"$b" || continue
    out="$out$n"$'\n'
  done <<<"$w"
  printf '%s' "$out"
}

# S-commit-007: a commit made before a security review existed is covered
# when .ant/security-reviewed.tsv (as committed at HEAD) lists it and a commit
# that added that line carries Evidence-security. Here-strings, not pipes into
# grep -q: under pipefail an early match SIGPIPEs the writer.
security_covered() {  # <full 40-character sha> -- rc 0 covered, 1 not, 2 the ledger cannot be read
  local f=.ant/security-reviewed.tsv c p sz
  git -C "$ROOT" cat-file -e "HEAD:$f" 2>/dev/null || return 1
  sz="$(git -C "$ROOT" cat-file -s "HEAD:$f" 2>/dev/null)" || return 2
  # A ledger with a NUL byte is not text: it covers nothing.
  [ "$(git -C "$ROOT" cat-file -p "HEAD:$f" | tr -d '\000' | wc -c | tr -d ' ')" = "$sz" ] || return 1
  ledger_ids() { git -C "$ROOT" cat-file -p "$1:$f" 2>/dev/null | awk -F'\t' '{ print $1 }'; }
  grep -qxF -- "$1" <<<"$(ledger_ids HEAD)" || return 1
  # The commit that added it: walking the first-parent chain from HEAD, the
  # newest commit whose ledger lists the sha while its first parent's does
  # not. Content, not patch text: a merge that re-adds a line is its adder,
  # a commit that only rewrites a line's reason is not, and nothing depends on
  # how git renders a diff.
  for c in $(git -C "$ROOT" rev-list --first-parent HEAD -- "$f" 2>/dev/null); do
    grep -qxF -- "$1" <<<"$(ledger_ids "$c")" || continue
    p="$(git -C "$ROOT" rev-parse -q --verify "$c^1" 2>/dev/null)" || p=""
    if [ -n "$p" ] && grep -qxF -- "$1" <<<"$(ledger_ids "$p")"; then continue; fi
    grep -q '^Evidence-security: ' <<<"$(git -C "$ROOT" log -1 --format=%B "$c")"; return
  done
  return 1
}
# The floor of what one commit changed: a merge by the paths that differ from
# any parent, content read from the commit's own tree and its parents'.
# "<floor>\t<key>\t<file>", nothing for none; returns 2 on a key that does not
# compile. The policy is the current one (working and HEAD's .ant/config) and
# the one each parent carried: a commit that narrows the keys is judged by the
# keys it narrowed, so it cannot clear itself or the files it changed with it.
commit_floor() {  # <sha>
  local parents out rc=0 p po prc fo fp _f
  parents="$(git -C "$ROOT" rev-list --parents -n 1 "$1" | cut -d' ' -f2-)"
  [ "$parents" != "$(git -C "$ROOT" rev-parse "$1")" ] || parents=""
  # A merge: every path that differs from any parent (-m), so one that takes an
  # older side and drops a guard is judged; its parents' work is in the range too.
  _ff=()
  if [ "$(wc -w <<<"$parents")" -gt 1 ]; then
    while IFS= read -r -d '' _f; do _ff+=("$_f"); done < <(git -C "$ROOT" -c core.quotePath=false diff-tree -m --no-commit-id --name-only -r -z --no-renames "$1" | sort -zu)
  else
    while IFS= read -r -d '' _f; do _ff+=("$_f"); done < <(git -C "$ROOT" -c core.quotePath=false diff-tree --no-commit-id --name-only -r -z --no-renames --root "$1")
  fi
  # shellcheck disable=SC2086  # the parents, one word each
  out="$( [ "${#_ff[@]}" -eq 0 ] || printf '%s\0' "${_ff[@]}" | tier_floor "$1" $parents)" || rc=$?
  [ "$rc" -lt 2 ] || { echo "$out"; return 2; }
  fo=0; [ -z "$out" ] || fo="${out%%$'\t'*}"
  for p in $parents; do
    prc=0
    # shellcheck disable=SC2086
    po="$(floor_under "$(git -C "$ROOT" show "$p:.ant/config" 2>/dev/null)" "$1" $parents)" || prc=$?
    [ "$prc" -lt 2 ] || { echo "$po"; return 2; }
    fp=0; [ -z "$po" ] || fp="${po%%$'\t'*}"
    if [ "$fp" -gt "$fo" ]; then out="$po"; fo="$fp"; fi
  done
  [ -z "$out" ] || echo "$out"
  return 0
}
# S-commit-007 / S-hotfix-005: whether a commit's work needs a security review
# -- "tier N" by its Evidence trailer or "floor N by <file>" -- printed, rc 0;
# rc 1 when it does not; rc 2 when a floor key does not compile.
needs_security() {  # <sha>
  local body t fl f
  body="$(git -C "$ROOT" log -1 --format=%B "$1")"
  t="$(sed -n 's/^Evidence: PASS tier \([1234]\).*/\1/p' <<<"$body" | head -1)"
  fl="$(commit_floor "$1")" || { echo "$fl"; return 2; }
  f="${fl%%$'\t'*}"; [ -n "$f" ] || f=0
  if [ "${t:-0}" -ge 3 ]; then echo "tier $t"; return 0; fi
  if [ "$f" -ge 3 ]; then echo "floor $f by $(tr -d '[:cntrl:]' <<<"${fl##*$'\t'}")"; return 0; fi
  return 1
}
# S-commit-008: a red commit is covered by its change's evidence commit when
# it is not a merge, its subject says "(red)", every file it changed is one a
# red commit may carry under its own .ant/config and its parent's (the rule
# scripts/commit.sh applies to the working and HEAD's), the Change of its trailer
# block names the change, and a commit on HEAD's first-parent
# chain that descends from it carries the same Change and Evidence-security --
# the review that saw its tests. Prints that commit's short sha.
red_allow_ere() {  # <config text> -> the ERE of what a red commit may carry (scripts/commit.sh's rule)
  local cfg="$1" v a d
  v="$(sed -n 's/^red_paths=//p' <<<"$cfg" | head -1)"
  [ -n "$v" ] || v="$(sed -n 's/^tests=//p' <<<"$cfg" | head -1)"
  a="${v:-[Tt][Ee][Ss][Tt]|[Ss][Pp][Ee][Cc]}"
  v="$(sed -n 's/^features=//p' <<<"$cfg" | head -1)"; for d in ${v:-specs/features}; do a="$a|^${d%/}/"; done
  v="$(sed -n 's/^decisions=//p' <<<"$cfg" | head -1)"; for d in ${v:-specs/decisions}; do a="$a|^${d%/}/"; done
  v="$(sed -n 's/^index=//p' <<<"$cfg" | head -1)"; a="$a|^${v:-specs/README.md}\$"
  printf '%s' "$a"
}
red_covered() {  # <sha>
  local body name c b parents p f
  local -a eres=()
  # A merge is never a red commit: it lists no files without -m, and it can
  # bring in anything (round 2, fable).
  parents="$(git -C "$ROOT" rev-list --parents -n 1 "$1" | cut -d' ' -f2-)"
  [ "$parents" != "$(git -C "$ROOT" rev-parse "$1")" ] || parents=""
  [ "$(wc -w <<<"$parents")" -le 1 ] || return 1
  body="$(git -C "$ROOT" log -1 --format=%B "$1")"
  grep -q '(red)' <<<"$(head -1 <<<"$body")" || return 1
  grep -q '^Evidence: ' <<<"$body" && return 1
  # The Change of git's trailer block, not a line anywhere in the body.
  name="$(git -C "$ROOT" log -1 --format='%(trailers:key=Change,valueonly,unfold)' "$1" | sed '/^$/d' | tail -1)"
  [ -n "$name" ] || return 1
  # Each file passes under the commit's own .ant/config and its parent's: a red
  # commit that widens red_paths cannot clear itself (as commit.sh reads the
  # working and HEAD's config).
  eres+=("$(red_allow_ere "$(git -C "$ROOT" show "$1:.ant/config" 2>/dev/null || true)")")
  for p in $parents; do eres+=("$(red_allow_ere "$(git -C "$ROOT" show "$p:.ant/config" 2>/dev/null || true)")"); done
  while IFS= read -r -d '' f; do
    for b in "${eres[@]}"; do grep -zqE -- "$b" < <(printf '%s\0' "$f") || return 1; done
  done < <(git -C "$ROOT" -c core.quotePath=false diff-tree --no-commit-id --name-only -r -z --no-renames --root "$1")
  for c in $(git -C "$ROOT" rev-list --first-parent "$1..HEAD"); do
    git -C "$ROOT" merge-base --is-ancestor "$1" "$c" || continue
    b="$(git -C "$ROOT" log -1 --format=%B "$c")"
    if grep -qxF "Change: $name" <<<"$b" && grep -q '^Evidence-security: ' <<<"$b"; then
      git -C "$ROOT" rev-parse --short "$c"; return 0
    fi
  done
  return 1
}
# S-antchup-012: the one reader of a file a repository can deliver. Every read
# of a repository path by a command that runs no program of the repository's
# (ant doctor, init, status, push-scope, hotfix start|status, brief, the
# session hooks) goes through it; test/raw-read.test.sh fails on a new raw read
# and lists each exception with its reason. A regular file (no link, FIFO,
# device or directory), at most REPO_FILE_MAX bytes (or the cap given), in a
# directory that resolves inside this checkout or under one of the real
# directories a caller adds (ant status: its other checkouts and DETACH_DIR;
# a trusted repository: its own logs_dir=). A committed link printed a file of
# the user's, put it into the session's context, or (to /dev/zero, a FIFO,
# /dev/stdin) made a read endless (review C+D, E r1).
# One reading of "says nothing" for every check that refuses a placeholder:
# the outcome at approve (ant change) and at evidence, the walk's how, the
# failure model's fact and proof. Case, punctuation and spaces are ignored, so
# "N/A", "see above" and "No." read alike in both (round 2 of the outcome
# change: approve took "no" that evidence then dropped). A value that is
# wholly one <...> is a template slot pasted unfilled ("<how>"; round 3).
# Globs, not =~: callers read BASH_REMATCH across this call.
none_word() {
  local t; t="$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<<"$1")"
  case "$t" in '<'*'>') case "${t:1:${#t}-2}" in *'<'*|*'>'*) ;; *) return 0 ;; esac ;; esac
  case "$(tr '[:upper:]' '[:lower:]' <<<"$1" | tr -d '[:punct:][:space:]')" in ""|none|na|nothing|tbd|todo|nil|no|unknown|later|seeabove) return 0 ;; esac; return 1
}
REPO_FILE_MAX=1048576
REPO_TOP="$(real_dir "$ROOT")"
# shellcheck disable=SC2034  # read by the commands that name a file not read
REPO_FILE_NOTREAD="not read: a link, not a regular file, over its size cap, or outside this repository"
repo_file_ok() {  # <path> [<real dir>...] -> rc 0 may be read, 1 absent, 2 there and refused
  local f="$1" d r
  shift
  [ -e "$f" ] || [ -L "$f" ] || return 1
  [ -f "$f" ] && [ ! -L "$f" ] || return 2
  case "$f" in */*) d="${f%/*}"; d="${d:-/}" ;; *) d=. ;; esac
  d="$(real_dir "$d")" || return 2
  for r in "$REPO_TOP" "$@"; do
    [ -n "$r" ] || continue
    case "$d/" in "${r%/}"/*) return 0 ;; esac
  done
  return 2
}
repo_file() {  # <path> [<max bytes>] [<real dir>...] -> its text, NUL bytes dropped; rc 1 absent, 2 not read
  local f="$1" max="${2:-$REPO_FILE_MAX}" n
  shift; [ "$#" -eq 0 ] || shift
  case "$f" in /*) ;; *) f="./$f" ;; esac  # a path that starts with "-" is no option
  repo_file_ok "$f" "$@" || return $?
  # Unreadable (mode 000) is "not read" here, never an empty file: [ -r ].
  [ -r "$f" ] || return 2
  n="$(head -c $((max + 1)) "$f" 2>/dev/null | wc -c)" || return 2
  [ "$((n))" -le "$max" ] || return 2
  head -c "$max" "$f" 2>/dev/null | LC_ALL=C tr -d '\000'
}
# Where ant init writes: never through a link (a committed .ant/kit-version
# linked to a file of the user's was overwritten), never a special file, and
# in a directory that resolves inside this checkout.
repo_write_ok() {  # <path> -> rc 0 a write lands in this checkout
  local f="$1" d
  [ ! -L "$f" ] || return 1
  [ ! -e "$f" ] || [ -f "$f" ] || return 1
  case "$f" in */*) d="${f%/*}" ;; *) d=. ;; esac
  d="$(real_dir "$d")" && [ -n "$REPO_TOP" ] || return 1
  case "$d/" in "$REPO_TOP"/*) return 0 ;; esac
  return 1
}
# The directory such a write goes into, made one part at a time, each only
# once the directory it goes in resolves inside this checkout: never through
# a committed link out of it, never above it by "..". `mkdir -p` before the
# checks made empty directories in a link's target -- lessons_unenforced=, the
# hotfix ledger's, .ant/work (review E r2, OE2-L1). Whether a write then lands
# inside the checkout is still repo_write_ok's call: a directory that was
# there already may be a link out of it.
in_top() { [ -n "$REPO_TOP" ] && case "$1/" in "$REPO_TOP"/*) true ;; *) false ;; esac; }
repo_mkdir() {  # <dir> -> rc 0 a directory, any part of it made inside this checkout
  local rest="$1" q="" c d
  [ -n "$rest" ] || return 1
  case "$rest" in /*) q=/ ;; esac
  while [ -n "$rest" ]; do
    c="${rest%%/*}"
    if [ "$c" = "$rest" ]; then rest=""; else rest="${rest#*/}"; fi
    [ -n "$c" ] || continue
    q="${q:+${q%/}/}$c"
    [ -d "$q" ] && continue
    case "$q" in */*) d="${q%/*}"; d="${d:-/}" ;; *) d=. ;; esac
    d="$(real_dir "$d")" && in_top "$d" || return 1
    mkdir -- "$q" 2>/dev/null || return 1  # there and no directory (a file, a dangling link): refused
  done
}
# A file under logs_dir: inside this checkout, or -- in a repository the user
# trusted -- wherever its logs_dir= puts it (the user's config then).
logs_file() {  # <name> [<max bytes>]
  local f d
  f="$(logs_abs)/$1"
  [ -e "$f" ] || [ -L "$f" ] || return 1
  d="$(real_dir "${f%/*}")" || return 2
  case "$d/" in
    "$REPO_TOP"/*) repo_file "$f" "${2:-}" ;;
    *) repo_trusted || return 2; repo_file "$f" "${2:-}" "$d" ;;
  esac
}
# S-antchup-011: the hotfix ledger and the last-gate record are local records
# ant writes under an ignored directory. One git tracks came with history -- a
# contributor's branch can name its own unreviewed commit an open hotfix, or
# its own head the last green gate, and so pass push-scope (review E r1) -- and
# is not read. The check fails closed (review E r2, OE2-M1): rc 1 -- a local
# record -- only when git, asked in this work tree, shows that neither the
# index nor HEAD holds the path in any letter case (a case-insensitive file
# system opens a committed HOTFIX.TSV as hotfix.tsv), and its directory is
# this work tree's own: a submodule's or a nested repository's checkout holds
# files the superproject's index does not list. Literal otherwise: no glob,
# no magic from the name, and an exported GIT_LITERAL_PATHSPECS=1 (which
# would read the magic as part of the name) is dropped. A directory out of the
# checkout is logs_file's call (a trusted repository's logs_dir=).
git_tracks() {  # <path> -> rc 0 tracked, or not shown untracked; rc 1 a local record
  local d rel top tree=HEAD out
  d="$(real_dir "${1%/*}")" || return 0
  case "$d/" in "$REPO_TOP"/*) ;; *) return 1 ;; esac
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" && top="$(real_dir "$top")" || return 0
  [ "$top" = "$REPO_TOP" ] || return 0
  rel="${d#"$REPO_TOP"}"; rel="${rel#/}"; rel="${rel:+$rel/}${1##*/}"
  git -C "$REPO_TOP" rev-parse -q --verify 'HEAD^{tree}' > /dev/null 2>&1 || tree=""
  out="$(env -u GIT_LITERAL_PATHSPECS GIT_NO_LAZY_FETCH=1 \
    git -C "$REPO_TOP" ls-files ${tree:+"--with-tree=$tree"} -- ":(literal,icase)$rel" 2>/dev/null)" || return 0
  [ -n "$out" ]
}
# One reader for ant doctor, ant push-scope, ant hotfix and hotfix_open. Its
# text on stdout; rc 1 when there is none, 2 when there is one and it is not
# read (HOTFIX_LEDGER_NOTREAD says why).
HOTFIX_LEDGER_MAX=1048576
# shellcheck disable=SC2034  # read by ant-push-scope.sh, ant-checks.sh, ant-hotfix.sh
HOTFIX_LEDGER_NOTREAD="not read: a link, not a regular file, over 1 MiB, tracked by git, or outside this repository in one you have not trusted"
hotfix_ledger() {
  local f
  f="$(logs_abs)/hotfix.tsv"
  { [ -e "$f" ] || [ -L "$f" ]; } && git_tracks "$f" && return 2
  logs_file hotfix.tsv "$HOTFIX_LEDGER_MAX"
}
# Whether the hotfix ledger has an open, well-formed row for a commit. A
# ledger not read (hotfix_ledger) exempts nothing.
hotfix_open() {  # <full sha>
  local t
  t="$(hotfix_ledger)" || return 1
  # Five fields, a UTC timestamp, a reason, "open": anything else exempts nothing.
  awk -F'\t' -v s="$1" 'NF == 5 && $1 == s && $2 ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+Z$/ && $3 ~ /[^[:space:]]/ && $5 == "open" { f = 1 } END { exit !f }' <<<"$t"
}

# The tier floor (S-evidence-011). scripts/commit.sh holds the same two
# functions (the kit calls nothing from the plugin); a test runs both.
# Whether a file's content matches: the working copy or HEAD's (the commit
# being made: removing a guard keeps the floor), or -- for a past commit --
# the revisions given (that commit and its parents). Arguments, never an
# inherited variable: nothing outside can switch the content floor off.
floor_holds() {  # <ere> <file> [rev...]
  local r e="$1" f="$2"
  shift 2
  if [ "$#" -gt 0 ]; then
    for r in "$@"; do
      git -C "$ROOT" cat-file -e "$r:$f" 2>/dev/null &&
        grep -qE -- "$e" <<<"$(git -C "$ROOT" show "$r:$f" 2>/dev/null)" && return 0
    done
    return 1
  fi
  { [ -f "$ROOT/$f" ] && grep -qE -- "$e" "$ROOT/$f" 2>/dev/null; } ||
    { git -C "$ROOT" cat-file -e "HEAD:$f" 2>/dev/null &&
      grep -qE -- "$e" <<<"$(git -C "$ROOT" show "HEAD:$f" 2>/dev/null)"; } ||
    { [ -n "$FLOOR_BASE_REV" ] && git -C "$ROOT" cat-file -e "$FLOOR_BASE_REV:$f" 2>/dev/null &&
      grep -qE -- "$e" <<<"$(git -C "$ROOT" show "$FLOOR_BASE_REV:$f" 2>/dev/null)"; }
}
# A third copy floor_holds reads: the change's base, when ant evidence reads a
# branch's commits (S-evidence-030) -- a guard a WIP commit removed keeps its
# floor, as HEAD's copy does on the trunk. It can only add a floor; reset here.
FLOOR_BASE_REV=""
# floor_under <config text>: the floor of the files in _ff (NUL-free paths)
# under that one config, whole: its own keys and its own content_scope (unset
# = every file). Prints "<floor>\t<key>\t<file>", nothing for no floor; an ERE
# that does not compile prints "! <key>" and returns 2.
floor_under() {  # <config text> [rev...]
  local cfg="$1" k ere t f sc rc
  shift
  local -a inscope=()
  for k in tier4_paths tier4_content tier3_paths tier3_content content_scope; do
    ere="$(sed -n "s/^$k=//p" <<<"$cfg" | head -1 | sed 's/[[:space:]]*$//')"
    [ -n "$ere" ] || continue
    rc=0; grep -qE -- "$ere" </dev/null 2>/dev/null || rc=$?
    [ "$rc" -lt 2 ] || { echo "! $k"; return 2; }
  done
  [ "${#_ff[@]}" -gt 0 ] || return 0
  sc="$(sed -n 's/^content_scope=//p' <<<"$cfg" | head -1 | sed 's/[[:space:]]*$//')"
  if [ -n "$sc" ]; then
    while IFS= read -r -d '' f; do inscope+=("$f"); done < <(printf '%s\0' "${_ff[@]}" | grep -zE -- "$sc")
  else inscope=("${_ff[@]}"); fi
  for t in 4 3; do
    ere="$(sed -n "s/^tier${t}_paths=//p" <<<"$cfg" | head -1 | sed 's/[[:space:]]*$//')"
    if [ -n "$ere" ]; then
      f="$(printf '%s\0' "${_ff[@]}" | grep -zE -m 1 -- "$ere" | tr -d '\0')"
      [ -z "$f" ] || { printf '%s\t%s\t%s\n' "$t" "tier${t}_paths" "$f"; return 0; }
    fi
    ere="$(sed -n "s/^tier${t}_content=//p" <<<"$cfg" | head -1 | sed 's/[[:space:]]*$//')"
    [ -n "$ere" ] || continue
    for f in ${inscope[@]+"${inscope[@]}"}; do
      if floor_holds "$ere" "$f" "$@"; then
        printf '%s\t%s\t%s\n' "$t" "tier${t}_content" "$f"; return 0
      fi
    done
  done
}
# The floor of the files named on stdin (NUL-separated): computed under the
# working .ant/config and under HEAD's, each whole, the higher one counts --
# editing the file cannot lift the committed policy, and narrowing a scope
# waits for the commit that does it.
# shellcheck disable=SC2120  # scripts/commit.sh passes no revisions; lib.sh's commit_floor does
tier_floor() {  # [rev...] -- files on stdin; revs: read content from those, not the tree
  local w h b="" rw=0 rh=0 rb=0 fw=0 fh=0 fb=0 f cw crc=0
  _ff=()
  while IFS= read -r -d '' f; do _ff+=("$f"); done
  # S-antchup-013: a working .ant/config that is there and not read is no
  # floor of 0 -- rc 2, as a key that does not compile.
  cw="$(repo_file "$ROOT/.ant/config")" || crc=$?
  [ "$crc" -ne 2 ] || { echo "! .ant/config $REPO_FILE_NOTREAD"; return 2; }
  w="$(floor_under "$cw" "$@")" || rw=$?
  h="$(floor_under "$(git -C "$ROOT" show HEAD:.ant/config 2>/dev/null)" "$@")" || rh=$?
  # On a branch (FLOOR_BASE_REV, S-evidence-030) the base's policy too: a WIP
  # commit that drops a key does not lift its floor (review A r1, opus L2).
  if [ -n "$FLOOR_BASE_REV" ]; then b="$(floor_under "$(git -C "$ROOT" show "$FLOOR_BASE_REV:.ant/config" 2>/dev/null)" "$@")" || rb=$?; fi
  [ "$rw" -lt 2 ] || { echo "$w"; return 2; }
  [ "$rh" -lt 2 ] || { echo "$h"; return 2; }
  [ "$rb" -lt 2 ] || { echo "$b"; return 2; }
  [ -z "$w" ] || fw="${w%%$'\t'*}"
  [ -z "$h" ] || fh="${h%%$'\t'*}"
  [ -z "$b" ] || fb="${b%%$'\t'*}"
  if [ "$fh" -gt "$fw" ] && [ "$fh" -ge "$fb" ]; then echo "$h"
  elif [ "$fb" -gt "$fw" ]; then echo "$b"
  elif [ -n "$w" ]; then echo "$w"; fi
}
# Whether the key is set at all (an empty value is a deliberate "off").
# The environment a gate or an evidence layer runs in: an allow-list, never
# the caller's whole environment -- MAKEFLAGS=i / GNUMAKEFLAGS=i made a failing
# make gate pass, a `?=` make variable (or a command-line variable smuggled in
# GNUMAKEFLAGS) could empty a recipe, BASH_ENV runs code first (retroactive
# security review, 2026-10-27). gate_env= in .ant/config names more to keep.
# PATH stays: it is how the gate finds its tools.
# GATE_ENV_PASS_NAMES: the names ant evidence passes through on the caller's
# word (ANT_GATE_ENV_PASS, checked and reported there, S-evidence-015). Reset
# here, so an exported copy reaches no other command.
GATE_ENV_PASS_NAMES=""
gate_env_run() {  # <command...>
  local v a=() keep
  keep="PATH HOME USER LOGNAME LANG LC_ALL TERM TMPDIR ANT_HEAVY_HELD ANT_HEAVY_DIR $(conf gate_env) $GATE_ENV_PASS_NAMES"
  for v in $keep; do
    case "$v" in *[!A-Za-z0-9_]*|MAKEFLAGS|GNUMAKEFLAGS|MFLAGS|MAKEFILES|MAKELEVEL|BASH_ENV|ENV) continue ;; esac
    [ -z "${!v+x}" ] || a+=("$v=${!v}")
  done
  env -i "${a[@]}" "$@"
}
conf_has() { local t; t="$(repo_file "$ROOT/.ant/config")" || return 1; grep -q "^$1=" <<<"$t"; }  # read whole: grep -q in a pipe is SIGPIPE (S-review-setup-005)
# Set a key, replacing its first line or appending one.
conf_set() {  # <key> <value>
  local f="$ROOT/.ant/config" t c="" crc=0
  mkdir -p "$ROOT/.ant"
  # S-antchup-012: never written through a link, never read past repo_file.
  repo_write_ok "$f" && { c="$(repo_file "$f")" || crc=$?; } || crc=2
  [ "$crc" -ne 2 ] ||
    { echo "ant: .ant/config is a link, not a regular file, over its size cap, or outside this repository -- not written" >&2; return 1; }
  t="$(mktemp)"
  # Through the environment, not -v: awk expands escapes in -v values, so a
  # literal "\n" read back from .ant/config became a new line (a new key).
  ANT_CONF_K="$1" ANT_CONF_V="$2" awk 'BEGIN { k = ENVIRON["ANT_CONF_K"]; v = ENVIRON["ANT_CONF_V"]; done = 0 }
    index($0, k "=") == 1 { if (!done) { print k "=" v; done = 1 }; next }
    { print } END { if (!done) print k "=" v }' < <(printf '%s' "$c") > "$t" && cat "$t" > "$f"
  rm -f "$t"
}

# Where a repo keeps its specs. Every path is a setting, so an existing repo
# maps its own layout instead of moving files.
features_dirs() { local v; v="$(conf features)"; printf '%s\n' ${v:-specs/features}; }
decisions_dir() { local v; v="$(conf decisions)"; printf '%s\n' "${v:-specs/decisions}"; }
evidence_dir()  { local v; v="$(conf evidence_dir)"; printf '%s\n' "${v:-specs/evidence}"; }
index_path()    { if conf_has index; then conf index; else echo specs/README.md; fi; }
# The one root every sink writes under, relative to ROOT unless absolute.
logs_dir()      { local v; v="$(conf logs_dir)"; printf '%s\n' "${v:-.ant/work/logs}"; }
logs_abs()      { local d; d="$(logs_dir)"; case "$d" in /*) echo "$d" ;; *) echo "$ROOT/$d" ;; esac; }
# The claim directory (ant claim writes it, ant status reads it): DETACH_DIR,
# else <logs_dir>/detach of the MAIN checkout, so every worktree sees one.
claim_main() { local m; m="$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"; printf '%s\n' "${m:-$ROOT}"; }
claim_detach_dir() {
  local ld
  if [ -n "${DETACH_DIR:-}" ]; then case "$DETACH_DIR" in /*) printf '%s\n' "$DETACH_DIR" ;; *) printf '%s\n' "$ROOT/$DETACH_DIR" ;; esac; return 0; fi
  ld="$(logs_dir)"; case "$ld" in /*) ;; *) ld="$(claim_main)/$ld" ;; esac
  printf '%s\n' "$ld/detach"
}
# A model's vendor, for "a reviewer from another vendor". Families match by
# prefix, so a versioned name (sonnet-4.5, gpt-6-astra) stays in its family. A
# name not listed is its own vendor: a third vendor's reviewer is another vendor.
model_vendor() {  # <model, lower case>
  case "$1" in
    fable*|opus*|sonnet*|haiku*|claude*) echo claude ;;
    sol*|astra*|luna*|gpt*) echo openai ;;
    gemini*) echo google ;;
    *) echo "$1" ;;
  esac
}
APPROVAL_DEFAULT=auto EVIDENCE_DEFAULT=trailer
approval_mode() { local v; v="$(conf approval)"; printf '%s\n' "${v:-$APPROVAL_DEFAULT}"; }
evidence_mode() { local v; v="$(conf evidence)"; printf '%s\n' "${v:-$EVIDENCE_DEFAULT}"; }

# A feature spec is a .md file in a features directory that holds a
# ```gherkin block; the rest are prose specs and are left alone.
is_feature() { [ -f "$1" ] && grep -q '^```gherkin' "$1"; }
feature_files() {
  local d
  for d in $(features_dirs); do
    [ -d "$ROOT/$d" ] || continue
    ( cd "$ROOT" && find "$d" -name '*.md' -type f ) | sort |
      while IFS= read -r f; do is_feature "$ROOT/$f" && echo "$f"; done
  done
  return 0
}

# The scenarios and Must NOT items of one feature, read from a file or stdin
# ("-"), as TAB-separated: kind (S|N) id line title text. id is "-" for an
# untagged scenario. text is the whole block, so a change to any step shows.
feature_scan() {
  awk 'function flush() { if (cur != "") { printf "%s\t%s\t%d\t%s\t%s\n", kind, cur, at, title, text } cur = ""; text = "" }
    /^```gherkin/ { inf = 1; next }
    inf && /^```[[:space:]]*$/ { flush(); inf = 0; next }
    inf {
      line = $0; sub(/^[[:space:]]+/, "", line)
      if (line ~ /^@/) {
        flush(); tag = "-"
        n = split(line, w, /[[:space:]]+/)
        for (i = 1; i <= n; i++) if (w[i] ~ /^@S-/) tag = substr(w[i], 2)
        pend = tag; pendat = NR; next
      }
      if (line ~ /^Scenario( Outline)?:/) {
        flush(); kind = "S"; cur = (pend != "" ? pend : "-"); pend = ""
        at = NR; title = line; sub(/^Scenario( Outline)?:[[:space:]]*/, "", title); text = line; next
      }
      if (line ~ /^(Feature|Background|Rule):/) { flush(); pend = ""; next }
      if (cur != "") text = text " " line
      next
    }
    /^## / { sec = $0 }
    sec ~ /^## Must NOT/ && /^- / {
      line = $0; id = "-"
      if (match(line, /@N-[a-z0-9-]+-[0-9]+/)) id = substr(line, RSTART + 1, RLENGTH - 1)
      t = line; sub(/^- /, "", t); sub(/@N-[a-z0-9-]+-[0-9]+[[:space:]]*/, "", t)
      printf "N\t%s\t%d\t%s\t%s\n", id, NR, t, line
    }' "$1"
}

# The Revisions lines of a feature (file or stdin "-"), in order.
feature_revisions() {
  awk '/^## / { r = ($0 ~ /^## Revisions/); next } r && /^- / { print }' "$1"
}

# Files that may name scenario ids: the `tests=` extended regex over tracked
# and untracked (not ignored) paths, default any path saying test or spec --
# minus the specs themselves, the decisions, the evidence and the index.
test_files() {
  local re skip d
  re="$(conf tests)"; re="${re:-[Tt][Ee][Ss][Tt]|[Ss][Pp][Ee][Cc]}"
  skip="^\.ant/"
  for d in $(features_dirs) "$(decisions_dir)" "$(evidence_dir)"; do skip="$skip|^$d/"; done
  [ -n "$(index_path)" ] && skip="$skip|^$(index_path)\$"
  # A vendored copy of the kit (scripts/*.test.sh from `ant init`) tests
  # ant-mode, not this repo: its tags are ant-mode's ids. Only the plugin's
  # own copy, when the plugin lives in this repo, counts.
  # The plugin's own repository (ANT_HOME is the root) is all its own copy.
  local home="${ANT_HOME#"$ROOT"/}"
  [ "$ANT_HOME" != "$ROOT" ] || home=""
  ( cd "$ROOT" && git ls-files --cached --others --exclude-standard ) | sort -u |
    grep -E -- "$re" | grep -vE -- "$skip" | while IFS= read -r f; do
      [ -n "$home" ] || { echo "$f"; continue; }
      case "$f" in "$home"/*) echo "$f"; continue ;; esac
      grep -q 'Part of the ant-mode kit' "$ROOT/$f" 2>/dev/null || echo "$f"
    done
  return 0
}

# The ids a test file names: tags in a comment line (# // -- ; * /*), so a
# fixture string that happens to hold a tag is not a reference.
test_tags() {  # <file>
  grep -E '^[[:space:]]*(#|//|--|;|\*|/\*)[[:space:]]*@[SN]-' "$1" 2>/dev/null |
    grep -oE '@[SN]-[a-z0-9-]+-[0-9]{3,}' | sed 's/^@//' | sort -u
  return 0
}

# Changed feature files since <base>: every .md in a features directory that
# is a feature now or was one at <base>. The directories are the ones
# features= names now AND the ones it named at <base>: a change that moves
# specs and repoints features= must still see the files it moved away.
base_features_dirs() {  # <base>
  local v
  v="$(git -C "$ROOT" show "$1:.ant/config" 2>/dev/null | sed -n 's/^features=//p' | head -1)"
  printf '%s\n' ${v:-specs/features}
}
# The mainline other changes land on, as a full branch ref: mainline= in
# .ant/config (main, origin/main, refs/heads/main, refs/remotes/origin/main),
# else the branch main, else master; nothing when none exists. Only a branch
# counts, looked up by its exact ref -- never a tag (a tag named main would
# stand for it), HEAD, @{u} or a revision (review A r1, opus M1); a symbolic
# ref (origin/HEAD, or a branch main kept as an alias of master) is the
# branch it points at. mainline=
# is read from the working .ant/config and HEAD's: when the two differ, or it
# names no one branch, "!<why>" -- change_base keeps the recorded base and
# says why.
mainline_ref() {
  local m mh c n=0 r=""
  m="$(conf mainline | sed 's/[[:space:]]*$//')"
  mh="$(git -C "$ROOT" show HEAD:.ant/config 2>/dev/null | sed -n 's/^mainline=//p' | head -1 | sed 's/[[:space:]]*$//')"
  if [ -n "$m$mh" ]; then
    [ "$m" = "$mh" ] || { echo "!mainline= differs between the working and HEAD's .ant/config"; return 0; }
    # Prefixed, so the value never reaches git as an option.
    case "$m" in refs/heads/?*|refs/remotes/?*) set -- "$m" ;; *) set -- "refs/heads/$m" "refs/remotes/$m" ;; esac
    for c in "$@"; do git -C "$ROOT" show-ref --verify -q -- "$c" 2>/dev/null && { r="$c"; n=$((n + 1)); }; done
    [ "$n" = 1 ] || { echo "!mainline= does not name one branch"; return 0; }
    branch_of "$r" || echo "!mainline= does not name one branch"
    return 0
  fi
  for m in main master; do
    git -C "$ROOT" show-ref --verify -q -- "refs/heads/$m" 2>/dev/null || continue
    branch_of "refs/heads/$m" || echo "!the branch $m is a symbolic ref to no branch"
    return 0
  done
  return 0
}
# The branch a full ref stands for: itself, or the branch a symbolic ref
# points at, so the trunk test compares branches, not spellings (review A r2:
# sonnet M1, origin/HEAD; opus M1, a branch main kept as an alias of
# master). Fails when the target is not an existing branch.
branch_of() {  # <refs/heads/... or refs/remotes/...>
  local c
  c="$(git -C "$ROOT" symbolic-ref -q "$1" 2>/dev/null)" || { echo "$1"; return 0; }
  case "$c" in refs/heads/?*|refs/remotes/?*) ;; *) return 1 ;; esac
  git -C "$ROOT" show-ref --verify -q -- "$c" 2>/dev/null || return 1
  echo "$c"
}
# Whether HEAD's branch took the mainline up to <mb> -- a rebase onto it, a
# merge of it -- rather than the mainline taking the branch (review A r2 opus
# M2, r3 opus M1 and M2); when not, prints why. Three checks:
# - <mb> is on the mainline's first-parent line: a branch merged INTO the
#   mainline (git-flow's develop after a release, a topic branch merged into
#   both) leaves it on a second parent;
# - <rec> is on that line too: a change started on a branch the mainline
#   later merged (develop fast-forwarded to the release by a plain back-merge,
#   a stacked branch) keeps its recorded base -- fail-closed, the mainline's
#   commits since count as its own until it lands;
# - no commit HEAD reaches through any parent, without entering that line,
#   is in <mb>: a commit of the change that came in through a second parent
#   (a topic branch, a pull merge) and that the mainline also took.
# Left open: the mainline fast-forwarded to the branch, or a branch that
# equalled the mainline when the change started, cannot be told from a
# rebase (mainline= names the branch sessions commit on; git-flow: develop),
# and a landing by content (squash, rebase-merge) leaves no ancestry to see.
took_mainline() {  # <rec> <mb> <mainline ref>
  local fp all held top
  fp="$(git -C "$ROOT" rev-list --first-parent "$3" "^$1" 2>/dev/null)" && [ -n "$fp" ] ||
    { echo "the mainline's history could not be read"; return 1; }
  grep -qxF -- "$2" <<<"$fp" || { echo "the merge-base is off the mainline's first-parent line"; return 1; }
  [ "$(git -C "$ROOT" rev-parse -q --verify "$(tail -n 1 <<<"$fp")^1" 2>/dev/null)" = "$1" ] ||
    { echo "the recorded base is off the mainline's first-parent line"; return 1; }
  top="$(git -C "$ROOT" rev-parse -q --verify HEAD 2>/dev/null)" &&
    all="$(git -C "$ROOT" rev-list --parents HEAD "^$1" 2>/dev/null)" &&
    held="$(git -C "$ROOT" rev-list "$2" "^$1" 2>/dev/null)" || { echo "the branch's history could not be read"; return 1; }
  # Inputs: the mainline's first-parent line (f), what <mb> holds (h), and
  # "commit parents..." for every commit since <rec> HEAD reaches (stdin).
  awk -v top="$top" 'FILENAME == ARGV[1] { f[$0] = 1; next } FILENAME == ARGV[2] { h[$0] = 1; next }
    { n[$1] = NF - 1; for (i = 2; i <= NF; i++) p[$1, i - 1] = $i }
    END { s[k = 1] = top
          while (k > 0) { c = s[k--]
            if ((c in seen) || (c in f) || !(c in n)) continue
            seen[c] = 1
            if (c in h) exit 1
            for (i = 1; i <= n[c]; i++) s[++k] = p[c, i] }
          exit 0 }' <(printf '%s\n' "$fp") <(printf '%s\n' "$held") - <<<"$all" ||
    { echo "the mainline took this branch's commits"; return 1; }
}
# The commit a change's own work starts from (S-evidence-029), as
# "<sha>\t<scope>\t<how>". The recorded base is HEAD at `ant change new`; a
# rebase does not move it, so the commits other changes landed meanwhile would
# count as this change's (their scenarios, their decisions). On a branch that
# is not the mainline, the base moves forward to HEAD's merge-base with the
# mainline when that descends from the recorded one and the branch took it
# from the mainline (took_mainline): what the mainline holds is not this
# change's, unless the mainline took it from the branch (the recorded base
# stands, and the report says why). scope: branch -- every commit since the
# base is this change's (a worktree's own branch), so the tier floor reads them all
# (S-evidence-030); trunk -- the mainline itself or a remote's copy of the
# branch HEAD is on (main with mainline=origin/main), a detached HEAD (a CI
# checkout, a bisect), or no usable mainline: other sessions commit here too,
# so the floor reads only what is not committed, and the recorded base stands.
# A change whose recorded base a rebase rewrote (it started on WIP commits of
# its branch) keeps that base: it is no ancestor of the merge-base.
change_base() {  # <change dir>
  local rec ml mb h r why scope=trunk how=recorded
  rec="$(cat "$1/base" 2>/dev/null)"
  if [ -z "$rec" ] || ! git -C "$ROOT" cat-file -e "$rec^{commit}" 2>/dev/null; then
    rec="$(git -C "$ROOT" rev-parse -q --verify HEAD)" || return 1
    printf '%s\ttrunk\tno recorded base: HEAD\n' "$rec"; return 0
  fi
  ml="$(mainline_ref)"
  case "$ml" in '!'*) how="recorded; ${ml#!}"; ml="" ;; esac
  if [ -n "$ml" ]; then
    h="$(git -C "$ROOT" symbolic-ref -q HEAD 2>/dev/null)" || h=""
    if [ -z "$h" ]; then how="recorded; detached HEAD"
    else
      scope=branch
      [ "$h" != "$ml" ] || scope=trunk
      for r in $(git -C "$ROOT" remote 2>/dev/null); do [ "$ml" != "refs/remotes/$r/${h#refs/heads/}" ] || scope=trunk; done
    fi
  fi
  if [ "$scope" = branch ] && mb="$(git -C "$ROOT" merge-base HEAD "$ml" 2>/dev/null)" && [ -n "$mb" ] && [ "$mb" != "$rec" ] &&
     git -C "$ROOT" merge-base --is-ancestor "$rec" "$mb" 2>/dev/null; then
    if why="$(took_mainline "$rec" "$mb" "$ml")"; then
      r="${ml#refs/heads/}"; r="${r#refs/remotes/}"
      printf '%s\tbranch\tmerge-base with %s; recorded %s\n' "$mb" "$r" "${rec:0:12}"; return 0
    fi
    how="recorded; ${why:-the base could not be checked}"
  fi
  printf '%s\t%s\t%s\n' "$rec" "$scope" "$how"
}
changed_features() {  # <base>
  local d f
  for d in $({ features_dirs; base_features_dirs "$1"; } | sort -u); do
    ( cd "$ROOT" && { git diff --name-only "$1" -- "$d"; if [ -d "$d" ]; then git ls-files --others --exclude-standard -- "$d"; fi; } )
  done | sort -u | while IFS= read -r f; do
    case "$f" in *.md) ;; *) continue ;; esac
    # A here-string, not `git show | grep -q`: a spec over the pipe buffer
    # would SIGPIPE git when grep stops early, and read as "not a feature".
    if is_feature "$ROOT/$f" || grep -q '^```gherkin' <<<"$(git -C "$ROOT" show "$1:$f" 2>/dev/null)"; then echo "$f"; fi
  done
}

# The state of the working tree as a git tree id: HEAD plus every tracked and
# untracked (not ignored) file as it is now. .ant/work/, logs_dir and the
# evidence directory are left out: the run writes them, and a state that changes because it was measured
# cannot say whether anything else changed.
source_tree() {
  local idx rc=0
  idx="$(mktemp)"
  if git -C "$ROOT" rev-parse -q --verify HEAD >/dev/null; then
    GIT_INDEX_FILE="$idx" git -C "$ROOT" read-tree HEAD
  else
    GIT_INDEX_FILE="$idx" git -C "$ROOT" read-tree --empty
  fi
  # Add everything, then drop the run's own outputs from the index. An exclude
  # pathspec cannot do it: naming an ignored path makes `git add` fail.
  GIT_INDEX_FILE="$idx" git -C "$ROOT" add -A -- . || rc=$?
  # logs_dir only when it is inside the repo (an absolute one is not in the tree).
  local rel=""
  case "$(logs_dir)" in /*) ;; *) rel="$(logs_dir)" ;; esac
  [ "$rc" -eq 0 ] && { GIT_INDEX_FILE="$idx" git -C "$ROOT" rm -r -q --cached --ignore-unmatch -- \
      .ant/work "$(evidence_dir)" ${rel:+"$rel"} >/dev/null || rc=$?; }
  [ "$rc" -eq 0 ] && { GIT_INDEX_FILE="$idx" git -C "$ROOT" write-tree || rc=$?; }
  rm -f "$idx"
  return "$rc"
}

# The approved gauntlet's identity: the content hash of .ant/gauntlet.conf,
# or "none" when the repo has none.
gauntlet_hash() {
  if [ -f "$ROOT/.ant/gauntlet.conf" ]; then git hash-object "$ROOT/.ant/gauntlet.conf"
  else echo none; fi
}

# A work item's name: what goes under .ant/work/. No slashes, no dots.
# Read by the subcommands that source this file.
# shellcheck disable=SC2034
NAME_ERE='^[a-z0-9][a-z0-9-]*$'

# mktemp, under TMPDIR. Given no template, macOS's mktemp ignores TMPDIR and
# uses the user's own temp directory: a caller's private TMPDIR would hold
# nothing, and one that cannot be written to would not fail. A template the
# caller gives is used as given; with TMPDIR unset the system chooses.
mktemp() {
  local a
  for a in "$@"; do case "$a" in -*) ;; *) command mktemp "$@"; return ;; esac; done
  if [ -n "${TMPDIR:-}" ]; then command mktemp "$@" "${TMPDIR%/}/tmp.XXXXXXXXXX"; else command mktemp "$@"; fi
}

# A command a repo or a user configured, under a time limit: timeout(1) or
# gtimeout (GNU coreutils; both signal the command's whole process group, TERM
# then KILL 2 s later), else libexec/within.pl, which does the same through perl
# (a stock macOS before 27 has neither timeout nor gtimeout, and has perl),
# else unbounded -- the caller says so (have_bound).
have_bound() { command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1 || command -v perl >/dev/null 2>&1; }
bounded() {  # <seconds> <command...>
  local s="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout -k 2 "$s" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout -k 2 "$s" "$@"
  elif command -v perl >/dev/null 2>&1; then PERL_BADLANG=0 perl "$ANT_HOME/libexec/within.pl" -k 2 "$s" "$@"
  else "$@"; fi
}
# bounded_first <seconds> <command string>: the first 4 KB of what it prints,
# on stdout. The command writes into a pipe (a FIFO, unlinked once both ends
# are open); a reader copies at most 8 KB of it, byte by byte so nothing sits
# in a buffer, into a file outside the repo (unlinked at once: a stopped ant
# leaves nothing behind) and closes the pipe -- a command that streams is
# stopped there by SIGPIPE, as | head -c stopped it. Only the output is
# bounded: no ulimit, which bounded git's own index and packs and left
# index.lock behind (review B r4). The caller waits for the command, never for
# the reader: a child it leaves holding the pipe cannot hold the caller past
# the bound (the reader gets a second more, then is stopped). It runs in a
# subshell, so the caller's file descriptors stay its own. rc 124 only when
# the bound ran out (a command that itself exits 124 is 1).
# ms since the epoch where bash has EPOCHREALTIME (5.0+), else from perl (macOS's
# bash 3.2), else whole seconds:
# whether the bound ran out is judged on the command's own run, not on a
# second boundary crossed while it set up (review B r4).
now_ms() { local t="${EPOCHREALTIME:-}"; if [ -n "$t" ]; then t="${t/[.,]/}"; echo $((10#$t / 1000)); else PERL_BADLANG=0 perl -MTime::HiRes=time -e 'printf "%d\n", time() * 1000' 2>/dev/null || echo $((SECONDS * 1000)); fi; }
bounded_first() (
  s="$1"
  f="$(mktemp "${TMPDIR:-/tmp}/ant-bound.XXXXXX")" || exit 2
  d="$(mktemp -d "${TMPDIR:-/tmp}/ant-bound.XXXXXX")" || { rm -f "$f"; exit 2; }
  mkfifo "$d/p" || { rm -rf "$f" "$d"; exit 2; }
  exec 8>"$f" 9<"$f"; rm -f "$f"
  dd bs=1 count=8192 < "$d/p" >&8 2>/dev/null 9<&- & hp=$!
  exec 7>"$d/p"; rm -rf "$d"
  t0="$(now_ms)"
  ( ulimit -c 0; bounded "$s" bash -c "$2" ) >&7 2>/dev/null < /dev/null 7>&- 8>&- 9<&-; rc=$?
  el=$(( $(now_ms) - t0 ))
  exec 7>&-
  i=0; while kill -0 "$hp" 2>/dev/null && [ "$i" -lt 20 ]; do sleep 0.05; i=$((i + 1)); done
  kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null
  head -c 4096 <&9
  # KILL after TERM was ignored: timeout exits 137, and that is out of time too.
  if [ "$rc" = 137 ] && [ "$el" -ge $((s * 1000)) ]; then rc=124
  elif [ "$rc" = 124 ] && [ "$el" -lt $((s * 1000)) ]; then rc=1; fi
  exit "$rc"
)
# What a line may not carry to a terminal or to the model reading it: control
# characters (ESC: cursor moves, OSC 52 clipboard writes), C1 controls
# (U+0080-009F, such as the 8-bit CSI U+009B), and characters that reorder,
# hide or break the line -- bidi controls (U+061C, U+200E-200F, U+202A-202E,
# U+2066-2069), zero-width ones (U+200B-200D, U+FEFF), the line and paragraph
# separators (U+2028-2029). The set ant evidence's cell() strips, as UTF-8 bytes.
# Invalid UTF-8 goes first (iconv -c: a stray 0x9b byte is CSI to an 8-bit
# terminal), then whole characters, again until nothing changes: deleting one
# must not join its neighbours into another (review B r2). Also the invisible
# U+2060-2064 and the tag characters U+E0000-E007F, and the over-range and
# five-byte forms glibc's iconv -c keeps (review B r3). ant status and
# ant hotfix status print through it.
strip_unsafe() {
  { if command -v iconv >/dev/null 2>&1; then LC_ALL=C iconv -c -f UTF-8 -t UTF-8 2>/dev/null; else cat; fi; } |
    LC_ALL=C tr -d '\000-\011\013-\037\177' |
    LC_ALL=C sed -e ':a' -e $'s/\xc2[\x80-\x9f]//g' -e $'s/\xd8\x9c//g' -e $'s/\xe2\x80[\x8b-\x8f]//g' \
      -e $'s/\xe2\x80[\xa8-\xae]//g' -e $'s/\xe2\x81[\xa0-\xa4\xa6-\xa9]//g' -e $'s/\xef\xbb\xbf//g' \
      -e $'s/\xf3\xa0[\x80\x81][\x80-\xbf]//g' \
      -e $'s/\xf4[\x90-\xbf][\x80-\xbf]*//g' -e $'s/[\xf5-\xff][\x80-\xbf]*//g' -e 'ta'
}
# S-antchup-013: a .ant/config that is there and not read stops the command
# here, before it takes any policy. ant doctor and ant init name it in their
# own report; ant status, ant backlog and ant stale read nothing of an
# untrusted repository's and run conf_guard once they have found this one
# trusted. Set here, never inherited.
CONF_NAMED=0 _conf_by="${BASH_SOURCE[1]:-}"
case "${_conf_by##*/}" in
  ant-doctor.sh|ant-init.sh|ant-status.sh|ant-backlog.sh|ant-stale.sh) CONF_NAMED=1 ;;
  *) conf_guard ;;
esac
