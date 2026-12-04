#!/usr/bin/env bash
# validate-manifests.sh <plugin dir>: `claude plugin validate --strict`, with one
# warning accepted. ci.sh runs it; test/plugin.test.sh proves what it refuses.
#
# Accepted: "bin: claude.ai refuses a plugin with files in its bin/ folder".
# Claude Code, where this plugin is installed, loads it; `ant` in bin/ is the
# command every document and hook names. Moving it is for the day the plugin is
# submitted to claude.ai.
# Everything else stays an error: it passes only when every warning counted is
# that one, so a new warning, or output in a new form, is red.
set -uo pipefail
dir="${1:?usage: validate-manifests.sh <plugin dir>}"
if out="$(claude plugin validate --strict "$dir" 2>&1)" && ! grep -q "Validation failed" <<<"$out"; then
  echo "valid (strict)"; exit 0
fi
total="$(sed -nE 's/^[^A-Za-z]*Found ([0-9]+) .*(warning|error)s?:.*$/\1/p' <<<"$out" | awk '{ n += $1 } END { print n + 0 }')"
known="$(grep -cE '^[^A-Za-z]*bin: claude\.ai refuses a plugin with files in its bin/ folder' <<<"$out")"
if [ "$known" = 1 ] && [ "$total" = 1 ] && claude plugin validate "$dir" >/dev/null 2>&1; then
  echo "valid (strict, but for the one accepted warning: claude.ai does not take a plugin with a bin/ folder)"; exit 0
fi
printf '%s\n' "$out"
exit 1
