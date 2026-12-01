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

# S-review-setup-014: a suggestion, never a problem.
security_skill_path >/dev/null || echo "  optional: $SECURITY_SKILL_INSTALL -- the security lens for tier 3-4 reviews (references/review.md)"
if [ "$problems" -eq 0 ]; then echo "ant doctor: OK"
else echo "ant doctor: $problems problem(s)"; exit 1; fi
