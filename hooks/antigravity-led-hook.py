#!/usr/bin/env python3
"""Antigravity hook handler that syncs YOGO 75 PRO dot-matrix LED state."""

import datetime
import json
import os
import subprocess
import sys

def resolve_led_bin() -> str:
    candidates = [
        os.environ.get("YOGO_LED_BIN", ""),
        os.path.expanduser("~/.local/bin/yogo-led"),
        "/usr/local/bin/yogo-led",
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "yogo-led"),
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "yogo-led"),
    ]
    for c in candidates:
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return os.path.expanduser("~/.local/bin/yogo-led")


LED_BIN = resolve_led_bin()
LOGS_DIR = os.path.expanduser("~/Library/Logs")
STATE_FILE = os.path.join(LOGS_DIR, "YogoLED.state")
PID_FILE = os.path.join(LOGS_DIR, "YogoLED.pid")
LOG_FILE = os.path.join(LOGS_DIR, "YogoLED.log")

ANIMATED_STATES = {"running", "confirm", "error"}
ERROR_REASONS = {"ERROR", "MAX_INVOCATIONS", "MAX_TOKEN_BUDGET_EXCEEDED"}


def is_daemon_alive() -> bool:
    try:
        if not os.path.exists(PID_FILE):
            return False
        with open(PID_FILE, "r", encoding="utf-8") as fh:
            pid = int(fh.read().strip())
        if pid <= 1:
            return False
        os.kill(pid, 0)
        return True
    except (OSError, ValueError):
        return False


def log_line(msg: str) -> None:
    try:
        os.makedirs(LOGS_DIR, exist_ok=True)
        ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        with open(LOG_FILE, "a", encoding="utf-8") as fh:
            fh.write(f"[{ts}] {msg}\n")
    except OSError:
        pass


def emit_led(state: str, event: str) -> None:
    try:
        os.makedirs(LOGS_DIR, exist_ok=True)
        prev = ""
        if os.path.exists(STATE_FILE):
            with open(STATE_FILE, "r", encoding="utf-8") as fh:
                prev = fh.read().strip()
        if prev == state:
            if state not in ANIMATED_STATES or is_daemon_alive():
                return
        res = subprocess.run(
            [LED_BIN, state],
            capture_output=True,
            text=True,
            timeout=2.5,
        )
        out_msg = (res.stdout or res.stderr or "").strip().replace("\n", " | ")
        if res.returncode == 0:
            with open(STATE_FILE, "w", encoding="utf-8") as fh:
                fh.write(state)
        log_line(f"event={event} state={state} rc={res.returncode} out={out_msg}")
    except Exception as exc:
        log_line(f"event={event} state={state} err={exc}")


def main() -> None:
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw) if raw.strip() else {}
    except Exception:
        payload = {}

    event = payload.get("hookEventName", "")
    out = {}

    if event in ("SessionStart", "PreInvocation"):
        emit_led("running", event)
        out = {}
    elif event == "PreToolUse":
        tool_call = payload.get("toolCall") or {}
        tool_name = tool_call.get("name", "")
        args = tool_call.get("args") or {}
        artifact_meta = args.get("ArtifactMetadata") or {}
        needs_confirm = (tool_name == "ask_question") or bool(artifact_meta.get("RequestFeedback"))
        state = "confirm" if needs_confirm else "running"
        emit_led(state, f"PreToolUse:{tool_name}")
        out = {"decision": "allow"}
    elif event == "PostToolUse":
        err = (payload.get("error") or "").strip()
        if err:
            tool_name = (payload.get("toolCall") or {}).get("name", "")
            emit_led("error", f"PostToolUse:{tool_name}")
        out = {}
    elif event == "Stop":
        err = (payload.get("error") or "").strip()
        reason = (payload.get("terminationReason") or "").strip()
        if err or reason in ERROR_REASONS:
            emit_led("error", f"Stop:{reason or 'error'}")
        else:
            emit_led("success", f"Stop:{reason or 'ok'}")
        out = {"decision": "stop"}

    print(json.dumps(out))


if __name__ == "__main__":
    main()
