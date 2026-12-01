#!/usr/bin/env bash
# ant doctor, ant init and ant push-scope in a clone that brings its own
# scripts, config and hotfix ledger: nothing it supplies runs, and the ledger
# is read as ant status reads it (S-antchup-009..011).
# The scripts a clone brings here only touch a marker file under $T.
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
KIT="$HOME_DIR/kit/scripts"
T="$(mktemp -d)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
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
notread='hotfix ledger .*hotfix.tsv not read: a link, not a regular file, over 1 MiB, or outside this repository in one you have not trusted'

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

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
