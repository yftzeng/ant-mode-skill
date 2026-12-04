#!/usr/bin/env bash
# ant usage ...: the code lives in the ant-usage plugin of this repository
# (plugins/ant-usage, inside this plugin's own root, so it is always here).
# Installing that plugin adds its PreToolUse hook, the guard; the commands --
# report, statusline-tap, ack, pause, resume, check -- work without it. Its
# libexec/ant-usage.sh says what each does.
exec bash "$(dirname "${BASH_SOURCE[0]}")/../plugins/ant-usage/libexec/ant-usage.sh" "$@"
