#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SUPPORT_DIR="$HOME/Library/Application Support/YogoAIBridge"
BIN_DIR="$HOME/.local/bin"
label="io.github.zhouguangyu123.yogo75.hub"
agents="$HOME/Library/LaunchAgents"
domain="gui/$(id -u)"
python="$(command -v python3)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
bridge="$stage/YogoAIBridge.app"

mkdir -p "$bridge/Contents/MacOS"
export MACOSX_DEPLOYMENT_TARGET=13.0
/usr/bin/swiftc -O -warnings-as-errors -framework IOKit -framework Foundation \
  "$ROOT_DIR/Sources/yogo-led/main.swift" -o "$stage/yogo-led"
/usr/bin/swiftc -O -warnings-as-errors -framework AppKit -framework ApplicationServices -framework Carbon \
  "$ROOT_DIR/Sources/YogoAIBridge/main.swift" -o "$bridge/Contents/MacOS/YogoAIBridge"
"$ROOT_DIR/scripts/build-control.sh" "$stage"

cat > "$bridge/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>YogoAIBridge</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.zhouguangyu123.yogo75-ai-bridge</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>YogoAIBridge</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0.0</string>
    <key>CFBundleVersion</key>
    <string>200</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

/usr/bin/plutil -lint "$bridge/Contents/Info.plist"
/usr/bin/codesign --force --deep --sign - "$bridge"
/usr/bin/codesign --verify --deep --strict "$bridge"

# launchd receives each argument separately, including paths containing spaces.
"$python" - "$stage/$label.plist" "$label" "$python" "$SUPPORT_DIR/yogo-ai-hub.py" <<'PYTHON'
import plistlib
import sys
path, label, python, hub = sys.argv[1:]
with open(path, "wb") as output:
    plistlib.dump({"Label": label, "ProgramArguments": [python, hub],
                   "RunAtLoad": True, "KeepAlive": True}, output)
PYTHON
/usr/bin/plutil -lint "$stage/$label.plist"

mkdir -p "$agents" "$BIN_DIR" "$SUPPORT_DIR/browser-extension" "$HOME/Library/Logs"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
  launchctl bootout "$domain/$label"
fi
for app in Yogo75Control YogoAIBridge; do
  pkill -x -u "$(id -u)" "$app" 2>/dev/null || true
  mkdir -p "/Applications/$app.app"
  /usr/bin/rsync -a --delete "$stage/$app.app/" "/Applications/$app.app/"
  /usr/bin/codesign --verify --deep --strict "/Applications/$app.app"
done

for name in hub-config led-config rules; do
  if [[ ! -e "$SUPPORT_DIR/$name.json" ]]; then
    install -m 600 "$ROOT_DIR/config/$name.example.json" "$SUPPORT_DIR/$name.json"
  fi
done
install -m 755 "$stage/yogo-led" "$BIN_DIR/yogo-led"
# Antigravity's standalone fallback looks for the driver beside its hook.
ln -sfn "$BIN_DIR/yogo-led" "$SUPPORT_DIR/yogo-led"
for hook in antigravity-led-hook claude-led-hook; do
  install -m 755 "$ROOT_DIR/hooks/$hook.py" "$SUPPORT_DIR/$hook.py"
done
install -m 755 "$ROOT_DIR/hub/yogo-ai-hub.py" "$SUPPORT_DIR/yogo-ai-hub.py"
/usr/bin/rsync -a --delete "$ROOT_DIR/browser-extension/" "$SUPPORT_DIR/browser-extension/"
install -m 644 "$stage/$label.plist" "$agents/$label.plist"
launchctl enable "$domain/$label"
launchctl bootstrap "$domain" "$agents/$label.plist"

echo "Installed YOGO 75 AI Bridge v2.0.0. Open Yogo75Control and YogoAIBridge from Applications."
echo "Hub health: http://127.0.0.1:17575/health"
