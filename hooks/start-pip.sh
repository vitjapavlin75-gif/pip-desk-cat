#!/bin/sh
# Starts Pip (the desk cat) when a Claude Code session starts, if it isn't running yet.
# Must print nothing: SessionStart output would be added to Claude's context.
[ "$(uname)" = "Darwin" ] || exit 0
pgrep -x Pip >/dev/null 2>&1 && exit 0
APP="${CLAUDE_PLUGIN_ROOT}/app/Pip.app"
chmod +x "$APP/Contents/MacOS/Pip" 2>/dev/null
open -g "$APP" >/dev/null 2>&1 || true
exit 0
