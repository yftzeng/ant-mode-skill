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

NCONF="$ROOT/.ant/nightly.conf"
# A run reads its settings once, from a copy taken before any project command
# runs: a layer or the fix agent that rewrites .ant/config cannot change how
# its own night is reported (review r1, opus M2).
NSNAP=""
conf() { local f="${NSNAP:-$ROOT/.ant/config}"; [ -f "$f" ] || return 0; sed -n "s/^$1=//p" "$f" | head -1; }
conf_has() { local f="${NSNAP:-$ROOT/.ant/config}"; [ -f "$f" ] && grep -q "^$1=" "$f"; }
KEYS="nightly nightly_time nightly_layers nightly_notify nightly_notify_on nightly_fix nightly_fix_cap_tokens nightly_fix_cap_usd nightly_fix_timeout_min nightly_merge nightly_walk_max nightly_layer_timeout_min"
CHANNELS="none session-start push slack telegram discord email other"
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
secret() { sed -n "s/^$1=//p" "$SECRETS" | head -1 | tr -d '\r'; }
json_str() { LC_ALL=C sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' <<<"$1" | LC_ALL=C tr -d '[:cntrl:]'; }
curl_post() {  # <url> <content type> <body file> -- prints the HTTP code; the URL goes on stdin
  local u="$1"
  case "$u" in https://*) ;; *) echo "not-https"; return 1 ;; esac
  u="$(sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' <<<"$u")"
  printf 'url = "%s"\n' "$u" | curl -sS --max-time 20 -o /dev/null -w '%{http_code}' -K - \
    -H "Content-Type: $2" --data-binary @"$3" 2>/dev/null
}
notify_one() {  # <channel> <message> -> "<channel>: <outcome>"
  local ch="$1" msg="$2" b="$TMPD/body" code rc u t
  case "$ch" in
    none) return 0 ;;
    session-start) echo "session-start: shown at the next session start"; return 0 ;;
  esac
  secrets_ok || { echo "$ch: not sent -- ~/.claude/ant-mode/secrets is missing, a symlink, another user's, or readable by others"; return 0; }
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
      u="$(secret EMAIL_TO)"
      [ -n "$u" ] || { echo "email: not sent -- EMAIL_TO is not in the secrets file"; return 0; }
      if command -v mail >/dev/null 2>&1; then printf '%s\n' "$msg" | mail -s "$(cut -c1-120 <<<"$msg")" "$u" >/dev/null 2>&1; rc=$?
      elif command -v sendmail >/dev/null 2>&1; then printf 'To: %s\nSubject: %s\n\n%s\n' "$u" "$(cut -c1-120 <<<"$msg")" "$msg" | sendmail -t >/dev/null 2>&1; rc=$?
      else echo "email: not sent -- neither mail nor sendmail is installed"; return 0; fi
      if [ "$rc" -eq 0 ]; then echo "email: sent"; else echo "email: failed (rc $rc)"; fi
      return 0 ;;
    other)
      u="$(secret OTHER_NOTIFY_CMD)"
      [ -n "$u" ] || { echo "other: not sent -- OTHER_NOTIFY_CMD is not in the secrets file"; return 0; }
      # From a mode-600 file, never argv: another user can read /proc/<pid>/cmdline.
      ( umask 077; printf '%s\n' "$u" > "$TMPD/notify.sh" )
      printf '%s\n' "$msg" | run_limited_in 1 bash "$TMPD/notify.sh" >/dev/null 2>&1; rc=$?; rm -f "$TMPD/notify.sh"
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
    local op; op="$(cat "$NBASE/.lock/pid" 2>/dev/null)"
    if [[ "$op" =~ ^[0-9]+$ ]] && kill -0 "$op" 2>/dev/null; then
      echo "ant nightly: another run (pid $op) holds the lock -- it writes this night's report; this one writes nothing"; return 3
    fi
    rm -rf "$NBASE/.lock"; mkdir "$NBASE/.lock" 2>/dev/null || { echo "ant nightly: cannot take the lock $NBASE/.lock"; return 2; }
  fi
  echo "$$" > "$NBASE/.lock/pid"
  TMPD="$(mktemp -d)" || return 2
  [ ! -f "$ROOT/.ant/config" ] || { cp "$ROOT/.ant/config" "$TMPD/config" && NSNAP="$TMPD/config"; }
  # shellcheck disable=SC2064  # the paths are fixed now
  trap "rm -rf '$TMPD' '$NBASE/.lock'" EXIT

  # The nights before this one that no run wrote: skipped, never silent.
  local last dn g gaps=""
  dn="$(day_of "$D")"
  last="$(nights "$D" | awk -v t="$D" '$0 < t' | tail -1)"
  if [ -n "$last" ]; then
    g=$(( $(day_of "$last") + 1 )); [ "$g" -ge $((dn - 7)) ] || g=$((dn - 7))
    while [ "$g" -lt "$dn" ]; do
      local gd; gd="$(date_of "$g")"
      mkdir -p "$NBASE/$gd"
      { echo "# Nightly $gd"; echo; echo "No run was recorded this night: the scheduler did not start it, or the host was down. Written by the run of $D."; echo
        echo "nightly $gd: SKIPPED (no run recorded)"; } > "$NBASE/$gd/REPORT.md"
      echo "nightly $gd: SKIPPED (no run recorded)" > "$NBASE/$gd/VERDICT"
      gaps="${gaps:+$gaps, }$gd"
      g=$((g + 1))
    done
  fi

  # A .ant/nightly.conf that cannot be read is red: nothing ran, and the
  # project has to fix it.
  local all bad=""; all="$(entries)" || { bad="$(sed 's/^! //' <<<"$all" | tail -1)"; all=""; }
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
      s="$(date +%s)"; run_limited "$(val nightly_layer_timeout_min)" bash -c "$cmd" > "$dir/$name.log" 2>&1; rc=$?; e="$(date +%s)"
      nl=$((nl + 1))
      if [ "$rc" -eq 0 ]; then r=pass; else r="red (rc $rc)"; red="$red $name"; fi
      printf '| %s | %s | %s | %s | %s.log |\n' "$name" "$k" "$r" "$((e - s))" "$name" >> "$dir/body"
    done <<<"$all"
    # Agent walks: changed since the last green night first, then the rotation.
    local green="" gc="" changed="" sel="" cap why
    green="$(for d in $(nights "$D" | awk -v t="$D" '$0 < t' | sort -r); do [ "$(status_of "$d" "$(verdict_of "$d")")" != GREEN ] || { echo "$d"; break; }; done)"
    [ -z "$green" ] || gc="$(head -1 "$NBASE/$green/COMMIT" 2>/dev/null)"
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
    # The fix agent first: a branch it moved and may not touch is red too.
    [ -z "$red" ] || fix_agent "$D" "$dir" "$red" "$gc" "$all"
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
  # Notify: red, skipped and escalated nights; green ones too with notify_on=always.
  local ch out=""
  if [ "$st" = GREEN ] && [ -z "$extra" ] && [ "$(val nightly_notify_on)" != always ]; then
    out="- not sent: a green night (nightly_notify_on=red)"
  fi
  if [ -z "$out" ]; then
    msg="[$(basename "$ROOT" | clean 60)] $verdict$extra"
    for ch in $(val nightly_notify | tr ',' ' '); do
      out="$out$(notify_one "$ch" "$msg" | sed 's/^/- /')"$'\n'
    done
  fi
  {
    echo "# Nightly $D"; echo
    echo "- commit: $commit ($(git log -1 --format=%s 2>/dev/null | clean 100))"
    echo "- ran: $start -> $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "- settings: layers=$(val nightly_layers); notify=$(val nightly_notify) on $(val nightly_notify_on); fix=$(val nightly_fix); merge=nobody"
    [ -z "$extra" ] || echo "- before tonight:${extra#" --"}"
    echo; cat "$dir/body"
    echo; echo "## Notifications"; echo; printf '%s\n' "${out:-- none}" | grep .
    echo; echo "$verdict"
  } > "$dir/REPORT.md"
  rm -f "$dir/body"
  echo "$verdict" > "$dir/VERDICT"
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
  # The runner's own settings snapshot, which the rest of the night reads.
  [ -z "$NSNAP" ] || echo "runner settings $(git hash-object "$NSNAP" 2>/dev/null)"
}
# Files in the checkout -- untracked and ignored ones and .ant/work included,
# only the logs directory left out -- written after <marker>, the checkout
# directory itself (a file copied in with its old mtime, or one deleted, shows
# there), and the repository's git hooks (review r3: opus M2, L1, sonnet N1).
fix_touched() {  # <marker> <logs dir, computed before the agent ran>
  local lg cd
  # find -path takes a glob: the logs path is matched literally (opus L4).
  lg="$(printf '%s' "$2" | sed 's/[][*?\\]/\\&/g')"
  find "$ROOT" \( -path "$ROOT/.git" -o -path "$lg" \) -prune -o -newer "$1" -print 2>/dev/null |
    awk -v r="$ROOT" '$0 == r { print "file ."; next } index($0, r "/") == 1 { print "file " substr($0, length(r) + 2) }'
  cd="$(git rev-parse --git-common-dir 2>/dev/null)"
  [ -z "$cd" ] || find "$cd/hooks" -newer "$1" 2>/dev/null | sed "s|^$ROOT/||; s|^|file |"
}
fix_agent() {  # <date> <dir> <red names> <last green commit> <entries>
  local D="$1" dir="$2" fx cmd cap_t cap_u before after moved="" br="nightly-fix/$1" rc wt wtb unread touched lg snap tamper=""
  printf '\n## Fix agent\n\n' >> "$dir/body"
  if [ "$(val nightly_fix)" != on ]; then echo "- off (nightly_fix=off)" >> "$dir/body"; return 0; fi
  cap_t="$(val nightly_fix_cap_tokens)" cap_u="$(val nightly_fix_cap_usd)"
  if [ "$cap_t" = none ] && [ "$cap_u" = none ]; then
    echo "- not started: nightly_fix=on needs a per-night cap (nightly_fix_cap_tokens= or nightly_fix_cap_usd=)" >> "$dir/body"; return 0; fi
  fx="$(awk -F'\t' '$1 == "fix" { print $2; exit }' <<<"$5")"
  cmd="$(awk -F'\t' '$1 == "fix" { print $3; exit }' <<<"$5")"
  [ -n "$cmd" ] || { echo "- not started: .ant/nightly.conf names no fix command" >> "$dir/body"; return 0; }
  # Its own worktree on its own branch: the checkout is the nightly's, not the
  # agent's workspace, and a file it writes there cannot change the next night.
  # A directory of its own, not inside the runner's $TMPD: the settings
  # snapshot and the mtime marker live there (review r3, opus M1).
  wtb="$(mktemp -d)" || { echo "- not started: no temp directory for its worktree" >> "$dir/body"; red="$red fix-agent-not-started"; return 0; }
  wt="$wtb/worktree"
  # A night killed while its agent ran left its worktree registered (sonnet L3).
  git worktree prune >/dev/null 2>&1 || :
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
  # What the checks read is fixed before the agent starts: the logs path and a
  # copy of the settings snapshot in memory.
  lg="$(logs_abs)"; snap="$(cat "$NSNAP" 2>/dev/null)"
  before="$(fix_state "$D")"
  touch "$TMPD/fix.marker"; sleep 1
  ( cd "$wt" && run_limited "$(val nightly_fix_timeout_min)" env ANT_NIGHTLY_BRIEF="$dir/FIX-BRIEF.md" ANT_NIGHTLY_REPORT="$dir/FIX-REPORT.md" \
    ANT_NIGHTLY_BRANCH="$br" ANT_NIGHTLY_CAP_TOKENS="$cap_t" ANT_NIGHTLY_CAP_USD="$cap_u" bash -c "$cmd" ) > "$dir/fix-$fx.log" 2>&1
  rc=$?
  after="$(fix_state "$D")"
  # A marker it moved to the future, or removed, would hide every write.
  touch "$TMPD/fix.now"
  if [ ! -f "$TMPD/fix.marker" ] || [ "$TMPD/fix.marker" -nt "$TMPD/fix.now" ]; then tamper="the runner's mtime marker"
    touched="file (unknown: the marker was moved)"
  else touched="$(fix_touched "$TMPD/fix.marker" "$lg" | sort -u | head -20)"; fi
  # A settings snapshot it rewrote is put back before anything reads it.
  if [ -n "$NSNAP" ] && [ "$(cat "$NSNAP" 2>/dev/null)" != "$snap" ]; then
    printf '%s\n' "$snap" > "$NSNAP"; tamper="${tamper:+$tamper, }the runner's settings snapshot"; fi
  git worktree remove --force "$wt" >/dev/null 2>&1; git worktree prune >/dev/null 2>&1; rm -rf "$wtb"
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
    fx="" ct="" cu=""
    for a in "$@"; do case "${a%%=*}" in nightly_fix) fx="${a#*=}" ;; nightly_fix_cap_tokens) ct=1 ;; nightly_fix_cap_usd) cu=1 ;; esac; done
    if [ "$fx" = on ] && [ -z "$ct$cu" ] && [ "$(val nightly_fix_cap_tokens)" = none ] && [ "$(val nightly_fix_cap_usd)" = none ]; then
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
