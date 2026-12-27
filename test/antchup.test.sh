#!/usr/bin/env bash
# ant status (the facts the antchup skill is built from), in a scratch repo.
# The one live process is a sleep this test starts and stops by its own pid.
# shellcheck disable=SC2016,SC2034 # the check strings are eval'd later, and read the variables set for them
set -uo pipefail
HOME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ANT="$HOME_DIR/bin/ant"
T="$(cd "$(mktemp -d)" && pwd -P)"
JOB=""
trap '[ -z "$JOB" ] || kill "$JOB" 2>/dev/null; rm -rf "$T" 2>/dev/null || :' EXIT
pass=0 fail=0
ok()  { pass=$((pass+1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail+1)); printf 'FAIL %s\n' "$1"; [ -z "${MUTANTS_FAIL_FAST:-}" ] || exit 1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
last() { tail -n 1 "$1"; }
export GIT_OPTIONAL_LOCKS=0
unset DETACH_DIR
# Trust lives in the user's global git config (S-antchup-008): a private one
# here, so the run neither reads nor writes the real one.
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
: > "$GIT_CONFIG_GLOBAL"

R="$T/r"; mkdir -p "$R"; cd "$R" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
echo a > a.txt && git add -A && git commit -qm one
RR="$(cd -P "$R" && pwd -P)"
git config --global --add ant.trustedRepo "$RR"
st() { "$ANT" status "$@" > "$T/out" 2>&1; }

# @S-antchup-005
st; rc=$?
check "nothing to read: one none line per source, exit 0, zero counts" \
  '[ $rc -eq 0 ] && [ "$(grep -c "^none " "$T/out")" -eq 5 ] && last "$T/out" | grep -qxF "ant status: 0 claim(s), 0 running, 0 finished, 0 died, 0 queued"'
check "each none line names where it looked and the key that moves it" \
  'grep -q "^none   claims -- .*status_claims=" "$T/out" && grep -q "^none   jobs -- .*DETACH_DIR" "$T/out" && ! grep -q "ant.detachDir" "$T/out" && grep -q "^none   queue -- .*\.ant/queue\.md.*status_queue=" "$T/out" && grep -q "^none   stage -- .*git config ant.stageCmd" "$T/out" && grep -qxF "none   tasks -- no task list mirror recorded here (ant backlog tasks prints one; --applied <digest> records it)" "$T/out"'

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
: > "$D/*.log"; mkdir -p lint
check "a job file named with a glob character expands nothing: each job is listed once (review B r6)" \
  '"$ANT" status > "$T/out" 2>&1 && [ "$(grep -c "^job    exited 0 lint " "$T/out")" = 1 ]'
rm -f "$D/*.log"; rmdir lint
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
# Not the shell's own echo: bash 3.2 keeps what a failed printf left in its
# buffer and would write it into this file ahead of the number.
/bin/echo "$i" > "$OUT/chunks"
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
git config --global --add ant.trustedRepo "$(cd -P "$T/idx" && pwd -P)"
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
check "a status_queue= outside the repository's checkouts is not read" '"$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^none   queue -- .* not read: a link, not a regular file, over its size cap, or outside" "$T/out"'
rm .ant/config
git worktree add -q "$T/wt" -b wtb 2>/dev/null
printf 'status_claims=%s/*.d\n' "$R/$D" > "$T/wt/.ant-config.tmp"; mkdir -p "$T/wt/.ant" && mv "$T/wt/.ant-config.tmp" "$T/wt/.ant/config"
echo "lander 1" > "$D/main-busy.d/owner"
check "a claim in another checkout of the same repository is read from a linked worktree" \
  '(cd "$T/wt" && "$ANT" status) > "$T/out" 2>&1 && grep -q "main-busy\.d held .* by: lander 1" "$T/out"'
git worktree remove --force "$T/wt"; git branch -q -D wtb

# A trusted repository's config is yours, as its gate= is: a queue it names
# need not be a file git tracks (S-antchup-008; the clone that would name the
# user's ignored .env is untrusted, and reads nothing).
printf -- '- [ ] an untracked queue\n' > notes.md; printf 'notes.md\n' >> .git/info/exclude
printf 'status_queue=notes.md\n' > .ant/config
check "in a trusted repository a status_queue= naming a file git does not track is read" \
  '"$ANT" status > "$T/out" 2>&1 && grep -q "^queue  1 open an untracked queue$" "$T/out"'
rm -f notes.md
mkdir -p plan && printf -- '- [ ] tracked item\n' > plan/q.md && git add plan/q.md && git commit -qm q
printf 'status_queue=plan/q.md\n' > .ant/config
check "a status_queue= naming a file git tracks is read" '"$ANT" status > "$T/out" 2>&1 && grep -q "^queue  1 open tracked item$" "$T/out"'
# A linked parent directory that leads out: the resolved path is judged (cd -P).
mkdir -p "$T/outdir" && printf 'abcdef1\t2026-11-30T09:00:00Z\tDUMMY-LEDGER\t\topen\n' > "$T/outdir/hotfix.tsv"
ln -s "$T/outdir" .ant/lk; printf 'logs_dir=.ant/lk\n' > .ant/config
check "a ledger reached through a linked parent directory out of the repository is not read" \
  '"$ANT" status > "$T/out" 2>&1 && ! grep -q DUMMY "$T/out" && grep -q "^none   hotfix -- the ledger .* not read: a link, not a regular file, over its size cap, or outside" "$T/out"'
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
mkdir -p mylogs/detach && echo 0 > mylogs/detach/mine.rc
check "logs_dir= spelt ./mylogs or mylogs/ is no link: its jobs are read (review B r6)" \
  'printf "logs_dir=./mylogs\n" > .ant/config && "$ANT" status > "$T/out" 2>&1 && grep -q "^job    exited 0 mine " "$T/out" && printf "logs_dir=mylogs/\n" > .ant/config && "$ANT" status > "$T/out" 2>&1 && grep -q "^job    exited 0 mine " "$T/out"'
rm -rf mylogs .ant/config
rm -f .ant/config .ant/lk
# @S-antchup-008
# A clone the user has not trusted: every vector the reviews found reads
# nothing and runs nothing, and one line says how to trust it; trusted, its
# sources are read (operator 2026-12-01: only in a trusted repository).
O="$T/o" UC="$T/uc"
printf 'aws_secret_access_key = DUMMY-CREDS-9\n' > "$T/creds9"
mkdir -p "$O" && (cd "$O" && git init -q . && git config user.email t@example.invalid && git config user.name t &&
  mkdir -p .ant/work/logs/detach/held.d .ant/work/clonechange x log tools/objects tools/refs/heads &&
  ln -s "$T/creds9" .ant/work/logs/detach/held.d/owner && ln -s ../log x/detach && ln -s "$T/creds9" x/hotfix.tsv &&
  echo "$JOB" > log/fake.pid && printf 'deploy: FICTION all green\n' > log/fake.log &&
  printf '.env\nlog/web.*\n' > .gitignore && echo 0123456789abcdef0123456789abcdef01234567 > .ant/work/clonechange/base &&
  printf 'ref: refs/heads/main\n' > tools/HEAD && : > tools/objects/.keep && : > tools/refs/heads/.keep &&
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = .\n\tfsmonitor = "touch %s/fsm-ran9; false"\n' "$T" > tools/config &&
  printf -- '- [ ] QUEUE-FROM-TOOLS\n' > tools/queue.md && printf -- '- [ ] QUEUE-FROM-CLONE\n' > .ant/queue.md &&
  printf 'status_queue=.env\nstatus_claims=.ant/work/logs/detach/*.d %s/*.d\nlogs_dir=/.%s/x\nstatus_stage_cmd=touch %s/ran-repo-stage; echo deploy: idle\nstatus_detach_dir=log\napproval=human\n' "$T" "$UC" "$T" > .ant/config &&
  git add -A && git add -f log/fake.pid log/fake.log && git commit -qm vectors)
git clone -q "$O" "$UC" 2>/dev/null
UCR="$(cd -P "$UC" && pwd -P)"
mkdir -p "$T/held9.d"
(cd "$UC" && printf 'OPENAI_API_KEY=sk-DUMMY-ENV-9\n' > .env && printf 'GET /?token=DUMMY-TOKEN-9\n' > log/web.log && echo "$JOB" > log/web.pid &&
  git config ant.stageCmd "touch '$T/ran-local-stage'; echo deploy: local" && git config ant.trustedRepo "$UCR")
st9() { (cd "$UC" && "$ANT" status) > "$T/out9" 2>&1; }
nothing9='! grep -qE "DUMMY|FICTION|QUEUE-FROM" "$T/out9" && [ ! -e "$T/ran-repo-stage" ] && [ ! -e "$T/ran-local-stage" ] && [ ! -e "$T/fsm-ran9" ] && ! grep -qE "^(claim|job|queue|stage|hotfix|approval) " "$T/out9"'
st9; rc=$?
check "an untrusted clone: no queue, claim, owner, job, ledger or approval is read, no stage command runs (the repo's or its .git/config's)" \
  "[ \$rc -eq 0 ] && $nothing9"
check "an untrusted clone: one line says it is not trusted and how to trust it; git's own facts stay; the last line says so" \
  'grep -qxF "trust  not trusted -- its .ant/config, queue, claims, jobs, hotfix ledger, approvals and stage command are not read; to trust it (your call, never the repo'"'"'s): git config --global --add ant.trustedRepo $UCR" "$T/out9" && grep -qE "^git    branch [^ ]+ at [0-9a-f]{7,}$" "$T/out9" && last "$T/out9" | grep -qxF "ant status: not trusted -- only what git reports"'
check "a trust the repository's own git config names counts for nothing (a tarball can carry .git/config)" \
  '[ "$(git -C "$UC" config ant.trustedRepo)" = "$UCR" ] && grep -q "^trust  not trusted" "$T/out9"'
(cd "$UC" && printf 'status_queue=tools/queue.md\n' > .ant/config)
st9
check "an untrusted clone: a key naming a bare-repository layout runs nothing and its queue is not read" "$nothing9"
(cd "$UC" && rm .ant/config)
st9
check "an untrusted clone: the default queue, claims and jobs are not read either" "$nothing9"
(cd "$UC" && git checkout -q -- .ant/config)
git config --global --add ant.trustedRepo "$T/*"; git config --global --add ant.trustedRepo "$(dirname "$UCR")"
st9
# @N-antchup-003
check "ant status never trusts a repository itself, and the skill never runs the trust command for the user" \
  '! grep -qF "$UCR" "$GIT_CONFIG_GLOBAL" && grep -q "never run the trust command" "$HOME_DIR/skills/antchup/SKILL.md"'
# What trusting risks is the repository's own config running, not where its
# .git came from: "you cloned it" is no reason to trust (review B r11).
check "the skill names what trusting risks -- its .ant/config chooses what is read and runs its command -- and never takes \"cloned\" as a reason" \
  'grep -qF "choose what ant reads and run its" "$HOME_DIR/skills/antchup/SKILL.md" && grep -qF "never because they cloned it" "$HOME_DIR/skills/antchup/SKILL.md"'
check "a glob or a parent directory in ant.trustedRepo trusts nothing: the match is exact" 'grep -q "^trust  not trusted" "$T/out9" && [ ! -e "$T/ran-local-stage" ]'
NL=$'\n'
mkdir -p "$T/tp"; git config --global --add ant.trustedRepo "$(cd -P "$T/tp" && pwd -P)"
git clone -q "$O" "$T/tp${NL}x" 2>/dev/null
check "a directory whose name holds a newline after a trusted path's name is not trusted (exact match, not a pattern list)" \
  '(cd "$T/tp${NL}x" && "$ANT" status) > "$T/out9" 2>&1 && grep -q "^trust  not trusted" "$T/out9" && ! grep -q "^approval" "$T/out9"'
rm -rf "$T/tp${NL}x" "$T/tp"
: > "$GIT_CONFIG_GLOBAL"; git config --global --add ant.trustedRepo "$RR"; git config --global --add ant.trustedRepo "$UCR"
st9
check "trusted in the user's global git config: the repository's sources are read and its stage command runs" \
  '! grep -q "^trust " "$T/out9" && [ -e "$T/ran-local-stage" ] && grep -qx "stage  deploy: local" "$T/out9" && grep -qxF "approval clonechange -- approval=human and not approved yet" "$T/out9" && [ ! -e "$T/ran-repo-stage" ]'
: > "$GIT_CONFIG_GLOBAL"; git config --global --add ant.trustedRepo "$RR"; rm -f "$T/ran-local-stage"
# Each piece of the match, so a mutant of any one goes red (review B r7): a
# trailing slash, "~/", the system config, and the printed command -- pasted,
# it trusts exactly this repository, whatever the clone's directory is named.
git config --global --add ant.trustedRepo "$UCR/"
check "a trailing slash in ant.trustedRepo still names the directory" '(cd "$UC" && "$ANT" status) > "$T/out9" 2>&1 && ! grep -q "^trust " "$T/out9"'
: > "$GIT_CONFIG_GLOBAL"; git config --global --add ant.trustedRepo "$RR"
# shellcheck disable=SC2088  # a literal "~/": git expands it, not the shell
git config --global --add ant.trustedRepo "~/${UCR#"$(cd -P "$T" && pwd -P)/"}"
check "\"~/\" in ant.trustedRepo expands to HOME" '(cd "$UC" && HOME="$(cd -P "$T" && pwd -P)" "$ANT" status) > "$T/out9" 2>&1 && ! grep -q "^trust " "$T/out9"'
: > "$GIT_CONFIG_GLOBAL"; git config --global --add ant.trustedRepo "$RR"
printf '[ant]\n\ttrustedRepo = %s\n' "$UCR" > "$T/sysconfig"
check "ant.trustedRepo in the system git config counts" '(cd "$UC" && env -u GIT_CONFIG_NOSYSTEM GIT_CONFIG_SYSTEM="$T/sysconfig" "$ANT" status) > "$T/out9" 2>&1 && ! grep -q "^trust " "$T/out9"'
Q="$T/it's a \$(touch ran-q) \`x\` dir"
git clone -q "$O" "$Q" 2>/dev/null
(cd "$Q" && "$ANT" status) > "$T/outq" 2>&1
cmdq="$(sed -n 's/^trust  not trusted -- .*: \(git config --global --add ant.trustedRepo .*\)$/\1/p' "$T/outq")"
check "the printed trust command, pasted, runs nothing else and trusts exactly that directory" \
  '[ -n "$cmdq" ] && (cd "$T" && eval "$cmdq") && [ ! -e "$T/ran-q" ] && (cd "$Q" && "$ANT" status) > "$T/outq2" 2>&1 && ! grep -q "^trust " "$T/outq2"'
rm -rf "$Q"; : > "$GIT_CONFIG_GLOBAL"; git config --global --add ant.trustedRepo "$RR"
# A linked worktree is trusted through its main checkout, as that checkout's
# own git lists it; a directory whose .git file names the same admin entry
# from elsewhere (a tarball's) is not.
git worktree add -q "$T/wt9" -b wt9 2>/dev/null
printf -- '- [ ] in the worktree\n' > "$T/wt9/.ant-queue.tmp"; mkdir -p "$T/wt9/.ant" && mv "$T/wt9/.ant-queue.tmp" "$T/wt9/.ant/queue.md"
check "a linked worktree of a trusted checkout is trusted" '(cd "$T/wt9" && "$ANT" status) > "$T/out9" 2>&1 && ! grep -q "^trust " "$T/out9" && grep -qx "queue  1 open in the worktree" "$T/out9"'
mkdir -p "$T/fake9/.ant" && cp "$T/wt9/.git" "$T/fake9/.git" && printf -- '- [ ] QUEUE-FROM-FAKE\n' > "$T/fake9/.ant/queue.md"
check "a directory whose .git file names a trusted repository's worktree is not trusted" \
  '(cd "$T/fake9" && "$ANT" status) > "$T/out9" 2>&1 && grep -q "^trust  not trusted" "$T/out9" && ! grep -q "QUEUE-FROM-FAKE" "$T/out9"'
rm -rf "$T/fake9"; git worktree remove --force "$T/wt9"; git branch -q -D wt9

# @N-antchup-002
snap() { find . -path ./.git -prune -o -print | sort | while IFS= read -r f; do [ -f "$f" ] && cksum "$f" || echo "$f"; done; }
git config ant.stageCmd 'echo deploy: idle'
before="$(snap)"
"$ANT" status > /dev/null 2>&1; "$ANT" status --since 999 > /dev/null 2>&1
check "status writes nothing in the repo" '[ "$(snap)" = "$before" ]'
check "and signals nothing: the running job is still running" 'kill -0 "$JOB" 2>/dev/null'
kill "$JOB" 2>/dev/null; wait "$JOB" 2>/dev/null; JOB=""

# @S-antchup-014
CU="$HOME_DIR/skills/antchup/SKILL.md"; AM="$HOME_DIR/skills/ant-mode/SKILL.md"; BREF="$HOME_DIR/skills/ant-mode/references/backlog.md"
check "plans first: antchup gathers the plans from ant backlog show" 'grep -qF "ant backlog show" "$CU" && grep -qiF "plans" <(grep -F "ant backlog show" "$CU")'
check "plans table first: antchup takes the table from ant backlog show --plans-md, the agent writes only the status cell and a gloss, never a number" \
  'grep -qF "ant backlog show --plans-md" "$CU" && grep -qF "never type a number" "$CU" && grep -qF "the status cell" "$CU"'
CU_WANT="1. **The per-plan table**
2. **What happens next, in order**
3. **One line: what waits on the user**
4. **Since your last message**
5. **The schedule**
6. **Action items**
7. **One line: work you can still do yourself**"
check "plans table first: the reply starts with the table, then what happens next, then the earlier sections in their order" \
  '[ "$(sed -n "/^## Reply/,/^## The schedule plan/p" "$CU" | grep -oE "^[0-9]+\. \*\*[^*]+\*\*")" = "$CU_WANT" ] || { sed -n "/^## Reply/,/^## The schedule plan/p" "$CU" | grep -oE "^[0-9]+\. \*\*[^*]+\*\*"; false; }'
check "plans table first: since your last message no longer repeats the per-plan lines; the schedule still starts with the plans" \
  '! grep -qF "the plans first, one line per plan" "$CU" && grep -qF "not the per-plan lines the table holds" "$CU" && grep -qF "the plans first" <(sed -n "/^## The schedule plan/,\$p" "$CU")'
check "one source: the rule table has the progress row, the mirror only, enforced by ant status and judgment" \
  'grep -qF "| Progress lives in the records the repo checks (plans, backlog, \`ant status\`); a session task list only as \`ant backlog tasks\`, verbatim | \`ant status\` (stale mirror); judgment |" <<<"$(sed -n "/<!-- rules:start -->/,/<!-- rules:end -->/p" "$AM")"'
# @S-antchup-015
check "a new plan: the rank question is in the rule table, antchup and the backlog reference" \
  'grep -qE "^\| A new plan: ask the user its rank against the open plans.*recommended.*\| judgment \|$" <<<"$(sed -n "/<!-- rules:start -->/,/<!-- rules:end -->/p" "$AM")" && grep -qF "ask its rank against the open plans" "$CU" && grep -qF "ask its rank against the open plans" "$BREF"'

# @S-antchup-018
TM="$T/tm"; mkdir -p "$TM/docs"; cd "$TM" || exit 2
git init -q . && git config user.email t@example.invalid && git config user.name t
printf -- '- plan `billing` rank 1\n\n- `P1` **refund floor** `plan:billing` -- no floor\n' > docs/backlog.md
git add -A && git commit -qm tm
git config --global --add ant.trustedRepo "$(cd -P "$TM" && pwd -P)"
TREC="$TM/.ant/work/logs/ant/tasks-mirror"
st; rc=$?
check "mirror: never used is a none line, exit 0" \
  '[ $rc -eq 0 ] && grep -qxF "none   tasks -- no task list mirror recorded here (ant backlog tasks prints one; --applied <digest> records it)" "$T/out" || { cat "$T/out"; false; }'
TD="$("$ANT" backlog tasks | sed -n "s/^DIGEST //p")"
"$ANT" backlog tasks --applied "$TD" > /dev/null 2>&1
st
check "mirror: the applied digest equal to the current one is fresh" 'grep -qxF "tasks  mirror fresh $TD" "$T/out" || { cat "$T/out"; false; }'
sed -i 's/no floor/no floor yet/' docs/backlog.md && git commit -qam tm2
TN="$("$ANT" backlog tasks | sed -n "s/^DIGEST //p")"
st; rc=$?
check "mirror: a changed plan makes it stale, naming both digests and what to run; the verdict line is unchanged" \
  '[ $rc -eq 0 ] && [ "$TN" != "$TD" ] && grep -qxF "tasks  mirror stale -- applied $TD, the plans now give $TN: run ant backlog tasks, apply it, then --applied $TN" "$T/out" && last "$T/out" | grep -qE "^ant status: [0-9]+ claim\(s\), " || { cat "$T/out"; false; }'
printf 'not-a-digest\n' > "$TREC"; st
check "mirror: a record that is not 16 hex is not read" 'grep -qE "^none   tasks -- .*tasks-mirror not read" "$T/out" && ! grep -q "not-a-digest" "$T/out" || { cat "$T/out"; false; }'
rm -f "$TREC" && printf '%s\n' "$TN" > "$T/tm-elsewhere" && ln -s "$T/tm-elsewhere" "$TREC"; st
check "mirror: a record that is a link is not read" 'grep -qE "^none   tasks -- .*tasks-mirror not read" "$T/out" && ! grep -q "mirror fresh" "$T/out" || { cat "$T/out"; false; }'
rm -f "$TREC" && printf '%s\n' "$TN" > "$TREC" && git rm -q docs/backlog.md && git commit -qm tm3; st
check "mirror: a counter that cannot give a digest is unknown, with why" 'grep -qE "^tasks  mirror unknown -- .+" "$T/out" || { cat "$T/out"; false; }'
cd "$R" || exit 2

# @S-antchup-019
check "the mirror: antchup and the backlog reference say how to apply it, verbatim, then --applied" \
  '( for f in "$CU" "$BREF"; do grep -qF "ant backlog tasks --applied <digest>" "$f" && grep -qiF "never a hand-written task" "$f" && grep -qF "create, update and delete" "$f" || exit 1; done )'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
