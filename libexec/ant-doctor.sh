#!/usr/bin/env bash
# ant doctor -- is this repo's copy of the kit the plugin's, is the hook in
# place, and does detach.sh work on this machine.
#
# Read-only. Two copies of a script drift, and the drift is silent: the copy
# still runs. This is the one place that compares them.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

canary_run=0
if [ "${1:-}" = --gate-canary ]; then canary_run=1; shift; fi
if [ "$#" -gt 0 ]; then
  echo "ant doctor: unknown argument '$(strip_unsafe <<<"$1")' -- usage: ant doctor [--gate-canary]"
  exit 2
fi

problems=0
say_bad() { echo "  ✗ $*"; problems=$((problems + 1)); }

# S-antchup-012: every repository file doctor reads goes through lib.sh
# repo_file -- doctor is run in any repository, a clone included.
crc=0; repo_file .ant/config > /dev/null || crc=$?  # its cap and readability too, as conf_guard
if [ "$crc" -eq 0 ]; then echo "  ✓ .ant/config"
elif [ "$crc" -eq 2 ]; then say_bad ".ant/config $REPO_FILE_NOTREAD -- its keys are not used here, and every ant command but doctor and init stops on it: $(conf_notread)"
else say_bad ".ant/config is missing -- run: ant init"; fi

gate="$(conf gate)"
for src in "$ANT_HOME"/kit/scripts/*; do
  [ -f "$src" ] || continue  # a __pycache__ is not a kit file
  base="$(basename "$src")"
  case "$base" in
    precommit.sh|precommit.test.sh)
      [ -n "$gate" ] && [ "$gate" != "scripts/precommit.sh" ] && continue ;;
  esac
  krc=0; repo_file_ok "scripts/$base" || krc=$?
  if [ "$krc" -eq 1 ]; then say_bad "missing: scripts/$base"
  elif [ "$krc" -eq 2 ]; then say_bad "scripts/$base $REPO_FILE_NOTREAD -- not compared"
  elif ! cmp -s "$src" "scripts/$base"; then say_bad "drift: scripts/$base differs from the kit"
  fi
done
[ "$problems" -eq 0 ] && echo "  ✓ kit files match the plugin's"

want="$(cat "$ANT_HOME/VERSION")"
vrc=0; have="$(repo_file .ant/kit-version 64)" || vrc=$?
have="$(head -1 <<<"$have" | strip_unsafe)"
if [ "$vrc" -eq 2 ]; then say_bad ".ant/kit-version $REPO_FILE_NOTREAD -- run: ant init"
elif [ "$vrc" -eq 1 ]; then say_bad "kit version none, plugin $want -- run: ant init"
elif [ "$have" = "$want" ]; then echo "  ✓ kit version $have"
else say_bad "kit version $have, plugin $want -- run: ant init"; fi

hooks="$(git rev-parse --git-path hooks)"; hook="$hooks/pre-commit"
# The hooks directory is git's (or the user's core.hooksPath); the hook in it
# is read only as a regular file, never through a link.
hrc=0; repo_file_ok "$hook" "$(real_dir "$hooks")" || hrc=$?
if [ "$hrc" -eq 1 ]; then say_bad "no pre-commit hook -- run: ant init"
elif [ "$hrc" -eq 2 ]; then say_bad "$(strip_unsafe <<<"$hook") $REPO_FILE_NOTREAD"
elif ! grep -qF "ant-mode:install-hook" "$hook"; then say_bad "$hook was not written by the kit"
elif [ ! -x "$hook" ]; then say_bad "$hook is not executable -- git skips it"
else echo "  ✓ pre-commit hook"
fi

# Every log goes under logs_dir; git must not be able to commit it.
ld="$(logs_dir)"
case "$ld" in
  /*) echo "  ✓ logs under $ld (outside the repo)" ;;
  *) if git check-ignore -q "$ld/x"; then echo "  ✓ logs under $ld (ignored by git)"
     else say_bad "logs_dir=$ld is not ignored by git -- every run would leave files to commit; ignore it or move it under .ant/work"; fi ;;
esac

if [ -f .ant/gauntlet.conf ]; then
  lint_out="$(bash "$ANT_HOME/libexec/ant-gauntlet.sh" lint)"
  if [ $? -eq 0 ]; then echo "  ✓ ${lint_out#ant gauntlet lint: }: .ant/gauntlet.conf lints clean"
  elif grep -q "no layers" <<<"$(tail -1 <<<"$lint_out")"; then
    echo "  - .ant/gauntlet.conf has no layers yet -- ant gauntlet suggest"
  else printf '%s\n' "$lint_out" | sed '$d'; say_bad ".ant/gauntlet.conf fails lint -- ant evidence will refuse it"
  fi
fi

# The post-deploy slot: a notice when empty, since a repo that never deploys
# has nothing to put there.
if [ -n "$(conf deployed_sha_cmd)" ]; then echo "  ✓ deployed_sha_cmd reads the deployed commit"
else echo "  - no deployed_sha_cmd -- ant stale and ant post-deploy cannot read what is deployed"; fi
if [ -n "$(conf post_deploy)" ]; then echo "  ✓ post_deploy checks a deploy (ant post-deploy)"
else echo "  - no post_deploy -- nothing checks a deploy against the commit it shipped"; fi

# S-review-setup-016: the round cap is retired; a leftover key would be
# ignored without a word.
for k in 3 4; do
  [ -z "$(conf "review_rounds_tier$k")" ] || echo "  - review_rounds_tier$k= is retired (no cap; a review ends when a round leads to no fix) -- a minimum is review_rounds_min_tier$k="
done

# Declared checks, accepted findings, the periodic dependency audit's proof.
# shellcheck source=./ant-checks.sh
. "$ANT_HOME/libexec/ant-checks.sh"
doctor_checks

# S-antchup-009: the machine question is answered by the kit's own probe, from
# the ant install this runs from -- never by the repository's scripts/probe.sh,
# which in a clone is the clone's program. A repository copy that differs is
# named (the drift line above says so too), never run.
if [ -f scripts/probe.sh ]; then
  if probe_out="$(bash "$ANT_HOME/kit/scripts/probe.sh" 2>&1)"; then echo "  ✓ detach.sh works on this machine (the kit's own probe)"
  else say_bad "detach.sh will not work here: $(sed -n 2p <<<"$probe_out")"
  fi
  for base in probe.sh detach.sh; do
    repo_file_ok "scripts/$base" && ! cmp -s "$ANT_HOME/kit/scripts/$base" "scripts/$base" &&
      echo "  - scripts/$base differs from the kit's and was not run: the kit's own probe answered for this machine"
  done
fi

# S-usage-guard-045: a path-scoped rules file loads its own text; an @import
# in it is not expanded, so a body of only @imports loads nothing but those
# lines. A notice, never a problem.
if [ -d .claude/rules ]; then
  while IFS= read -r rf; do
    body="$(repo_file "$rf" | awk 'NR == 1 && /^---[[:space:]]*$/ { fm = 1; next } fm == 1 && /^---[[:space:]]*$/ { fm = 2; next } fm == 2' | grep -v '^[[:space:]]*$')"
    # An empty body reaches grep as one empty line, which is not an @import: not named.
    grep -qv '^[[:space:]]*@' <<<"$body" || echo "  - $rf: its body is only @imports, which a path-scoped rule does not expand -- put the rules in the file itself" | strip_unsafe
  done < <(find .claude/rules -type f -name '*.md' 2>/dev/null | LC_ALL=C sort)
fi

# S-antchup-016/017: the gate canary. A gate that runs through a shared
# container or a fixed path checks another tree from a linked worktree, and is
# green on code it never saw. HEAD's gate_canary=<path>|<line> plants <line>
# in <path>, the gate runs once as commit.sh runs it, and it must go red.
# HEAD's, never the working copy's: commit.sh refuses a gate= that differs
# from HEAD's, so HEAD's is the gate every commit runs.
gate_canary() {
  local hconf spec wspec p line d p_show gate log res
  hconf="$(git show HEAD:.ant/config 2>/dev/null)" || hconf=""
  spec="$(sed -n 's/^gate_canary=//p' <<<"$hconf" | head -1)"
  wspec="$(conf gate_canary)"
  [ "$wspec" = "$spec" ] || echo "  - gate_canary= in the working copy differs from HEAD's -- HEAD's is used; commit it to change the canary"
  if [ -z "$spec" ]; then echo "  - gate canary: not configured (gate_canary= in .ant/config)"; return; fi
  p="${spec%%|*}"; line=""
  case "$spec" in *'|'*) line="${spec#*|}" ;; esac
  p_show="$(strip_unsafe <<<"$p")"
  if [ "$canary_run" -eq 0 ]; then
    echo "  - gate canary: gate_canary= plants $p_show; not run here (it runs the whole gate): ant doctor --gate-canary, in a linked worktree"
    return
  fi
  if [ "$(real_dir "$(git rev-parse --absolute-git-dir 2>/dev/null)")" = "$(git_common_real "$ROOT")" ]; then
    echo "  - gate canary: skipped in the main checkout -- the false green it catches is a linked worktree's gate reading another tree"
    return
  fi
  if ! repo_trusted; then
    say_bad "gate canary: not run: this repository is not trusted, and doctor runs its gate only in one you trusted -- to trust it (your call, never the repo's): $(trust_hint)"
    return
  fi
  local why=""
  case "$p" in */*) d="${p%/*}" ;; *) d=. ;; esac
  case "$spec" in *[[:cntrl:]]*) why="gate_canary= holds a control character" ;; esac
  if [ -n "$why" ]; then :
  elif [ "$p" = "$spec" ]; then why="gate_canary= needs <path>|<line>, the bad line after the |"
  elif [ -z "${line//[[:space:]]/}" ]; then why="its line is empty -- put the bad content after the |"
  elif [ -z "$p" ]; then why="no path before the |"
  elif [ "${p#/}" != "$p" ]; then why="an absolute path -- give one relative to the worktree's top"
  elif case "/$p/" in */../*) true ;; *) false ;; esac; then why="a .. part -- the canary stays inside this worktree"
  elif git ls-files --error-unmatch -- ":(literal)$p" > /dev/null 2>&1; then why="git tracks it -- a canary is a new file, never one of yours"
  elif [ -e "$p" ] || [ -L "$p" ]; then why="it exists already -- a canary is a new file, never one of yours"
  elif ! d="$(real_dir "$d")"; then why="its directory is missing -- the canary makes no directory"
  elif ! in_top "$d"; then why="its directory resolves outside this worktree"
  fi
  if [ -n "$why" ]; then say_bad "gate canary $p_show not planted: $why"; return; fi
  gate="$(sed -n 's/^gate=//p' <<<"$hconf" | head -1)"; gate="${gate:-scripts/precommit.sh}"
  log="$(mktemp)"
  # The baseline: a red with the canary means something only after a green
  # without it (a gate red on any tree would read ✓).
  local brc=0
  gate_env_run bash -c "$gate" < /dev/null >| "$log" 2>&1 || brc=$?
  if [ "$brc" -ne 0 ]; then
    rm -f -- "$log"
    say_bad "gate canary: the gate is already red without the canary (rc $brc) -- fix it first; the canary proves nothing"
    return
  fi
  # A signal to doctor waits for the canary's own cleanup (a handler, not an
  # ignore: the subshell below could not trap a signal it inherits ignored).
  local sig=""
  trap 'sig=HUP' HUP; trap 'sig=INT' INT; trap 'sig=TERM' TERM
  # The file goes on every exit path; noclobber creates it only if absent
  # (O_EXCL: never through a link, a dangling one included).
  res="$(
    planted=0
    trap '[ "$planted" = 1 ] && rm -f -- "$p"' EXIT
    trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
    set -o noclobber
    { printf '%s\n' "$line" > "$p"; } 2>/dev/null || { echo unwritten; exit 0; }
    planted=1
    grc=0; gate_env_run bash -c "$gate" < /dev/null >| "$log" 2>&1 || grc=$?
    echo "rc $grc"
  )"
  trap - HUP INT TERM
  rm -f -- "$log"
  if [ -e "$p" ] || [ -L "$p" ]; then
    [ "$res" = unwritten ] || say_bad "the canary $p_show is still in this worktree -- remove it by hand"
  fi
  case "$res" in
    "rc 0") say_bad "the gate stayed green with a canary in $p_show: it may check another tree (a shared container or the main checkout)" ;;
    "rc "*) echo "  ✓ the gate sees this worktree (canary $res)" ;;
    unwritten) say_bad "gate canary $p_show not planted: it could not be created (it appeared meanwhile, or the directory is not writable)" ;;
    *) say_bad "gate canary: the run was interrupted -- no verdict" ;;
  esac
  [ -z "$sig" ] || { echo "ant doctor: interrupted (SIG$sig), $problems problem(s)"; exit 1; }
}
gate_canary

# S-review-setup-014: a suggestion, never a problem.
security_skill_path >/dev/null || echo "  optional: $SECURITY_SKILL_INSTALL -- the security lens for tier 3-4 reviews (references/review.md)"
if [ "$problems" -eq 0 ]; then echo "ant doctor: OK"
else echo "ant doctor: $problems problem(s)"; exit 1; fi
