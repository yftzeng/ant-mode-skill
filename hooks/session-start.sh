#!/usr/bin/env bash
# SessionStart: in a repository that opted in (feature routing: .ant/config at
# its top) or for a user who wants it everywhere (routing=always in <claude
# dir>/ant-mode/config), print the routing instruction and the ant command's
# path; anywhere else, one line that says how to ask for it. Then, inside a repo
# that vendored the kit, one line when that copy is behind.
# Must never fail the session: every path exits 0, and nothing reads stdin.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../libexec/have.sh
. "$HERE/libexec/have.sh"
opted_in() {
  local top d
  local own="${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/ant-mode/config"
  [ -f "$own" ] && grep -qx 'routing=always' "$own" 2>/dev/null && return 0
  if have git; then
    top="$(git rev-parse --show-toplevel 2>/dev/null)" || return 1
    [ -e "$top/.ant/config" ] || [ -L "$top/.ant/config" ]; return
  fi
  # Without git: the nearest .ant/config above, the way the repository is found by hand.
  d="$PWD"
  while :; do
    [ ! -e "$d/.ant/config" ] || return 0
    [ -n "$d" ] && [ "$d" != / ] || return 1
    d="${d%/*}"
  done
}
# S-usage-guard-049: until 0.12.0 the usage guard's hook was part of this plugin.
# Who ran it would lose it without a word; who never did, or switched it off, hears nothing.
cd_="${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}"
if [ -d "$cd_/ant-usage/state" ] && ! grep -q '"ant-usage@' "$cd_/plugins/installed_plugins.json" 2>/dev/null \
   && ! grep -qix 'usage_guard *= *off' "$cd_/ant-usage/config" 2>/dev/null; then
  echo "ant-mode: the usage guard is a plugin of its own now and does not watch this session. Tell the user: \`claude plugin install ant-usage@ant-mode\` brings it back; usage_guard=off in $cd_/ant-usage/config ends this line."
fi
if ! opted_in; then
  echo "ant-mode is installed and not in use here (no .ant/config): this repository's own instructions rule. /ant-mode uses it for one task; \`$HERE/bin/ant init\` opts the repository in."
else
cat "$HERE/hooks/routing.md" 2>/dev/null
echo "ant command: $HERE/bin/ant (run \`$HERE/bin/ant help\`)"
# Feature capabilities (S-capabilities-005): one line when a layer the routing
# above sends the agent to cannot work here, so it does not walk into commands
# that refuse. Nothing when all is here. Only the checks that cost nothing.
gone=""
if ! have git; then gone="scripts off (no git)"
elif ! git rev-parse --show-toplevel >/dev/null 2>&1; then gone="scripts off (not a git repository)"; fi
have python3 || gone="${gone:+$gone, }python off (no python3)"
[ -n "$gone" ] && echo "ant-mode here: $gone -- a command that needs it refuses: do that step by judgment and report it as not run. \`$HERE/bin/ant capabilities\` lists what works."
fi
have git || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
# S-review-setup-019: this hook also runs on compaction, and a long session can
# carry a skill text from an older plugin through every compaction; the
# configured reviewers are restated from the config itself each time.
# It parses the config with plan's own reader (lib.sh review_tier_models: the
# first key, lower-cased, models ant review knows), so the line can neither name
# a reviewer plan will not run nor carry the repo's free text into the context.
# A subshell: lib.sh exits on its own errors, and the session must not.
# S-antchup-013: a .ant/config that is there and not read stops lib.sh; its
# one fixed line (no text of the repository's) is put into the session in
# place of the reviewers, never "defaults".
if [ -e "$root/.ant/config" ] || [ -L "$root/.ant/config" ]; then
  ( cd "$root" && . "$HERE/libexec/lib.sh" 2>&1 || exit 0
    rv() { local v; v="$(review_tier_models "$1" 2>/dev/null)"; printf '%s' "${v:-defaults}" | sed 's/,/, /g'; }
    printf 'reviewers (.ant/config): tier 3 = %s; tier 4 = %s -- run exactly these (ant review plan); a skill text remembered from earlier in this session may be older\n' "$(rv 3)" "$(rv 4)"
  ) 2>/dev/null
fi
# S-nightly-004: the session-start channel of the optional nightly run -- one
# line, only when nightly=on chose it and the latest night is not green.
# S-antchup-012: the repository's files are read through lib.sh repo_file
# (conf included) -- no link, a regular file, capped: this text goes into the
# session's context in any repository, a clone included.
if [ -f "$root/.ant/config" ] && ( cd "$root" && . "$HERE/libexec/lib.sh" 2>/dev/null && t="$(repo_file .ant/config)" && grep -q '^nightly=on' <<<"$t" ) 2>/dev/null; then
  ( cd "$root" && bash "$HERE/libexec/ant-nightly.sh" line 2>/dev/null | head -1 | LC_ALL=C tr -d '[:cntrl:]' | cut -c1-300; echo ) 2>/dev/null | grep .
fi
# The vendored kit's version, only as a version: anything else says nothing.
have="$( cd "$root" && . "$HERE/libexec/lib.sh" 2>/dev/null && repo_file .ant/kit-version 64 | head -1 )" 2>/dev/null || exit 0
[[ "$have" =~ ^[0-9A-Za-z][0-9A-Za-z.+_-]{0,31}$ ]] || exit 0
want="$(cat "$HERE/VERSION" 2>/dev/null)"
[ "$have" != "$want" ] \
  && echo "This repo vendors ant kit $have; the plugin is $want -- run \`$HERE/bin/ant doctor\`, then \`ant init --force\` if you mean to upgrade."
exit 0
