# shellcheck shell=bash
# have <tool> -- the tool is on PATH and can be run. Sourced; defines one function.
#
# `command -v` alone is not enough on a Mac without the developer tools: git
# and python3 are there in /usr/bin as stubs that print "No developer tools
# were found, requesting install", ask the user to install them, and fail. A
# hook that started one would do that on every tool call. So a tool found in
# the system directory, where xcode-select exists and has no developer
# directory, counts as missing -- and is not started to find out.
# ANT_STUB_DIR stands in for /usr/bin in the tests.
have() {
  local p
  p="$(command -v "$1" 2>/dev/null)" || return 1
  case "$p" in
    "${ANT_STUB_DIR:-/usr/bin}"/git | "${ANT_STUB_DIR:-/usr/bin}"/python3)
      if command -v xcode-select >/dev/null 2>&1 && ! xcode-select -p >/dev/null 2>&1; then return 1; fi ;;
  esac
  return 0
}
# stub <tool> -- it is on PATH and have says no: the developer tools are missing.
stub() { command -v "$1" >/dev/null 2>&1 && ! have "$1"; }
