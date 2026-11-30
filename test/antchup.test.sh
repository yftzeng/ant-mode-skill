#!/usr/bin/env bash
# ant status (the facts the antchup skill is built from), in a scratch repo.
# The one live process is a sleep this test starts and stops by its own pid.
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(mktemp -d)"
JOB=""
trap '[ -z "$JOB" ] || kill "$JOB" 2>/dev/null; rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
export GIT_OPTIONAL_LOCKS=0
unset DETACH_DIR

R="$T/r"; mkdir -p "$R"; cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo a > a.txt && git add -A && git commit -qm one
st() { "$ANT" status "$@" > "$T/out" 2>&1; }

# @S-antchup-005
st; rc=$?
check "nothing to read: one none line per source, exit 0, zero counts" \
  '[ $rc -eq 0 ] && [ "$(grep -c "^none " "$T/out")" -eq 4 ] && last "$T/out" | grep -qxF "ant status: 0 claim(s), 0 running, 0 finished, 0 died, 0 queued"'
check "each none line names where it looked and the key that moves it" \
  'grep -q "^none   claims -- .*status_claims=" "$T/out" && grep -q "^none   jobs -- .*DETACH_DIR" "$T/out" && ! grep -q "ant.detachDir" "$T/out" && grep -q "^none   queue -- .*\.ant/queue\.md.*status_queue=" "$T/out" && grep -q "^none   stage -- .*git config ant.stageCmd" "$T/out"'

# @S-antchup-001
D=.ant/work/logs/detach
mkdir -p "$D/main-busy.d" "$D/docs-busy.d"
echo "wt-payments 2026-11-30T10:00:00Z payments: tests, then land" > "$D/main-busy.d/owner"
st
check "a claim directory in the detach dir is a claim, with its owner's first line" \
  'grep -qE "^claim  \.ant/work/logs/detach/main-busy\.d held [0-9]+[smhd] by: wt-payments 2026-11-30T10:00:00Z payments: tests, then land$" "$T/out"'
check "a claim with no owner file says so" 'grep -q "^claim  .*docs-busy\.d held .* by: (no owner file)$" "$T/out"'
mkdir -p locks/deploy.lock; printf 'status_claims=locks/*.lock\n' > .ant/config
st
check "status_claims= names where claims are, globs allowed" 'grep -q "^claim  locks/deploy\.lock held" "$T/out" && ! grep -q "main-busy" "$T/out"'
rm -rf locks .ant/config "$D/docs-busy.d"

# @S-antchup-002
# @N-antchup-001
sleep 300 & JOB=$!
echo "$JOB" > "$D/build.pid"; printf 'compiling\nstep 2 \033[32mgreen\033[0m\r50%%\n' > "$D/build.log"
echo 0 > "$D/lint.rc"; echo "lint ok" > "$D/lint.log"; echo 1 > "$D/lint.pid"
echo 2 > "$D/tests.rc"
echo 99999999 > "$D/crashed.pid"; echo "half" > "$D/crashed.log"
echo "3" > "$D/torn.rc.tmp"; echo 99999998 > "$D/torn.pid"
echo "launcher said no" > "$D/neverran.log"
echo 0 > "$D/old.rc"; touch -t 202001010000 "$D/old.rc"
st
check "a live pid and no .rc is running, with its log's last line, colours and \\r stripped" 'grep -qE "^job    running build [0-9]+[smhd] -- now: 50%$" "$T/out"'
check "a .rc is exited with the job's own status" 'grep -qE "^job    exited 0 lint [0-9]+[smhd] ago$" "$T/out" && grep -qE "^job    exited 2 tests [0-9]+[smhd] ago$" "$T/out"'
check "a dead pid and no .rc is died, never exited" 'grep -q "^job    died crashed -- no exit status" "$T/out" && ! grep -q "exited.* crashed" "$T/out"'
check "a half-written .rc.tmp is not a status: died" 'grep -q "^job    died torn " "$T/out" && ! grep -q "exited 3" "$T/out"'
check "a log alone is a launcher that failed" 'grep -q "^job    unstarted neverran -- a log, no pid" "$T/out"'
check "a finished job older than --since is left out; the counts add up" '! grep -q " old " "$T/out" && last "$T/out" | grep -qxF "ant status: 1 claim(s), 1 running, 2 finished, 2 died, 0 queued"'
st --since 99999
check "--since reaches back to it" 'grep -q "^job    exited 0 old " "$T/out"'
check "--since takes whole hours only" '"$ANT" status --since 1h > /dev/null 2>&1; [ $? -eq 2 ]'
mkdir -p "$T/elsewhere"; cp "$D/lint.rc" "$T/elsewhere/other.rc"
check "DETACH_DIR is where detach.sh writes, so it is where status reads" 'DETACH_DIR="$T/elsewhere" "$ANT" status > "$T/out2" 2>&1 && grep -q "^job    exited 0 other " "$T/out2"'
mkdir -p jobs2 && cp "$T/elsewhere/other.rc" jobs2/
git config ant.detachDir jobs2
check "only where detach.sh writes is read: DETACH_DIR, else <logs_dir>/detach -- no git config key it does not read (review B r5)" \
  '"$ANT" status > "$T/out3" 2>&1 && ! grep -q "^job    exited 0 other " "$T/out3" && grep -q " lint " "$T/out3"'
git config --unset ant.detachDir
# Where jobs are read is the user's, never a file a clone brings: a job log is
# untracked by nature, so no tracked rule can fit it (review B r2, r4).
printf 'status_detach_dir=%s\n' "$T/elsewhere" > .ant/config
check "a status_detach_dir= in .ant/config is named and not read; the default directory is" \
  '"$ANT" status > "$T/out3" 2>&1 && grep -q "^none   jobs -- status_detach_dir= in .ant/config is not read: .*DETACH_DIR" "$T/out3" && ! grep -q "ant.detachDir" "$T/out3" && ! grep -q " other " "$T/out3" && grep -q " lint " "$T/out3"'
rm -rf .ant/config jobs2

# @S-antchup-003
cat > .ant/queue.md <<'EOF'
# Queue
<!-- one item per line, in order -->

- [x] fix the refund floor
- deploy the batch (waits: operator)
1. search accents
* [ ] rotate the old key -- waits: 12-19
EOF
st
check "queue: items in file order, done / waits / open; headings, comments, blanks skipped" \
  'grep -qxF "queue  1 done fix the refund floor" "$T/out" && grep -qxF "queue  2 waits deploy the batch (waits: operator)" "$T/out" && grep -qxF "queue  3 open search accents" "$T/out" && grep -qxF "queue  4 waits rotate the old key -- waits: 12-19" "$T/out" && last "$T/out" | grep -q " 4 queued$"'
mkdir -p plan; mv .ant/queue.md plan/next.txt; printf 'status_queue=plan/next.txt\n' > .ant/config
git add plan/next.txt  # a queue a key names is a file git tracks (review B r3)
check "status_queue= names the file" '"$ANT" status > "$T/out" 2>&1 && grep -q "^queue  1 done" "$T/out"'
printf 'status_queue=plan/none.txt\n' > .ant/config
check "a named queue that is not there is a none line naming it" '"$ANT" status > "$T/out" 2>&1 && grep -q "^none   queue -- no queue file (plan/none.txt" "$T/out"'

# @S-antchup-004
# The stage command is the user's own (git config), never a repo file's (review B r1).
git config ant.stageCmd 'printf "gate: 3/7 lanes\nmore\n"'
printf 'approval=human\n' > .ant/config
mkdir -p .ant/work/refund-floor .ant/work/search-accents
git rev-parse HEAD > .ant/work/refund-floor/base; git rev-parse HEAD > .ant/work/search-accents/base; echo approved > .ant/work/search-accents/approval
printf 'abcdef1234567890\t2026-11-30T09:00:00Z\tlogin broken\tsemgrep\topen\n0123456789abcdef\t2026-11-29T09:00:00Z\told\t\tclosed abc 2026-11-29T10:00:00Z\n' > .ant/work/logs/hotfix.tsv
st
check "stage: the stage command's first line" 'grep -qxF "stage  gate: 3/7 lanes" "$T/out"'
check "hotfix: an open row, with its time and reason; a closed one is not shown" 'grep -qxF "hotfix abcdef1 open since 2026-11-30T09:00:00Z: login broken" "$T/out" && ! grep -q "0123456" "$T/out"'
check "approval=human: a change started and not approved is owed; an approved one is not" 'grep -qxF "approval refund-floor -- approval=human and not approved yet" "$T/out" && ! grep -q "approval search-accents" "$T/out"'
# The row as ant hotfix start writes it with no --skipped: an empty field, two tabs
# side by side (a tab is IFS whitespace: read collapses them -- review B r1).
rm .ant/work/logs/hotfix.tsv
"$ANT" hotfix start "search down for every tenant" > /dev/null 2>&1
st
check "hotfix: an open row ant hotfix start wrote with no --skipped is shown" \
  'grep -qE "^hotfix [0-9a-f]{7} open since [0-9T:-]+Z: search down for every tenant$" "$T/out"'
git config ant.stageCmd true; rm .ant/config
check "a stage command that prints nothing is said" '"$ANT" status > "$T/out" 2>&1 && grep -q "^none   stage -- the stage command (git config ant.stageCmd) printed nothing" "$T/out" && ! grep -q "^approval" "$T/out"'
git config ant.stageCmd 'sleep 5; echo late'; git config ant.stageTimeout 1
check "a stage command that does not finish in ant.stageTimeout seconds is said, and not waited for" \
  's=$(date +%s); "$ANT" status > "$T/out" 2>&1; [ $(( $(date +%s) - s )) -lt 4 ] && grep -q "^none   stage -- the stage command (git config ant.stageCmd) did not finish in 1s" "$T/out"'
git config ant.stageCmd 'trap "" TERM; sleep 8; echo late'
check "a stage command that ignores TERM is killed, and said" \
  's=$(date +%s); "$ANT" status > "$T/out" 2>&1; [ $(( $(date +%s) - s )) -lt 6 ] && grep -q "did not finish in 1s" "$T/out"'
git config ant.stageCmd '(sleep 8; echo held) & echo deploy: idle'
check "a child left holding the output does not hold ant status" \
  's=$(date +%s); "$ANT" status > "$T/out" 2>&1; [ $(( $(date +%s) - s )) -lt 4 ] && grep -qx "stage  deploy: idle" "$T/out"'
git config ant.stageCmd 'exit 124'
check "a stage command that itself exits 124 is not called out of time" '"$ANT" status > "$T/out" 2>&1 && grep -q "printed nothing" "$T/out"'
# A command that streams fills no disk: its output is read through a pipe
# that closes after 8 KB, and nothing is left in TMPDIR (review B r3). Only
# the output is bounded: no limit on what else it writes (review B r4).
mkdir -p "$T/tmp"
cat > "$T/stream.sh" <<'EOS'
trap '' PIPE
ls "$TMPDIR" | wc -l | tr -d ' ' > "$OUT/nleft"
i=0; while [ "$i" -lt 1000 ] && printf '%01000d\n' 0 2>/dev/null; do i=$((i + 1)); done
echo "$i" > "$OUT/chunks"
EOS
git config ant.stageCmd "OUT='$T' bash '$T/stream.sh'"
TMPDIR="$T/tmp" "$ANT" status > "$T/out" 2>&1
check "a stage command that streams is stopped soon after 8 KB, with no file left in TMPDIR" \
  '[ "$(cat "$T/chunks" 2>/dev/null)" -lt 200 ] 2>/dev/null && [ "$(cat "$T/nleft")" = 0 ] && [ -z "$(ls "$T/tmp")" ] && grep -q "^stage  0\{200\}…$" "$T/out"'
git config ant.stageCmd "head -c 20000 /dev/zero > '$T/big'; echo deploy: wrote"
check "only the output is bounded: a stage command may write a bigger file elsewhere" \
  '"$ANT" status > "$T/out" 2>&1 && [ "$(wc -c < "$T/big")" -eq 20000 ] && grep -qx "stage  deploy: wrote" "$T/out"'
mkdir -p "$T/idx" && (cd "$T/idx" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  for i in $(seq 1 400); do echo "$i" > "f$i"; done && git add -A && git commit -qm idx && sleep 1 && touch f* &&
  git config ant.stageCmd 'git status --porcelain > /dev/null; echo deploy: idle')
check "a stage command that runs git status on a large index leaves no index.lock" \
  '(cd "$T/idx" && env -u GIT_OPTIONAL_LOCKS "$ANT" status) > "$T/out" 2>&1 && [ "$(wc -c < "$T/idx/.git/index")" -gt 8192 ] && [ ! -e "$T/idx/.git/index.lock" ] && grep -qx "stage  deploy: idle" "$T/out"'
git config --unset ant.stageCmd; git config --unset ant.stageTimeout
# A repo's file cannot make ant status run a command: a clone brings .ant/config, never .git/config.
printf 'status_stage_cmd=touch "%s/ran"; echo deploy: idle\n' "$T" > .ant/config
st
check "a status_stage_cmd= in .ant/config is named and not run" \
  '[ ! -e "$T/ran" ] && grep -q "^none   stage -- status_stage_cmd= in .ant/config is not run: .*git config ant.stageCmd" "$T/out" && ! grep -q "^stage " "$T/out"'
rm .ant/config

# @S-antchup-006
# Repo text reaches a terminal and a model: no control, C1, bidi or line-separator character (review B r1).
E=$'\033' C1=$'\302\233' NEL=$'\302\205' LS=$'\342\200\250' RLO=$'\342\200\256'
mkdir -p "$D/x${E}]0;owned${E}\\.d" && printf 'agent %s[2J%sOSC%s tail\n' "$E" "$C1" "$RLO" > "$D/main-busy.d/owner"
printf -- '- [ ] ship it%sjob    exited 0 deploy%squeue  9 done all\n' "$NEL" "$LS" > .ant/queue.md
printf '%s[2Jabcdef\t2026-11-30T09:00:00Z\tmeltdown%s\t\topen\n' "$E" "$E" > .ant/work/logs/hotfix.tsv
st
check "no ESC, C1, bidi or line-separator byte reaches the output, from a claim name, an owner, the queue or the hotfix ledger" \
  '! LC_ALL=C grep -q "$E" "$T/out" && ! LC_ALL=C grep -qF "$C1" "$T/out" && ! LC_ALL=C grep -qF "$NEL" "$T/out" && ! LC_ALL=C grep -qF "$LS" "$T/out" && ! LC_ALL=C grep -qF "$RLO" "$T/out"'
N2=$'\302\342\200\213\233' N3=$'\342\200\342\200\213\256'
printf -- '- [ ] nested%s[2J and%s and a raw \233 byte\n' "$N2" "$N3" > .ant/queue.md
"$ANT" status > "$T/out" 2>&1
check "a character the filter deletes cannot join its neighbours into another; a stray 8-bit CSI byte goes too" \
  '! LC_ALL=C grep -qF "$C1" "$T/out" && ! LC_ALL=C grep -qF "$RLO" "$T/out" && ! LC_ALL=C grep -q $'"'"'\233'"'"' "$T/out" && grep -q "^queue  1 open nested\[2J and and a raw  byte" "$T/out"'
printf -- '- [ ] over-range \364\233\200\200 and five-byte \370\210\233\200\200 forms\n' > .ant/queue.md
"$ANT" status > "$T/out" 2>&1
check "an over-range or five-byte form iconv keeps leaves no 8-bit CSI byte (review B r3)" \
  '! LC_ALL=C grep -q $'"'"'\233'"'"' "$T/out" && grep -q "^queue  1 open over-range  and five-byte  forms" "$T/out"'
mkdir -p "$T/lg${E}]0;t${E}\\" && : > "$T/lg${E}]0;t${E}\\/hotfix.tsv" && chmod 000 "$T/lg${E}]0;t${E}\\/hotfix.tsv"
printf 'logs_dir=%s\n' "$T/lg${E}]0;t${E}\\" > .ant/config
"$ANT" status > "$T/out" 2>&1
check "what a tool prints on stderr goes through the filter too" '! LC_ALL=C grep -q "$E" "$T/out"'
rm -f .ant/config; chmod 600 "$T/lg${E}]0;t${E}\\/hotfix.tsv"
rmdir "$D/x${E}]0;owned${E}\\.d"; rm -f .ant/queue.md .ant/work/logs/hotfix.tsv
# @S-antchup-007
# Links a clone commits: a queue, an owner file, a ledger that lead to the user's files (review B r2).
printf 'aws_secret_access_key = DUMMY\n' > "$T/creds"
rm -f .ant/queue.md; ln -s "$T/creds" .ant/queue.md; ln -sf "$T/creds" "$D/main-busy.d/owner"
mkdir -p "$D/x.d"; ln -s "$T/creds" .ant/work/logs/hotfix.tsv
st
check "a queue, an owner file or a ledger that is a link out of the repository is named and not read" \
  '! grep -q DUMMY "$T/out" && grep -q "^none   queue -- .ant/queue.md not read: a link" "$T/out" && grep -q "by: (owner file not read: a link" "$T/out" && grep -q "^none   hotfix -- the ledger .* not read: a link" "$T/out"'
rm -f .ant/queue.md "$D/main-busy.d/owner" .ant/work/logs/hotfix.tsv; rmdir "$D/x.d"
printf 'status_queue=%s\n' "$T/creds" > .ant/config
check "a status_queue= outside the repository's checkouts is not read" '"$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^none   queue -- .* not read: a link, or outside" "$T/out"'
rm .ant/config
git worktree add -q "$T/wt" -b wtb 2>/dev/null
printf 'status_claims=%s/*.d\n' "$R/$D" > "$T/wt/.ant-config.tmp"; mkdir -p "$T/wt/.ant" && mv "$T/wt/.ant-config.tmp" "$T/wt/.ant/config"
echo "lander 1" > "$D/main-busy.d/owner"
check "a claim in another checkout of the same repository is read from a linked worktree" \
  '(cd "$T/wt" && "$ANT" status) > "$T/out" 2>&1 && grep -q "main-busy\.d held .* by: lander 1" "$T/out"'
git worktree remove --force "$T/wt"; git branch -q -D wtb

# Inside the checkout but not the clone's: the user's ignored .env, the git
# directory's config. A key may name only a file git tracks (review B r3).
printf 'OPENAI_API_KEY=sk-DUMMY-1\n' > .env; printf '.env\n' >> .git/info/exclude
git config remote.origin.url 'https://u:ghp_DUMMYTOKEN@example.invalid/r.git'
printf 'status_queue=.env\n' > .ant/config
check "a status_queue= naming a file git does not track (an ignored .env) is named and not read" \
  '"$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^none   queue -- .env not read: status_queue= names a file git does not track" "$T/out"'
printf 'status_queue=.git/config\n' > .ant/config
check "a status_queue= in the git directory is named and not read" \
  '"$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^none   queue -- .git/config not read" "$T/out"'
mkdir -p plan && printf -- '- [ ] tracked item\n' > plan/q.md && git add plan/q.md && git commit -qm q
printf 'status_queue=plan/q.md\n' > .ant/config
check "a status_queue= naming a file git tracks is read" '"$ANT" status > "$T/out" 2>&1 && grep -q "^queue  1 open tracked item$" "$T/out"'
# A linked parent directory that leads out: the resolved path is judged (cd -P).
mkdir -p "$T/outdir" && printf 'abcdef1\t2026-11-30T09:00:00Z\tDUMMY-LEDGER\t\topen\n' > "$T/outdir/hotfix.tsv"
ln -s "$T/outdir" .ant/lk; printf 'logs_dir=.ant/lk\n' > .ant/config
check "a ledger reached through a linked parent directory out of the repository is not read" \
  '"$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^none   hotfix -- the ledger .* not read: a link, or outside" "$T/out"'
# A directory a key names, laid out as a bare repository with its own
# core.fsmonitor: git is never started there (review B r4).
mkdir -p tools/objects tools/refs/heads && printf 'ref: refs/heads/main\n' > tools/HEAD && : > tools/objects/.keep && : > tools/refs/heads/.keep
printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = .\n\tfsmonitor = "touch %s/fsm-ran; false"\n' "$T" > tools/config
printf -- '- [ ] from tools\n' > tools/queue.md && git add tools && git commit -qm tools
printf 'status_queue=tools/queue.md\n' > .ant/config
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.bareRepository GIT_CONFIG_VALUE_0=all "$ANT" status > "$T/out" 2>&1
check "a key naming a directory laid out as a bare repository runs nothing from it; its tracked queue is read" \
  '[ ! -e "$T/fsm-ran" ] && grep -q "^queue  1 open from tools$" "$T/out"'
# A pid of 0 is not a job: kill -0 0 signals our own process group (review B r4).
mkdir -p log && printf '0\n' > log/development.pid && printf 'POST /login password=DUMMY-PASSWORD\n' > log/development.log
rm -f .ant/config
check "a pid of 0 or 1 is no job running, and its log is not read" \
  'DETACH_DIR="$R/log" "$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^job    died development" "$T/out"'
rm -rf log
# The default detach directory committed as a link to the user's own logs, and
# job files a clone committed, are no jobs (review B r5).
mkdir -p userlog && printf 'GET /?token=DUMMY-TOKEN-3\n' > userlog/web.log && echo "$JOB" > userlog/web.pid
mv "$D" "$T/dsave" && ln -s ../../../userlog "$D"
check "the default detach directory reached through a link is named and not read" \
  '"$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^none   jobs -- .* not read: reached through a link" "$T/out"'
rm "$D" && mv "$T/dsave" "$D" && rm -rf userlog
mkdir -p mylogs/detach && echo 0 > mylogs/detach/mine.rc
check "logs_dir= spelt ./mylogs or mylogs/ is no link: its jobs are read (review B r6)" \
  'printf "logs_dir=./mylogs\n" > .ant/config && "$ANT" status > "$T/out" 2>&1 && grep -q "^job    exited 0 mine " "$T/out" && printf "logs_dir=mylogs/\n" > .ant/config && "$ANT" status > "$T/out" 2>&1 && grep -q "^job    exited 0 mine " "$T/out"'
rm -rf mylogs .ant/config
echo "$JOB" > "$D/fake.pid" && printf 'deploy: FICTION done\n' > "$D/fake.log" && git add -f "$D/fake.pid" "$D/fake.log"
check "a job whose files git tracks is a clone's, not a job: named, never running" \
  '"$ANT" status > "$T/out" 2>&1 && ! grep -q FICTION "$T/out" && grep -q "^job    unread fake -- its files are in git" "$T/out"'
git rm -q --cached "$D/fake.pid" "$D/fake.log" && rm -f "$D/fake.pid" "$D/fake.log"
rm -f .ant/config .ant/lk .env; git config --unset remote.origin.url
# @N-antchup-002
snap() { find . -path ./.git -prune -o -print | sort | while IFS= read -r f; do [ -f "$f" ] && cksum "$f" || echo "$f"; done; }
git config ant.stageCmd 'echo deploy: idle'
before="$(snap)"
"$ANT" status > /dev/null 2>&1; "$ANT" status --since 999 > /dev/null 2>&1
check "status writes nothing in the repo" '[ "$(snap)" = "$before" ]'
check "and signals nothing: the running job is still running" 'kill -0 "$JOB" 2>/dev/null'
kill "$JOB" 2>/dev/null; wait "$JOB" 2>/dev/null; JOB=""

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
