#!/usr/bin/env bash
set -euo pipefail

SUPPORT_DIR="$HOME/Library/Application Support/YogoAIBridge"
bin="$HOME/.local/bin/yogo-led"
label="io.github.zhouguangyu123.yogo75.hub"
service="gui/$(id -u)/$label"
case "${1:-}" in
  ''|--purge) ;;
  *) echo "Usage: $0 [--purge]" >&2; exit 2 ;;
esac
if launchctl print "$service" >/dev/null 2>&1; then
  launchctl bootout "$service"
fi
rm -f "$HOME/Library/LaunchAgents/$label.plist"
for app in Yogo75Control YogoAIBridge; do
  pkill -x -u "$(id -u)" "$app" 2>/dev/null || true
  rm -rf "/Applications/$app.app"
done

pidfile="$HOME/Library/Logs/YogoLED.pid"
if [[ -f "$pidfile" ]]; then
  pid="$(cat "$pidfile")"
  if [[ "$pid" =~ ^[1-9][0-9]*$ ]]; then
    command_path="$(ps -p "$pid" -o comm= || true)"
    if [[ "$command_path" == "$bin" || "$command_path" == "$SUPPORT_DIR/yogo-led" ]]; then
      kill "$pid" 2>/dev/null || true
    fi
  fi
  rm -f "$pidfile"
fi
rm -f "$bin" "$SUPPORT_DIR/yogo-led" "$SUPPORT_DIR/yogo-ai-hub.py" \
  "$SUPPORT_DIR/antigravity-led-hook.py" "$SUPPORT_DIR/claude-led-hook.py"
rm -rf "$SUPPORT_DIR/browser-extension"
if [[ "${1:-}" == --purge ]]; then
  rm -rf "$SUPPORT_DIR"
else
  echo "Kept configuration in $SUPPORT_DIR"
fi
echo "Remove the unpacked browser extension and any hook entries you added in Antigravity or Claude Code."
