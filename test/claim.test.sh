#!/usr/bin/env bash
# shellcheck disable=SC2034  # variables read by check's eval
# ant claim take|release|show: the writer of the claim ant status reads.
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
# shellcheck disable=SC2016
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
R="$T/repo"; mkdir -p "$R"
( cd "$R" && git init -q . && git config user.email t@example.invalid && git config user.name t \
    && mkdir -p .ant && : > .ant/config && echo seed > seed && git add seed .ant && git commit -q --no-verify -m seed ) >/dev/null 2>&1
cd "$R" || exit 2
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global --add ant.trustedRepo "$R"
export DETACH_DIR="$T/d"
C="$DETACH_DIR/main-busy.d"
last() { tail -n 1 "$1"; }

# @S-claim-001
"$ANT" claim take main-busy --owner "wt-land one pid 7" > "$T/o1" 2>&1; rc=$?
check "take: exit 0, one owner line, verdict last" '[ "$rc" = 0 ] && [ "$(cat "$C/owner")" = "wt-land one pid 7" ] && [ "$(last "$T/o1")" = "ant claim: main-busy taken by: wt-land one pid 7" ]'
"$ANT" status > "$T/st" 2>&1
check "take: ant status reads it" 'grep -q "^claim .*main-busy.d held .* by: wt-land one pid 7" "$T/st"'
rm -f "$C/owner"; rmdir "$C"
"$ANT" claim take other > "$T/o1b" 2>&1
check "take without --owner: user@host time, no pid" 'grep -Eq "^[^ ]+@[^ ]+ [0-9T:Z-]+$" "$DETACH_DIR/other.d/owner"'
rm -f "$DETACH_DIR/other.d/owner"; rmdir "$DETACH_DIR/other.d"
"$ANT" claim take pidd --pid 4242 > "$T/o1c" 2>&1
check "take --pid N: user@host pid N time" 'grep -Eq "^[^ ]+@[^ ]+ pid 4242 [0-9T:Z-]+$" "$DETACH_DIR/pidd.d/owner"'
rm -f "$DETACH_DIR/pidd.d/owner"; rmdir "$DETACH_DIR/pidd.d"

# the claim is the repository's, not a worktree's (no DETACH_DIR)
( unset DETACH_DIR; git worktree add -q "$T/wt" -b wtb >/dev/null 2>&1; cd "$T/wt" || exit 2
  "$ANT" claim take wtclaim --owner W >/dev/null 2>&1 )
check "take from a linked worktree lands in the main checkout's detach dir" '[ -f "$R/.ant/work/logs/detach/wtclaim.d/owner" ] && [ ! -e "$T/wt/.ant/work/logs/detach/wtclaim.d" ]'
# @S-claim-007
( unset DETACH_DIR; cd "$T/wt" || exit 2; "$ANT" status > "$T/stwt" 2>&1 )
check "ant status in the linked worktree lists the claim taken there" 'grep -q "^claim .*wtclaim.d held .* by: W" "$T/stwt"'
rm -f "$R/.ant/work/logs/detach/wtclaim.d/owner"; rmdir "$R/.ant/work/logs/detach/wtclaim.d"

# @S-claim-002 @N-claim-001
"$ANT" claim take main-busy --owner A >/dev/null 2>&1
"$ANT" claim take main-busy --owner B > "$T/o2" 2>&1; rc=$?
check "held: refused with the holder, owner unchanged" '[ "$rc" = 1 ] && grep -q "main-busy is held by: A (" "$T/o2" && [ "$(cat "$C/owner")" = A ]'
rm -f "$C/owner"; "$ANT" claim take main-busy --owner B > "$T/o2b" 2>&1; rc=$?
check "held with no owner file: never taken over" '[ "$rc" = 1 ] && grep -q "(no owner file)" "$T/o2b" && [ ! -e "$C/owner" ]'
rmdir "$C"; mkdir "$C"; : > "$C/owner"
"$ANT" claim take main-busy --owner B > "$T/o2c" 2>&1; rc=$?
check "held with an empty owner file: never taken over" '[ "$rc" = 1 ] && grep -q "(no owner file)" "$T/o2c" && [ ! -s "$C/owner" ]'
rm -f "$C/owner"; rmdir "$C"

# @S-claim-003 @N-claim-002
"$ANT" claim take main-busy --owner A >/dev/null 2>&1
"$ANT" claim release main-busy --owner B > "$T/o3" 2>&1; rc=$?
check "release by another owner: refused, claim stays" '[ "$rc" = 1 ] && [ "$(cat "$C/owner")" = A ]'
echo x > "$C/extra"
"$ANT" claim release main-busy --owner A > "$T/o3b" 2>&1; rc=$?
check "release of a directory holding another file: refused, nothing removed" '[ "$rc" = 1 ] && [ -f "$C/extra" ] && [ -f "$C/owner" ]'
rm -f "$C/extra"
"$ANT" claim release main-busy > "$T/o3c" 2>&1; rc=$?
check "release without --owner: exit 2, claim stays" '[ "$rc" = 2 ] && [ -d "$C" ]'
"$ANT" claim release main-busy --owner A > "$T/o3d" 2>&1; rc=$?
check "release by the owner: gone, exit 0" '[ "$rc" = 0 ] && [ ! -e "$C" ]'
"$ANT" claim release main-busy --owner A > "$T/o3e" 2>&1; rc=$?
check "release of a claim not held: exit 1" '[ "$rc" = 1 ] && grep -q "not held" "$T/o3e"'

# @S-claim-004
"$ANT" claim show main-busy > "$T/o4" 2>&1; rc=$?
check "show: not held, exit 1" '[ "$rc" = 1 ] && [ "$(last "$T/o4")" = "ant claim: main-busy is not held" ]'
"$ANT" claim take main-busy --owner "alice@box pid 1 2026-01-01T00:00:00Z" >/dev/null 2>&1
"$ANT" claim show main-busy > "$T/o4b" 2>&1; rc=$?
check "show: held, owner and age, exit 0" '[ "$rc" = 0 ] && grep -q "^ant claim: main-busy held by: alice@box pid 1" "$T/o4b"'
rm -f "$C/owner"; rmdir "$C"
me="$(whoami)@$(hostname) pid 2147480000 2026-01-01T00:00:00Z"
"$ANT" claim take main-busy --owner "$me" >/dev/null 2>&1
"$ANT" claim show main-busy > "$T/o4c" 2>&1
check "show: a dead pid on this host names the release command" 'grep -q "owner process gone: ant claim release main-busy --owner" "$T/o4c"'
live="$(whoami)@$(hostname) pid $$ 2026-01-01T00:00:00Z"
rm -f "$C/owner"; printf '%s\n' "$live" > "$C/owner"
"$ANT" claim show main-busy > "$T/o4d" 2>&1
check "show: a running pid adds nothing" '! grep -q "owner process gone" "$T/o4d"'
rm -f "$C/owner"; "$ANT" claim show main-busy > "$T/o4e" 2>&1
check "show: no owner line names the rmdir" 'grep -q "rmdir " "$T/o4e"'
rmdir "$C"

bash -c "\"$ANT\" claim take dflt >/dev/null 2>&1"
"$ANT" claim show dflt > "$T/o4f" 2>&1
check "show: a default owner (taken from a shell that has exited) gets no release hint" '! grep -q "release" "$T/o4f" && grep -q "dflt held by" "$T/o4f"'
rm -f "$DETACH_DIR/dflt.d/owner"; rmdir "$DETACH_DIR/dflt.d"
"$ANT" claim take pdead --pid 2147480000 >/dev/null 2>&1
"$ANT" claim show pdead > "$T/o4g" 2>&1
check "show: a --pid that is not running names the release command" 'grep -q "owner process gone: ant claim release pdead --owner" "$T/o4g"'
rm -f "$DETACH_DIR/pdead.d/owner"; rmdir "$DETACH_DIR/pdead.d"
"$ANT" claim take pone --owner "$(whoami)x@$(hostname) pid 2147480000 2026-01-01T00:00:00Z" >/dev/null 2>&1
"$ANT" claim show pone > "$T/o4h" 2>&1
check "show: another user's pid is never judged" '! grep -q "owner process gone" "$T/o4h"'
rm -f "$DETACH_DIR/pone.d/owner"; rmdir "$DETACH_DIR/pone.d"

# @S-claim-008
mkdir "$C"
"$ANT" claim release main-busy --owner "(no owner file)" > "$T/o8" 2>&1; rc=$?
check "placeholder --owner on release: exit 2, directory stays" '[ "$rc" = 2 ] && [ -d "$C" ]'
"$ANT" claim take main-busy --owner C > "$T/o8b" 2>&1; rc=$?
check "double-win sequence: the second take is refused" '[ "$rc" = 1 ] && [ ! -e "$C/owner" ]'
"$ANT" claim take sent --owner "(x" >/dev/null 2>&1; rc=$?
check "take with an --owner starting with (: exit 2" '[ "$rc" = 2 ] && [ ! -e "$DETACH_DIR/sent.d" ]'
"$ANT" claim release main-busy --owner anything > "$T/o8c" 2>&1; rc=$?
check "release of an ownerless claim: exit 1, directory stays" '[ "$rc" = 1 ] && [ -d "$C" ]'
rmdir "$C"

# @S-claim-005
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do ( "$ANT" claim take main-busy --owner "T$i" >/dev/null 2>&1; echo $? > "$T/rc$i" ) & done
wait
wins="$(cat "$T"/rc? "$T"/rc?? 2>/dev/null | grep -c '^0$')"; losers="$(cat "$T"/rc? "$T"/rc?? 2>/dev/null | grep -c '^1$')"
check "race: exactly one of twelve wins, eleven exit 1" '[ "$wins" = 1 ] && [ "$losers" = 11 ]'
check "race: the owner file is the winner's" 'grep -Eq "^T[0-9]+$" "$C/owner" && [ "$(wc -l < "$C/owner")" = 1 ]'
rm -f "$C/owner"; rmdir "$C"

# @S-claim-006
refused() { # <label> <args...>
  local l="$1"; shift
  "$ANT" claim "$@" >/dev/null 2>&1; local rc=$?
  check "refused, exit 2, nothing written: $l" '[ "$rc" = 2 ] && [ -z "$(ls -A "$DETACH_DIR" 2>/dev/null)" ]'
}
refused "name with a slash" take a/b
refused "name with uppercase" take Bad
refused "no name" take
refused "empty owner" take x --owner ""
refused "owner over 200 bytes" take x --owner "$(printf 'a%.0s' $(seq 1 201))"
refused "owner with a control byte" take x --owner "$(printf 'a\001b')"
refused "owner with a newline" take x --owner "$(printf 'a\nb')"
refused "owner with non-ASCII" take x --owner "caf$(printf '\303\251')"
refused "unknown option" take x --force
refused "unknown subcommand" steal x
mkdir -p "$T/elsewhere"; ln -s "$T/elsewhere" "$DETACH_DIR/lnk.d" 2>/dev/null || { mkdir -p "$DETACH_DIR"; ln -s "$T/elsewhere" "$DETACH_DIR/lnk.d"; }
"$ANT" claim take lnk --owner A >/dev/null 2>&1; rc=$?
check "a claim directory that is a link: exit 2, target untouched" '[ "$rc" = 2 ] && [ -z "$(ls -A "$T/elsewhere")" ]'
rm -f "$DETACH_DIR/lnk.d"
rm -rf "$DETACH_DIR"; mkdir -p "$T/realdir"; ln -s "$T/realdir" "$DETACH_DIR"
"$ANT" claim take x --owner A >/dev/null 2>&1; rc=$?
check "a detach directory that is a link: exit 2, target untouched" '[ "$rc" = 2 ] && [ -z "$(ls -A "$T/realdir")" ]'
rm -f "$DETACH_DIR"
( unset DETACH_DIR; printf 'logs_dir=%s\n' "$T/outside" > .ant/config
  "$ANT" claim take x --owner A >/dev/null 2>&1; echo $? > "$T/rcout"; : > .ant/config )
check "logs_dir= outside the repository: exit 2, nothing written there" '[ "$(cat "$T/rcout")" = 2 ] && [ ! -e "$T/outside" ]'

# links above the detach dir, every subcommand (take: nothing made outside)
( unset DETACH_DIR
  mkdir -p "$T/out1" "$T/out2"; rm -rf "$R/.ant/work"; mkdir -p "$R/.ant"
  ln -s "$T/out1" "$R/.ant/work"
  "$ANT" claim take y --owner A >/dev/null 2>&1; echo $? > "$T/rcl1"
  mkdir -p "$T/out1/logs/detach/y.d"; echo A > "$T/out1/logs/detach/y.d/owner"
  "$ANT" claim show y > "$T/lsh" 2>&1; echo $? > "$T/rcl2"
  "$ANT" claim release y --owner A >/dev/null 2>&1; echo $? > "$T/rcl3"
  rm -f "$R/.ant/work" )
check "link above the detach dir: take, show, release exit 2" '[ "$(cat "$T/rcl1")" = 2 ] && [ "$(cat "$T/rcl2")" = 2 ] && [ "$(cat "$T/rcl3")" = 2 ]'
check "link above the detach dir: target untouched, show prints nothing of it" '[ -f "$T/out1/logs/detach/y.d/owner" ] && ! grep -q "held by" "$T/lsh"'
( unset DETACH_DIR; ln -s "$T/out2" "$R/.ant/work"
  "$ANT" claim take z --owner A >/dev/null 2>&1; echo $? > "$T/rcl4"; rm -f "$R/.ant/work" )
check "link above the detach dir: take makes nothing outside" '[ "$(cat "$T/rcl4")" = 2 ] && [ -z "$(ls -A "$T/out2")" ]'
( unset DETACH_DIR; printf 'logs_dir=../esc\n' > .ant/config
  "$ANT" claim take x --owner A >/dev/null 2>&1; echo $? > "$T/rcl5"; : > .ant/config )
check "logs_dir= with ..: exit 2, nothing made" '[ "$(cat "$T/rcl5")" = 2 ] && [ ! -e "$T/esc" ] && [ ! -e "$R/../esc" ]'

# @S-claim-009
U="$T/untrusted"; mkdir -p "$U"
( cd "$U" && git init -q . && mkdir -p .ant && : > .ant/config ) >/dev/null 2>&1
( cd "$U" || exit 2; unset DETACH_DIR
  "$ANT" claim take u --owner A >/dev/null 2>&1; echo $? > "$T/rcu1"
  "$ANT" claim show u >/dev/null 2>&1; echo $? > "$T/rcu2"
  "$ANT" claim release u --owner A >/dev/null 2>&1; echo $? > "$T/rcu3"
  DETACH_DIR="$T/ud" "$ANT" claim take u --owner A >/dev/null 2>&1; echo $? > "$T/rcu4" )
check "untrusted repository, no DETACH_DIR: exit 2 for take, show, release; nothing written" '[ "$(cat "$T/rcu1")$(cat "$T/rcu2")$(cat "$T/rcu3")" = 222 ] && [ ! -e "$U/.ant/work" ]'
check "untrusted repository with DETACH_DIR: works" '[ "$(cat "$T/rcu4")" = 0 ] && [ -f "$T/ud/u.d/owner" ]'

# a relative DETACH_DIR is the repository's own path: the link and ancestor checks apply (review r2) @S-claim-006 @S-claim-009
V="$T/victim"; mkdir -p "$V/detach/q.d" "$V/sub"; echo L > "$V/detach/q.d/owner"
U2="$T/untrusted2"; mkdir -p "$U2"
( cd "$U2" && git init -q . && git config user.email t@example.invalid && git config user.name t && mkdir -p .ant && : > .ant/config \
    && ln -s "$V" .ant/work && ln -s "$V" det && git add -A && git commit -q --no-verify -m link ) >/dev/null 2>&1
( cd "$U2" || exit 2; export DETACH_DIR=.ant/work/detach
  "$ANT" claim show q > "$T/rel1" 2>&1; echo $? > "$T/rcr1"
  "$ANT" claim release q --owner L > "$T/rel2" 2>&1; echo $? > "$T/rcr2"
  "$ANT" claim take n1 --owner A > "$T/rel3" 2>&1; echo $? > "$T/rcr3"
  DETACH_DIR=det/sub "$ANT" claim take n2 --owner A > "$T/rel4" 2>&1; echo $? > "$T/rcr4" )
check "relative DETACH_DIR through a committed link: take, show, release exit 2" '[ "$(cat "$T/rcr1")$(cat "$T/rcr2")$(cat "$T/rcr3")$(cat "$T/rcr4")" = 2222 ]'
check "relative DETACH_DIR through a committed link: target untouched, nothing shown" '[ "$(cat "$V/detach/q.d/owner")" = L ] && [ ! -e "$V/detach/n1.d" ] && [ -z "$(ls -A "$V/sub")" ] && ! grep -q "held by" "$T/rel1"'
( export DETACH_DIR=rel/d; "$ANT" claim take relok --owner A >/dev/null 2>&1; echo $? > "$T/rcr5" )
check "relative DETACH_DIR with no link: works, inside the repository" '[ "$(cat "$T/rcr5")" = 0 ] && [ -f "$R/rel/d/relok.d/owner" ]'
rm -rf "$R/rel"

# an empty root (the main checkout path does not resolve) never matches every path (review r2)
M="$T/ma
in"
mkdir -p "$M"
( cd "$M" && git init -q . && git config user.email t@example.invalid && git config user.name t && mkdir -p .ant \
    && printf 'logs_dir=%s\n' "$T/victim2" > .ant/config && echo s > s && git add -A && git commit -q --no-verify -m s \
    && git worktree add -q "$T/wtn" -b wtnb ) >/dev/null 2>&1
git config --global --add ant.trustedRepo "$T/wtn"
( cd "$T/wtn" || exit 2; unset DETACH_DIR; printf 'logs_dir=%s\n' "$T/victim2" > .ant/config
  "$ANT" claim take esc --owner A > "$T/emp" 2>&1; echo $? > "$T/rce" )
check "premise: the main checkout path does not resolve from the worktree list" '[ -n "$(cd "$T/wtn" && git worktree list --porcelain | sed -n "1s/^worktree //p")" ] && [ ! -d "$(cd "$T/wtn" && git worktree list --porcelain | sed -n "1s/^worktree //p")" ]'
check "empty root: take exits 2, nothing written outside" '[ "$(cat "$T/rce")" = 2 ] && [ ! -e "$T/victim2" ]'

# @S-claim-010 the owner write: a late writer never wins, a failed write leaves no claim
SH="$T/shim"; mkdir -p "$SH"; realmk="$(command -v mkdir)"
cat > "$SH/mkdir" <<SHIM
#!/usr/bin/env bash
"$realmk" "\$@"; rc=\$?
last="\${*: -1}"
if [ \$rc = 0 ] && [ "\$1" != -p ] && [ "\${last%.d}" != "\$last" ] && [ -n "\${RACE_OWNER:-}" ]; then printf '%s\n' "\$RACE_OWNER" > "\$last/owner"; fi
exit \$rc
SHIM
chmod +x "$SH/mkdir"
RACE_OWNER=C PATH="$SH:$PATH" "$ANT" claim take rc1 --owner A > "$T/w1" 2>&1; rc=$?
check "another's owner file written right after this mkdir: exit 1 as held, its owner kept" '[ "$rc" = 1 ] && grep -q "rc1 is held by: C" "$T/w1" && [ "$(cat "$DETACH_DIR/rc1.d/owner")" = C ] && [ "$(ls -A "$DETACH_DIR/rc1.d")" = owner ]'
rm -f "$DETACH_DIR/rc1.d/owner"; rmdir "$DETACH_DIR/rc1.d"
# file size limit 0: the owner file is made, its write fails; output through a pipe (a file would hit the limit too)
bash -c 'ulimit -f 0; trap "" XFSZ; "$1" claim take wf --owner A; echo "rc=$?"' _ "$ANT" 2>&1 | cat > "$T/w2"
check "an owner write that fails: exit 2 names the write, no claim left" 'grep -q "^rc=2$" "$T/w2" && grep -q "cannot write the owner file" "$T/w2" && [ ! -e "$DETACH_DIR/wf.d" ]'

echo "claim: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
