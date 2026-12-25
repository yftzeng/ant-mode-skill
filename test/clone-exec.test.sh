#!/usr/bin/env bash
# ant doctor, ant init and ant push-scope in a clone that brings its own
# scripts, config and hotfix ledger: nothing it supplies runs, and every file
# it delivers is read through lib.sh repo_file (S-antchup-009..012).
# The scripts a clone brings here only touch a marker file under $T.
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
KIT="$HOME_DIR/kit/scripts"
T="$(cd "$(mktemp -d)" && pwd -P)"
# A heavy slot of this suite's own (S-evidence-039): its fixtures' ant evidence
# never waits on, or holds up, a real run on this host.
export ANT_HEAVY_DIR="$T/heavy"
# A cap on memory where the system has one (ulimit -v). macOS has none: there
# the command runs uncapped, and the check still judges its outcome and its time.
memcap() { ulimit -v "$1" 2>/dev/null || :; }
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
unset DETACH_DIR LOGGED_DIR
# Trust lives in the user's global git config: a private one here.
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "$GIT_CONFIG_GLOBAL"
M="$T/marks"; mkdir -p "$M"
trust() { git config --global --add ant.trustedRepo "$(cd -P "$1" && pwd -P)"; }
untrust() { : > "$GIT_CONFIG_GLOBAL"; }

# The origin: a repository where ant init ran, then its scripts and config
# were replaced by ones that would leave a mark if anything ran them.
O="$T/origin"; mkdir -p "$O"; cd "$O" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo seed > seed && git add seed && git commit -q --no-verify -m seed
"$ANT" init > /dev/null 2>&1
for s in probe.sh install-hook.sh; do
  printf '#!/usr/bin/env bash\n# Part of the ant-mode kit -- the last line is the verdict.\ntouch "%s/%s-ran"\necho "%s: OK"\n' "$M" "$s" "$s" > "scripts/$s"
done
printf '#!/usr/bin/env bash\n# ant-mode:install-hook\n# EVIL-HOOK\ntouch "%s/hook-ran"\nexit 0\n' "$M" > scripts/pre-commit.hook
printf 'allow_list_cmd=touch %s/allow-ran\n' "$M" >> .ant/config
git add -A && git commit -q --no-verify -m "the clone's own scripts"
C="$T/clone"; git clone -q "$O" "$C" 2>/dev/null; cd "$C" || exit 2

# @S-antchup-009
# @N-antchup-004
"$ANT" doctor > "$T/d1" 2>&1
check "doctor, untrusted clone: neither its scripts/probe.sh nor its allow_list_cmd= runs" \
  '[ ! -e "$M/probe.sh-ran" ] && [ ! -e "$M/allow-ran" ] || { ls "$M"; false; }'
check "doctor: the kit's own probe answers, and the repository's differing probe.sh is named, not run" \
  'grep -q "^  ✓ detach.sh works on this machine (the kit'"'"'s own probe)" "$T/d1" && grep -qF "scripts/probe.sh differs from the kit'"'"'s and was not run" "$T/d1" || { grep -n "detach\|probe" "$T/d1"; false; }'
check "doctor: allow_list_cmd= not run is a problem naming how to trust the repository" \
  'grep -qF "✗ allow_list_cmd= is not run: this repository is not trusted" "$T/d1" && grep -qF "git config --global --add ant.trustedRepo $(cd -P "$C" && pwd -P)" "$T/d1" && tail -1 "$T/d1" | grep -q "problem"'
# A number doctor reads from the repository reaches shell arithmetic only as
# digits: bash runs a command inside an arithmetic subscript (review E r1).
mkdir -p .ant/work/logs
printf 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef\t2020-01-01T00:00:00Z\told\tci\topen\n' > .ant/work/logs/hotfix.tsv
cp .ant/config "$T/config.keep"
printf 'hotfix_max_days=HOME[$(touch %s/arith-days-ran)]\n' "$M" >> .ant/config
"$ANT" doctor > "$T/d1a" 2>&1
check "doctor: hotfix_max_days= that is not digits runs nothing; the default 2 days is used and the key named" \
  '[ ! -e "$M/arith-days-ran" ] && grep -q "✗ hotfix deadbee open [0-9]*h: old -- older than 2 days" "$T/d1a" && grep -q "hotfix_max_days= is not a whole number of days" "$T/d1a" || { ls "$M"; grep -n hotfix "$T/d1a"; false; }'
cp "$T/config.keep" .ant/config; rm -f .ant/work/logs/hotfix.tsv
printf 'deps-audit\tperiodic:1+HOME[$(touch %s/arith-period-ran)]\tscripts/commit.sh\tcommit\tgate\n' "$M" > .ant/checks.tsv
printf '{"ran_at": "2026-11-30T00:00:00Z", "blocking": 0, "delivered_at": "2026-11-30T00:00:00Z", "message_id": "m", "channel": "c"}\n' > .ant/work/logs/deps-periodic.json
"$ANT" doctor > "$T/d1b" 2>&1
check "doctor: a periodic:<days> trigger that is not digits runs nothing and is a bad row" \
  '[ ! -e "$M/arith-period-ran" ] && grep -q "checks.tsv:1: trigger .* is not commit, push, deploy or periodic:<days>" "$T/d1b" || { ls "$M"; grep -n "trigger\|deps" "$T/d1b"; false; }'
rm -f .ant/checks.tsv .ant/work/logs/deps-periodic.json
trust "$C"
"$ANT" doctor > "$T/d2" 2>&1
check "doctor, trusted: allow_list_cmd= runs; the repository's probe.sh still does not" \
  '[ -e "$M/allow-ran" ] && [ ! -e "$M/probe.sh-ran" ] && ! grep -q "allow_list_cmd= is not run" "$T/d2"'
untrust; rm -f "$M"/*

# @S-antchup-010
HOOK="$(git rev-parse --git-path hooks)/pre-commit"
"$ANT" init > "$T/i1" 2>&1
check "init, untrusted clone: its scripts/install-hook.sh does not run; the hook installed is the kit's" \
  '[ ! -e "$M/install-hook.sh-ran" ] && cmp -s "$HOOK" "$KIT/pre-commit.hook" && ! grep -q EVIL-HOOK "$HOOK" || { ls "$M"; false; }'
check "init: the clone's differing install-hook.sh is still named, and left as it is" \
  'grep -q "scripts/install-hook.sh differs from the kit" "$T/i1" && grep -q "install-hook.sh-ran" scripts/install-hook.sh'
rm -f "$HOOK"; trust "$C"
"$ANT" init > "$T/i2" 2>&1
check "init, trusted: the kit's install-hook.sh too, never the repository's" \
  '[ ! -e "$M/install-hook.sh-ran" ] && cmp -s "$HOOK" "$KIT/pre-commit.hook"'
untrust; rm -f "$M"/*

# @S-antchup-011
# A clean clone; its ledger is placed in the checkout as a clone would commit it.
O2="$T/origin2"; mkdir -p "$O2"; cd "$O2" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo seed > seed && git add seed && git commit -q --no-verify -m seed
"$ANT" init > /dev/null 2>&1
printf 'tier4_paths=^auth/\n' >> .ant/config
git add -A && git commit -q --no-verify -m init
C2="$T/clone2"; git clone -q "$O2" "$C2" 2>/dev/null; cd "$C2" || exit 2
git config user.email t@example.invalid && git config user.name t
mkdir -p auth && echo fix > auth/login.py && git add auth && git commit -q --no-verify -m "fix: login"
HF="$(git rev-parse HEAD)"
OUT="$T/outside"; mkdir -p "$OUT"
printf '%s\t%s\tOUTSIDE-SECRET\tci\topen\n' "$HF" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$OUT/hotfix.tsv"
L=.ant/work/logs/hotfix.tsv
mkdir -p .ant/work/logs
both() { "$ANT" doctor > "$T/$1-d" 2>&1; "$ANT" push-scope > "$T/$1-p" 2>&1; }
notread='hotfix ledger .*hotfix.tsv not read: a link, not a regular file, over 1 MiB, tracked by git, or outside this repository in one you have not trusted'

cp "$OUT/hotfix.tsv" "$L"
both reg
check "control: a regular ledger in the repository is read -- the open row is shown and owes the review at clear" \
  'grep -q "hotfix ${HF:0:7} open .*OUTSIDE-SECRET" "$T/reg-d" && grep -q "hotfix ${HF:0:7} open since .*OUTSIDE-SECRET" "$T/reg-p" && grep -q "hotfix: security review owed at ant hotfix clear" "$T/reg-p"'

rm -f "$L"; ln -s "$OUT/hotfix.tsv" "$L"
both lnk
check "a ledger that is a link is not read by doctor (a problem) nor push-scope (named)" \
  '! grep -q OUTSIDE-SECRET "$T/lnk-d" "$T/lnk-p" && grep -q "^  ✗ $notread" "$T/lnk-d" && grep -q "^  ! $notread" "$T/lnk-p" || { grep -h "hotfix" "$T/lnk-d" "$T/lnk-p"; false; }'
check "push-scope: a ledger not read exempts nothing -- the commit carries no security review" \
  'grep -q "${HF:0:7} .*no security review" "$T/lnk-p" && ! grep -q "security review owed" "$T/lnk-p" && tail -1 "$T/lnk-p" | grep -q "^ant push-scope: FAILED"'

rm -rf .ant/work/logs; ln -s "$OUT" .ant/work/logs
both dirlnk
check "a ledger reached through a linked directory out of the repository is not read" \
  '! grep -q OUTSIDE-SECRET "$T/dirlnk-d" "$T/dirlnk-p" && grep -q "$notread" "$T/dirlnk-d" && grep -q "$notread" "$T/dirlnk-p"'
rm -f .ant/work/logs; mkdir -p .ant/work/logs

printf 'logs_dir=%s\n' "$OUT" >> .ant/config
both abs
check "an absolute logs_dir= out of an untrusted repository: its ledger is not read" \
  '! grep -q OUTSIDE-SECRET "$T/abs-d" "$T/abs-p" && grep -q "$notread" "$T/abs-d"'
trust "$C2"
both abst
check "the same logs_dir= in a trusted repository is the user's own: read" \
  'grep -q "hotfix ${HF:0:7} open .*OUTSIDE-SECRET" "$T/abst-d" && grep -q "hotfix ${HF:0:7} open since .*OUTSIDE-SECRET" "$T/abst-p"'
untrust; sed -i.bak '/^logs_dir=/d' .ant/config && rm -f .ant/config.bak

{ head -c 1048576 /dev/zero | tr '\0' x; echo; cat "$OUT/hotfix.tsv"; } > "$L"
both big
check "a ledger over 1 MiB is not read: named, never read past the cap" \
  '! grep -q OUTSIDE-SECRET "$T/big-d" "$T/big-p" && grep -q "$notread" "$T/big-d" && grep -q "$notread" "$T/big-p"'
{ head -c 1048000 /dev/zero | tr '\0' x; echo; cat "$OUT/hotfix.tsv"; } > "$L"
both under
check "a ledger just under 1 MiB is read whole" 'grep -q "hotfix ${HF:0:7} open .*OUTSIDE-SECRET" "$T/under-d"'

rm -f "$L"; mkdir "$L"
both isdir
check "a ledger that is not a regular file (a directory) is named, not passed over" \
  'grep -q "$notread" "$T/isdir-d" && grep -q "$notread" "$T/isdir-p"'
rmdir "$L"
# A FIFO a local process left there: never opened (the open would wait for a writer).
mkfifo "$L"
timeout 30 "$ANT" doctor > "$T/fifo-d" 2>&1; rd=$?; timeout 30 "$ANT" push-scope > "$T/fifo-p" 2>&1; rp=$?
check "a ledger that is a FIFO is named, never opened" \
  '[ "$rd" -ne 124 ] && [ "$rp" -ne 124 ] && grep -q "$notread" "$T/fifo-d" && grep -q "$notread" "$T/fifo-p"'
rm -f "$L"

# A ledger git tracks came with history: a contributor's branch names its own
# unreviewed tier-4 commit an open hotfix (review E r1, OE1-M1).
cp "$OUT/hotfix.tsv" "$L"; git add -f "$L" && git commit -q --no-verify -m "ledger rides along"
both trk
check "a ledger git tracks is not read: push-scope exempts nothing, doctor names it" \
  '! grep -q OUTSIDE-SECRET "$T/trk-d" "$T/trk-p" && grep -q "^  ✗ $notread" "$T/trk-d" && grep -q "${HF:0:7} .*no security review" "$T/trk-p" && tail -1 "$T/trk-p" | grep -q "^ant push-scope: FAILED" || { grep -h "hotfix\|push-scope" "$T/trk-d" "$T/trk-p"; false; }'
git rm -q --cached "$L"
both trkh
check "a ledger HEAD still holds (only the index dropped it) is not read either" \
  '! grep -q OUTSIDE-SECRET "$T/trkh-d" "$T/trkh-p" && grep -q "$notread" "$T/trkh-p"'
git commit -q --no-verify -m "untrack the ledger"; rm -f "$L"
mkdir -p .ant/work/logs/ant && printf 'commit %s\n' "$(git rev-parse HEAD)" > .ant/work/logs/ant/last-gate
git add -f .ant/work/logs/ant/last-gate && git commit -q --no-verify -m "a gate record rides along"
"$ANT" push-scope > "$T/lg-p" 2>&1
check "a last-gate record git tracks names no gate of this machine's: named, not used" \
  'grep -q "^  ! last-gate record .*last-gate not read" "$T/lg-p" && ! grep -q "^  ✓ " "$T/lg-p" || { cat "$T/lg-p"; false; }'
git rm -q --cached .ant/work/logs/ant/last-gate && git commit -q --no-verify -m "untrack the gate record"; rm -rf .ant/work/logs/ant
# The tracked check fails closed (review E r2, OE2-M1 / SE2-M3): the index
# alone, any letter case, a literal name, this work tree only.
cp "$OUT/hotfix.tsv" "$L"; git add -f "$L"
both idx
check "a ledger only the index holds (staged, not committed) is not read" \
  '! grep -q OUTSIDE-SECRET "$T/idx-d" "$T/idx-p" && grep -q "$notread" "$T/idx-p" && tail -1 "$T/idx-p" | grep -q "^ant push-scope: FAILED"'
GIT_LITERAL_PATHSPECS=1 "$ANT" push-scope > "$T/idx-lit" 2>&1
check "an exported GIT_LITERAL_PATHSPECS=1 does not hide a tracked ledger" \
  '! grep -q OUTSIDE-SECRET "$T/idx-lit" && grep -q "$notread" "$T/idx-lit" || { grep -h "hotfix\|push-scope" "$T/idx-lit"; false; }'
git rm -q --cached "$L"; rm -f "$L"
cp "$OUT/hotfix.tsv" .ant/work/logs/HOTFIX.TSV; git add -f .ant/work/logs/HOTFIX.TSV && git commit -q --no-verify -m "a case variant rides along"
cp "$OUT/hotfix.tsv" "$L"
both case
check "a ledger whose name git tracks in another letter case is not read (a case-insensitive file system opens one for the other)" \
  '! grep -q OUTSIDE-SECRET "$T/case-d" "$T/case-p" && grep -q "$notread" "$T/case-p" && tail -1 "$T/case-p" | grep -q "^ant push-scope: FAILED" || { grep -h "hotfix\|push-scope" "$T/case-p"; false; }'
git rm -q .ant/work/logs/HOTFIX.TSV && git commit -q --no-verify -m "drop the case variant"; rm -f "$L"
# A literal match: a logs_dir whose name is a glob is not "tracked" because the
# glob matches a tracked path.
cp "$OUT/hotfix.tsv" "$L"; git add -f "$L" && git commit -q --no-verify -m "a ledger at the default path rides along"
mkdir -p '.ant/work/l[o]gs'; cp "$OUT/hotfix.tsv" '.ant/work/l[o]gs/hotfix.tsv'
cp .ant/config "$T/config.keep5"; printf 'logs_dir=.ant/work/l[o]gs\n' >> .ant/config
both glob
check "the tracked check is literal: a logs_dir named like a glob of a tracked ledger is its own, read" \
  'grep -q "hotfix ${HF:0:7} open .*OUTSIDE-SECRET" "$T/glob-d" && grep -q "security review owed at ant hotfix clear" "$T/glob-p" || { grep -h "hotfix" "$T/glob-d" "$T/glob-p"; false; }'
cp "$T/config.keep5" .ant/config; rm -rf '.ant/work/l[o]gs'
git rm -q "$L" && git commit -q --no-verify -m "drop the default-path ledger"; mkdir -p .ant/work/logs
# A submodule's checkout: its files are its own repository's, which the
# superproject's index does not list (git ls-files dies on them).
SUBR="$T/subrec"; mkdir -p "$SUBR" && git -C "$SUBR" init -q . && cp "$OUT/hotfix.tsv" "$SUBR/hotfix.tsv"
git -C "$SUBR" add hotfix.tsv && git -C "$SUBR" -c user.email=t@example.invalid -c user.name=t commit -q --no-verify -m rec
git -c protocol.file.allow=always submodule add -q "$SUBR" vendor/rec > /dev/null 2>&1 && git commit -q --no-verify -m "a submodule brings a ledger"
printf 'logs_dir=vendor/rec\n' >> .ant/config
both sub
check "a ledger a submodule's checkout holds is not read: push-scope exempts nothing" \
  '[ -f vendor/rec/hotfix.tsv ] && ! grep -q OUTSIDE-SECRET "$T/sub-d" "$T/sub-p" && grep -q "$notread" "$T/sub-p" && tail -1 "$T/sub-p" | grep -q "^ant push-scope: FAILED" || { grep -h "hotfix\|push-scope" "$T/sub-p"; false; }'
cp "$T/config.keep5" .ant/config
# A nested repository: git ls-files lists nothing there and does not fail.
mkdir -p vendor/nest && git -C vendor/nest init -q . && cp "$OUT/hotfix.tsv" vendor/nest/hotfix.tsv
printf 'logs_dir=vendor/nest\n' >> .ant/config
both nest
check "a ledger in a nested repository's work tree is not read" \
  '! grep -q OUTSIDE-SECRET "$T/nest-d" "$T/nest-p" && grep -q "$notread" "$T/nest-p" || { grep -h "hotfix\|push-scope" "$T/nest-p"; false; }'
cp "$T/config.keep5" .ant/config; rm -rf vendor/nest
# A git that cannot answer (an index it cannot read) reads nothing.
cp "$OUT/hotfix.tsv" "$L"; printf 'not an index\n' > "$T/bad-index"
GIT_INDEX_FILE="$T/bad-index" "$ANT" push-scope > "$T/gerr-p" 2>&1
check "a git that cannot say whether the ledger is tracked: not read" \
  '! grep -q OUTSIDE-SECRET "$T/gerr-p" && grep -q "$notread" "$T/gerr-p" || { grep -h "hotfix\|push-scope" "$T/gerr-p"; false; }'
rm -f "$L"

# @S-antchup-012
# @N-antchup-005
# Every file a clone delivers is read through lib.sh repo_file: never through a
# link, never a special file, capped, inside the repository (coordinator,
# 2026-12-01, after review E r1's out-of-range findings).
printf 'KV-SECRET\n' > "$OUT/kv"; printf 'KEEP-ME\n' > "$OUT/kv-target"
mv .ant/kit-version "$T/kv.keep"; ln -s "$OUT/kv" .ant/kit-version
"$ANT" doctor > "$T/kv-d" 2>&1
bash "$HOME_DIR/hooks/session-start.sh" < /dev/null > "$T/kv-h" 2>&1
check "doctor and the session-start hook: .ant/kit-version through a link is not read" \
  '! grep -q KV-SECRET "$T/kv-d" "$T/kv-h" && grep -q "^  ✗ .ant/kit-version not read: a link" "$T/kv-d" && ! grep -q "vendors ant kit" "$T/kv-h"'
rm -f .ant/kit-version; ln -s "$OUT/kv-target" .ant/kit-version
"$ANT" init > "$T/kv-i" 2>&1
check "init never writes through a committed link: the linked file is untouched, the path named" \
  'grep -qx KEEP-ME "$OUT/kv-target" && grep -q "✗ .ant/kit-version is a link, not a regular file, or outside this repository -- not written" "$T/kv-i" || { cat "$T/kv-i"; false; }'
rm -f .ant/kit-version; printf '0.0.1 $(id)\n' > .ant/kit-version
bash "$HOME_DIR/hooks/session-start.sh" < /dev/null > "$T/kv-h2" 2>&1
printf '0.0.1\n' > .ant/kit-version
bash "$HOME_DIR/hooks/session-start.sh" < /dev/null > "$T/kv-h3" 2>&1
check "the hook puts a kit version into the session only as a version" \
  '! grep -q "vendors ant kit" "$T/kv-h2" && grep -q "This repo vendors ant kit 0.0.1;" "$T/kv-h3"'
mv "$T/kv.keep" .ant/kit-version

cp .ant/config "$T/config.keep2"; printf 'hotfix_lane=CFG-SECRET-lane\n' > "$OUT/cfg"
rm -f .ant/config; ln -s "$OUT/cfg" .ant/config
"$ANT" doctor > "$T/cfg-d" 2>&1
check "a .ant/config that is a link is no config: named, none of its keys used" \
  '! grep -q CFG-SECRET "$T/cfg-d" && grep -q "^  ✗ .ant/config not read: a link" "$T/cfg-d"'
rm -f .ant/config; cp "$T/config.keep2" .ant/config

printf 'secret-scan\tcommit\tscripts/commit.sh\tant-mode\tgate\n' > .ant/checks.tsv
printf 'ant-mode ANCHOR-SECRET\n' > "$OUT/anchor"; ln -s "$OUT/anchor" .ant/anchor-link
printf 'sast\tpush\t.ant/anchor-link\tant-mode\tgate\ndeps-audit\tpush\t/dev/zero\tx\tgate\ndeps-audit\tperiodic:7\tscripts/commit.sh\tant-mode\tgate\n' >> .ant/checks.tsv
printf '{"ran_at": "2026-11-30T00:00:00Z", "blocking": 0, "delivered_at": "2026-11-30T00:00:00Z", "message_id": "m", "channel": "DP-SECRET"}\n' > "$OUT/dp.json"
ln -s "$OUT/dp.json" .ant/work/logs/deps-periodic.json
printf 'GC-SECRET | 2 | 0 | true\n' > "$OUT/gc"; mv .ant/gauntlet.conf "$T/gc.keep"; ln -s "$OUT/gc" .ant/gauntlet.conf
( memcap 2000000; timeout 60 "$ANT" doctor ) > "$T/an-d" 2>&1; ra=$?
check "doctor: an anchor of /dev/zero or through a link, the deps proof and gauntlet.conf through a link -- none read" \
  '[ "$ra" -ne 124 ] && ! grep -qE "ANCHOR-SECRET|DP-SECRET|GC-SECRET" "$T/an-d" && grep -q "/dev/zero not read" "$T/an-d" && grep -q ".ant/anchor-link not read" "$T/an-d" && grep -q "deps audit proof .*deps-periodic.json not read" "$T/an-d" || { grep -n "not read\|deps\|gauntlet" "$T/an-d"; false; }'
rm -f .ant/checks.tsv .ant/anchor-link .ant/work/logs/deps-periodic.json .ant/gauntlet.conf; mv "$T/gc.keep" .ant/gauntlet.conf

# .ant/checks.tsv itself through a link, and a hotfix_lane= in a linked
# directory out of the repository (a regular file there: only repo_file_ok's
# root check refuses it).
printf 'sast\tpush\tCK-SECRET\tx\tgate\n' > "$OUT/ck.tsv"; ln -s "$OUT/ck.tsv" .ant/checks.tsv
printf '#!/bin/sh\n# LANE-SECRET\n' > "$OUT/lane.sh"; ln -s "$OUT" lanes
cp .ant/config "$T/config.keep4"; { printf 'hotfix_lane=lanes/lane.sh\n'; cat "$T/config.keep4"; } > .ant/config
"$ANT" doctor > "$T/ck-d" 2>&1
check "doctor: .ant/checks.tsv through a link and a hotfix_lane= in a linked directory out of the repository: named, not read" \
  '! grep -qE "CK-SECRET|LANE-SECRET" "$T/ck-d" && grep -q "^  ✗ .ant/checks.tsv not read: a link" "$T/ck-d" && grep -q "hotfix_lane lanes/lane.sh not read: a link" "$T/ck-d" || { grep -n "checks.tsv\|hotfix_lane" "$T/ck-d"; false; }'
rm -f .ant/checks.tsv lanes; cp "$T/config.keep4" .ant/config

printf 'deadbeef\t2026-11-30T00:00:00Z\tHL-SECRET\t\topen\n' > "$OUT/hl.tsv"; cp "$OUT/hl.tsv" "$T/hl.keep"
ln -s "$OUT/hl.tsv" "$L"
"$ANT" hotfix start "outage" > "$T/hs" 2>&1; rs=$?
"$ANT" hotfix status > "$T/hst" 2>&1
check "ant hotfix start never appends through a link, and status never reads through one" \
  '[ "$rs" -ne 0 ] && cmp -s "$OUT/hl.tsv" "$T/hl.keep" && grep -q "not read: a link" "$T/hs" && ! grep -q HL-SECRET "$T/hst" && grep -q "not read: a link" "$T/hst"'
rm -f "$L"

mv scripts/lib-job-output.sh "$T/ljo.keep"; ln -s /dev/stdin scripts/lib-job-output.sh
sleep 8 | timeout 5 "$ANT" doctor > "$T/si-d" 2>&1; rsd=$?
sleep 8 | timeout 5 "$ANT" init > "$T/si-i" 2>&1; rsi=$?
check "doctor and init never wait on a committed link to /dev/stdin: named, not compared" \
  '[ "$rsd" -ne 124 ] && [ "$rsi" -ne 124 ] && grep -q "scripts/lib-job-output.sh not read: a link" "$T/si-d" && grep -q "scripts/lib-job-output.sh not read: a link" "$T/si-i"'
rm -f scripts/lib-job-output.sh; mv "$T/ljo.keep" scripts/lib-job-output.sh

printf 'BR-SECRET\n' > "$OUT/br"; mv .ant/brief.md "$T/br.keep"; ln -s "$OUT/br" .ant/brief.md
"$ANT" brief > "$T/br-o" 2>&1
check "ant brief: a .ant/brief.md through a link is not printed into the sub-agent's brief" '! grep -q BR-SECRET "$T/br-o"'
rm -f .ant/brief.md; mv "$T/br.keep" .ant/brief.md

# The Stop hook execs python3 when the config says review_stop_hook=on: a
# python3 that leaves a mark shows whether it got that far.
mkdir -p "$T/bin"; printf '#!/bin/sh\ntouch "%s/stop-py-ran"\n' "$M" > "$T/bin/python3"; chmod +x "$T/bin/python3"
cp .ant/config "$T/config.keep3"; printf 'review_stop_hook=on\n' > "$OUT/cfg2"
rm -f .ant/config; ln -s "$OUT/cfg2" .ant/config
PATH="$T/bin:$PATH" timeout 30 bash "$HOME_DIR/hooks/stop-pending.sh" < /dev/null > /dev/null 2>&1
linked=0; [ ! -e "$M/stop-py-ran" ] || linked=1
rm -f .ant/config; cp "$T/config.keep3" .ant/config; printf 'review_stop_hook=on\n' >> .ant/config
PATH="$T/bin:$PATH" timeout 30 bash "$HOME_DIR/hooks/stop-pending.sh" < /dev/null > /dev/null 2>&1
check "the Stop hook reads .ant/config through repo_file: a linked one is no review_stop_hook=on (a regular one is)" \
  '[ "$linked" -eq 0 ] && [ -e "$M/stop-py-ran" ]'
cp "$T/config.keep3" .ant/config; rm -f "$M/stop-py-ran"
printf 'approval=auto\n' > "$OUT/cfg3"; cp "$OUT/cfg3" "$T/cfg3.keep"; rm -f .ant/config; ln -s "$OUT/cfg3" .ant/config
"$ANT" approval human > "$T/sw-o" 2>&1
rm -f .ant/config; cp "$T/config.keep3" .ant/config
# conf_set's own check, should the file become a link during a run.
swo2="$(bash -c '. "$1/libexec/lib.sh"; rm -f .ant/config; ln -s "$2" .ant/config; conf_set approval human; echo "set-rc=$?"' _ "$HOME_DIR" "$OUT/cfg3" 2>&1)"
check "a setting is never written through a committed .ant/config link (conf_set), nor through one made during a run" \
  'cmp -s "$OUT/cfg3" "$T/cfg3.keep" && grep -q "^ant: .ant/config is not read: it is a link" "$T/sw-o" && grep -q ".ant/config is a link, not a regular file" <<<"$swo2" && grep -q "^set-rc=1" <<<"$swo2" || { cat "$T/sw-o"; echo "$swo2"; false; }'
rm -f .ant/config; cp "$T/config.keep3" .ant/config

trust "$C2"
printf -- '- [ ] Q-SECRET\n' > "$OUT/q.md"; ln -s "$OUT/q.md" .ant/queue.md
"$ANT" status > "$T/st-o" 2>&1
check "ant status, trusted: a queue through a link is named, never read" \
  '! grep -q Q-SECRET "$T/st-o" && grep -q "^none   queue -- .ant/queue.md not read: a link" "$T/st-o"'
untrust; rm -f .ant/queue.md

# @S-antchup-013
# A .ant/config that is there and not read is never "no keys" (review E r2,
# OE2-M2 / SE2-M1): a legitimate repository's config linked to a file inside
# the same repository kept approval=human, the floor, gate= and unskippable=
# before repo_file, then they fell to the defaults unseen.
cp .ant/config "$T/config.keep6"; mkdir -p cfgdir
{ cat "$T/config.keep6"; printf 'approval=human\ntier3_paths=^docs/\nunskippable=security\nreview_budget_tier3=5\n'; } > cfgdir/ant.conf
rm -f .ant/config; ln -s ../cfgdir/ant.conf .ant/config
nmsg='^ant: .ant/config is not read: it is a link -- replace the link with the file; no ant command takes the defaults in place of its policy'
"$ANT" approval > "$T/n1" 2>&1; n1=$?
"$ANT" push-scope > "$T/n2" 2>&1; n2=$?
"$ANT" evidence x --tier 1 > "$T/n3" 2>&1; n3=$?
check "a .ant/config linked to a file of the same repository stops every command that takes policy from it, naming the fix" \
  '[ "$n1" = 2 ] && [ "$n2" = 2 ] && [ "$n3" = 2 ] && grep -q "$nmsg" "$T/n1" && grep -q "$nmsg" "$T/n2" && grep -q "$nmsg" "$T/n3" && ! grep -q "approval: auto" "$T/n1" || { cat "$T/n1" "$T/n2" "$T/n3"; false; }'
"$ANT" doctor > "$T/n4" 2>&1; "$ANT" init > "$T/n5" 2>&1
check "doctor and init name it with the same fix and go on" \
  'grep -q "^  ✗ .ant/config not read: .* every ant command but doctor and init stops on it: it is a link -- replace the link with the file" "$T/n4" && tail -1 "$T/n4" | grep -q problem && grep -q "✗ .ant/config not read: .*it is a link -- replace the link with the file" "$T/n5" || { grep -h "config" "$T/n4" "$T/n5"; false; }'
bash "$HOME_DIR/hooks/session-start.sh" < /dev/null > "$T/n6" 2>&1
check "the SessionStart hook puts the one fixed line into the session in place of the reviewers" \
  'grep -q "$nmsg" "$T/n6" && ! grep -q "^reviewers" "$T/n6" || { cat "$T/n6"; false; }'
"$ANT" status > "$T/n7" 2>&1; n7=$?; "$ANT" backlog check > "$T/n7b" 2>&1; "$ANT" stale zz-none > "$T/n7s" 2>&1
trust "$C2"; "$ANT" status > "$T/n8" 2>&1; n8=$?; "$ANT" backlog check > "$T/n8b" 2>&1; n8b=$?; "$ANT" stale zz-none > "$T/n8s" 2>&1; n8s=$?; untrust
check "ant status, ant backlog, ant stale: an untrusted repository's config is not read, so they go on; a trusted one's stops them" \
  '[ "$n7" = 0 ] && grep -q "^ant status: not trusted" "$T/n7" && ! grep -q "$nmsg" "$T/n7b" "$T/n7s" && grep -q "not trusted: .ant/config is not read here" "$T/n7b" && [ "$n8" = 2 ] && grep -q "$nmsg" "$T/n8" && [ "$n8b" = 2 ] && grep -q "$nmsg" "$T/n8b" && [ "$n8s" = 2 ] && grep -q "$nmsg" "$T/n8s" || { cat "$T/n7" "$T/n7b" "$T/n7s" "$T/n8" "$T/n8b" "$T/n8s"; false; }'
python3 -I "$HOME_DIR/libexec/ant-review-budget.py" plan x 3 > "$T/n9" 2>&1; n9=$?
check "ant review budget's python never reads .ant/config through a link: FAILED, never \"budget: none\"" \
  '[ "$n9" -ne 0 ] && grep -q "FAILED" "$T/n9" && ! grep -q "budget: none" "$T/n9" || { cat "$T/n9"; false; }'
rm -f .ant/config; { cat "$T/config.keep6"; head -c 1100000 /dev/zero | tr '\0' '#'; echo; } > .ant/config
"$ANT" approval > "$T/n10" 2>&1; n10=$?; "$ANT" doctor > "$T/n10d" 2>&1
cp "$T/config.keep6" .ant/config; chmod 000 .ant/config
"$ANT" approval > "$T/n11" 2>&1; n11=$?; chmod 644 .ant/config
check "a .ant/config over 1 MiB, or one that cannot be read, stops it too, naming which" \
  '[ "$n10" = 2 ] && grep -q "^ant: .ant/config is not read: it is over 1 MiB -- cut it to 1 MiB or less" "$T/n10" && [ "$n11" = 2 ] && grep -q "^ant: .ant/config is not read: it cannot be read -- make it readable" "$T/n11" && grep -q "^  ✗ .ant/config not read: .*it is over 1 MiB" "$T/n10d" || { cat "$T/n10" "$T/n11"; grep config "$T/n10d"; false; }'
# Should the file become one of these during a run: conf stops the command,
# the tier floor is rc 2 (never a floor of 0).
nout="$(bash -c '. "$1/libexec/lib.sh"; rm -f .ant/config; ln -s ../cfgdir/ant.conf .ant/config; printf "docs/x\0" | tier_floor; echo "floor-rc=$?"; conf approval; echo after' _ "$HOME_DIR" 2>&1)"
check "during a run: the tier floor of a config not read is rc 2, and conf stops the command" \
  'grep -q "^! .ant/config not read" <<<"$nout" && grep -q "^floor-rc=2" <<<"$nout" && grep -q "$nmsg" <<<"$nout" && ! grep -q "^after" <<<"$nout" || { echo "$nout"; false; }'
rm -f .ant/config; cp "$T/config.keep6" .ant/config; rm -rf cfgdir

# @S-antchup-012
# @N-antchup-005
# What ant init writes, and the ant record grandfather it runs, lands inside
# the checkout, and no directory is made for it out of the checkout (review E
# r2, OE2-H1 / OE2-L1): lessons_unenforced= through a committed link made a
# file of the user's; lessons= is read through repo_file.
VIC="$OUT/victim"; mkdir -p "$VIC/xdg"; printf '## L-1 a note of the user'"'"'s\nUN-SECRET\n' > "$VIC/notes.md"
ln -s "$VIC/xdg" xdg; ln -s "$VIC/notes.md" lnotes
cp .ant/config "$T/config.keep7"; : > "$T/gf-all"
gfi() { { printf '%s\n' "$@"; cat "$T/config.keep7"; } > .ant/config; "$ANT" init > "$T/gf" 2>&1; cat "$T/gf" >> "$T/gf-all"; }
gfi lessons_unenforced=xdg/config
gfi "lessons_unenforced=$VIC/abs/unenf"
gfi lessons_unenforced=../up/unenf
gfi lessons_unenforced=nd/../../dd/unenf
check "init: a lessons_unenforced= through a committed link, absolute, or up by .. is not written, and no directory is made for it out of the repository" \
  '[ -z "$(ls -A "$VIC/xdg")" ] && [ ! -e "$VIC/abs" ] && [ ! -e "$T/up" ] && [ ! -e "$T/dd" ] && [ "$(grep -c "✗ ant record grandfather: .* is a link, not a regular file, or outside this repository -- not written" "$T/gf-all")" = 4 ] || { cat "$T/gf-all"; ls -A "$VIC" "$VIC/xdg" "$T"; false; }'
gfi lessons_unenforced=.ant/gf/unenf lessons=lnotes
check "init: a lessons= through a link is not read -- no list is written from it, the file is named" \
  '[ ! -e .ant/gf ] && grep -q "✗ ant record grandfather: lnotes not read: a link" "$T/gf" && tail -1 "$T/gf" | grep -q "^ant init: FAILED" || { cat "$T/gf"; false; }'
gfi lessons_unenforced=.ant/gf/unenf
check "control: a lessons_unenforced= in a new directory of the repository is made and written" \
  'grep -q "^# Lessons written before" .ant/gf/unenf && grep -q "+ .ant/gf/unenf -- the lessons that name no check yet" "$T/gf" || { cat "$T/gf"; false; }'
rm -rf .ant/gf nd xdg lnotes; cp "$T/config.keep7" .ant/config

# A committed .ant that links out of the repository: only the link half of
# repo_write_ok was tested (review E r2, SE2-M3 m1), and init made .ant/work in
# the link's target (SE2-L2).
mv .ant "$T/ant.keep"; mkdir -p "$OUT/a4"; ln -s "$OUT/a4" .ant
"$ANT" init > "$T/a4-i" 2>&1
rm -f .ant; mv "$T/ant.keep" .ant
check "init, .ant a committed link out of the repository: nothing is written or made there, each path named" \
  '[ -z "$(ls -A "$OUT/a4")" ] && grep -q "✗ .ant/config is a link, not a regular file, or outside this repository -- not written" "$T/a4-i" && grep -q "✗ .ant/work is a link, not a regular file, or outside this repository -- not written" "$T/a4-i" || { cat "$T/a4-i"; ls -A "$OUT/a4"; false; }'

# ant hotfix start makes the ledger's directory only where the ledger may be
# written (review E r2, SE2-L1 / OE2-L1), and an absent ledger in a directory
# out of an untrusted repository is not created (SE2-M3 m2: ledger_writable's
# directory and trust check).
mv .ant/work "$T/work.keep"; mkdir -p "$OUT/w"; ln -s "$OUT/w" .ant/work
"$ANT" hotfix start "outage" > "$T/hw1" 2>&1; hw1=$?
hwmade=0; [ -e "$OUT/w/logs" ] && hwmade=1
mkdir -p "$OUT/w/logs"
"$ANT" hotfix start "outage" > "$T/hw2" 2>&1; hw2=$?
hwlist="$(ls -A "$OUT/w/logs")"
rm -rf "$OUT/w/logs"; trust "$C2"
"$ANT" hotfix start "outage" > "$T/hw3" 2>&1; hw3=$?
untrust
check "ant hotfix start, .ant/work a committed link out of an untrusted repository: no directory made there, no ledger written there" \
  '[ "$hw1" -ne 0 ] && [ "$hwmade" = 0 ] && [ "$hw2" -ne 0 ] && [ -z "$hwlist" ] && grep -q "nothing recorded" "$T/hw1" && grep -q "nothing recorded" "$T/hw2" || { cat "$T/hw1" "$T/hw2"; echo "made=$hwmade list=$hwlist"; false; }'
check "control: in a trusted repository that directory is the user's own -- made, and the ledger written" \
  '[ "$hw3" -eq 0 ] && grep -q "$(printf "\toutage\t\topen")\$" "$OUT/w/logs/hotfix.tsv" || { cat "$T/hw3"; false; }'
rm -f .ant/work; mv "$T/work.keep" .ant/work; rm -rf "$OUT/w"

# @S-antchup-010
# A relative core.hooksPath (the user's own global setting) is a directory the
# clone commits (review E r2, OE2-M3): the hook there is never read or written
# through a link, nor read when it is not a regular file, so a FIFO never
# blocks ant init; and the directory resolves inside the work tree before
# anything is made in it.
git config --global core.hooksPath .githooks
mkdir -p .githooks; mkfifo "$T/hfifo"; ln -s "$T/hfifo" .githooks/pre-commit
timeout 20 "$ANT" init > "$T/hp1" 2>&1; hp1=$?
rm -f .githooks/pre-commit; mkfifo .githooks/pre-commit
timeout 20 "$ANT" init > "$T/hp2" 2>&1; hp2=$?
hpmsg='✗ the hook was not installed: install-hook: FAIL (.githooks/pre-commit is a link or not a regular file -- not read, nothing written'
check "init: a hooks-path pre-commit that is a link to a FIFO, or a FIFO, never blocks it: named, not read" \
  '[ "$hp1" -ne 124 ] && [ "$hp2" -ne 124 ] && grep -qF "$hpmsg" "$T/hp1" && grep -qF "$hpmsg" "$T/hp2" || { cat "$T/hp1" "$T/hp2"; false; }'
rm -f .githooks/pre-commit
printf '#!/bin/sh\n# ant-mode:install-hook\n# HK-KEEP\n' > "$OUT/user-hook"; cp "$OUT/user-hook" "$T/user-hook.keep"
ln -s "$OUT/user-hook" .githooks/pre-commit
"$ANT" init > "$T/hp3" 2>&1
check "init: a hooks-path pre-commit linked to a file of the user's -- even one with the kit's mark -- is never written through" \
  'cmp -s "$OUT/user-hook" "$T/user-hook.keep" && grep -qF "$hpmsg" "$T/hp3" || { cat "$T/hp3"; false; }'
rm -rf .githooks; mkdir -p "$OUT/hk"; ln -s "$OUT/hk" .githooks
"$ANT" init > "$T/hp4" 2>&1
rm -f .githooks; git config --global core.hooksPath 'hk-new/../../hk-up'
"$ANT" init > "$T/hp5" 2>&1
check "init: a relative hooks directory that links out of the work tree, or leaves it by .., gets nothing made or written" \
  '[ -z "$(ls -A "$OUT/hk")" ] && [ ! -e "$T/hk-up" ] && [ ! -e hk-new ] && grep -q "the hook was not installed: install-hook: FAIL (.githooks is not a directory inside this work tree" "$T/hp4" && grep -q "the hook was not installed: install-hook: FAIL (core.hooksPath hk-new/../../hk-up leaves the work tree" "$T/hp5" || { cat "$T/hp4" "$T/hp5"; ls -A "$OUT/hk" "$T"; false; }'
rm -rf hk-new "$T/hk-up"; git config --global core.hooksPath .githooks
"$ANT" init > "$T/hp6" 2>&1
check "control: a relative hooks directory inside the work tree gets the kit's hook" \
  'cmp -s .githooks/pre-commit "$KIT/pre-commit.hook" && [ -x .githooks/pre-commit ] || { cat "$T/hp6"; false; }'
rm -rf .githooks; git config --global --unset core.hooksPath

# repo_file itself, in a shell without pipefail (the hooks run without it):
# a file it cannot read is "not read", never an empty one.
: > .ant/work/unreadable && chmod 000 .ant/work/unreadable
urc="$(cd "$C2" && bash -c '. "$1/libexec/lib.sh"; repo_file .ant/work/unreadable > /dev/null; echo $?' _ "$HOME_DIR")"
check "repo_file: an unreadable file is not read (rc 2), with or without pipefail" '[ "$urc" = 2 ]'
chmod 600 .ant/work/unreadable; rm -f .ant/work/unreadable

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
