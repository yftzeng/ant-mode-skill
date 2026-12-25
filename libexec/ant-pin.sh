#!/usr/bin/env bash
# ant pin show                 the pin, and the tree the default search runs
# ant pin keep-old <dir>       copy the pinned default tree to <dir> (new), for ANT_MODE_HOME
# ant pin set <ant-mode dir>   pin <dir>'s VERSION and payload hash in .ant/config
#
# Moving a consumer repository's pin to a new ant-mode, in the one order that
# keeps both green (specs/features/pin.md, S-pin-007..009): suites that scrub
# their environment reach scripts/ant with no ANT_MODE_HOME, so they run what
# the launcher's default search finds -- the pin commit's gate needs the
# default tree (e.g. ~/ant-mode-skill) at the new release, and the mainline,
# still pinned to the old one, then needs ANT_MODE_HOME at a kept copy until
# the pin lands:
#   1. ant pin keep-old <dir>     2. move the default tree to the new release
#   3. ant pin set <it>           4. commit .ant/config; land with ANT_MODE_HOME=<dir>
#   5. rm -r <dir>
# The launcher (scripts/ant) decides what runs; this only asks it, through
# --which and --tree-hash, and never edits it, commits or moves a tree
# (N-pin-003).
set -uo pipefail
# shellcheck source=./lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$ROOT" || exit 2

verb="${1:-}"; shift || :
L="$ROOT/scripts/ant"
[ -x "$L" ] && [ -f "$L" ] || { echo "ant pin: no scripts/ant here (the kit's launcher) -- ant init first"; exit 2; }

pin_of() { conf "$1"; }  # ant_mode_version | ant_mode_tree
# What the default search runs: scripts/ant --which as a scrubbed suite calls
# it. Prints the launcher's stdout and stderr; its exit status.
which_default() { env -u ANT_MODE_HOME -u ANT_HOME "$@" --which 2>&1; }
# The tree directory in a --which line: "<dir>/bin/ant (<from>, ant-mode <v>)".
which_dir() { sed -n '1s|/bin/ant (.*$||p' <<<"$1"; }

case "$verb" in
  show)
    [ "$#" -eq 0 ] || { echo "ant pin: show takes no argument" >&2; exit 2; }
    v="$(pin_of ant_mode_version)" t="$(pin_of ant_mode_tree)"
    echo "pinned: ant_mode_version=${v:-<none>} ant_mode_tree=${t:-<none>}"
    w="$(which_default "$L")"; wrc=$?
    if [ "$wrc" -eq 0 ]; then
      echo "default search (no ANT_MODE_HOME): $w"
      echo "ant pin: OK -- the default search runs the pinned tree"; exit 0
    fi
    printf 'default search (no ANT_MODE_HOME), exit %s:\n%s\n' "$wrc" "$w"
    echo "ant pin: the default search runs no pinned tree -- suites that scrub their environment fail here"; exit 1
    ;;
  keep-old)
    [ "$#" -eq 1 ] && [ -n "$1" ] || { echo "ant pin: keep-old <dir> (a path that does not exist)" >&2; exit 2; }
    d="$1"; case "$d" in /*) ;; *) d="$PWD/$d" ;; esac
    w="$(which_default "$L")" ||
      { printf '%s\n' "$w"; echo "ant pin: the default search runs no pinned tree, so there is nothing to keep -- ant pin show"; exit 1; }
    src="$(which_dir "$w")"
    [ -n "$src" ] && [ -d "$src" ] || { echo "ant pin: scripts/ant --which said '$w', not a tree"; exit 1; }
    # mkdir, not -p: an existing <dir> (or a link there) is refused, never written into.
    mkdir -- "$d" 2>/dev/null || { echo "ant pin: $d could not be made (it exists, or its parent does not) -- keep-old writes only a new directory; name another"; exit 1; }
    # Everything but .git: the copy is checked by the pin's hash below.
    cprc=0
    for e in "$src"/* "$src"/.[!.]* "$src"/..?*; do
      { [ -e "$e" ] || [ -L "$e" ]; } || continue
      [ "${e##*/}" = .git ] && continue
      cp -Rp -- "$e" "$d/" || cprc=1
    done
    h="$("$L" --tree-hash "$d" 2>/dev/null)" || h=""
    if [ "$cprc" -ne 0 ] || [ -z "$h" ] || [ "$h" != "$(pin_of ant_mode_tree)" ]; then
      rm -rf -- "$d"
      echo "ant pin: the copy of $src does not hash to the pin (${h:-not hashed}) -- nothing kept"; exit 1
    fi
    echo "kept $src as $d (ant-mode $(pin_of ant_mode_version), payload $h)"
    echo "until the new pin lands, run the mainline with: ANT_MODE_HOME=$d"
    echo "next: move $src to the new release, then: ant pin set $src"
    echo "ant pin: kept -- after the pin lands: rm -r $d"
    ;;
  set)
    [ "$#" -eq 1 ] && [ -n "$1" ] || { echo "ant pin: set <ant-mode dir>" >&2; exit 2; }
    d="$(real_dir "$1")" && [ -f "$d/bin/ant" ] && [ -f "$d/libexec/lib.sh" ] && [ -f "$d/.claude-plugin/plugin.json" ] ||
      { echo "ant pin: $1 is not an ant-mode tree (bin/ant, libexec/lib.sh, .claude-plugin/plugin.json)"; exit 2; }
    e="$(mktemp)" || exit 2
    h="$("$L" --tree-hash "$d" 2>"$e")"; hrc=$?
    if [ "$hrc" -ne 0 ] || [ -z "$h" ]; then
      head -1 "$e"; rm -f -- "$e"
      echo "ant pin: $d cannot be hashed -- nothing written"; exit 2
    fi
    rm -f -- "$e"
    v="$(head -1 "$d/VERSION" 2>/dev/null | tr -d '[:space:]')"
    [ -n "$v" ] || { echo "ant pin: $d has no VERSION -- nothing written"; exit 2; }
    cfg="$ROOT/.ant/config"
    repo_write_ok "$cfg" || { echo "ant pin: .ant/config is a link or not a regular file -- nothing written"; exit 1; }
    old="$(repo_file "$cfg")" || { echo "ant pin: .ant/config $REPO_FILE_NOTREAD -- nothing written"; exit 1; }
    new="$(awk -v v="$v" -v t="$h" '
      /^ant_mode_version=/ { if (!sv) print "ant_mode_version=" v; sv=1; next }
      /^ant_mode_tree=/    { if (!st) print "ant_mode_tree=" t;    st=1; next }
      { print }
      END { if (!sv) print "ant_mode_version=" v; if (!st) print "ant_mode_tree=" t }' <<<"$old")"
    # The default search under the new pin, asked of a copy of the launcher
    # beside that config: the real one is not written until it finds a tree.
    s="$(mktemp -d)" || exit 2
    mkdir -p "$s/scripts" "$s/.ant" && cp -p "$L" "$s/scripts/ant" && printf '%s\n' "$new" > "$s/.ant/config" || { rm -rf -- "$s"; exit 2; }
    w="$(which_default "$s/scripts/ant")"; wrc=$?
    rm -rf -- "$s"
    if [ "$wrc" -ne 0 ]; then
      printf '%s\n' "$w"
      echo "ant pin: no tree on the default search is ant-mode $v ($h), so a suite that scrubs its environment would fail on this pin -- first ant pin keep-old <dir> (the mainline's tree), then move the default tree (e.g. ~/ant-mode-skill) to $v, then ant pin set again; .ant/config unchanged"
      exit 1
    fi
    printf '%s\n' "$new" > "$cfg" || { echo "ant pin: .ant/config could not be written"; exit 1; }
    echo "default search under the new pin: $w"
    echo "next: commit .ant/config; land it with ANT_MODE_HOME=<the dir ant pin keep-old made> while the mainline holds the old pin; then rm -r that dir"
    echo "ant pin: pinned ant-mode $v ($h) in .ant/config"
    ;;
  *) echo "ant pin: show | keep-old <dir> | set <ant-mode dir>" >&2; exit 2 ;;
esac
