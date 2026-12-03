#!/usr/bin/env python3
"""Antigravity hook handler that syncs YOGO 75 PRO dot-matrix LED state."""

import datetime
import json
import os
import subprocess
import sys
import urllib.request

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
HUB_STATE_URL = os.environ.get("YOGO_HUB_URL", "http://127.0.0.1:17575") + "/state"
LOGS_DIR = os.path.expanduser("~/Library/Logs")
STATE_FILE = os.path.join(LOGS_DIR, "YogoLED.state")
PID_FILE = os.path.join(LOGS_DIR, "YogoLED.pid")
LOG_FILE = os.path.join(LOGS_DIR, "YogoLED.log")

ANIMATED_STATES = {"running", "confirm", "error"}
ERROR_REASONS = {"ERROR", "MAX_INVOCATIONS", "MAX_TOKEN_BUDGET_EXCEEDED"}

CONFIRM_PHRASES = (
    "请确认",
    "确认一下",
    "确认是否",
    "确认下面",
    "回我",
    "是否同意",
    "是否需要",
    "要不要",
    "可以吗",
    "好吗",
    "合适吗",
    "对上了吗",
    "请选择",
    "权限弹窗",
    "创建频道",
    "please confirm",
    "reply 'continue'",
    "would you like",
    "do you want",
    "should i",
    "awaiting your",
)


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


def detect_waiting_confirmation(transcript_path: str) -> bool:
    """Return True if the latest model reply is asking/waiting for user confirmation."""
    if not transcript_path:
        return False
    path = os.path.expanduser(transcript_path)
    if not os.path.isfile(path):
        return False
    try:
        size = os.path.getsize(path)
        read_bytes = min(size, 40960)
        with open(path, "rb") as fh:
            if size > read_bytes:
                fh.seek(size - read_bytes)
            chunk = fh.read().decode("utf-8", errors="ignore")
    except OSError:
        return False

    latest_model_text = ""
    for line in reversed(chunk.splitlines()):
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        if obj.get("source") == "MODEL" and obj.get("type") != "GENERIC":
            content = (obj.get("content") or "").strip()
            if content:
                latest_model_text = content
                break

    if not latest_model_text:
        return False

    tail = latest_model_text[-280:]
    non_empty_lines = [ln.strip() for ln in tail.splitlines() if ln.strip()]
    if non_empty_lines and non_empty_lines[-1].endswith(("？", "?")):
        return True

    prose_lines = [
        ln for ln in non_empty_lines
        if not ln.startswith(("|", "- ", "* "))
    ]
    prose_tail = "\n".join(prose_lines[-2:]).lower()
    if any(p in prose_tail for p in CONFIRM_PHRASES):
        return True
    return False


def emit_led(state: str, event: str) -> None:
    try:
        req = urllib.request.Request(
            HUB_STATE_URL,
            data=json.dumps({
                "source": "antigravity",
                "state": state,
                "detail": event,
            }).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=0.35) as resp:
            if resp.status == 200:
                body = resp.read().decode("utf-8", errors="ignore").strip()
                os.makedirs(LOGS_DIR, exist_ok=True)
                with open(STATE_FILE, "w", encoding="utf-8") as fh:
                    fh.write(state)
                log_line(f"event={event} state={state} via=hub out={body[:180]}")
                return
    except Exception:
        pass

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
            if "The user now controls this task space" in err or "Wait for the user to handle" in err:
                emit_led("confirm", f"PostToolUse:{tool_name}:user_prompt")
            else:
                emit_led("error", f"PostToolUse:{tool_name}")
        out = {}
    elif event == "Stop":
        err = (payload.get("error") or "").strip()
        reason = (payload.get("terminationReason") or "").strip()
        fully_idle = payload.get("fullyIdle", True)
        transcript_path = payload.get("transcriptPath", "")
        if err or reason in ERROR_REASONS:
            emit_led("error", f"Stop:{reason or 'error'}")
        elif fully_idle is False:
            emit_led("running", f"Stop:{reason or 'bg_running'}")
        elif detect_waiting_confirmation(transcript_path):
            emit_led("confirm", f"Stop:{reason or 'confirm'}")
        else:
            emit_led("success", f"Stop:{reason or 'ok'}")
        out = {"decision": "stop"}

    print(json.dumps(out))


if __name__ == "__main__":
    main()
