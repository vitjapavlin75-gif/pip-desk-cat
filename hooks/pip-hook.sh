#!/bin/sh
# Pip hook bridge: forwards one Claude Code hook event to the Pip desk pet.
# If Pip isn't running, curl fails instantly and Claude Code carries on as normal.
EVENT="$1"
case "$EVENT" in
  PreToolUse|PermissionRequest|Stop) MAX=1800 ;;  # waits while you answer on the pet
  *) MAX=3 ;;
esac
curl -s --connect-timeout 1 --max-time "$MAX" -X POST \
  -H 'Content-Type: application/json' -H 'Expect:' \
  -H "X-Pip-App: ${__CFBundleIdentifier:-}" \
  -H "X-Pip-Host-Session: ${CLAUDE_CODE_HOST_SESSION_ID:-}" \
  --data-binary @- "http://127.0.0.1:47821/hook/$EVENT" 2>/dev/null || true
exit 0
