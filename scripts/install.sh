#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="YogoAIBridge"
APP_BUNDLE="/Applications/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
SUPPORT_DIR="${HOME}/Library/Application Support/YogoAIBridge"
BIN_DIR="${HOME}/.local/bin"

echo "==> 初始化配置目录: ${SUPPORT_DIR}"
mkdir -p "${SUPPORT_DIR}" "${BIN_DIR}"

if [ ! -f "${SUPPORT_DIR}/rules.json" ]; then
  cp "${ROOT_DIR}/config/rules.example.json" "${SUPPORT_DIR}/rules.json"
  echo "    已生成默认规则: ${SUPPORT_DIR}/rules.json"
else
  echo "    保留已有规则:   ${SUPPORT_DIR}/rules.json"
fi

if [ ! -f "${SUPPORT_DIR}/led-config.json" ]; then
  cp "${ROOT_DIR}/config/led-config.example.json" "${SUPPORT_DIR}/led-config.json"
  echo "    已生成默认灯效配置: ${SUPPORT_DIR}/led-config.json"
else
  echo "    保留已有灯效配置:   ${SUPPORT_DIR}/led-config.json"
fi

cp "${ROOT_DIR}/hooks/antigravity-led-hook.py" "${SUPPORT_DIR}/antigravity-led-hook.py"
chmod +x "${SUPPORT_DIR}/antigravity-led-hook.py"

echo "==> 编译原生 HID 点阵控制器: ${BIN_DIR}/yogo-led"
/usr/bin/swiftc -O \
  -framework IOKit \
  -framework Foundation \
  "${ROOT_DIR}/Sources/yogo-led/main.swift" \
  -o "${BIN_DIR}/yogo-led"
chmod +x "${BIN_DIR}/yogo-led"

echo "==> 停止旧版 YogoAIBridge（保护系统 TCC 权限窗口不卡死）"
pkill -x "${APP_NAME}" 2>/dev/null || true
sleep 0.5

echo "==> 编译并安装菜单栏桥接器: ${APP_BUNDLE}"
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}"
/usr/bin/swiftc -O \
  -framework AppKit \
  -framework ApplicationServices \
  -framework Carbon \
  "${ROOT_DIR}/Sources/YogoAIBridge/main.swift" \
  -o "${MACOS_DIR}/${APP_NAME}"

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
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
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "${APP_BUNDLE}"

echo ""
echo "================================================================"
echo "安装完成！"
echo "================================================================"
echo "1. 【必须】开启 macOS 权限（打开后先添加以下两项，再启动 App）："
echo "   系统设置 -> 隐私与安全性 -> 辅助功能   -> 添加 ${APP_BUNDLE}"
echo "   系统设置 -> 隐私与安全性 -> 输入监控   -> 添加 ${APP_BUNDLE}"
echo "   注意：日后如需卸载或重编 YogoAIBridge，请先退出菜单栏里的 Y75 图标后再改系统设置！"
echo ""
echo "2. 【可选】ATK HUB 网页驱动 (https://hub.atk.pro) Mac Base 层推荐改键："
echo "   - 旋钮：保持默认（音量- / 音量+ / 静音）"
echo "   - 右侧上键：保持系统层（macOS 显示桌面 / Fn+F11，keyCode=103）"
echo "   - 右侧下键：改为 PRTSC（keyCode=105），切出 AI 时自动变为一键锁屏"
echo ""
echo "3. 【点阵屏联动】在 ~/.gemini/config/hooks.json 中加入以下配置："
cat <<JSON
{
  "hooks": {
    "SessionStart": [{ "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "${SUPPORT_DIR}/antigravity-led-hook.py", "timeout": 5 }] }],
    "PreInvocation": [{ "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "${SUPPORT_DIR}/antigravity-led-hook.py", "timeout": 5 }] }],
    "PreToolUse": [{ "matcher": "*", "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "${SUPPORT_DIR}/antigravity-led-hook.py", "timeout": 5 }] }],
    "PostToolUse": [{ "matcher": "*", "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "${SUPPORT_DIR}/antigravity-led-hook.py", "timeout": 5 }] }],
    "Stop": [{ "hooks": [{ "name": "yogo75-status-led", "type": "command", "command": "${SUPPORT_DIR}/antigravity-led-hook.py", "timeout": 5 }] }]
  }
}
JSON
echo ""
echo "4. 测试点阵屏（零权限要求，立刻生效）："
echo "   ${BIN_DIR}/yogo-led running"
echo "================================================================"
