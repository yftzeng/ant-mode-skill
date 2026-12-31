#!/usr/bin/env bash
# ant wt new|check|test|land|rm   (feature: wt)
#
#   ant wt new <name>                          <parent>/<repo>-wt-<name>, branch <name> from the mainline; then wt_setup_cmd
#   ant wt check                               worktrees old, dirty, behind the mainline, holding work not in it, or landed (warn-only); or wt_check_cmd
#   ant wt test <name> [--] <args...>          wt_test_cmd <name> <path> <args...>
#   ant wt land <name> -F <message file>       the branch onto the mainline as one commit: scripts/commit.sh --change; or wt_land_cmd
#   ant wt rm <name> [--force]                 remove the worktree and its branch once its work is in the mainline (or wt_landed_cmd says so); then wt_teardown_cmd
#
# A change's short-lived worktree. Its local commits are WIP: land applies the
# branch's diff to the main checkout and commits it once, through the
# repository's scripts/commit.sh --change <name> --trailer "Worktree: <name>"
# (approval, evidence on these bytes, the gate: commit.sh's checks), holding
# the claim wt_claim= (default main-busy) with ant claim. Land never rebases:
# the evidence names the branch's tree, so a mainline that moved is refused.
#
# .ant/config:
#   wt_setup_cmd= / wt_test_cmd= / wt_teardown_cmd=   the repository's own command for a
#        worktree (test database, cache, environment overlay), split on blanks (no shell),
#        run from the main checkout with <name> <path> appended. Run only in a repository
#        the user trusted (ant.trustedRepo); in another, a command that would run one refuses.
#   wt_check_cmd=       the repository's own check: run with nothing appended, its output and
#        exit status are check's (the kit's checks do not run)
#   wt_landed_cmd=      the repository's own landed judgment for rm, run with <name> <path>
#        [--force] before anything is removed: 0 landed (or discard accepted) and prepared, rm
#        removes it as --force does; 1 not landed, nothing removed; else cannot tell (exit 2)
#   wt_land_cmd=        the repository's own land, read from the main checkout's .ant/config: exec'd
#        in place of ant (its pid, signals, output and exit status are land's) from the main
#        checkout with land's words appended unchanged, the word after each -F made absolute
#        unless absolute, empty or starting with '-'; the kit's checks, claim and commit do not run
#   wt_max_age_hours=   the age check flags (default 24, 1-8760)
#   wt_claim=           the claim land holds (default main-busy)
#   mainline=           the trunk (else main or master)
# Exit: 0 done; 1 refused or failed (nothing changed unless said); 2 usage, bad name, untrusted key.
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() { sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
sub="${1:-}"
case "$sub" in new|check|test|land|rm) shift ;; *) usage ;; esac
me="ant wt $sub"
say() { printf '%s\n' "$*" | strip_unsafe; }
die() { say "wt: $*" >&2; echo "$me: FAILED"; exit 2; }
refuse() { say "wt: $*" >&2; echo "$me: FAILED"; exit 1; }

MAIN="$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
[ -n "$MAIN" ] && [ -d "$MAIN/.git" ] || die "not inside a git checkout with a main working tree"
PREFIX="$(dirname "$MAIN")/$(basename "$MAIN")-wt-"
ML="$(mainline_ref)"
case "$ML" in
  refs/heads/?*) ML="${ML#refs/heads/}" ;;
  "") ML=main ;;
  "!"*) die "${ML#!}" ;;
  *) die "mainline= names $ML, not a local branch" ;;
esac
git -C "$MAIN" show-ref --verify -q "refs/heads/$ML" || die "no mainline branch $ML"

valid_name() { [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,39}$ ]] && [ "$1" != main ] && [ "$1" != "$ML" ]; }
need_name() { valid_name "${1:-}" || die "bad name '${1:-}': [a-z0-9-], 1-40 characters, not starting with '-', not 'main' or the mainline"; }

# A key's command, refused (exit 2) in an untrusted repository; empty when unset.
key_cmd() {  # <key>
  local v; v="$(conf "$1" | sed 's/[[:space:]]*$//')"
  [ -n "$v" ] || return 0
  repo_trusted || die "$1= in .ant/config is this repository's own command, and this repository is not trusted, so it is not run and nothing was changed -- to trust it (your call, never the repo's): $(trust_hint)"
  printf '%s\n' "$v"
}
# Run <cmd words> <name> <dir> [args...] from the main checkout, no shell.
run_key() {  # <cmd> <name> <dir> [args...]
  local -a argv; read -r -a argv <<<"$1"; shift
  (cd "$MAIN" && exec "${argv[@]}" "$@")
}

# The worktree <dir> at <name>, listed by git for this repository; else empty.
listed_wt() {  # <name>
  local d w; d="$PREFIX$1"
  while IFS= read -r w; do [ "$w" = "$d" ] && { printf '%s\n' "$d"; return 0; }; done \
    < <(git -C "$MAIN" worktree list --porcelain | sed -n 's/^worktree //p')
  return 1
}
# Is <rev>'s content in the mainline? rc 0 yes, 1 no, 2 git could not tell. Its
# paths are those changed from its merge-base with the mainline to <rev>; yes
# when each has <rev>'s content in the mainline (a deleted one is absent), or,
# given the worktree's <name>, in a commit since that base carrying
# "Worktree: <name>" (land's trailer): a land the mainline edited since (review
# r1). Blobs are compared, never merged: a merge= driver in .gitattributes
# (keep ours) would merge unlanded work into "no change" (review r2 opus M2).
in_main() {  # <rev> [<name>]
  local base c rc=0 x
  local -a ps=() g=(git -C "$MAIN" --literal-pathspecs -c core.quotePath=false)
  # One option set for every diff and log here (review r4: a log without it hid an ignore=all gitlink).
  local -a d=(diff) l=(log --format= --name-only --diff-merges=first-parent)
  d+=("${WT_DIFF[@]}"); l+=("${WT_DIFF[@]}")
  base="$(git -C "$MAIN" merge-base "$ML" "$1" 2>/dev/null)" || return 1
  # Asked first, so a git that cannot read the history fails closed (review r3): rc 2.
  "${g[@]}" "${d[@]}" --quiet "$base" "$1" 2>/dev/null || rc=$?
  [ "$rc" -le 1 ] || return 2
  # The same log as the path list below, whose status the pipe loses: a git before 2.31
  # (--diff-merges) or an unreadable tree anywhere since the base fails here (review r4).
  "${g[@]}" "${l[@]}" "$base..$1" > /dev/null 2>&1 || return 2
  # Every path the net diff or any commit since the base touched: a commit after a land that
  # puts a path back drops out of the net diff (review r3 opus M2). Submodule ignore= and
  # attributes never hide a change (review r3 opus M1).
  while IFS= read -r -d '' x; do [ -z "$x" ] || ps+=("$x"); done < <(
    { "${g[@]}" "${d[@]}" -z --name-only "$base" "$1"
      "${g[@]}" "${l[@]}" -z "$base..$1"; } 2>/dev/null | LC_ALL=C sort -zu)
  if [ "${#ps[@]}" -eq 0 ]; then [ "$rc" = 0 ] && return 0; return 2; fi
  rc=0; "${g[@]}" "${d[@]}" --quiet "$ML" "$1" -- "${ps[@]}" 2>/dev/null || rc=$?
  [ "$rc" -le 1 ] || return 2
  [ "$rc" = 1 ] || return 0
  [ -n "${2:-}" ] || return 1
  while IFS= read -r c; do
    "${g[@]}" "${d[@]}" --quiet "$c" "$1" -- "${ps[@]}" 2>/dev/null && return 0
  done < <(git -C "$MAIN" log -n 50 --format=%H --fixed-strings --grep="Worktree: $2" "$base..$ML" 2>/dev/null)
  return 1
}
# Every diff and log of a branch's work: no submodule ignore=, diff driver or textconv hides a path.
WT_DIFF=(--ignore-submodules=none --no-ext-diff --no-textconv --no-renames)
NEED_GIT="cannot tell whether it is in $ML: git could not compare it"
dirty_of() { git -C "$1" status --porcelain 2>/dev/null; }

cmd_new() {
  [ $# -eq 1 ] || usage
  need_name "$1"
  local name="$1" dir setup rc=0
  dir="$PREFIX$name"
  setup="$(key_cmd wt_setup_cmd)" || exit $?
  [ ! -e "$dir" ] || refuse "$dir already exists"
  ! git -C "$MAIN" show-ref -q --verify "refs/heads/$name" || refuse "branch $name already exists"
  git -C "$MAIN" worktree add -q -b "$name" "$dir" "$ML" || refuse "git worktree add failed"
  say "wt: $dir on branch $name (from $ML $(git -C "$MAIN" rev-parse --short "$ML"))"
  if [ -n "$setup" ]; then
    run_key "$setup" "$name" "$dir" < /dev/null || rc=$?
    [ "$rc" = 0 ] || refuse "wt_setup_cmd exited $rc; the worktree is kept -- fix it and rerun the setup, or: ant wt rm $name --force"
  fi
  echo "$me: OK"
}

cmd_test() {
  [ $# -ge 1 ] || usage
  need_name "$1"
  local name="$1" dir t rc=0
  shift; [ "${1:-}" != -- ] || shift
  t="$(key_cmd wt_test_cmd)" || exit $?
  [ -n "$t" ] || die "no wt_test_cmd= in .ant/config: this repository names no test entry for a worktree"
  dir="$(listed_wt "$name")" || die "no worktree $PREFIX$name (ant wt new $name)"
  run_key "$t" "$name" "$dir" "$@" || rc=$?
  exit "$rc"
}

# The age of a worktree's branch in seconds: its oldest reflog entry (the
# branch's creation), else its first commit not in the mainline; empty if neither.
age_of() {  # <branch> <now>
  local t
  t="$(git -C "$MAIN" reflog show --date=unix --format=%gd "refs/heads/$1" -- 2>/dev/null | tail -n 1 | sed -n 's/.*@{\([0-9][0-9]*\)}$/\1/p')"
  [ -n "$t" ] || t="$(git -C "$MAIN" log --format=%ct "$ML..refs/heads/$1" 2>/dev/null | tail -n 1)"
  [ -n "$t" ] && echo $(($2 - t))
}

cmd_check() {
  [ $# -eq 0 ] || usage
  local own; own="$(key_cmd wt_check_cmd)" || exit $?
  if [ -n "$own" ]; then local orc=0; run_key "$own" < /dev/null || orc=$?; exit "$orc"; fi
  local max now line path="" head="" branch="" total=0 flagged=0 age d n base m rc
  max="$(conf wt_max_age_hours)"; max="${max:-24}"
  [[ "$max" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$max" -le 8760 ] || die "wt_max_age_hours=$max is not 1-8760"
  now="$(date +%s)"; m="$(git -C "$MAIN" rev-parse "$ML")"
  local -a entries=() why=()
  while IFS= read -r line; do entries+=("$line"); done < <(git -C "$MAIN" worktree list --porcelain; echo)
  for line in "${entries[@]}"; do
    case "$line" in
      "worktree "*) path="${line#worktree }" ;;
      "HEAD "*) head="${line#HEAD }" ;;
      "branch "*) branch="${line#branch refs/heads/}" ;;
      "")
        if [ -n "$path" ] && [ "$path" != "$MAIN" ]; then
          total=$((total + 1)); why=()
          if [ ! -d "$path" ]; then why+=("directory gone (git worktree prune)")
          else
            if [ -n "$branch" ]; then age="$(age_of "$branch" "$now")"; [ -z "$age" ] || [ "$age" -le $((max * 3600)) ] || why+=("$((age / 3600)) h old"); fi
            if ! d="$(dirty_of "$path")"; then why+=("git status failed")
            elif [ -n "$d" ]; then why+=("$(wc -l <<<"$d" | tr -d ' ') uncommitted file(s)"); fi
            base="$(git -C "$MAIN" merge-base "$m" "$head" 2>/dev/null)" || base=""
            [ "$base" = "$m" ] || why+=("main moved since its base -- rebase before land")
            n="$(git -C "$MAIN" rev-list --count "$head" --not "$m" 2>/dev/null)" || n=0
            if [ "$n" -gt 0 ]; then
              rc=0; in_main "$head" "$branch" || rc=$?
              case "$rc" in 0) why+=("landed, ready for rm") ;; 1) why+=("$n commit(s) not in main") ;; *) why+=("$NEED_GIT") ;; esac
            fi
          fi
          if [ "${#why[@]}" -gt 0 ]; then
            flagged=$((flagged + 1))
            d="$(printf '%s; ' "${why[@]}")"; say "wt: $path [${branch:-detached}]: ${d%; }"
          fi
        fi
        path="" head="" branch="" ;;
    esac
  done
  if [ "$flagged" -eq 0 ]; then echo "ant wt check: $total worktree(s), none old, dirty, behind or holding work not in main"
  else echo "ant wt check: $flagged of $total worktree(s) need attention (warn-only)"; fi
}

# --- land -------------------------------------------------------------------------
L_CLAIM="" L_OWNER="" L_TAKEN=0 L_PATCH="" L_APPLIED=0 L_PRE="" L_COPIED=""
land_exit() {
  local rc=$?
  local keep=0
  if [ "$L_APPLIED" = 1 ] && [ "$(git -C "$MAIN" rev-parse HEAD)" = "$L_PRE" ] && [ -n "$(git -C "$MAIN" status --porcelain 2>/dev/null)" ]; then
    git -C "$MAIN" apply -R --index "$L_PATCH" 2>/dev/null \
      || { keep=1; say "wt: COULD NOT put the main checkout back: git -C $MAIN apply -R --index $L_PATCH by hand" >&2; }
  fi
  [ -z "$L_COPIED" ] || rm -rf -- "$L_COPIED"
  [ "$L_TAKEN" = 0 ] || bash "$ANT_HOME/libexec/ant-claim.sh" release "$L_CLAIM" --owner "$L_OWNER" > /dev/null 2>&1 \
    || say "wt: could not release the claim $L_CLAIM: ant claim release $L_CLAIM --owner '$L_OWNER'" >&2
  [ -z "$L_PATCH" ] || [ "$keep" = 1 ] || rm -f "$L_PATCH"
  exit "$rc"
}
cmd_land() {
  # The key comes from the main checkout's .ant/config, never the worktree's: run from a worktree,
  # the branch being landed would choose its own land and skip the gate (review r1 opus H1).
  # conf_guard: a main .ant/config that is there and not read is exit 2, never "no key".
  local own
  # shellcheck disable=SC2034 # ROOT and REPO_TOP are read by lib.sh's conf, repo_file and repo_trusted
  own="$(ROOT="$MAIN" && REPO_TOP="$(real_dir "$MAIN")" && conf_guard && key_cmd wt_land_cmd)" || exit $?
  if [ -n "$own" ]; then
    local -a w=() argv=(); local f=0 a
    for a in "$@"; do
      if [ "$f" = 1 ]; then case "$a" in /*|-*|"") ;; *) a="$PWD/$a" ;; esac; fi
      w+=("$a"); f=0; [ "$a" != -F ] || f=1
    done
    read -r -a argv <<<"$own"
    # exec, no waiting parent: the pid, signals and exit status are the land's (review r1 M1: a
    # group TERM ended the kit's bash while the repository's land held it and committed).
    cd "$MAIN" || die "cannot enter $MAIN"
    exec "${argv[@]}" ${w[@]+"${w[@]}"}
  fi
  local name="" msg="" dir base m d rc=0 head
  while [ $# -gt 0 ]; do
    case "$1" in
      -F) [ $# -ge 2 ] || usage; msg="$2"; shift 2 ;;
      -*) usage ;;
      *) [ -z "$name" ] || usage; name="$1"; shift ;;
    esac
  done
  [ -n "$msg" ] || usage
  need_name "$name"
  case "$msg" in /*) ;; *) msg="$PWD/$msg" ;; esac
  [ -f "$msg" ] || die "no message file $msg"
  # The claim's directory comes from .ant/config's logs_dir=, which ant claim reads only in a
  # trusted repository (review r1: the refusal read as a held claim).
  [ -n "${DETACH_DIR:-}" ] || repo_trusted || die "this repository is not trusted: land takes ant claim, whose directory is its .ant/config's logs_dir= -- set DETACH_DIR, or trust it (your call): $(trust_hint)"
  dir="$(listed_wt "$name")" || die "no worktree $PREFIX$name"
  [ -x "$MAIN/scripts/commit.sh" ] || refuse "no scripts/commit.sh in $MAIN: land commits only through it (ant init vendors it)"
  [ "$(git -C "$dir" symbolic-ref -q --short HEAD)" = "$name" ] || refuse "$dir is not on branch $name"
  m="$(git -C "$MAIN" rev-parse "$ML")"
  # The branch's commit, read once: every later step uses it, and the claim re-checks it
  # (review r2 opus M1: a commit to the branch mid-land carried an unchecked gate in).
  local b; b="$(git -C "$MAIN" rev-parse -q --verify "refs/heads/$name^{commit}")" || refuse "no branch $name"
  base="$(git -C "$MAIN" merge-base "$m" "$b")" || refuse "no common base of $name and $ML"
  [ "$base" = "$m" ] || refuse "main moved since $name's base (${base:0:9} -> ${m:0:9}) -- rebase first: git -C $dir rebase $ML"
  d="$(dirty_of "$dir")" || refuse "git status failed in $dir"
  [ -z "$d" ] || refuse "$dir has uncommitted work -- commit it on the branch first:"$'\n'"$(sed 's/^/    /' <<<"$d")"
  local -a p=(); local x
  while IFS= read -r -d '' x; do p+=("$x"); done < <(git -C "$MAIN" diff "${WT_DIFF[@]}" -z --name-only "$m" "$b")
  [ "${#p[@]}" -gt 0 ] || refuse "$name has nothing to land"
  # The land's own gate is the main checkout's scripts/commit.sh: a branch that changes it would
  # be judged by its own version (review r1 opus M2).
  for x in "${p[@]}"; do
    case "$x" in scripts/commit.sh|scripts/pre-commit.hook) refuse "$name changes $x, the gate land commits through -- commit it from the main checkout, where the gate that judges it is the one in force" ;; esac
  done
  [ "$(git -C "$MAIN" symbolic-ref -q --short HEAD)" = "$ML" ] || refuse "the main checkout is not on $ML"
  d="$(dirty_of "$MAIN")" || refuse "git status failed in $MAIN"
  [ -z "$d" ] || refuse "the main checkout has uncommitted work -- land refuses to mix it in:"$'\n'"$(sed 's/^/    /' <<<"$d")"
  L_CLAIM="$(conf wt_claim)"; L_CLAIM="${L_CLAIM:-main-busy}"
  [[ "$L_CLAIM" =~ ^[a-z0-9_-]+$ ]] || die "wt_claim=$L_CLAIM is not a claim name"
  # ant claim's "<user>@<host> pid <N> ..." form, so ant claim show names a holder that is gone.
  L_OWNER="$(whoami)@$(hostname) pid $$ ant wt land $name"
  trap land_exit EXIT
  trap 'exit 130' INT TERM HUP
  # Set before the take: a signal right after it still releases (only our owner line can).
  L_TAKEN=1
  if ! bash "$ANT_HOME/libexec/ant-claim.sh" take "$L_CLAIM" --owner "$L_OWNER" > /dev/null 2>&1; then
    L_TAKEN=0
    refuse "the mainline is claimed ($L_CLAIM: $(bash "$ANT_HOME/libexec/ant-claim.sh" show "$L_CLAIM" 2>&1 | head -1)) -- land waits for no one: rerun once it is released"
  fi
  # Read again under the claim: a land between the checks and the claim moved it.
  [ "$(git -C "$MAIN" rev-parse "$ML")" = "$m" ] && [ -z "$(dirty_of "$MAIN")" ] || refuse "the mainline moved while the claim was taken -- rerun"
  [ "$(git -C "$MAIN" rev-parse -q --verify "refs/heads/$name^{commit}")" = "$b" ] || refuse "branch $name moved while land checked it -- nothing landed; rerun once its worktree is done"
  L_PRE="$m"
  L_PATCH="$(mktemp)" || refuse "mktemp failed"
  git -C "$MAIN" diff "${WT_DIFF[@]}" --binary "$m" "$b" > "$L_PATCH" || refuse "git diff failed"
  L_APPLIED=1
  git -C "$MAIN" apply --index "$L_PATCH" || refuse "the branch's diff does not apply to $ML"
  if [ -d "$dir/.ant/work/$name" ] && [ ! -e "$MAIN/.ant/work/$name" ]; then
    mkdir -p "$MAIN/.ant/work" && cp -R "$dir/.ant/work/$name" "$MAIN/.ant/work/$name" && L_COPIED="$MAIN/.ant/work/$name" \
      || refuse "could not copy $dir/.ant/work/$name"
  fi
  (cd "$MAIN" && exec scripts/commit.sh --change "$name" -F "$msg" --trailer "Worktree: $name" -- "${p[@]}") || rc=$?
  head="$(git -C "$MAIN" rev-parse HEAD)"
  if [ "$head" = "$L_PRE" ]; then refuse "scripts/commit.sh exited $rc: nothing landed, the main checkout put back"; fi
  L_APPLIED=0 L_COPIED=""
  [ "$rc" = 0 ] || refuse "scripts/commit.sh exited $rc after committing $(git -C "$MAIN" rev-parse --short HEAD): left as it is, check it"
  echo "$me: OK $(git -C "$MAIN" rev-parse --short HEAD)"
}

cmd_rm() {
  local force=0 name="" dir d u teardown rc=0
  while [ $# -gt 0 ]; do
    case "$1" in --force) force=1 ;; -*) usage ;; *) [ -z "$name" ] || usage; name="$1" ;; esac
    shift
  done
  need_name "$name"
  teardown="$(key_cmd wt_teardown_cmd)" || exit $?
  local landed; landed="$(key_cmd wt_landed_cmd)" || exit $?
  dir="$(listed_wt "$name")" || die "no worktree of this repository at $PREFIX$name"
  local hb; hb="$(git -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null)" || hb=""
  if [ -n "$landed" ]; then
    # The repository's judgment replaces the kit's dirt and in-main checks; it may prepare the tree.
    local -a fa=(); [ "$force" = 0 ] || fa=(--force)
    run_key "$landed" "$name" "$dir" ${fa[@]+"${fa[@]}"} < /dev/null || rc=$?
    case "$rc" in
      0) force=1 ;;
      1) refuse "wt_landed_cmd: $name holds work the repository does not count as landed -- nothing removed" ;;
      *) die "wt_landed_cmd exited $rc: cannot tell whether $name is landed -- nothing removed" ;;
    esac
    rm_remove; return
  fi
  d="$(dirty_of "$dir")" || refuse "git status failed in $dir"
  # Work not in the mainline: on the branch, and on the worktree's own HEAD (a detached HEAD's
  # commits have no other ref once the worktree is gone: review r1).
  local -a revs=(); local r h
  u=""
  ! git -C "$MAIN" show-ref -q --verify "refs/heads/$name" || revs+=("$(git -C "$MAIN" rev-parse "refs/heads/$name")")
  h="$(git -C "$dir" rev-parse -q --verify HEAD 2>/dev/null)" || h=""
  [ -z "$h" ] || [ "${revs[0]:-}" = "$h" ] || revs+=("$h")
  for r in ${revs[@]+"${revs[@]}"}; do
    [ -n "$(git -C "$MAIN" rev-list -n 1 "$r" --not "$ML")" ] || continue
    rc=0; in_main "$r" "$name" || rc=$?
    case "$rc" in
      0) ;;
      1) u+="$(git -C "$MAIN" log --format='%h %s' "$r" --not "$ML")"$'\n' ;;
      *) die "$name: $NEED_GIT -- nothing removed" ;;
    esac
  done
  u="${u%$'\n'}"; rc=0
  if [ "$force" = 0 ]; then
    [ -z "$d" ] || refuse "$dir is dirty -- nothing removed:"$'\n'"$(sed 's/^/    /' <<<"$d")"
    [ -z "$u" ] || refuse "$name holds work not in $ML -- nothing removed:"$'\n'"$(sed 's/^/    /' <<<"$u")"
  elif [ -n "$d$u" ]; then
    say "wt: --force: discarding what is not in $ML:"; [ -z "$d" ] || sed 's/^/    /' <<<"$d" | strip_unsafe; [ -z "$u" ] || sed 's/^/    /' <<<"$u" | strip_unsafe
  fi
  rm_remove
}
# The removal, the branch and the teardown; cmd_rm's force, name, dir, hb and teardown.
rm_remove() {
  local rc=0
  if [ "$force" = 1 ]; then git -C "$MAIN" worktree remove --force "$dir" || refuse "git could not remove $dir"
  else git -C "$MAIN" worktree remove "$dir" || refuse "git could not remove $dir"; fi
  if [ "$hb" = "$name" ]; then
    git -C "$MAIN" branch -q -D "$name" || refuse "git could not delete branch $name"
    say "wt: removed $dir and branch $name"
  else
    say "wt: removed $dir; branch $name kept: the worktree was on ${hb:-a detached HEAD}, not on it"
  fi
  if [ -n "$teardown" ]; then
    run_key "$teardown" "$name" "$dir" < /dev/null || rc=$?
    [ "$rc" = 0 ] || refuse "wt_teardown_cmd exited $rc"
  fi
  echo "$me: OK"
}

"cmd_$sub" "$@"
