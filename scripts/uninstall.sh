#!/usr/bin/env bash
set -euo pipefail

APP_NAME="YogoAIBridge"
APP_BUNDLE="/Applications/${APP_NAME}.app"
BIN_PATH="${HOME}/.local/bin/yogo-led"
SUPPORT_DIR="${HOME}/Library/Application Support/YogoAIBridge"
PID_FILE="${HOME}/Library/Logs/YogoLED.pid"

echo "==> 停止后台点阵守护进程与菜单栏程序..."
if [ -f "${PID_FILE}" ]; then
  PID="$(cat "${PID_FILE}" 2>/dev/null || true)"
  if [ -n "${PID}" ] && kill -0 "${PID}" 2>/dev/null; then
    kill "${PID}" 2>/dev/null || true
    sleep 0.3
  fi
  rm -f "${PID_FILE}"
fi

pkill -x "${APP_NAME}" 2>/dev/null || true
sleep 0.3

if [ -d "${APP_BUNDLE}" ]; then
  rm -rf "${APP_BUNDLE}"
  echo "    已删除 ${APP_BUNDLE}"
fi

if [ -f "${BIN_PATH}" ]; then
  rm -f "${BIN_PATH}"
  echo "    已删除 ${BIN_PATH}"
fi

if [ "${1:-}" = "--purge" ] && [ -d "${SUPPORT_DIR}" ]; then
  rm -rf "${SUPPORT_DIR}"
  echo "    已删除配置目录 ${SUPPORT_DIR}"
else
  echo "    配置目录已保留: ${SUPPORT_DIR}（如需一并删除请加 --purge 参数）"
fi

echo "==> 卸载完成。如不再需要，可在系统设置「辅助功能 / 输入监控」中移除 YogoAIBridge，并清理 ~/.gemini/config/hooks.json。"
