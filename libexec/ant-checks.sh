# shellcheck shell=bash
# Sourced by ant-doctor.sh: the declared checks (.ant/checks.tsv), the
# accepted findings (allow_list_cmd=) and the periodic dependency audit's proof.
# Uses say_bad and $problems from the doctor; a warning ("  ! ") never fails it.
#
# A check is wired only if its call site says so: every run reads the anchor
# file for the pattern, so a declaration that outlived its call site is named.

say_warn() { echo "  ! $*"; }
US="$(printf '\037')"

_day() {  # <days from today, may be negative> -> YYYY-MM-DD (UTC)
  local s=$(( $(date +%s) + $1 * 86400 ))
  date -u -d "@$s" +%Y-%m-%d 2>/dev/null || date -u -r "$s" +%Y-%m-%d
}
_epoch() {  # <YYYY-MM-DDTHH:MM:SSZ> -> seconds, or nothing
  date -u -d "$1" +%s 2>/dev/null || date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$1" +%s 2>/dev/null
}
_json() {  # <text> <field> -> the scalar, "null", or nothing when absent
  sed -n "s/.*\"$2\": *\"\{0,1\}\([^\",}]*\)\"\{0,1\}[,}].*/\1/p" <<<"$1" | head -1 | strip_unsafe
}

doctor_checks() {
  local f=.ant/checks.tsv n=0 bad_rows=0 kind trig anchor pat route line
  local rows="" days="" ct crc=0 at arc
  # S-antchup-012: the declarations and each anchor through lib.sh repo_file --
  # an anchor of /dev/zero, or a link to one, made doctor read forever.
  ct="$(repo_file "$f")" || crc=$?
  if [ "$crc" -eq 1 ]; then
    echo "  - no .ant/checks.tsv: no check declares when it runs or who hears it"
  elif [ "$crc" -eq 2 ]; then
    say_bad "$f $REPO_FILE_NOTREAD"
  else
    while IFS= read -r line || [ -n "$line" ]; do
      n=$((n + 1))
      case "$line" in ''|'#'*) continue ;; esac
      local cols
      cols="$(printf '%s\n' "$line" | awk -F'\t' '{print NF}')"
      if [ "$cols" -ne 5 ]; then say_bad "$f:$n: $cols columns, want 5 (kind, trigger, anchor, pattern, route)"; bad_rows=1; continue; fi
      # Tab is IFS whitespace, so read would merge an empty column; split on US.
      IFS="$US" read -r kind trig anchor pat route <<<"$(printf '%s' "$line" | tr '\t' "$US")"
      case "$trig" in
        commit|push|deploy) ;;
        # Digits only: the days reach shell arithmetic, where bash runs a
        # command inside an array subscript (S-antchup-009, review E r1).
        periodic:*) [[ "$trig" =~ ^periodic:[0-9]{1,5}$ ]] || { say_bad "$f:$n: trigger \"$trig\" is not commit, push, deploy or periodic:<days>"; bad_rows=1; continue; }
          days="${trig#periodic:}" ;;
        *) say_bad "$f:$n: trigger \"$trig\" is not commit, push, deploy or periodic:<days>"; bad_rows=1; continue ;;
      esac
      case "$route" in
        gate|notify:?*) ;;
        *) say_bad "$kind on $trig: route \"$route\" reaches no gate and no person"; continue ;;
      esac
      arc=0; at="$(repo_file "$anchor")" || arc=$?
      if [ "$arc" -eq 1 ]; then say_bad "$kind on $trig: $anchor does not exist"; continue; fi
      if [ "$arc" -eq 2 ]; then say_bad "$(strip_unsafe <<<"$kind on $trig: $anchor $REPO_FILE_NOTREAD")"; continue; fi
      if ! grep -qF -- "$pat" <<<"$at"; then say_bad "$kind on $trig: $anchor does not contain \"$pat\""; continue; fi
      echo "  ✓ $kind on $trig -> $route ($anchor)"
      rows="$rows$kind $trig
"
    done <<<"$ct"
    if ! grep -qv '^\(#.*\)\{0,1\}$' <<<"$ct"; then
      say_bad "$f has no rows -- an empty declaration is not \"nothing required\""
    elif [ "$bad_rows" -eq 0 ]; then
      _need() {  # <kind> <message> <trigger ERE>
        printf '%s' "$rows" | grep -qE "^$1 ($3)\$" || say_bad "no $1 on $2"
      }
      _need secret-scan "commit" "commit"
      _need sast "push or deploy" "push|deploy"
      _need deps-audit "push or deploy" "push|deploy"
      _need deps-audit "periodic:<days>" "periodic:[0-9]+"
      if git ls-files | grep -E '(^|/)Dockerfile[^/]*$' >/dev/null; then
        _need image-scan "deploy" "deploy"
        _need dockerfile-lint "commit or push" "commit|push"
      fi
    fi
  fi
  [ -n "$days" ] && _deps_proof "$days"
  _accepted
  _hotfixes
  _hotfix_lane
}

# Open hotfixes: a warning while young, a problem past hotfix_max_days. The
# ledger is read through lib.sh hotfix_ledger (S-antchup-011, S-antchup-012):
# one not read is a problem, since an open hotfix in it cannot be seen.
_hotfixes() {
  local t hrc=0 sha started reason state ep age max
  t="$(hotfix_ledger)" || hrc=$?
  if [ "$hrc" -eq 2 ]; then
    say_bad "$(strip_unsafe <<<"hotfix ledger $(logs_dir)/hotfix.tsv $HOTFIX_LEDGER_NOTREAD")"; return 0
  fi
  [ "$hrc" -eq 0 ] || return 0
  # Digits only (S-antchup-009): a repository's key reaches shell arithmetic,
  # where bash runs a command inside an array subscript (review E r1).
  max="$(conf hotfix_max_days)"
  if [ -z "$max" ]; then max=2
  elif ! [[ "$max" =~ ^[0-9]{1,4}$ ]]; then say_warn "hotfix_max_days= is not a whole number of days -- 2 is used"; max=2; fi
  while IFS="$US" read -r sha started reason _ state; do
    [ "$state" = open ] || continue
    sha="$(strip_unsafe <<<"$sha")" reason="$(strip_unsafe <<<"$reason")"  # repository text (review CD r2)
    ep="$(_epoch "$started")"
    age=$(( ( $(date +%s) - ${ep:-0} ) / 3600 ))
    if [ "$age" -gt $(( 10#$max * 24 )) ]; then
      say_bad "hotfix ${sha:0:7} open ${age}h: $reason -- older than $max days; pay it back: ant hotfix clear ${sha:0:7}"
    else
      say_warn "hotfix ${sha:0:7} open ${age}h: $reason -- ant hotfix clear ${sha:0:7} once the full gate can run"
    fi
  done <<<"$(tr '\t' "$US" <<<"$t")"
}

# The lane an emergency deploy runs must still scan for secrets and check the deploy.
_hotfix_lane() {
  local lane scan ok=1 lt lrc=0
  lane="$(conf hotfix_lane)"
  if [ -z "$lane" ]; then echo "  - no hotfix_lane -- an emergency deploy has no declared lane"; return; fi
  lt="$(repo_file "$lane")" || lrc=$?
  if [ "$lrc" -eq 1 ]; then say_bad "hotfix_lane $lane does not exist"; return; fi
  if [ "$lrc" -eq 2 ]; then say_bad "$(strip_unsafe <<<"hotfix_lane $lane $REPO_FILE_NOTREAD")"; return; fi
  scan="$(conf secret_scan)"
  if [ -z "$scan" ]; then say_bad "hotfix_lane $lane: no secret_scan= is set, so the lane cannot run one"; ok=0
  elif ! grep -qF -- "$scan" <<<"$lt"; then say_bad "hotfix_lane $lane does not run the secret scan ($scan)"; ok=0; fi
  grep -qF "ant post-deploy" <<<"$lt" || { say_bad "hotfix_lane $lane does not run ant post-deploy"; ok=0; }
  [ "$ok" -eq 1 ] && echo "  ✓ hotfix_lane $lane runs the secret scan and ant post-deploy"
}

_deps_proof() {  # <period in days>
  local p d ran age blocking delivered mid channel pt prc=0
  p="$(logs_dir)/deps-periodic.json"
  # S-antchup-012: under logs_dir, read as the hotfix ledger is (lib.sh logs_file).
  pt="$(logs_file deps-periodic.json 65536)" || prc=$?
  if [ "$prc" -eq 1 ]; then say_warn "no deps audit proof at $p -- the periodic audit has not run, or wrote elsewhere"; return; fi
  if [ "$prc" -eq 2 ]; then say_warn "$(strip_unsafe <<<"deps audit proof $p $REPO_FILE_NOTREAD")"; return; fi
  for d in ran_at blocking delivered_at message_id channel; do
    [ -n "$(_json "$pt" "$d")" ] || { say_warn "$p: no $d"; return; }
  done
  ran="$(_epoch "$(_json "$pt" ran_at)")"
  [ -n "$ran" ] || { say_warn "$p: ran_at is not a UTC time (YYYY-MM-DDTHH:MM:SSZ)"; return; }
  age=$(( ($(date +%s) - ran) / 86400 ))
  blocking="$(_json "$pt" blocking)"; delivered="$(_json "$pt" delivered_at)"
  mid="$(_json "$pt" message_id)"; channel="$(_json "$pt" channel)"
  local warned=0
  if [ "$age" -gt $(( 10#$1 * 2 )) ]; then say_warn "deps audit ${age}d ago: older than $(( 10#$1 * 2 ))d (twice its period)"; warned=1; fi
  if [ "$delivered" = null ] || [ "$mid" = null ]; then say_warn "deps audit ${age}d ago: not delivered -- silence must mean it did not run"; warned=1; fi
  if [ "$blocking" != 0 ]; then say_warn "deps audit ${age}d ago: $blocking blocking"; warned=1; fi
  [ "$warned" -eq 0 ] && echo "  ✓ deps audit ${age}d ago, $blocking blocking, delivered via $channel"
}

_accepted() {
  local cmd out id scope reason until n=0 bad=0 today soon
  cmd="$(conf allow_list_cmd)"
  if [ -z "$cmd" ]; then echo "  - no allow_list_cmd -- accepted findings (allowlists) are not listed"; return; fi
  # S-antchup-009: a command a repository's .ant/config names runs only in one
  # the user trusted -- ant doctor is run in any repository, a clone included.
  if ! repo_trusted; then
    say_bad "allow_list_cmd= is not run: this repository is not trusted, and doctor runs a command its .ant/config names only in one you trusted -- to trust it (your call, never the repo's): $(trust_hint)"
    return
  fi
  if ! out="$(bash -c "$cmd" 2>&1)"; then say_bad "allow_list_cmd failed: $(printf '%s' "$out" | tail -1)"; return; fi
  today="$(_day 0)"; soon="$(_day 14)"
  while IFS="$US" read -r id scope reason until; do
    [ -n "$id" ] || continue
    n=$((n + 1))
    if [ -z "$reason" ]; then say_bad "$id ($scope): no reason"; bad=1; continue; fi
    case "$until" in
      [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
      *) say_bad "$id ($scope): no date (until YYYY-MM-DD)"; bad=1; continue ;;
    esac
    if [[ "$until" < "$today" ]]; then say_bad "$id ($scope): expired $until"; bad=1
    elif [[ "$until" < "$soon" ]]; then say_warn "$id ($scope) expires $until: $reason"; fi
  done <<<"$(printf '%s\n' "$out" | tr '\t' "$US")"
  [ "$bad" -eq 0 ] && echo "  ✓ $n accepted finding(s), each with a reason and a date"
}
