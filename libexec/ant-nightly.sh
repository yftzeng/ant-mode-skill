#!/usr/bin/env bash
# ant nightly status                      the settings, the last nights, the skipped-in-a-row count
# ant nightly set <key>=<value>...        write nightly settings to .ant/config (validated, all or none)
# ant nightly run [--date YYYY-MM-DD]     one night: conflicts, layers, UI walks, report, notifications
# ant nightly schedule                    the crontab line for nightly_time= (printed, never installed)
# ant nightly line                        the one line the SessionStart hook shows, or nothing
#
# An OPTIONAL module (feature: nightly), off unless .ant/config says
# nightly=on. With no nightly= key it is unconfigured: run refuses and the
# skill asks the user first (references/nightly.md). It is ADDITIVE: it runs
# what no per-merge or per-deploy gate runs, and lowers no gate.
#
# .ant/nightly.conf, the project's part, one entry per line (# comments):
#   layer | <name> | <command>          a check no gate runs (whole-repo mutants, flaky detection, ...)
#   replay | <name> | <command>         a deterministic UI-walk script: every replay, every night
#                                       (layers and replays see ANT_NIGHTLY_DIR, the night's directory)
#   walk | <name> | <command>           an agent UI walk of one journey (costs tokens)
#   walk-paths | <name> | <ERE>         the paths whose change since the last green night selects it
#   conflict | <name> | <command>       exit 0 = a conflicting job runs now: the night is skipped
#   fix | <name> | <command>            the bisect+fix agent for a red night (nightly_fix=on)
#
# Every run writes <logs_dir>/nightly/<date>/REPORT.md and VERDICT (one line),
# green, red or skipped; a night with no run is written as skipped by the next
# one (up to 7 back); two skipped nights in a row escalate on every channel.
# Agent walks: those whose walk-paths changed since the last green night, then
# a rotating seventh of the rest, at most nightly_walk_max= (3); one left out
# by the cap is listed. A passing agent walk is proposed for a replay script.
# The fix agent gets a brief and a per-night cap, works on nightly-fix/<date>,
# and merges nothing: a branch it may not touch that moved is reported red.
# Secrets live in the user's ~/.claude/ant-mode/secrets (key=value, mode 600),
# never in the repo; a URL goes to curl on stdin, never on its command line.
#
# Exit: run 0 green, 1 red, 3 skipped, 2 usage or unconfigured; others 0 / 2.
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2
# Every git this runner calls runs with core.fsmonitor=false: the checkout's
# git config is the fix agent's to write, and status and ls-files would run
# its hook before anything is sent (r8 opus L2). It narrows the class, it does
# not close it (filter drivers, ~/.gitconfig: references/nightly.md).
git() { command git -c core.fsmonitor=false "$@"; }

NCONF="$ROOT/.ant/nightly.conf"
# A run reads its settings once, from a copy taken before any project command
# runs: a layer or the fix agent that rewrites .ant/config cannot change how
# its own night is reported (review r1, opus M2).
# The copy is held in memory, not in a file: a same-user agent can find and
# rewrite any file the runner keeps (review r4, opus M2 scenario B, L2).
NSNAP_SET="" NSNAP=""
conf() {
  if [ -n "$NSNAP_SET" ]; then sed -n "s/^$1=//p" <<<"$NSNAP" | head -1; return 0; fi
  [ -f "$ROOT/.ant/config" ] || return 0; sed -n "s/^$1=//p" "$ROOT/.ant/config" | head -1
}
conf_has() {
  if [ -n "$NSNAP_SET" ]; then grep -q "^$1=" <<<"$NSNAP"; return; fi
  local t; t="$(repo_file "$ROOT/.ant/config")" || return 1; grep -q "^$1=" <<<"$t"
}
KEYS="nightly nightly_time nightly_layers nightly_notify nightly_notify_on nightly_fix nightly_fix_cap_tokens nightly_fix_cap_usd nightly_fix_timeout_min nightly_merge nightly_walk_max nightly_layer_timeout_min"
CHANNELS="none session-start push slack telegram discord email other"
# The channels a message leaves the machine through: what a same-user agent
# could take back once sent (operator 2026-11-28: the fix agent needs one).
EXTERNAL="push slack telegram discord email other"
# The ones a same-user agent cannot retract with what the secrets file holds
# (operator 2026-11-29): a Slack incoming webhook cannot delete, mail that left
# cannot be recalled by the sender (references/nightly.md: an IMAP login can);
# `other` on the user's word. Telegram, ntfy and Discord receive everything but
# do not qualify alone: the bot or the topic URL can delete what was sent, and
# a Discord webhook can delete a message whose id it guesses -- ids are
# timestamps (operator 2026-11-30, r8 sonnet L5).
QUALIFY="slack email other"
NAME_RE='^[a-z0-9][a-z0-9-]{0,39}$'

default_of() {
  case "$1" in
    nightly) echo off ;; nightly_time) echo 02:30 ;; nightly_layers) echo all ;;
    nightly_notify) echo session-start ;; nightly_notify_on) echo red ;; nightly_fix) echo off ;;
    nightly_fix_cap_tokens|nightly_fix_cap_usd) echo none ;; nightly_fix_timeout_min) echo 60 ;;
    nightly_merge) echo nobody ;; nightly_walk_max) echo 3 ;; nightly_layer_timeout_min) echo 120 ;;
  esac
}
valid() {  # <key> <value>
  local v="$2" c
  case "$1" in
    nightly|nightly_fix) [[ "$v" =~ ^(on|off)$ ]] ;;
    nightly_time) [[ "$v" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] ;;
    nightly_layers) [ "$v" = all ] || [[ "$v" =~ ^[a-z0-9][a-z0-9-]{0,39}(,[a-z0-9][a-z0-9-]{0,39})*$ ]] ;;
    nightly_notify)
      [[ "$v" =~ ^[a-z-]+(,[a-z-]+)*$ ]] || return 1
      for c in ${v//,/ }; do case " $CHANNELS " in *" $c "*) ;; *) return 1 ;; esac; done
      case ",$v," in *,none,*) [ "$v" = none ] ;; esac ;;
    nightly_notify_on) [[ "$v" =~ ^(red|always)$ ]] ;;
    nightly_fix_cap_tokens) [[ "$v" =~ ^[1-9][0-9]{0,9}$ ]] ;;
    nightly_fix_cap_usd) [[ "$v" =~ ^[0-9]{1,5}(\.[0-9]{1,2})?$ ]] && [[ "$v" =~ [1-9] ]] ;;
    nightly_fix_timeout_min) [[ "$v" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$v" -le 600 ] ;;
    # Who merges a fix: nobody automatic is the only answer (operator 2026-11-27).
    nightly_merge) [ "$v" = nobody ] ;;
    nightly_walk_max) [[ "$v" =~ ^[0-9]{1,2}$ ]] ;;
    nightly_layer_timeout_min) [[ "$v" =~ ^[1-9][0-9]{0,3}$ ]] && [ "$v" -le 1440 ] ;;
    *) return 1 ;;
  esac
}
val() { local v; v="$(conf "$1" | tr -d '\r')"; if [ -n "$v" ] && valid "$1" "$v"; then echo "$v"; else default_of "$1"; fi; }
state() { if conf_has nightly; then val nightly; else echo unconfigured; fi; }
ext_of() {  # <channels, comma-separated> [set of names] -> those in the set (default EXTERNAL), space-separated
  local c out="" set="${2:-$EXTERNAL}"
  for c in ${1//,/ }; do case " $set " in *" $c "*) out="${out:+$out }$c" ;; esac; done
  echo "$out"
}
qual_of() { ext_of "$1" "$QUALIFY"; }
# The key(s) a channel needs in the secrets file.
keys_of() { case "$1" in push) echo NTFY_URL ;; slack) echo SLACK_WEBHOOK_URL ;; telegram) echo "TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID" ;;
  discord) echo DISCORD_WEBHOOK_URL ;; email) echo EMAIL_TO ;; other) echo OTHER_NOTIFY_CMD ;; esac; }
clean() { LC_ALL=C tr -d '[:cntrl:]' | LC_ALL=C tr '|' '/' | cut -c1-"${1:-200}"; }

# Day numbers, so a gap of nights is arithmetic in any date(1).
day_of() {  # YYYY-MM-DD -> days since 1970-01-01
  local y=$((10#${1:0:4})) m=$((10#${1:5:2})) d=$((10#${1:8:2})) era yoe doy doe
  [ "$m" -le 2 ] && y=$((y - 1))
  era=$((y / 400)); yoe=$((y - era * 400))
  if [ "$m" -gt 2 ]; then doy=$(((153 * (m - 3) + 2) / 5 + d - 1)); else doy=$(((153 * (m + 9) + 2) / 5 + d - 1)); fi
  doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
  echo $((era * 146097 + doe - 719468))
}
date_of() {  # days -> YYYY-MM-DD
  local z=$(($1 + 719468)) era doe yoe y doy mp d m
  era=$((z / 146097)); doe=$((z - era * 146097))
  yoe=$(((doe - doe / 1460 + doe / 36524 - doe / 146096) / 365)); y=$((yoe + era * 400))
  doy=$((doe - (365 * yoe + yoe / 4 - yoe / 100))); mp=$(((5 * doy + 2) / 153))
  d=$((doy - (153 * mp + 2) / 5 + 1))
  if [ "$mp" -lt 10 ]; then m=$((mp + 3)); else m=$((mp - 9)); fi
  [ "$m" -le 2 ] && y=$((y + 1))
  printf '%04d-%02d-%02d\n' "$y" "$m" "$d"
}
valid_date() { [[ "$1" =~ ^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] && [ "$(date_of "$(day_of "$1")")" = "$1" ]; }

# .ant/nightly.conf -> "kind<TAB>name<TAB>rest" lines; a bad line fails the read.
entries() {
  [ -f "$NCONF" ] || return 0
  local n=0 line kind name rest
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1)); line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    kind="$(trim "${line%%|*}")"; rest="${line#*|}"
    name="$(trim "${rest%%|*}")"; rest="$(trim "${rest#*|}")"
    case "$kind" in layer|replay|walk|walk-paths|conflict|fix) ;; *) echo "! .ant/nightly.conf:$n: kind '$(clean 40 <<<"$kind")' is not layer, replay, walk, walk-paths, conflict or fix"; return 1 ;; esac
    [[ "$name" =~ $NAME_RE ]] || { echo "! .ant/nightly.conf:$n: '$(clean 40 <<<"$name")' is not a plain name"; return 1; }
    [ "$line" != "${line#*|*|}" ] && [ -n "$rest" ] || { echo "! .ant/nightly.conf:$n: $kind $name has no command"; return 1; }
    printf '%s\t%s\t%s\n' "$kind" "$name" "$rest"
  done < "$NCONF"
}
trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

NBASE="$(logs_abs)/nightly"
# The reports are this machine's own output. One read through a symlink, owned
# by someone else, kept in git, or dated after today is not a report: a cloned
# repo could commit one to put its text -- or, through a link, a secret -- in
# front of the agent at session start (review r1, opus H1).
TODAY="$(date +%Y-%m-%d)"
base_ok() {
  [ -d "$NBASE" ] && [ ! -L "$NBASE" ] && [ -O "$NBASE" ] || return 1
  [ -z "$(git ls-files -- "$NBASE" 2>/dev/null | head -1)" ]
}
verdict_of() {
  local f="$NBASE/$1/VERDICT"
  [ ! -L "$NBASE/$1" ] && [ -f "$f" ] && [ ! -L "$f" ] && [ -O "$f" ] || return 1
  head -1 "$f" | clean 300
}
nights() {  # [up to date, default today]
  base_ok || return 0
  find "$NBASE" -mindepth 2 -maxdepth 2 -name VERDICT -type f 2>/dev/null | sed "s|^$NBASE/||; s|/VERDICT\$||" |
    grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' | awk -v t="${1:-$TODAY}" '$0 <= t' | sort
}
# The commit a night ran at: the "at <hex>" of its VERDICT line, else COMMIT.
night_commit() {  # <date> <verdict line> -- nothing for a SKIPPED or unknown line (r7 sonnet L1)
  case "$(status_of "$1" "$2")" in RED|GREEN) ;; *) return 0 ;; esac
  local c; c="$(sed -nE 's/.* at ([0-9a-f]{7,40})( .*)?$/\1/p' <<<"$2" | head -1)"
  [ -n "$c" ] || c="$(rfile "$NBASE/$1/COMMIT" | head -1 | tr -cd '0-9a-f' | cut -c1-40)"
  echo "$c"
}
# The outcome word of a night's verdict line, read at its fixed place only.
status_of() {  # <date> <verdict line>
  case "$2" in
    "nightly $1: GREEN "*) echo GREEN ;; "nightly $1: RED "*) echo RED ;; "nightly $1: SKIPPED "*) echo SKIPPED ;; *) echo unknown ;;
  esac
}
skipped_in_a_row() {  # the nights up to and including <date> (before it with "before")
  local n=0 d
  while IFS= read -r d; do
    [ "$(status_of "$d" "$(verdict_of "$d")")" = SKIPPED ] || break
    n=$((n + 1))
  done < <(nights "$1" | awk -v t="$1" -v b="${2:-}" '(b == "" && $0 <= t) || (b != "" && $0 < t)' | sort -r)
  echo "$n"
}

# ---------------------------------------------------------------- notifications
SECRETS="${HOME:-/nonexistent}/.claude/ant-mode/secrets"
secrets_ok() {
  [ ! -L "$(dirname "$SECRETS")" ] && [ -O "$(dirname "$SECRETS")" ] &&
    [ -f "$SECRETS" ] && [ ! -L "$SECRETS" ] && [ -O "$SECRETS" ] &&
    [ -z "$(find "$SECRETS" -prune \( -perm -004 -o -perm -040 -o -perm -002 -o -perm -020 \) 2>/dev/null)" ]
}
# Read once, at the start of a run, and used for every send that night: an
# agent that rewrites the file cannot change where tonight's messages go
# (r7 sonnet M1). Outside a run (ant nightly set) the file is read as is.
SECRETS_MEM="" SECRETS_SET="" SECRETS_GOOD=""
load_secrets() { SECRETS_SET=1; if secrets_ok; then SECRETS_GOOD=1; SECRETS_MEM="$(cat "$SECRETS")"; fi; }
secrets_usable() { if [ -n "$SECRETS_SET" ]; then [ -n "$SECRETS_GOOD" ]; else secrets_ok; fi; }
secret() {
  if [ -n "$SECRETS_SET" ]; then sed -n "s/^$1=//p" <<<"$SECRETS_MEM" | head -1 | tr -d '\r'
  else sed -n "s/^$1=//p" "$SECRETS" | head -1 | tr -d '\r'; fi
}
# Whether a key holds something: blank or only a comment is no key, so a
# placeholder never counts as a working channel (r8 opus NIT 3).
secret_set() { local v; v="$(trim "$(secret "$1")")"; [ -n "$v" ] && [ "${v:0:1}" != "#" ]; }
# A file's content only when it is a regular file, not a symlink: a FIFO or a
# device where a record belongs would block the runner in cat for good (r8
# opus L1). Prints nothing otherwise.
rfile() { [ -f "$1" ] && [ ! -L "$1" ] && head -c 4096 "$1" 2>/dev/null; return 0; }
# A file's identity as a hash, "none" when it is not there. Mode, links,
# owner and size (ls -ldn fields 1-5: no date column, which changes format
# when the file turns six months old, r8 opus L4) and the content; a link's
# target. Only a regular file is read: anything else (a FIFO, a device, a
# directory) hashes differently every time, so it reads as changed and does
# not block the runner (r8 opus L1) -- one swapped in between the test and the
# read still can (references/nightly.md).
fhash() {
  # A link: its target, and what it points at when that is a regular file --
  # a dotfile manager links ~/.curlrc, and the edit lands in the target
  # (review A r1, opus N1).
  if [ -L "$1" ]; then { printf 'link %s\n' "$(readlink "$1")"
      if [ -f "$1" ]; then ls -ldnL "$1" 2>/dev/null | awk '{ print $1, $2, $3, $4, $5 }'; cat "$1" 2>/dev/null; fi; } | git hash-object --stdin
  elif [ -f "$1" ]; then { ls -ldn "$1" 2>/dev/null | awk '{ print $1, $2, $3, $4, $5 }'; cat "$1" 2>/dev/null; } | git hash-object --stdin
  elif [ -e "$1" ]; then printf 'not a regular file %s %s %s\n' "$$" "$RANDOM" "$(date +%s%N)" | git hash-object --stdin
  else echo none; fi
}
json_str() { LC_ALL=C sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' <<<"$1" | LC_ALL=C tr -d '[:cntrl:]'; }
curl_post() {  # <url> <content type> <body file> -- prints the HTTP code; the URL goes on stdin
  local u="$1"
  case "$u" in https://*) ;; *) echo "not-https"; return 1 ;; esac
  u="$(sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' <<<"$u")"
  # -q first: ~/.curlrc is not read (r7 opus L2).
  printf 'url = "%s"\n' "$u" | curl -q -sS --max-time 20 -o /dev/null -w '%{http_code}' -K - \
    -H "Content-Type: $2" --data-binary @"$3" 2>/dev/null
}
notify_one() {  # <channel> <message> -> "<channel>: <outcome>"
  local ch="$1" msg="$2" b code rc u t
  b="$(mktemp "$TMPD/body.XXXXXX")" || { echo "$ch: not sent -- no temp file"; return 0; }
  case "$ch" in
    none) return 0 ;;
    session-start) echo "session-start: shown at the next session start"; return 0 ;;
  esac
  secrets_usable || { echo "$ch: not sent -- ~/.claude/ant-mode/secrets is missing, a symlink, another user's, or readable by others"; return 0; }
  case "$ch" in
    slack|discord|telegram|push)
      command -v curl >/dev/null 2>&1 || { echo "$ch: not sent -- curl is not installed"; return 0; } ;;
  esac
  case "$ch" in
    slack) u="$(secret SLACK_WEBHOOK_URL)"; printf '{"text":"%s"}' "$(json_str "$msg")" > "$b" ;;
    discord) u="$(secret DISCORD_WEBHOOK_URL)"; printf '{"content":"%s"}' "$(json_str "$msg")" > "$b" ;;
    telegram)
      t="$(secret TELEGRAM_BOT_TOKEN)"; u=""
      [ -z "$t" ] || u="https://api.telegram.org/bot$t/sendMessage"
      printf '{"chat_id":"%s","text":"%s"}' "$(json_str "$(secret TELEGRAM_CHAT_ID)")" "$(json_str "$msg")" > "$b" ;;
    push) u="$(secret NTFY_URL)"; printf '%s\n' "$msg" > "$b" ;;
    email)
      # A blank or comment-only address is no address (S-nightly-014; review A
      # r1, sonnet L6, opus L5): a permissive MTA would take it and say sent.
      secret_set EMAIL_TO || { echo "email: not sent -- EMAIL_TO is not in the secrets file, or blank, or only a comment"; return 0; }
      u="$(trim "$(secret EMAIL_TO)")"
      if command -v mail >/dev/null 2>&1; then printf '%s\n' "$msg" | mail -s "$(cut -c1-120 <<<"$msg")" "$u" >/dev/null 2>&1; rc=$?
      elif command -v sendmail >/dev/null 2>&1; then printf 'To: %s\nSubject: %s\n\n%s\n' "$u" "$(cut -c1-120 <<<"$msg")" "$msg" | sendmail -t >/dev/null 2>&1; rc=$?
      else echo "email: not sent -- neither mail nor sendmail is installed"; return 0; fi
      if [ "$rc" -eq 0 ]; then echo "email: sent"; else echo "email: failed (rc $rc)"; fi
      return 0 ;;
    other)
      u="$(secret OTHER_NOTIFY_CMD)"
      secret_set OTHER_NOTIFY_CMD || { echo "other: not sent -- OTHER_NOTIFY_CMD is not in the secrets file, or blank, or only a comment"; return 0; }
      # From a mode-600 file, never argv: another user can read /proc/<pid>/cmdline.
      local ns; ns="$(umask 077; mktemp "$TMPD/notify.XXXXXX")" || { echo "other: not sent -- no temp file"; return 0; }
      printf '%s\n' "$u" > "$ns"
      printf '%s\n' "$msg" | run_limited_in 1 bash "$ns" >/dev/null 2>&1; rc=$?; rm -f "$ns"
      if [ "$rc" -eq 0 ]; then echo "other: sent"; else echo "other: failed (rc $rc)"; fi
      return 0 ;;
  esac
  [ -n "$u" ] || { echo "$ch: not sent -- its key is not in the secrets file (references/nightly.md)"; return 0; }
  case "$ch" in push) code="$(curl_post "$u" text/plain "$b")" ;; *) code="$(curl_post "$u" application/json "$b")" ;; esac
  rc=$?
  case "$code" in 2??) echo "$ch: sent" ;; not-https) echo "$ch: not sent -- the URL is not https" ;; *) echo "$ch: failed (http ${code:-none}, curl rc $rc)" ;; esac
}

# A command under a time limit, in the gate's environment, when timeout(1) is here.
run_limited() {  # <minutes> <command...>
  local m="$1"; shift
  # stdin from /dev/null: the entry loops read .ant/nightly.conf on stdin, and a
  # command that reads stdin would eat the entries after it (review r1, sonnet H1).
  gate_env_run bash -c 'm="$1"; shift; if command -v timeout >/dev/null 2>&1; then exec timeout "$m" "$@"; elif command -v gtimeout >/dev/null 2>&1; then exec gtimeout "$m" "$@"; else exec "$@"; fi' tmo "$((m * 60))" "$@" < /dev/null
}

run_limited_in() {  # <minutes> <command...> -- the same, keeping stdin (the message)
  local m="$1"; shift
  gate_env_run bash -c 'm="$1"; shift; if command -v timeout >/dev/null 2>&1; then exec timeout "$m" "$@"; elif command -v gtimeout >/dev/null 2>&1; then exec gtimeout "$m" "$@"; else exec "$@"; fi' tmo "$((m * 60))" "$@"
}

# ---------------------------------------------------------------- run
run_night() {
  local D="$1" dir start verdict="" red="" nl=0 nw=0 k name cmd rc s e r reason=""
  dir="$NBASE/$D"; start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  mkdir -p "$dir" || { echo "ant nightly: cannot write $dir"; return 2; }
  # One run at a time. A live holder is that night's run and writes its own
  # report; this one writes nothing. A dead holder's lock is taken over.
  if ! mkdir "$NBASE/.lock" 2>/dev/null; then
    local op; op="$(rfile "$NBASE/.lock/pid")"
    if [[ "$op" =~ ^[0-9]+$ ]] && kill -0 "$op" 2>/dev/null; then
      echo "ant nightly: another run (pid $op) holds the lock -- it writes this night's report; this one writes nothing"; return 3
    fi
    rm -rf "$NBASE/.lock"; mkdir "$NBASE/.lock" 2>/dev/null || { echo "ant nightly: cannot take the lock $NBASE/.lock"; return 2; }
  fi
  echo "$$" > "$NBASE/.lock/pid"
  TMPD="$(mktemp -d)" || return 2
  NSNAP="$(cat "$ROOT/.ant/config" 2>/dev/null)"; NSNAP_SET=1
  # Tonight's own earlier record, if this date ran before: a re-run at the
  # same commit is judged against it too (r6 opus M2, L2).
  local prior="" prior_c="" agent_date=""; prior="$(verdict_of "$D" 2>/dev/null)"; prior_c="$(night_commit "$D" "$prior")"
  # A date a fix agent ran for is never GREEN from this runner: its record
  # may be the agent's, and the provisional RED said so (r7 opus M2).
  if [ -f "$dir/FIX-BRIEF.md" ] || git rev-parse -q --verify "refs/heads/nightly-fix/$D" >/dev/null 2>&1; then agent_date=1; fi
  rm -f "$dir/COMMIT"
  load_secrets
  # shellcheck disable=SC2064  # the paths are fixed now
  trap "rm -rf '$TMPD' '$NBASE/.lock'" EXIT

  # The nights before this one that no run wrote: skipped, never silent.
  local last dn g gaps="" unfinished=""
  dn="$(day_of "$D")"
  last="$(nights "$D" | awk -v t="$D" '$0 < t' | tail -1)"
  # With no earlier record, the week before is still looked at for nights
  # that started (an agent can remove the only record there was); only a
  # gap after a recorded night is written as "no run recorded".
  if [ -n "$last" ]; then g=$(( $(day_of "$last") + 1 )); else g=$((dn - 7)); fi
  [ "$g" -ge $((dn - 7)) ] || g=$((dn - 7))
  # Reports that cannot be read (tracked, a symlink, not yours) are not
  # written either: the night says so instead (no-history, below).
  if base_ok; then
    while [ "$g" -lt "$dn" ]; do
      local gd gc0; gd="$(date_of "$g")"
      # A night that started -- its directory holds what a run writes -- and
      # wrote no verdict was killed or crashed: RED, its report kept, never
      # relabelled as a night no run started (r5 opus M1).
      # Its nightly-fix/<date> branch also says it started: an agent that
      # removed the directory and killed the runner (r6 opus M2).
      # A night with a VERDICT of its own is a night, not a gap.
      if [ -f "$NBASE/$gd/VERDICT" ] && [ ! -L "$NBASE/$gd/VERDICT" ]; then g=$((g + 1)); continue; fi
      if { [ -d "$NBASE/$gd" ] && [ ! -L "$NBASE/$gd" ] && [ -n "$(ls -A "$NBASE/$gd" 2>/dev/null)" ]; } ||
         git rev-parse -q --verify "refs/heads/nightly-fix/$gd" >/dev/null 2>&1; then
        [ -d "$NBASE/$gd" ] && [ ! -L "$NBASE/$gd" ] || { rm -rf "${NBASE:?}/$gd"; mkdir -p "$NBASE/$gd"; }
        local how="the run started and did not finish"
        [ -n "$(ls -A "$NBASE/$gd" 2>/dev/null)" ] || how="it ran: its nightly-fix branch exists, its record is gone"
        gc0="$(rfile "$NBASE/$gd/COMMIT" | head -1 | tr -cd '0-9a-f' | cut -c1-12)"
        # No COMMIT left: where its nightly-fix branch left HEAD's line.
        [ -n "$gc0" ] || gc0="$(git merge-base "refs/heads/nightly-fix/$gd" HEAD 2>/dev/null | cut -c1-12)"
        rm -rf "$NBASE/$gd/VERDICT"
        echo "nightly $gd: RED ($how) at ${gc0:-unknown}" > "$NBASE/$gd/VERDICT"
        [ -e "$NBASE/$gd/REPORT.md" ] || { echo "# Nightly $gd"; echo; echo "This night has no verdict of its own ($how). Written by the run of $D."; echo
          echo "nightly $gd: RED ($how) at ${gc0:-unknown}"; } > "$NBASE/$gd/REPORT.md"
        unfinished="${unfinished:+$unfinished, }$gd ($how)"
      elif [ -n "$last" ]; then
        rm -rf "${NBASE:?}/$gd"; mkdir -p "$NBASE/$gd"
        { echo "# Nightly $gd"; echo; echo "No run was recorded this night: the scheduler did not start it, or the host was down. Written by the run of $D."; echo
          echo "nightly $gd: SKIPPED (no run recorded)"; } > "$NBASE/$gd/REPORT.md"
        echo "nightly $gd: SKIPPED (no run recorded)" > "$NBASE/$gd/VERDICT"
        gaps="${gaps:+$gaps, }$gd"
      fi
      g=$((g + 1))
    done
  fi

  # A .ant/nightly.conf that cannot be read is red: nothing ran, and the
  # project has to fix it.
  local all bad="" skip_rerun=0; all="$(entries)" || { bad="$(sed 's/^! //' <<<"$all" | tail -1)"; all=""; }
  # Skip rules: a conflicting job, a checkout that is not HEAD.
  if [ -z "$bad" ]; then
    while IFS=$'\t' read -r k name cmd; do
      [ "$k" = conflict ] || continue
      if run_limited 1 bash -c "$cmd" > "$TMPD/conflict" 2>&1; then
        reason="conflict $name: $(head -1 "$TMPD/conflict" | clean 120)"; break
      fi
    done <<<"$all"
  fi
  if [ -z "$reason" ] && [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    reason="the checkout has uncommitted changes to tracked files -- a night's result would not be HEAD's"
  fi
  local commit; commit="$(git rev-parse -q --verify HEAD || echo none)"
  : > "$dir/body"
  if [ -n "$bad" ]; then
    printf -- '- red: %s\n' "$(clean 300 <<<"$bad")" >> "$dir/body"
    verdict="nightly $D: RED (.ant/nightly.conf: $(clean 200 <<<"${bad#.ant/nightly.conf:}")) at ${commit:0:12}"
  elif [ -n "$reason" ] && [ "$(status_of "$D" "$prior")" = RED ]; then
    # A skip does not replace a verdict: a re-run of a red date that is
    # skipped leaves it RED (r7 opus L3).
    verdict="nightly $D: RED (1 red: skipped-rerun-of-red) at ${prior_c:-unknown}"; skip_rerun=1
    printf -- '- skipped: %s -- the earlier run of this date was RED, which stands\n' "$(clean 300 <<<"$reason")" >> "$dir/body"
  elif [ -n "$reason" ]; then
    verdict="nightly $D: SKIPPED ($(clean 200 <<<"$reason"))"
    printf -- '- skipped: %s\n' "$(clean 300 <<<"$reason")" >> "$dir/body"
  else
    echo "$commit" > "$dir/COMMIT"
    # Layers and replays, in file order, filtered by nightly_layers=.
    local want; want="$(val nightly_layers)"
    { printf '## Layers\n\n| layer | kind | result | seconds | log |\n|---|---|---|---|---|\n'; } >> "$dir/body"
    if [ "$want" != all ]; then
      for name in ${want//,/ }; do
        awk -F'\t' -v n="$name" '$1 == "layer" && $2 == n { f = 1 } END { exit !f }' <<<"$all" ||
          { printf '| %s | ? | red: nightly_layers names it, .ant/nightly.conf has no such layer | 0 | - |\n' "$name" >> "$dir/body"; red="$red $name"; }
      done
    fi
    while IFS=$'\t' read -r k name cmd; do
      case "$k" in layer|replay) ;; *) continue ;; esac
      # nightly_layers= chooses layers; every replay runs every night.
      [ "$want" = all ] || [ "$k" = replay ] || case ",$want," in *",$name,"*) ;; *) continue ;; esac
      # S-nightly-015: a replay can keep its walk beside the report.
      s="$(date +%s)"; run_limited "$(val nightly_layer_timeout_min)" env ANT_NIGHTLY_DIR="$dir" bash -c "$cmd" > "$dir/$name.log" 2>&1; rc=$?; e="$(date +%s)"
      nl=$((nl + 1))
      if [ "$rc" -eq 0 ]; then r=pass; else r="red (rc $rc)"; red="$red $name"; fi
      printf '| %s | %s | %s | %s | %s.log |\n' "$name" "$k" "$r" "$((e - s))" "$name" >> "$dir/body"
    done <<<"$all"
    # Agent walks: changed since the last green night first, then the rotation.
    local green="" gc="" changed="" sel="" cap why
    green="$(for d in $(nights "$D" | awk -v t="$D" '$0 < t' | sort -r); do [ "$(status_of "$d" "$(verdict_of "$d")")" != GREEN ] || { echo "$d"; break; }; done)"
    [ -z "$green" ] || gc="$(rfile "$NBASE/$green/COMMIT" | head -1)"
    if [ -n "$gc" ] && git cat-file -e "$gc^{commit}" 2>/dev/null; then changed="$(git diff --name-only "$gc" HEAD 2>/dev/null)"; else gc=""; fi
    while IFS=$'\t' read -r k name cmd; do
      [ "$k" = walk ] || continue
      local ere; ere="$(awk -F'\t' -v n="$name" '$1 == "walk-paths" && $2 == n { print $3; exit }' <<<"$all")"
      if [ -z "$gc" ]; then why="no green night to diff against"
      elif [ -n "$ere" ] && [ -n "$changed" ] && grep -qE -- "$ere" <<<"$changed" 2>/dev/null; then why="its paths changed since $green"
      elif [ $(( $(printf '%s' "$name" | cksum | cut -d' ' -f1) % 7 )) -eq $((dn % 7)) ]; then why="rotation (every journey weekly)"
      else continue; fi
      sel="$sel$name"$'\t'"$why"$'\t'"$cmd"$'\n'
    done <<<"$all"
    cap="$(val nightly_walk_max)"
    if grep -q . <<<"$sel"; then
      printf '\n## UI walks (agent)\n\n| journey | selected because | result | seconds | log |\n|---|---|---|---|---|\n' >> "$dir/body"
      local over="" prop=""
      while IFS=$'\t' read -r name why cmd; do
        [ -n "$name" ] || continue
        if [ "$nw" -ge "$cap" ]; then over="${over:+$over, }$name"; continue; fi
        s="$(date +%s)"; run_limited "$(val nightly_layer_timeout_min)" bash -c "$cmd" > "$dir/walk-$name.log" 2>&1; rc=$?; e="$(date +%s)"
        nw=$((nw + 1))
        if [ "$rc" -eq 0 ]; then r=pass; prop="${prop:+$prop, }$name"; else r="red (rc $rc)"; red="$red walk:$name"; fi
        printf '| %s | %s | %s | %s | walk-%s.log |\n' "$name" "$why" "$r" "$((e - s))" "$name" >> "$dir/body"
      done <<<"$sel"
      [ -z "$over" ] || printf '\n- left out by the cap (nightly_walk_max=%s): %s\n' "$cap" "$over" >> "$dir/body"
      [ -z "$prop" ] || printf -- '- passed: propose converting into a replay script: %s\n' "$prop" >> "$dir/body"
    fi
    if [ "$((nl + nw))" -eq 0 ] && [ -z "$red" ]; then
      red=" nothing"; printf '\n- red: .ant/nightly.conf names no layer, replay or walk to run -- a night that ran nothing is not green\n' >> "$dir/body"
    fi
    # Reports that are tracked, a symlink or not this user's are not read, so
    # nothing tonight could be compared with: say so, red (r6 opus L5).
    base_ok || { red="$red no-history"; printf '\n- red: the nightly reports are tracked by git, a symlink or not yours -- no earlier night can be read, so none is compared with\n' >> "$dir/body"; }
    # The fix agent first: a branch it moved and may not touch is red too.
    # Reds that only say how the night is kept (no-history, nothing) are not
    # the code's: no fix agent for them (r7 opus L7).
    if [ -n "$red" ] && [ -z "$(tr ' ' '\n' <<<"$red" | grep -vxE '(no-history|nothing)?' )" ]; then
      printf '\n## Fix agent\n\n- not started: tonight%ss only reds are about how the night is kept (%s), not the code\n' "'" "$(clean 100 <<<"$red")" >> "$dir/body"
    elif [ -n "$red" ]; then fix_agent "$D" "$dir" "$red" "$gc" "$all" "$commit"; fi
    # The primary guard (r5 opus M1): a night whose layers pass at the very
    # commit the last night that ran was red at is not green. Something
    # outside the tree changed -- a flake, an agent's write, a setsid child --
    # and the file checks above are only the second line. A new commit
    # (an empty one saying why will do) clears it.
    # The commit a night ran at is read from its VERDICT line ("at <hex>"),
    # which the runner writes from memory, and from COMMIT only when the line
    # names none (r6 opus M1). Tonight's own earlier record counts too.
    if [ -z "$red" ]; then
      local pn="" pl="" pc
      # Tonight's earlier RED counts when it names a commit; one that names
      # none (killed before its layers) falls through to the nights before
      # (r8 opus NIT 2).
      if [ "$(status_of "$D" "$prior")" = RED ] && [ -n "$prior_c" ]; then pn="$D (an earlier run)"; pl="$prior"; pc="$prior_c"
      else
        # SKIPPED and unknown nights are passed over, not stopped at.
        for d in $(nights "$D" | awk -v t="$D" '$0 < t' | sort -r); do
          pl="$(verdict_of "$d")"; pc="$(night_commit "$d" "$pl")"
          [ -z "$pc" ] || { pn="$d"; break; }
        done
      fi
      if [ -n "$pn" ] && [ -n "$pc" ] && [ "${commit:0:${#pc}}" = "$pc" ] && [ "$(status_of "${pn%% *}" "$pl")" = RED ]; then
        red=" unchanged-commit-red-before"
        printf '\n- red: unchanged commit %s, red on %s -- a flake, or something outside the tree changed; a new commit clears it\n' "${commit:0:12}" "$pn" >> "$dir/body"
      fi
    fi
    if [ -z "$red" ] && [ -n "$agent_date" ]; then
      red=" fix-agent-ran-this-date"
      printf '\n- red: a fix agent ran for %s: this runner never sends GREEN for that date (its provisional RED said so); check a later date\n' "$D" >> "$dir/body"
    fi
    if [ -z "$red" ]; then verdict="nightly $D: GREEN ($nl layers, $nw walks) at ${commit:0:12}"
    else verdict="nightly $D: RED ($(wc -w <<<"$red" | tr -d ' ') red:$(clean 200 <<<"$red")) at ${commit:0:12}"
    fi
  fi
  local sk=0 before st msg extra=""
  st="$(status_of "$D" "$verdict")"
  before="$(skipped_in_a_row "$D" before)"
  if [ "$st" = SKIPPED ]; then sk=$((before + 1)); [ "$sk" -lt 2 ] || verdict="$verdict -- ESCALATED: $sk nights skipped in a row"
  # Nights no run wrote are skipped nights too: they are sent with this one,
  # and two of them in a row escalate though tonight ran (review r1, sonnet M2).
  elif [ -n "$gaps" ]; then
    extra=" -- no run recorded on $gaps"; [ "$before" -lt 2 ] || extra="$extra -- ESCALATED: $before nights skipped in a row"
  fi
  # Each with how it is known: "the run started and did not finish", or "it
  # ran: its nightly-fix branch exists, its record is gone" (r8 opus L5).
  [ -z "$unfinished" ] || extra="$extra -- RED with no verdict of its own: $unfinished"
  # Notify: red, skipped and escalated nights; green ones too with notify_on=always.
  local ch out=""
  if [ "$st" = GREEN ] && [ -z "$extra" ] && [ "$(val nightly_notify_on)" != always ]; then
    out="- not sent: a green night (nightly_notify_on=red)"
  fi
  # A skipped re-run of a date already RED changes nothing that was sent: no
  # new message for each re-run (r8 sonnet L4). Gaps and escalations still go.
  if [ -z "$out" ] && [ -z "$extra" ] && [ "$skip_rerun" = 1 ]; then
    out="- not sent: a skipped re-run of a date already RED (its RED stands)"
  fi
  if [ -z "$out" ]; then
    msg="[$(basename "$ROOT" | clean 60)] $verdict$extra"
    for ch in $(val nightly_notify | tr ',' ' '); do
      out="$out$(notify_one "$ch" "$msg" | sed 's/^/- /')"$'\n'
    done
  fi
  # Tonight's directory, as the runner left it: a fix agent may have removed
  # it, made it read-only, or put a directory where a file goes.
  [ -d "$dir" ] && [ ! -L "$dir" ] || { rm -rf "$dir"; mkdir -p "$dir"; }
  chmod u+rwx "$dir" 2>/dev/null
  # Removed first, whatever they are now: a mode or a type the agent set
  # cannot block the night's own record (r6 opus M1).
  rm -rf "${dir:?}/REPORT.md" "${dir:?}/VERDICT"
  [ -f "$dir/body" ] || : > "$dir/body"
  {
    echo "# Nightly $D"; echo
    echo "- commit: $commit ($(git log -1 --format=%s 2>/dev/null | clean 100))"
    echo "- ran: $start -> $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "- settings: layers=$(val nightly_layers); notify=$(val nightly_notify) on $(val nightly_notify_on); fix=$(val nightly_fix); merge=nobody"
    [ -z "$extra" ] || echo "- before tonight:${extra#" --"}"
    echo; cat "$dir/body"
    echo; echo "## Notifications"; echo; printf '%s\n' "${out:-- none}" | grep .
    echo; echo "$verdict"
  } > "$dir/REPORT.md" || echo "ant nightly: could not write $dir/REPORT.md" >&2
  rm -f "$dir/body"
  echo "$verdict" > "$dir/VERDICT" || { echo "ant nightly: could not write $dir/VERDICT -- this night has no record" >&2; return 2; }
  echo "  report: ${dir#"$ROOT"/}/REPORT.md"
  echo "$verdict"
  case "$st" in GREEN) return 0 ;; RED) return 1 ;; *) return 3 ;; esac
}

# A command under timeout(1), or gtimeout, when one is here; unbounded otherwise.
tmo() {  # <seconds> <command...>
  if command -v timeout >/dev/null 2>&1; then timeout "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$@"
  else shift; "$@"; fi
}
# What the fix agent may not change, as lines: every ref but its own
# nightly-fix/* (tags and remote-tracking refs too), HEAD, every remote's
# branches and tags as the remote has them -- "remote <r> unreadable" when it
# cannot be read, never an empty answer (review r2, opus M1) -- and the
# checkout's tracked state and configs. Files it writes into the checkout are
# found by mtime (fix_touched). Detection, not prevention: the agent runs as
# the user and can do anything the user can (references/nightly.md).
fix_state() {  # <date>
  local r out cd
  # Its own branch only: another night's nightly-fix/* may be under review.
  git for-each-ref --format='%(refname) %(objectname)' | grep -vE "^refs/(heads|remotes/[^/]+)/nightly-fix/$1 "
  echo "HEAD $(git symbolic-ref -q HEAD || git rev-parse HEAD)"
  for r in $(git remote); do
    if out="$(GIT_TERMINAL_PROMPT=0 tmo 30 git ls-remote "$r" 2>/dev/null)"; then
      [ -z "$out" ] || awk -v r="$r" -v b="refs/heads/nightly-fix/$1" '$2 != b { print "remote " r " " $2 " " $1 }' <<<"$out"
    else echo "remote $r unreadable"; fi
  done
  echo "worktree $(git status --porcelain --untracked-files=no | git hash-object --stdin)"
  echo "config $(cat .ant/config .ant/nightly.conf 2>/dev/null | git hash-object --stdin)"
  # The repository's git config, read as keys: push -u of its own branch
  # records an upstream (branch.nightly-fix/<date>.*), which is allowed.
  cd="$(git rev-parse --git-common-dir 2>/dev/null)"
  echo "git-config $(git config --file "$cd/config" --list 2>/dev/null | grep -v "^branch\.nightly-fix/$1\." | git hash-object --stdin)"
}
# A path for find -path, matched literally: find takes a glob (r4 sonnet).
glob_lit() { printf '%s' "$1" | sed 's/[][*?\\]/\\&/g'; }
# A directory's physical path (".", "..", "//" and symlinks resolved), or the
# text cleaned of "//" and a trailing "/" when it does not exist.
phys() { (cd "$1" 2>/dev/null && pwd -P) || printf '%s' "$1" | sed 's|//*|/|g; s|\(.\)/$|\1|'; }
# What changed in the checkout while the agent ran, by change time (ctime,
# which a same-user process cannot set back) against <ref>, a file whose
# mtime is the start time the runner held in memory (r4 opus M1): tracked,
# untracked and ignored files, .ant/work and the logs included (the logs
# also when logs_dir= is outside the checkout), the checkout directory itself
# (a file deleted at its top shows there), and the repository's git hooks.
# Left out: .git (refs and config are compared as state), the runner's own
# temp directories (TMPDIR may be inside the checkout), and what the agent is
# told to write or the runner writes meanwhile -- tonight's directory entry,
# FIX-REPORT.md and the fix log (r4 opus M3). Paths are compared physically
# on both sides (r5 sonnet M1). Paths through ENVIRON: awk -v expands "\".
fix_touched() {  # <ref> <tonight's dir> <fix log name> <runner dirs to leave out...>
  local ref="$1" d l="$3" rp lg cd x
  rp="$(phys "$ROOT")"; d="$(phys "$2")"; lg="$(phys "$(logs_abs)")"
  shift 3
  local -a skip=(-path "$(glob_lit "$rp")/.git")
  for x in "$@"; do skip+=(-o -path "$(glob_lit "$(phys "$x")")"); done
  { find "$rp" \( "${skip[@]}" \) -prune -o -cnewer "$ref" -print 2>/dev/null
    case "$lg/" in "$rp"/*) ;; *) find "$lg" \( "${skip[@]}" \) -prune -o -cnewer "$ref" -print 2>/dev/null ;; esac
    cd="$(git rev-parse --git-common-dir 2>/dev/null)"
    [ -z "$cd" ] || find "$(phys "$cd")/hooks" -cnewer "$ref" 2>/dev/null
  } | FT_R="$rp" FT_D="$d" FT_L="$l" awk 'BEGIN { r = ENVIRON["FT_R"]; d = ENVIRON["FT_D"]; l = ENVIRON["FT_L"] }
      $0 == d || $0 == d "/FIX-REPORT.md" || $0 == d "/" l { next }
      $0 == r { print "file ."; next } index($0, r "/") == 1 { print "file " substr($0, length(r) + 2); next } { print "file " $0 }'
}
# The agent in a process group of its own, under a time limit the runner
# keeps itself (timeout(1) would move it into a group of timeout's), so what
# it leaves running is found, named and stopped (r4 opus M2). A child that
# calls setsid or setpgid -- `set -m` in its command is enough -- leaves the
# group: detection, not containment. A TERM, INT, HUP or QUIT to the runner
# stops the agent's group too (r5 opus L1).
# Prints "<rc> <what was left running, or nothing>".
group_live() {  # <pgid> -- its members that are not zombies, "pid comm", or nothing
  if ps -eo pgid= -o stat= -o pid= -o comm= >/dev/null 2>&1; then
    ps -eo pgid= -o stat= -o pid= -o comm= 2>/dev/null | awk -v g="$1" '$1 == g && $2 !~ /^Z/ { printf "%s%s %s", (n++ ? ", " : ""), $3, $4 }'
  elif kill -0 -- "-$1" 2>/dev/null; then echo "unknown"; fi
}
run_agent() {  # <minutes> <log> <command...>
  local m="$1" log="$2" ap="" tp="" rc left="" n=0
  shift 2
  # Set before the fork, so no signal finds the agent without it (r6 NIT).
  trap '[ -z "$ap" ] || kill -TERM -- "-$ap" 2>/dev/null; [ -z "$tp" ] || kill -TERM "$tp" 2>/dev/null; sleep 1; [ -z "$ap" ] || kill -KILL -- "-$ap" 2>/dev/null; exit 143' TERM INT HUP QUIT
  set -m
  ( exec < /dev/null > "$log" 2>&1; gate_env_run "$@" ) & ap=$!
  set +m
  ( sleep $((m * 60)) & s=$!; trap 'kill "$s" 2>/dev/null; exit 0' TERM; wait "$s"
    kill -TERM -- "-$ap" 2>/dev/null; sleep 5; kill -KILL -- "-$ap" 2>/dev/null ) > /dev/null 2>&1 & tp=$!
  wait "$ap"; rc=$?
  kill -TERM "$tp" 2>/dev/null; wait "$tp" 2>/dev/null
  # Its group outlives it only through what it left running; zombies do not
  # count (a PID 1 that does not reap them is not the agent's doing).
  while [ -n "$(group_live "$ap")" ] && [ "$n" -lt 3 ]; do sleep 0.2; n=$((n + 1)); done
  left="$(group_live "$ap" | LC_ALL=C tr -cd '[:alnum:] ,._/-' | cut -c1-200)"
  if [ -n "$left" ]; then kill -TERM -- "-$ap" 2>/dev/null; sleep 1; kill -KILL -- "-$ap" 2>/dev/null; fi
  trap - TERM INT HUP QUIT
  echo "$rc $left"
}
fix_agent() {  # <date> <dir> <red names> <last green commit> <entries> <commit>
  local D="$1" dir="$2" fx cmd cap_t cap_u before after moved="" br="nightly-fix/$1" rc wt wtb unread touched="" tamper="" t0 ref out left body o
  printf '\n## Fix agent\n\n' >> "$dir/body"
  if [ "$(val nightly_fix)" != on ]; then echo "- off (nightly_fix=off)" >> "$dir/body"; return 0; fi
  cap_t="$(val nightly_fix_cap_tokens)" cap_u="$(val nightly_fix_cap_usd)"
  if [ "$cap_t" = none ] && [ "$cap_u" = none ]; then
    echo "- not started: nightly_fix=on needs a per-night cap (nightly_fix_cap_tokens= or nightly_fix_cap_usd=)" >> "$dir/body"; return 0; fi
  fx="$(awk -F'\t' '$1 == "fix" { print $2; exit }' <<<"$5")"
  cmd="$(awk -F'\t' '$1 == "fix" { print $3; exit }' <<<"$5")"
  [ -n "$cmd" ] || { echo "- not started: .ant/nightly.conf names no fix command" >> "$dir/body"; return 0; }
  # The guarantee (operator 2026-11-28/29): tonight's RED leaves the machine
  # before the agent starts, through a channel the agent cannot retract
  # (QUALIFY). Without one it does not start; when none took the RED, it does
  # not start either. The local record and the checks below are second lines
  # a same-user agent can reach (references/nightly.md, "What no check here closes").
  local ext ch sent="" outs=""
  ext="$(ext_of "$(val nightly_notify)")"
  if [ -z "$(qual_of "$(val nightly_notify)")" ]; then
    echo "- not started: the fix agent runs only with an external notification channel that cannot be retracted -- slack or email (or other, on your word); nightly_notify=$(val nightly_notify) has none (Telegram, ntfy and Discord messages can be deleted with what the secrets file holds)" >> "$dir/body"
    red="$red fix-agent-not-started"; return 0
  fi
  local pv; pv="nightly $D: RED ($(( $(wc -w <<<"$3") + 1 )) red:$(clean 200 <<<"$3") fix-agent-unfinished) at ${6:0:12} -- the run did not finish: the fix agent was running"
  for ch in $ext; do
    # Self-sufficient: no later message can make this night green (r7 opus M2).
    o="$(notify_one "$ch" "[$(basename "$ROOT" | clean 60)] nightly $D: RED ($(wc -w <<<"$3" | tr -d ' ') red:$(clean 200 <<<"$3")) at ${6:0:12} -- its layers failed and the fix agent is starting; this night stays RED: this runner never sends GREEN for a night the fix agent ran -- a GREEN for $D at ${6:0:12} is not from it")"
    outs="${outs:+$outs; }$o"
    # Only a channel that cannot be retracted counts as sent.
    case " $QUALIFY " in *" $ch "*) case "$o" in "$ch: sent") sent="${sent:+$sent, }$ch" ;; esac ;; esac
  done
  if [ -z "$sent" ]; then
    echo "- not started: the RED could not be sent before it through a channel that cannot be retracted (slack, email or other): $(clean 200 <<<"$outs") -- curl reads no ~/.curlrc: a proxy goes in the crontab's https_proxy" >> "$dir/body"
    red="$red fix-agent-not-started"; return 0
  fi
  echo "- sent before it started: $(clean 300 <<<"$outs")" >> "$dir/body"
  # Its own worktree on its own branch: the checkout is the nightly's, not the
  # agent's workspace, and a file it writes there cannot change the next night.
  # A directory of its own, not inside the runner's $TMPD: the settings
  # snapshot and the mtime marker live there (review r3, opus M1).
  wtb="$(mktemp -d)" || { echo "- not started: no temp directory for its worktree" >> "$dir/body"; red="$red fix-agent-not-started"; return 0; }
  wt="$wtb/worktree"
  # A night killed while its agent ran left its worktree registered (r3
  # sonnet L3): that registration alone is removed -- the user's other
  # worktrees, a disk not mounted now among them, are left (r4 sonnet).
  git worktree list --porcelain 2>/dev/null | awk -v b="refs/heads/$br" '/^worktree / { w = substr($0, 10) } $0 == "branch " b { print w }' |
    while IFS= read -r o; do [ -e "$o" ] || git worktree remove --force "$o" >/dev/null 2>&1 || :; done
  if git rev-parse -q --verify "refs/heads/$br" >/dev/null; then git worktree add -q "$wt" "$br" >/dev/null 2>&1
  else git worktree add -q -b "$br" "$wt" HEAD >/dev/null 2>&1; fi || {
    echo "- not started: git worktree add for $br failed" >> "$dir/body"; red="$red fix-agent-not-started"; rm -rf "$wtb"; return 0; }
  {
    echo "# Nightly fix brief $D"; echo
    echo "Red tonight:$3. Logs: $dir/<layer>.log."
    echo "Last green night's commit: ${4:-none} -- bisect with git bisect start HEAD ${4:-<good>} and the red layer's command as the run script."
    echo "You run in a worktree of your own on branch $br: work and commit only there. Merge nothing, push nothing but $br: nobody merges automatically. Do not touch the checkout at $ROOT."
    echo "Per-night cap: tokens ${cap_t}, US\$ ${cap_u}. Stop at the cap and say where you stopped."
    echo "Write what you found and did to $dir/FIX-REPORT.md."
  } > "$dir/FIX-BRIEF.md"
  before="$(fix_state "$D")"
  # The files that decide where messages go, as they were before the agent.
  local sh_before; sh_before="$(fhash "$SECRETS") $(fhash "${HOME:-/nonexistent}/.curlrc")"
  # The report so far is held in memory while the agent runs and written
  # back after: the agent cannot rewrite it (r4 opus M3).
  body="$(cat "$dir/body"; echo x)"
  # Tonight's record on disk, written before the agent starts: RED, as the
  # night is -- a second line: the agent can rewrite it (r5 opus M1, r6 M2).
  { echo "# Nightly $D"; echo; printf '%s' "${body%x}"; echo; echo "- the fix agent is running; this report is replaced when the run finishes"; echo; echo "$pv"; } > "$dir/REPORT.md"
  echo "$pv" > "$dir/VERDICT"
  # The start time is held in memory, a second after the runner's last write,
  # and the agent starts only once the clock is past it: on a filesystem with
  # one-second timestamps its first write is still newer (r5 opus L3).
  # The reference's directory is made now, before t0, so making it changes
  # nothing the check reads (a TMPDIR inside the checkout, r6 opus L4).
  local refd; refd="$(mktemp -d)" || refd=""
  sleep 1; t0="$(date +%s)"
  while [ "$(date +%s)" -le "$t0" ]; do sleep 0.1; done
  out="$(cd "$wt" && run_agent "$(val nightly_fix_timeout_min)" "$dir/fix-$fx.log" env ANT_NIGHTLY_BRIEF="$dir/FIX-BRIEF.md" ANT_NIGHTLY_REPORT="$dir/FIX-REPORT.md" \
    ANT_NIGHTLY_BRANCH="$br" ANT_NIGHTLY_CAP_TOKENS="$cap_t" ANT_NIGHTLY_CAP_USD="$cap_u" bash -c "$cmd")"
  rc="${out%% *}" left="${out#* }"; [ "$left" != "$out" ] || left=""
  [ -z "$left" ] || tamper="processes it left running (stopped: $left)"
  after="$(fix_state "$D")"
  # The reference for "changed since t0" is made now, in a directory the agent
  # never saw, from the time in memory.
  # UTC on both sides: a local time is ambiguous in the autumn DST hour (r5 opus L2).
  ref="${refd:-/nonexistent}/ref"
  TZ=UTC0 touch -t "$(TZ=UTC0 date -d "@$t0" +%Y%m%d%H%M.%S 2>/dev/null || TZ=UTC0 date -r "$t0" +%Y%m%d%H%M.%S)" "$ref" 2>/dev/null ||
    { tamper="${tamper:+$tamper, }the checkout check (no reference time)"; }
  # A find without -cnewer (BusyBox) would check nothing, silently: probed,
  # and red when it cannot (r5 opus M2).
  if ! find "$ref" -prune -cnewer "$ref" >/dev/null 2>&1; then
    tamper="${tamper:+$tamper, }the checkout check (this find has no -cnewer: nothing was checked)"
  else touched="$(fix_touched "$ref" "$dir" "fix-$fx.log" "$wtb" "$(dirname "$ref")" | sort -u | head -20)"; fi
  [ -z "$refd" ] || rm -rf "$refd"
  # Tonight's directory as the agent left it: removed, read-only, a symlink,
  # or VERDICT / REPORT.md made something else -- put right, and named.
  local dbad=""
  if [ ! -d "$dir" ] || [ -L "$dir" ]; then dbad=removed; rm -rf "$dir"; mkdir -p "$dir"
  elif [ ! -w "$dir" ] || [ ! -x "$dir" ]; then dbad="made read-only"; chmod u+rwx "$dir"; fi
  for o in VERDICT REPORT.md; do
    [ ! -e "$dir/$o" ] || { [ -f "$dir/$o" ] && [ ! -L "$dir/$o" ]; } || { dbad="${dbad:+$dbad, }$o replaced"; rm -rf "${dir:?}/$o"; }
  done
  [ -z "$dbad" ] || tamper="${tamper:+$tamper, }tonight's report directory ($dbad)"
  # The notification secrets and ~/.curlrc: tonight's sends use the copy read
  # at the start, but a change is named -- the next night reads the file.
  local sh_after; sh_after="$(fhash "$SECRETS") $(fhash "${HOME:-/nonexistent}/.curlrc")"
  local nchg=""
  [ "${sh_before%% *}" = "${sh_after%% *}" ] || { tamper="${tamper:+$tamper, }the notification secrets file (changed)"; nchg=1; }
  [ "${sh_before#* }" = "${sh_after#* }" ] || { tamper="${tamper:+$tamper, }~/.curlrc (changed)"; nchg=1; }
  # COMMIT, which the next night may read, is written again from memory.
  local cm="(not a regular file)"
  if [ -f "$dir/COMMIT" ] && [ ! -L "$dir/COMMIT" ]; then cm="$(rfile "$dir/COMMIT")"; fi
  rm -rf "${dir:?}/COMMIT"; echo "$6" > "$dir/COMMIT"
  [ "$cm" = "$6" ] || tamper="${tamper:+$tamper, }tonight's COMMIT (removed or changed)"
  rm -f "$dir/body"; printf '%s' "${body%x}" > "$dir/body"
  # The runner's temp directory removed: say so, and make it again.
  [ -d "$TMPD" ] || { mkdir -p "$TMPD"; tamper="${tamper:+$tamper, }the runner's temp directory (removed)"; }
  git worktree remove --force "$wt" >/dev/null 2>&1; rm -rf "$wtb"
  # A remote that could not be read at either end went unchecked: said, and red.
  unread="$(printf '%s\n%s\n' "$before" "$after" | sed -n 's/^remote \([^ ]*\) unreadable$/\1/p' | sort -u | paste -sd, -)"
  moved="$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | sed -n 's/^[<>] //p' |
    awk -v u=",$unread," '$1 == "remote" { if (index(u, "," $2 ",")) next; print $1 " " $2 " " $3; next } { print $1 }' | sort -u)"
  moved="$(printf '%s\n%s\n%s\n' "$moved" "$touched" "${tamper:+$tamper}" | grep . | sort -u | paste -sd, -)"
  echo "- ran $fx in its own worktree on $br (rc $rc, log fix-$fx.log, brief FIX-BRIEF.md)" >> "$dir/body"
  if git rev-parse -q --verify "refs/heads/$br" >/dev/null; then
    echo "- branch $br at $(git rev-parse --short "refs/heads/$br") -- review it and merge by hand; nobody merges automatically" >> "$dir/body"
  else echo "- no branch $br" >> "$dir/body"; fi
  [ -z "$unread" ] || { echo "- red: remote $unread could not be read before or after the fix agent ran -- its branches and tags went unchecked" >> "$dir/body"; red="$red fix-agent-remote-unchecked"; }
  # Moved while it ran: by the agent, or by anyone else in that window.
  [ -z "$moved" ] || { echo "- red: what the fix agent may not touch changed while it ran (by it, or by someone else): $(clean 300 <<<"$moved")" >> "$dir/body"; red="$red fix-agent-moved-refs"; }
  # A red of its own, so the message itself says it (r8 opus NIT 1): check the
  # channel and rotate those credentials before the next night, which reads
  # the files as they are then.
  # From the comparison itself, not the tamper text: that also carries the
  # names of processes the agent left, which it chooses (review A r1, opus N4).
  [ -z "$nchg" ] || { echo "- red: a file that decides where messages go changed while the fix agent ran -- check the channel and rotate its credentials before the next night" >> "$dir/body"; red="$red fix-agent-changed-notify"; }
  return 0
}

# ---------------------------------------------------------------- commands
cmd="${1:-}"
[ $# -gt 0 ] && shift
case "$cmd" in
  status)
    st="$(state)"
    echo "nightly: $st"
    [ "$st" != unconfigured ] || echo "  unconfigured -- the skill asks the user first (references/nightly.md), then ant nightly set"
    for k in $KEYS; do printf '  %s=%s\n' "$k" "$(val "$k")"; done
    if all="$(entries)"; then
      for k in layer replay walk conflict fix; do
        printf '  %s: %s\n' "$k" "$(awk -F'\t' -v k="$k" '$1 == k { printf "%s%s", (n++ ? ", " : ""), $2 } END { if (!n) printf "none" }' <<<"$all")"
      done
    else echo "  ${all#! }"; fi
    last=""
    while IFS= read -r d; do [ -n "$d" ] || continue; last="$d $(status_of "$d" "$(verdict_of "$d")")"; echo "  $last"; done < <(nights | tail -7)
    t="$(nights | tail -1)"
    [ -z "$t" ] || echo "  skipped in a row: $(skipped_in_a_row "$t")"
    echo "ant nightly status: $st -- last: ${last:-none}"
    exit 0 ;;
  set)
    [ $# -gt 0 ] || { echo "ant nightly set <key>=<value>..." >&2; exit 2; }
    for a in "$@"; do
      k="${a%%=*}" v="${a#*=}"
      [ "$k" != "$a" ] || { echo "ant nightly set: '$a' is not key=value" >&2; exit 2; }
      case " $KEYS " in *" $k "*) ;; *) echo "ant nightly set: '$k' is not a nightly setting ($KEYS)" >&2; exit 2 ;; esac
      valid "$k" "$v" || { echo "ant nightly set: '$v' is not a valid $k" >&2; exit 2; }
    done
    # The values this call leaves: a repeated key's last one wins, as in
    # conf_set; a key not named keeps its stored value (r8 opus L3).
    fx="" ct="" cu="" nn="" nt=""
    for a in "$@"; do case "${a%%=*}" in nightly) nt="${a#*=}" ;; nightly_fix) fx="${a#*=}" ;; nightly_fix_cap_tokens) ct=1 ;; nightly_fix_cap_usd) cu=1 ;; nightly_notify) nn="${a#*=}" ;; esac; done
    # nightly=on turns a stored fix agent back on, so it touches it too.
    touch_fix="$fx$nn$ct$cu$nt" touch_ch="$nn$nt"
    # Turning off: this call's last nightly= is off, or the fix agent it
    # leaves is off. A module merely stored off is still checked, so the
    # refusal comes now and not at the next nightly=on.
    turn_off=""; [ "$nt" = off ] && turn_off=1
    # The channels this call names, or turns back on with nightly=, need their
    # keys in the secrets file now (r7 opus L6) -- unless the call turns the
    # module off: turning off is always accepted.
    if [ -n "$touch_ch" ] && [ -z "$turn_off" ]; then
      [ -n "$nn" ] || nn="$(val nightly_notify)"
      for c in $(ext_of "$nn"); do
        for k in $(keys_of "$c"); do
          secrets_ok && secret_set "$k" || { echo "ant nightly set: nightly_notify=$nn -- $c needs $k in ~/.claude/ant-mode/secrets (yours, mode 600; not blank, not only a comment); add it first" >&2; exit 2; }
        done
      done
    fi
    # The fix agent only with an external channel that cannot be retracted
    # (operator 2026-11-28/29/30): its RED is sent there before it starts.
    # Checked on what the settings will be, and only when this call touches
    # them; a call that leaves nightly or the fix agent off is always taken.
    [ -n "$fx" ] || fx="$(val nightly_fix)"; [ -n "$nn" ] || nn="$(val nightly_notify)"
    off="$turn_off"; [ "$fx" != off ] || off=1
    if [ -z "$off" ] && [ -n "$touch_fix" ] && [ "$fx" = on ] && [ -z "$(qual_of "$nn")" ]; then
      echo "ant nightly set: nightly_fix=on needs an external notification channel that cannot be retracted -- slack or email (or other, on your word): tonight's RED is sent there before the agent starts; Telegram, ntfy and Discord may be added and get everything, but what they sent can be deleted with the token or webhook in the secrets file (a Discord webhook deletes a message whose id it guesses), and session-start and the files on disk are within the agent's reach" >&2; exit 2
    fi
    if [ -z "$off" ] && [ -n "$touch_fix" ] && [ "$fx" = on ] && [ -z "$ct$cu" ] && [ "$(val nightly_fix_cap_tokens)" = none ] && [ "$(val nightly_fix_cap_usd)" = none ]; then
      echo "ant nightly set: nightly_fix=on needs a per-night cap -- nightly_fix_cap_tokens= or nightly_fix_cap_usd=" >&2; exit 2
    fi
    for a in "$@"; do conf_set "${a%%=*}" "${a#*=}"; done
    echo "ant nightly set: wrote $# setting(s) to .ant/config"
    exit 0 ;;
  schedule)
    [ "$(state)" = on ] || { echo "ant nightly schedule: nightly is $(state) -- nothing to schedule"; exit 2; }
    t="$(val nightly_time)"
    case "$ROOT$ANT_HOME$NBASE" in *"'"*) echo "ant nightly schedule: a path holds a quote -- write the line by hand"; exit 2 ;; esac
    echo "$((10#${t#*:})) $((10#${t%%:*})) * * * cd '$ROOT' && '$ANT_HOME/bin/ant' nightly run >> '$NBASE/cron.log' 2>&1"
    echo "ant nightly schedule: add the line above with crontab -e (nothing installed)"
    exit 0 ;;
  line)
    [ "$(state)" = on ] || exit 0
    case ",$(val nightly_notify)," in *,session-start,*) ;; *) exit 0 ;; esac
    # Only the parsed shape -- a date, an outcome word, a count -- reaches the
    # session: never the reason text, which a repo's own commands wrote.
    t="$(nights | tail -1)"
    if [ -z "$t" ]; then echo "nightly: no night has run yet (ant nightly status)"; exit 0; fi
    l="$(verdict_of "$t")"; s="$(status_of "$t" "$l")"
    n=""; [ "$s" != RED ] || n="$(sed -nE "s/^nightly $t: RED \(([0-9]{1,4}) red.*/ \1 red/p" <<<"$l")"
    if [ $(( $(day_of "$TODAY") - $(day_of "$t") )) -gt 1 ]; then echo "nightly: no report since $t -- last: $s$n (ant nightly status)"
    elif [ "$s" != GREEN ]; then echo "nightly: $t $s$n -- ant nightly status"; fi
    exit 0 ;;
  run)
    D="$(date +%Y-%m-%d)"
    while [ $# -gt 0 ]; do
      case "$1" in
        --date) D="${2:-}"; shift 2 || shift ;;
        *) echo "ant nightly run [--date YYYY-MM-DD]" >&2; exit 2 ;;
      esac
    done
    valid_date "$D" || { echo "ant nightly run: '$D' is not a date (YYYY-MM-DD)" >&2; exit 2; }
    st="$(state)"
    case "$st" in
      unconfigured) echo "ant nightly: unconfigured -- the skill asks the user first (references/nightly.md); nothing run"; exit 2 ;;
      off) echo "ant nightly: off (nightly=off in .ant/config) -- nothing run"; exit 0 ;;
    esac
    if conf_has nightly_merge && [ "$(conf nightly_merge | tr -d '\r')" != nobody ]; then
      echo "ant nightly: nightly_merge= may only be nobody -- nothing run"; exit 2
    fi
    run_night "$D"; exit $? ;;
  *) sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
