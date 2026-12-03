#!/usr/bin/env python3
"""Report Claude Code hook events to the YOGO hub without changing hook decisions."""
from __future__ import annotations

import json
import os
import subprocess
import sys
import urllib.error
import urllib.request


def tool_failed(payload: dict) -> bool:
    result = payload.get("tool_response", payload.get("toolResponse"))
    if isinstance(result, str) and result.lstrip().lower().startswith(("error:", "tool error:")):
        return True
    for obj in (payload, result):
        if isinstance(obj, dict):
            if obj.get("error") or obj.get("is_error") or obj.get("isError") or obj.get("success") is False:
                return True
            if obj.get("status") in ("error", "failed") or obj.get("exit_code", obj.get("exitCode", 0)) not in (0, "0", None):
                return True
    return False


def state_for_event(event: str, payload: dict) -> str | None:
    if event == "UserPromptSubmit":
        return "thinking"
    if event == "PreToolUse":
        return "running"
    if event == "Notification":
        kind = payload.get("notification_type") or payload.get("notificationType") or ""
        notice = f"{kind} {payload.get('title', '')} {payload.get('message', '')}".lower()
        if any(word in notice for word in ("permission", "approval", "approve", "权限", "授权", "批准", "审批")):
            return "confirm"
    if event == "PostToolUseFailure" or (event == "PostToolUse" and tool_failed(payload)):
        return "error"
    if event in ("Stop", "SubagentStop"):
        text = (payload.get("last_assistant_message") or payload.get("lastAssistantMessage")
                or payload.get("message") or payload.get("prompt") or "")
        if isinstance(text, str) and text.rstrip().rstrip("*_\"'”’").rstrip().endswith(("?", "？")):
            return "confirm"
        return "success"
    return None


def emit_led(state: str, event: str) -> None:
    base = os.environ.get("YOGO_HUB_URL", "http://127.0.0.1:17575").rstrip("/")
    request = urllib.request.Request(
        base + "/state", headers={"Content-Type": "application/json"},
        data=json.dumps({"source": "claude-code", "state": state, "detail": event}).encode(),
    )
    try:
        with urllib.request.urlopen(request, timeout=4):
            return
    except urllib.error.HTTPError:
        return  # The hub received the event and owns arbitration.
    except (OSError, ValueError):
        pass

    here = os.path.dirname(os.path.abspath(__file__))
    binary = os.environ.get("YOGO_LED_BIN") or os.path.join(here, "yogo-led")
    if not os.path.isfile(binary):
        binary = os.path.expanduser("~/.local/bin/yogo-led")
    try:
        subprocess.run([binary, state], timeout=3, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        pass


def main() -> None:
    try:
        payload = json.load(sys.stdin)
    except (ValueError, OSError):
        payload = None
    if isinstance(payload, dict):
        event = payload.get("hook_event_name") or payload.get("hookEventName")
        state = state_for_event(event, payload)
        if state:
            emit_led(state, event)
    print("{}")


if __name__ == "__main__":
    main()
