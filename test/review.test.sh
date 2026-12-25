#!/usr/bin/env bash
# ant review setup | plan, in a throwaway repo. ANT_TTY=1 stands in for a
# terminal on stdin; --available stands in for what this host can reach.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A heavy slot of this suite's own (S-evidence-039): its fixtures' ant evidence
# never waits on, or holds up, a real run on this host.
export ANT_HEAVY_DIR="$T/heavy"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }

R="$T/repo"
mkdir -p "$R/.ant"
cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
printf 'gate=true\n' > .ant/config
tier_conf() { sed -n "s/^review_tier$1=//p" .ant/config; }

# @S-review-setup-002
# @N-review-setup-001
defaults() {  # <author> -> "t1|t2|t3|t4" written by --yes with both vendors
  printf 'gate=true\n' > .ant/config
  "$ANT" review setup --author "$1" --available claude,openai --yes >/dev/null 2>&1 || return 1
  echo "$(tier_conf 1)|$(tier_conf 2)|$(tier_conf 3)|$(tier_conf 4)"
}
# Reversed 2026-10-27 (operator): tier 4 is one reviewer from another vendor,
# not two ("author opus defaults to none, none, astra, fable+astra").
check "setup: author opus defaults to none, none, astra, astra" '[ "$(defaults opus)" = "||astra|astra" ]'
check "setup: author fable defaults tier 4 to astra" '[ "$(defaults fable)" = "||astra|astra" ]'
check "setup: author sol defaults to fable, then fable" '[ "$(defaults sol)" = "||fable|fable" ]'
check "setup: author astra defaults tier 4 to fable" '[ "$(defaults astra)" = "||fable|fable" ]'

# @S-review-setup-003
printf 'gate=true\n' > .ant/config
check "setup: with only Claude here, defaults stay within Claude" \
  '"$ANT" review setup --author opus --available claude --yes > "$T/a1" 2>&1 && [ "$(tier_conf 3)" = fable ] && [ "$(tier_conf 4)" = fable ]'
printf 'gate=true\n' > .ant/config
check "setup: with no codex and no OPENAI_API_KEY, OpenAI is not available" \
  'env -u OPENAI_API_KEY PATH=/usr/bin:/bin "$ANT" review setup --author opus --yes > "$T/a2" 2>&1 && [ "$(tier_conf 3)" = fable ]'
FAKE="$T/fakebin"; mkdir -p "$FAKE"
printf '#!/bin/sh\n[ "$1 $2" = "login status" ] && { echo "Not logged in"; exit 1; }\nexit 0\n' > "$FAKE/codex"; chmod +x "$FAKE/codex"
printf 'gate=true\n' > .ant/config
check "setup: an installed codex that is not logged in is not OpenAI" \
  'env -u OPENAI_API_KEY PATH="$FAKE:/usr/bin:/bin" "$ANT" review setup --author opus --yes > "$T/a4" 2>&1 && [ "$(tier_conf 3)" = fable ]'
printf '#!/bin/sh\nexit 0\n' > "$FAKE/codex"
printf 'gate=true\n' > .ant/config
check "setup: a logged-in codex is OpenAI" \
  'env -u OPENAI_API_KEY PATH="$FAKE:/usr/bin:/bin" "$ANT" review setup --author opus --yes > "$T/a5" 2>&1 && [ "$(tier_conf 3)" = astra ]'
check "setup: the checklist marks an unavailable vendor" \
  'printf "\n\n\n\n" | ANT_TTY=1 "$ANT" review setup --author opus --available claude > "$T/a3" 2>&1 && grep -q "astra (gpt-6-astra).*not available here" "$T/a3" && grep -q "gemini (gemini-3.1-pro-preview).*not available here" "$T/a3"'

# @S-review-setup-001
printf 'gate=true\n' > .ant/config
printf '\n2\n\n1 6\n\n\n' | ANT_TTY=1 "$ANT" review setup --author opus --available claude,openai > "$T/s1" 2>&1
check "setup: each tier prints the current model, its scope and the checklist" \
  '[ "$(grep -c "current model: opus" "$T/s1")" = 4 ] && grep -q "Tier 4" "$T/s1" && grep -q "trust boundary" "$T/s1" && grep -q "sol (gpt-6.1-sol)" "$T/s1" && grep -q "haiku" "$T/s1" && grep -q "^  7 \[ \] gemini (gemini-3.1-pro-preview)" "$T/s1"'
check "setup: the author is labelled, not hidden" \
  'grep -q "opus (current model; you are choosing reviewers, skip it)" "$T/s1"'
check "setup: typed numbers toggle, an empty line accepts, the result lands in .ant/config" \
  '[ -z "$(tier_conf 1)" ] && grep -qx "review_tier1=" .ant/config && [ "$(tier_conf 2)" = opus ] && [ "$(tier_conf 3)" = fable ] && [ "$(tier_conf 4)" = astra ]'
check "setup: last line is the verdict" 'last "$T/s1" | grep -q "^ant review setup: OK"'

# @S-review-setup-006
printf 'gate=true\n' > .ant/config
check "setup: a tier 4 default with no other vendor is named, not written silently" \
  '"$ANT" review setup --author sol --available openai --yes > "$T/w1" 2>&1 && grep -q "tier 4 has no reviewer from another vendor -- recommended, not required" "$T/w1" || { cat "$T/w1"; false; }'
printf 'gate=true\n' > .ant/config
check "setup: a third-vendor author gets the strongest Claude model at tier 4" \
  '"$ANT" review setup --author gemini --available claude,openai --yes >/dev/null 2>&1 && [ "$(tier_conf 4)" = fable ]'

# @S-review-setup-010
d3() {  # <author> <available> -> "t3|t4"
  printf 'gate=true\n' > .ant/config
  "$ANT" review setup --author "$1" --available "$2" --yes >/dev/null 2>&1 || return 1
  echo "$(tier_conf 3)|$(tier_conf 4)"
}
check "google: with OpenAI here too, tier 4 takes the first other vendor" '[ "$(d3 opus claude,openai,google)" = "astra|astra" ]'
check "google: a Claude author with only Claude and Google reviews with gemini" '[ "$(d3 opus claude,google)" = "gemini|gemini" ]'
check "google: a gemini author gets fable at both tiers" '[ "$(d3 gemini claude,openai)" = "fable|fable" ]'
check "google: a versioned gemini author with Claude here gets fable" '[ "$(d3 gemini-3.1-pro claude,google)" = "fable|fable" ]'
GH="$T/ghome"; mkdir -p "$GH/.gemini" "$T/gbin"
printf '#!/bin/sh\nexit 0\n' > "$T/gbin/gemini"; chmod +x "$T/gbin/gemini"
nokeys() { env -u OPENAI_API_KEY -u GEMINI_API_KEY -u GOOGLE_API_KEY GEMINI_CLI_HOME="$GH" PATH="$T/gbin:/usr/bin:/bin" "$@"; }
printf 'gate=true\n' > .ant/config
check "google: an installed gemini with no login is not available" \
  'nokeys "$ANT" review setup --author opus --yes >/dev/null 2>&1 && [ "$(tier_conf 3)" = fable ]'
printf '{}' > "$GH/.gemini/oauth_creds.json"
printf 'gate=true\n' > .ant/config
check "google: a Login with Google credential no longer makes it available" \
  'nokeys "$ANT" review setup --author opus --yes >/dev/null 2>&1 && [ "$(tier_conf 3)" = fable ]'
rm -f "$GH/.gemini/oauth_creds.json"
printf 'gate=true\n' > .ant/config
check "google: GEMINI_API_KEY makes it available" \
  'nokeys env GEMINI_API_KEY=x "$ANT" review setup --author opus --yes >/dev/null 2>&1 && [ "$(tier_conf 3)" = gemini ]'
printf 'gate=true\nreview_tier3=gemini\n' > .ant/config
check "google: plan keeps a chosen gemini when Google is here" \
  '"$ANT" review plan --tier 3 --author opus --available claude,google > "$T/g1" 2>&1 && grep -q "gemini (gemini-3.1-pro-preview)" "$T/g1" && last "$T/g1" | grep -qx "ant review plan: gemini"'

# @S-review-setup-012
printf 'gate=true\n' > .ant/config
"$ANT" review setup --author opus --available claude,openai,google --yes > "$T/o1" 2>&1
check "optional: setup offers one more per tier 2-4, the next vendor first" \
  'grep -q "tier 2 nice to have: astra (gpt-6-astra) -- another vendor" "$T/o1" && grep -q "tier 3 nice to have: gemini (gemini-3.1-pro-preview) -- another vendor" "$T/o1" && grep -q "tier 4 nice to have: gemini (gemini-3.1-pro-preview) -- another vendor" "$T/o1" && ! grep -q "tier 1 nice to have" "$T/o1"'
check "optional: the nice-to-have is not written as a tier reviewer" \
  '[ -z "$(tier_conf 2)" ] && [ "$(tier_conf 3)" = astra ] && [ "$(tier_conf 4)" = astra ]'
# Reversed 2026-11-01 (operator: follow .ant/config strictly). Plan used to
# name one more: grep -qx "  optional: gemini (gemini-3.1-pro-preview) --
# nice to have, another vendor", "optional: fable -- nice to have, another
# model", and tier 2's "optional: astra ..." ("^  optional:": the security-audit
# install hint also says "optional:" and is not a reviewer). The agent reads plan as what to
# run, so the offer stays in setup, where the operator chooses.
check "optional: plan names none, its last line names only the tier's own" \
  '"$ANT" review plan --tier 3 --author opus --available claude,openai,google > "$T/o2" 2>&1 && ! grep -q "^  optional:" "$T/o2" && last "$T/o2" | grep -qx "ant review plan: astra"'
printf 'gate=true\n' > .ant/config
check "optional: with every vendor covered plan still names none" \
  '"$ANT" review plan --tier 4 --author opus --available claude,openai > "$T/o3" 2>&1 && ! grep -q "^  optional:" "$T/o3" && last "$T/o3" | grep -qx "ant review plan: astra"'
check "optional: tier 2 with nothing chosen offers none" \
  '"$ANT" review plan --tier 2 --author opus --available claude,openai > "$T/o4" 2>&1 && ! grep -q "^  optional:" "$T/o4" && last "$T/o4" | grep -qx "ant review plan: none (optional at tier 2)"'
check "optional: tier 1 offers none" \
  '"$ANT" review plan --tier 1 --author opus --available claude,openai > "$T/o5" 2>&1 && ! grep -q "optional:" "$T/o5"'

# @S-review-setup-007
printf 'gate=true\n' > .ant/config
check "setup: a reviewer from another vendor is flagged as the owner's decision" \
  '"$ANT" review setup --author opus --available Claude,OpenAI --yes > "$T/w2" 2>&1 && grep -q "astra.*another vendor.*owner" "$T/w2" && [ "$(tier_conf 3)" = astra ]'

# @S-review-setup-004
check "setup: no terminal and no --yes fails and names --yes" \
  'printf "gate=true\n" > .ant/config; ! printf "\n\n\n\n" | "$ANT" review setup --author opus --available claude > "$T/n1" 2>&1 && grep -q "no terminal on stdin" "$T/n1" && grep -q -- "--yes" "$T/n1" && last "$T/n1" | grep -q FAILED && ! grep -q "^review_tier" .ant/config'
check "setup: an author is required" \
  '! "$ANT" review setup --available claude --yes > "$T/n2" 2>&1 && grep -q -- "--author" "$T/n2"'

# @S-review-setup-005
printf 'gate=true\nreview_tier4=fable,astra\nreview_tier2=\n' > .ant/config
check "plan: lists the chosen reviewers with their model ids, verdict last" \
  '"$ANT" review plan --tier 4 --author opus --available claude,openai > "$T/p1" 2>&1 && grep -q "astra (gpt-6-astra)" "$T/p1" && last "$T/p1" | grep -qx "ant review plan: fable, astra"'
printf 'gate=true\nreview_tier3=opus,sonnet\n' > .ant/config
check "plan: the author is dropped from its own review" \
  '"$ANT" review plan --tier 3 --author opus --available claude > "$T/p2" 2>&1 && last "$T/p2" | grep -qx "ant review plan: sonnet"'
printf 'gate=true\nreview_tier3=astra\n' > .ant/config
check "plan: an unavailable vendor is replaced by the tier default, and says so" \
  '"$ANT" review plan --tier 3 --author opus --available claude > "$T/p3" 2>&1 && grep -q "astra.*not available here" "$T/p3" && last "$T/p3" | grep -qx "ant review plan: fable"'
printf 'gate=true\nreview_tier2=\n' > .ant/config
check "plan: an empty low tier is optional" \
  '"$ANT" review plan --tier 2 --author opus --available claude > "$T/p4" 2>&1 && last "$T/p4" | grep -qx "ant review plan: none (optional at tier 2)"'
printf 'gate=true\n' > .ant/config
check "plan: a tier never set up uses the defaults" \
  '"$ANT" review plan --tier 4 --author opus --available claude,openai > "$T/p5" 2>&1 && last "$T/p5" | grep -qx "ant review plan: astra"'

# @N-review-setup-001
printf 'gate=true\nreview_tier4=fable,astra\n' > .ant/config
check "plan: the author changing still leaves a cross-vendor reviewer at tier 4" \
  '"$ANT" review plan --tier 4 --author fable --available claude,openai > "$T/p6" 2>&1 && last "$T/p6" | grep -qx "ant review plan: astra"'
printf 'gate=true\nreview_tier4=fable,sonnet\n' > .ant/config
# Reversed twice. 2026-10-27 (operator, option C): "tier 4 without another
# vendor gains one when it is available" became an offer -- grep -q
# "optional: astra (gpt-6-astra) -- nice to have, another vendor". 2026-11-01
# (operator, "ant mode 應該嚴格遵守 config 裡指定的"): the offer read as an
# invitation and an unconfigured astra review ran, so plan names no model the
# config does not.
check "plan: tier 4 without another vendor names no model outside the config" \
  '"$ANT" review plan --tier 4 --author opus --available claude,openai > "$T/p7" 2>&1 && grep -qx "ant review plan: fable, sonnet" <<<"$(last "$T/p7")" && ! grep -q "astra" "$T/p7" && grep -qF ".ant/config names no reviewer from another vendor for tier 4 -- the operator'"'"'s choice; run the list below, do not add one" "$T/p7" || { cat "$T/p7"; false; }'
check "plan: tier 4 with no other vendor here says the same, not that one is missing" \
  '"$ANT" review plan --tier 4 --author opus --available claude > "$T/p8" 2>&1 && grep -qF ".ant/config names no reviewer from another vendor for tier 4" "$T/p8" && ! grep -q "recommended, not required" "$T/p8"'
check "review: a flag missing its value fails, it does not hang" \
  'timeout 10 "$ANT" review plan --tier 4 --author > "$T/f1" 2>&1; [ $? -eq 2 ] && grep -q -- "--author needs a value" "$T/f1"'
printf 'gate=true\n' > .ant/config
check "setup: a number that is not on the list is refused, not run" \
  'printf "0\n2,3\n\$\n8\n\n\n\n\n" | ANT_TTY=1 "$ANT" review setup --author opus --available claude > "$T/b1" 2>&1 && [ "$(grep -c "no model" "$T/b1")" = 4 ] && [ -z "$(tier_conf 1)" ]'
printf 'gate=true\n' > .ant/config
check "setup: input ending mid-way fails instead of accepting the rest" \
  '! printf "\n" | ANT_TTY=1 "$ANT" review setup --author opus --available claude > "$T/b2" 2>&1 && last "$T/b2" | grep -q FAILED && ! grep -q "^review_tier4=" .ant/config'

# @S-review-setup-008
J="$T/codex.jsonl"
printf '%s\n' '{"type":"thread.started"}' '{"type":"turn.completed","usage":{"input_tokens":168284,"cached_input_tokens":118706,"cache_write_input_tokens":49563,"output_tokens":1637,"reasoning_output_tokens":127}}' > "$J"
printf 'gate=true\nreview_price_astra=10,1,12.5,50,2026-10-23\n' > .ant/config
check "usage: an OpenAI reviewer with a price is a cost, each token kind at its rate" \
  '"$ANT" review usage astra --codex-json "$J" > "$T/u1" 2>&1 && last "$T/u1" | grep -qx "usage: US\$0.82 (est. at 2026-10-23 prices; 168,284 in, 118,706 cached, 49,563 cache-write, 1,637 out)"'
printf 'gate=true\n' > .ant/config
check "usage: with no price it is the token total, and says why" \
  '"$ANT" review usage astra --codex-json "$J" > "$T/u2" 2>&1 && last "$T/u2" | grep -qx "usage: 169,921 tok (no price for astra in .ant/config)"'
printf '%s\n' '{"type":"thread.started"}' > "$T/empty.jsonl"
check "usage: a file with no usage is unknown, not zero" \
  '"$ANT" review usage astra --codex-json "$T/empty.jsonl" > "$T/u3" 2>&1 && last "$T/u3" | grep -q "^usage: unknown (no turn.completed usage in "'

printf 'gate=true\nreview_price_astra=10,1,12.5,50,2026-10-23\n' > .ant/config
printf '%s\n' '{"type":"turn.completed","usage":{"input_tokens":100000,"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":1000}}' '{"type":"turn.completed","usage":{"input_tokens":50000,"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":1000}}' > "$T/two.jsonl"
check "usage: every turn in the file is summed" \
  '"$ANT" review usage astra --codex-json "$T/two.jsonl" > "$T/u6" 2>&1 && last "$T/u6" | grep -q "^usage: US\$1.60 (est. at 2026-10-23 prices; 150,000 in,"'
printf '%s\n' '{"type":"turn.completed","usage":{"input_tokens":100000,"cached_input_tokens":90000,"cache_write_input_tokens":40000,"output_tokens":10}}' > "$T/odd.jsonl"
check "usage: input below cached + cache-write is unknown, not a clamped cost" \
  '"$ANT" review usage astra --codex-json "$T/odd.jsonl" > "$T/u7" 2>&1 && last "$T/u7" | grep -qx "usage: unknown (input < cached + cache-write)"'
printf '%s\n' '{"type":"turn.completed","usage":{"input_tokens":100,"cached_input_tokens":0,"cache_write_input_tokens":0,"output_tokens":10}}' > "$T/tiny.jsonl"
check "usage: under a cent is not free" \
  '"$ANT" review usage astra --codex-json "$T/tiny.jsonl" > "$T/u8" 2>&1 && last "$T/u8" | grep -q "^usage: <US\$0.01 "'
printf 'gate=true\nreview_price_astra=10,abc,12.5,50,2026-10-23\n' > .ant/config
check "usage: a price with a non-number says its shape is wrong, not a cost" \
  '"$ANT" review usage astra --codex-json "$J" > "$T/u9" 2>&1 && last "$T/u9" | grep -qx "usage: 169,921 tok (review_price_astra has the wrong shape: in,cached,cache_write,out,date)"'
check "usage: a missing file fails" \
  '! "$ANT" review usage astra --codex-json "$T/nope.jsonl" > "$T/u10" 2>&1'

# @S-review-setup-011
G="$T/gemini.json"
cat > "$G" <<'JSON'
{
  "session_id": "x",
  "response": "\"prompt\": 999 is not counted",
  "stats": {
    "models": {
      "gemini-3.1-pro-preview": {
        "api": { "totalRequests": 3 },
        "tokens": { "input": 30000, "prompt": 140000, "candidates": 1500, "total": 142000, "cached": 110000, "thoughts": 500, "tool": 0 }
      },
      "gemini-3-flash-preview": {
        "tokens": { "input": 0, "prompt": 10000, "candidates": 400, "total": 10400, "cached": 10000, "thoughts": 0, "tool": 0 }
      }
    },
    "tools": { "totalCalls": 4 }
  }
}
JSON
printf 'gate=true\n' > .ant/config
check "usage: a gemini reviewer's tokens are summed over every model, thoughts as output" \
  '"$ANT" review usage gemini --gemini-json "$G" > "$T/v1" 2>&1 && last "$T/v1" | grep -qx "usage: 152,400 tok (no price for gemini in .ant/config; 150,000 in, 120,000 cached, 2,400 out)"'
printf 'gate=true\nreview_price_gemini=2,0.2,0,12,2026-10-24\n' > .ant/config
check "usage: a gemini reviewer with a price is a cost" \
  '"$ANT" review usage gemini --gemini-json "$G" > "$T/v2" 2>&1 && last "$T/v2" | grep -qx "usage: US\$0.11 (est. at 2026-10-24 prices; 150,000 in, 120,000 cached, 0 cache-write, 2,400 out)"'
printf '{ "response": "x", "stats": { "models": {} } }\n' > "$T/gempty.json"
check "usage: a gemini file with no tokens is unknown, not zero" \
  '"$ANT" review usage gemini --gemini-json "$T/gempty.json" > "$T/v3" 2>&1 && last "$T/v3" | grep -q "^usage: unknown (no stats tokens in "'
check "usage: a missing gemini file fails" '! "$ANT" review usage gemini --gemini-json "$T/nope.json" > /dev/null 2>&1'

# @S-review-setup-009
check "usage: a token total alone is reported as tokens" \
  '"$ANT" review usage fable --tokens 232289 > "$T/u4" 2>&1 && last "$T/u4" | grep -qx "usage: 232,289 tok"'
printf 'gate=true\nreview_price_fable=blended:3,2026-10-23\n' > .ant/config
check "usage: a blended price gives a rough cost and says it is rough" \
  '"$ANT" review usage fable --tokens 232289 > "$T/u5" 2>&1 && last "$T/u5" | grep -qx "usage: ~US\$0.70 (rough: one blended rate, 2026-10-23; 232,289 tok)"'

# @S-review-setup-013
# The security lens per tier, and the author in a fresh context as a fallback.
# shellcheck disable=SC2034  # read inside the eval'd check strings
SK="npx skills add https://github.com/cloudflare/security-audit-skill --skill security-audit"
H="$T/home"; mkdir -p "$H"
check "plan: tier 3 names one security lens; no skill here says not installed" \
  'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude,openai > "$T/s1" 2>&1 && grep -q "security: security-audit not installed" "$T/s1" && grep -q "security: security-review (Claude Code /security-review)" "$T/s1"'
mkdir -p .claude/skills/security-audit; printf -- '---\nname: security-audit\n---\n' > .claude/skills/security-audit/SKILL.md
check "plan: tier 4 pairs both lenses with the reviewers when the skill is found" \
  'HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude,openai > "$T/s2" 2>&1 && grep -q "security: security-audit (repo copy: .claude/skills/security-audit)" "$T/s2" && grep -q "security: security-review" "$T/s2" || { cat "$T/s2"; false; }'
check "plan: with no reviewer besides the author, the author in a fresh context" \
  'HOME="$H" "$ANT" review plan --tier 3 --author mistral --available none > "$T/s3" 2>&1 && grep -q "self: mistral in a fresh context (counts once, never cross-vendor)" "$T/s3" && grep -q "one pass: the self review and the security lens run as one agent" "$T/s3" && grep -q "(fresh context, same pass)" "$T/s3" || { cat "$T/s3"; false; }'
check "plan: tier 4 with no reviewer but the author offers self with a warning (operator, 2026-10-27; was: still fails)" \
  'HOME="$H" "$ANT" review plan --tier 4 --author mistral --available none > "$T/s3b" 2>&1 && grep -q "self: mistral in a fresh context" "$T/s3b" && grep -q "another vendor is recommended" "$T/s3b" && grep -q "warning" "$T/s3b" || { cat "$T/s3b"; false; }'
mkdir -p .claude/skills/security-audit; printf -- '---\nname: other\n---\nname: security-audit\n' > .claude/skills/security-audit/SKILL.md
check "plan: name: outside the frontmatter is not the skill" 'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude > "$T/s6" 2>&1 && grep -q "security-audit not installed" "$T/s6"'
rm -rf .claude; mkdir -p "$T/elsewhere/security-audit" .claude/skills; printf -- '---\nname: security-audit\n---\n' > "$T/elsewhere/security-audit/SKILL.md"
ln -s "$T/elsewhere/security-audit" .claude/skills/security-audit
check "plan: a repo symlink out of the repo is not the skill" 'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude > "$T/s7" 2>&1 && grep -q "security-audit not installed" "$T/s7"'
rm -rf .claude
mkdir -p "$H/.claude/plugins/a/security-audit" "$H/.claude/plugins/b/security-audit"
printf -- '---\nname: another\n---\n' > "$H/.claude/plugins/a/security-audit/SKILL.md"
printf -- '---\nname: security-audit\n---\n' > "$H/.claude/plugins/b/security-audit/SKILL.md"
check "plan: every plugin candidate is checked, not the first" 'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude > "$T/s8" 2>&1 && grep -q "security: security-audit (your copy: ~/.claude/plugins/b/security-audit)" "$T/s8" || { cat "$T/s8"; false; }'
rm -rf "$H/.claude"; C="$H/.claude/plugins/cache/mkt/secplug/1.0.0/skills/security-audit"; mkdir -p "$C"; printf -- '---\nname: security-audit\n---\n' > "$C/SKILL.md"
check "plan: a skill in Claude Code's plugin cache layout is found" 'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude > "$T/s8b" 2>&1 && grep -q "your copy: ~/.claude/plugins/cache/mkt/secplug/1.0.0/skills/security-audit" "$T/s8b" || { cat "$T/s8b"; false; }'
rm -rf "$H/.claude"
check "doctor: an unset HOME still reaches the verdict" '( unset HOME; "$ANT" doctor > "$T/s9" 2>&1 ); tail -n 1 "$T/s9" | grep -q "^ant doctor:"'
# @S-review-setup-014
mkdir -p .claude/skills/security-audit; printf -- '---\nname: security-audit\n---\n' > .claude/skills/security-audit/SKILL.md
check "doctor: the skill found, no install line" 'HOME="$H" "$ANT" doctor > "$T/s4a" 2>&1; ! grep -qF "$SK" "$T/s4a"'
check "plan: a repo copy of the skill is named as the repo's" 'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude > "$T/s4c" 2>&1 && grep -q "security-audit (repo copy: .claude/skills/security-audit)" "$T/s4c" || { cat "$T/s4c"; false; }'
rm -rf .claude
check "doctor: no skill, an optional install line, verdict unchanged" \
  'HOME="$H" "$ANT" doctor > "$T/s4" 2>&1; grep -qF "optional: $SK" "$T/s4"'
mkdir -p "$T/fresh"; ( cd "$T/fresh" && git init -q . )
check "init: no skill, the same optional line" '( cd "$T/fresh" && HOME="$H" "$ANT" init > "$T/s5" 2>&1 ); grep -qF "optional: $SK" "$T/s5"'

# @S-review-setup-013 -- the lens is one pass by the author's model (operator, 2026-10-27).
printf 'gate=true\n' > .ant/config
check "plan: with another reviewer the lens is not merged into a review" \
  '! grep -q "one pass: the self review" <<<"$(HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude 2>&1)"'
check "plan: tier 3 lens is one author-model pass, security-audit first" \
  'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude > "$T/l3" 2>&1 && grep -q "security lens: one pass by opus in a fresh context" "$T/l3" && grep -q "security-audit (security-review when it is not installed)" "$T/l3" && grep -q -- "- security by: opus (fresh context)" "$T/l3" || { cat "$T/l3"; false; }'
check "plan: tier 4 lens carries both checklists in the same pass" \
  'HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude > "$T/l4" 2>&1 && grep -q "security-audit with security-review.s checklist in the same prompt" "$T/l4" && ! grep -q "one per reviewer" "$T/l4" || { cat "$T/l4"; false; }'
printf 'gate=true\nsecurity_lens_names=opus-lens\n' > .ant/config
# Review r1 (opus M1): a name only in the working .ant/config is not yet the lens.
check "plan: a security_lens_names= only in the working .ant/config takes effect once committed" \
  'HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude > "$T/l5u" 2>&1 && grep -q "security: opus-lens (security_lens_names=) takes effect once committed" "$T/l5u" && ! grep -q "this repo.s lens" "$T/l5u" || { cat "$T/l5u"; false; }'
git add .ant/config; git commit -q --no-verify -m "a lens of the repo's own" -- .ant/config
check "plan: security_lens_names= names the repo's own lens as the lens to run" \
  'HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude > "$T/l5" 2>&1 && grep -q "security: opus-lens (this repo.s lens, security_lens_names=)" "$T/l5" && grep -q "security lens: one pass by opus in a fresh context -- opus-lens" "$T/l5" || { cat "$T/l5"; false; }'
# Review r1 (sonnet L4): the optional install line is noise beside a repo lens.
check "plan: with a repo lens the plan does not offer to install security-audit" \
  '! grep -q "security-audit not installed" "$T/l5" || { cat "$T/l5"; false; }'
check "plan: without --change it says that on a branch the change's base must list the lens too" \
  'grep -q "on a branch ant evidence also needs the change.s base to list it (pass --change <name>)" "$T/l5" || { cat "$T/l5"; false; }'
# Review r2 (opus L1, sonnet L1): with --change the plan reads the change's
# base the way ant evidence does, so the two agree on a branch.
printf 'gate=true\n' > .ant/config; git add .ant/config; git commit -q --no-verify -m "no lens" -- .ant/config
LPB="$(git symbolic-ref --short HEAD)"; git checkout -q -b wt-lp
mkdir -p .ant/work/lp; git rev-parse HEAD > .ant/work/lp/base
printf 'gate=true\nsecurity_lens_names=opus-lens\n' > .ant/config; git commit -q --no-verify -m "wip: lens" -- .ant/config
check "plan --change: on a branch a lens the change's base does not list is not the lens to run" \
  'HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude --change lp > "$T/l6" 2>&1 && ! grep -q "this repo.s lens" "$T/l6" && grep -q "security: opus-lens (security_lens_names=) takes effect once the change.s base lists it" "$T/l6" || { cat "$T/l6"; false; }'
git checkout -q "$LPB"; git branch -q -D wt-lp; rm -rf .ant/work/lp
check "plan: without security_lens_names= no repo lens is named" \
  '! grep -q "this repo.s lens" <<<"$(printf "gate=true\n" > .ant/config; HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude 2>&1)"'
# @S-review-setup-016
printf 'gate=true\n' > .ant/config
check "plan: tier 3 says its round minimum, early end, delta rounds, the finding floor and a budget" \
  'HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude > "$T/b3" 2>&1 && grep -q "rounds: at least 2 while a round leads to a fix" "$T/b3" && grep -q "a round that led to no behavioural fix ends the review" "$T/b3" && grep -q "unverified-fixes line, not by severity" "$T/b3" && ! grep -q "at most" "$T/b3" && grep -q "unverified" "$T/b3" && grep -q "only the change since the last round" "$T/b3" && grep -q "medium or higher carries a reproduction" "$T/b3" && grep -q "budget: none" "$T/b3" && ! grep -qE "budget: ~[0-9]" "$T/b3" || { cat "$T/b3"; false; }'
check "plan: no budget by default at tier 4 either" 'grep -q "budget: none" <<<"$(HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude 2>&1)"'
printf 'gate=true\nreview_budget_tier3=500000\n' > .ant/config
check "plan: review_budget_tier3= sets a ceiling" 'grep -q "budget: ~500000 tok" <<<"$(HOME="$H" "$ANT" review plan --tier 3 --author opus --available claude 2>&1)"'
printf 'gate=true\n' > .ant/config
check "plan: tier 4's minimum is three" 'grep -q "rounds: at least 3 while" <<<"$(HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude 2>&1)"'
printf 'gate=true\nreview_rounds_min_tier4=5\n' > .ant/config
check "plan: review_rounds_min_tier4= sets tier 4's minimum" 'grep -q "rounds: at least 5 while" <<<"$(HOME="$H" "$ANT" review plan --tier 4 --author opus --available claude 2>&1)"'
printf 'gate=true\nreview_rounds_tier3=2\n' > .ant/config
check "doctor: a retired review_rounds_tier3= key is named, with its successor" \
  'HOME="$H" "$ANT" doctor > "$T/rr" 2>&1; grep -q "review_rounds_tier3= is retired" "$T/rr" && grep -q "review_rounds_min_tier3=" "$T/rr"'
printf 'gate=true\n' > .ant/config
check "doctor: no retired key, no retired line" 'HOME="$H" "$ANT" doctor > "$T/rr2" 2>&1; ! grep -q "is retired" "$T/rr2"'

# @S-review-setup-005
# A key early in a long .ant/config is still set: grep -q stopping at the
# match must not turn the reader's SIGPIPE into "never set up".
mkdir -p "$T/long"; ( cd "$T/long" && git init -q . )
{ printf 'review_tier4=sonnet\n'; for i in $(seq 1 2000); do printf '# filler line %04d so the file is far longer than one pipe write\n' "$i"; done; } > "$T/long/.ant-config"
mkdir -p "$T/long/.ant" && mv "$T/long/.ant-config" "$T/long/.ant/config"
check "plan: a key early in a long .ant/config is read, not taken for never set up" \
  '( cd "$T/long" && "$ANT" review plan --tier 4 --author opus --available claude > "$T/lg" 2>&1 ) && ! grep -q "never set up" "$T/lg" && last "$T/lg" | grep -qx "ant review plan: sonnet" || { tail -3 "$T/lg"; false; }'
echo "review.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
