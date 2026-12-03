#!/usr/bin/env python3
"""YOGO 75 PRO Unified Local AI State Hub + Codex Session Watcher + Web Action Bridge."""
from __future__ import annotations

import datetime
import glob
import json
import os
import subprocess
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = os.environ.get("YOGO_HUB_HOST", "127.0.0.1")
PORT = int(os.environ.get("YOGO_HUB_PORT", "17575"))

LOGS_DIR = os.path.expanduser("~/Library/Logs")
HUB_LOG = os.path.join(LOGS_DIR, "YogoAIHub.log")
PID_FILE = os.path.join(LOGS_DIR, "YogoLED.pid")
WEB_FOCUS_FILE = os.environ.get("YOGO_WEB_FOCUS_FILE", "/tmp/yogo-web-active.json")

CODEX_SESSIONS_ROOT = os.path.expanduser("~/.codex/sessions")
VALID_STATES = {"running", "confirm", "error", "success", "idle"}

STATE_PRIORITY = {
    "error": 4,
    "running": 3,
    "confirm": 2,
    "success": 1,
    "idle": 0,
}

STATE_TTL_SEC = {
    "running": 300.0,
    "confirm": 300.0,
    "error": 60.0,
    "success": 180.0,
    "idle": 0.0,
}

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


def resolve_led_bin() -> str:
    env_bin = os.environ.get("YOGO_LED_BIN", "").strip()
    if env_bin and os.path.isfile(env_bin) and os.access(env_bin, os.X_OK):
        return env_bin
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [
        os.path.join(here, "yogo-led"),
        os.path.join(here, "..", "yogo-led"),
        os.path.expanduser("~/.local/bin/yogo-led"),
    ]
    for c in candidates:
        c = os.path.abspath(c)
        if os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return os.path.expanduser("~/.local/bin/yogo-led")


LED_BIN = resolve_led_bin()


def log_hub(msg: str) -> None:
    try:
        os.makedirs(LOGS_DIR, exist_ok=True)
        ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        with open(HUB_LOG, "a", encoding="utf-8") as fh:
            fh.write(f"[{ts}] {msg}\n")
    except OSError:
        pass


def is_led_daemon_alive() -> bool:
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


def text_needs_confirmation(text: str) -> bool:
    if not text:
        return False
    tail = text.strip()[-280:]
    non_empty = [ln.strip() for ln in tail.splitlines() if ln.strip()]
    if non_empty and non_empty[-1].endswith(("？", "?")):
        return True
    prose_lines = [ln for ln in non_empty if not ln.startswith(("|", "- ", "* "))]
    prose_tail = "\n".join(prose_lines[-2:]).lower()
    return any(p in prose_tail for p in CONFIRM_PHRASES)


def write_web_focus(active: bool, site: str, browser: str, tab_id=None) -> dict:
    payload = {
        "active": bool(active),
        "site": site or "",
        "browser": browser or "",
        "tabId": tab_id,
        "ts": time.time(),
    }
    tmp_path = f"{WEB_FOCUS_FILE}.tmp.{os.getpid()}"
    try:
        with open(tmp_path, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, ensure_ascii=False)
        os.replace(tmp_path, WEB_FOCUS_FILE)
    except OSError as exc:
        log_hub(f"write_web_focus err={exc}")
    return payload


class StateHub:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._led_lock = threading.Lock()
        self._sources: dict = {}
        self._last_emitted: str = ""
        self._last_emit_ts: float = 0.0
        self._web_focus: dict = write_web_focus(False, "", "", None)

        self._action_cond = threading.Condition()
        self._actions: list = []
        self._next_action_id: int = 1

    def _prune_expired_locked(self, now: float) -> None:
        expired = []
        for src, info in self._sources.items():
            st = info.get("state", "idle")
            ttl = STATE_TTL_SEC.get(st, 0.0)
            if ttl <= 0.0 or (now - info.get("ts", 0.0)) > ttl:
                expired.append(src)
        for src in expired:
            del self._sources[src]

    def _resolve_locked(self, now: float) -> tuple[str, str]:
        self._prune_expired_locked(now)
        if not self._sources:
            return "idle", ""
        best_src = ""
        best_state = "idle"
        best_rank = (-1, 0.0)
        for src, info in self._sources.items():
            st = info.get("state", "idle")
            rank = (STATE_PRIORITY.get(st, 0), info.get("ts", 0.0))
            if rank > best_rank:
                best_rank = rank
                best_state = st
                best_src = src
        return best_state, best_src

    def _emit_led_if_needed(self, target_state: str, reason: str, force: bool = False) -> dict:
        with self._led_lock:
            now = time.time()
            need_emit = force or (target_state != self._last_emitted)
            if not need_emit and target_state in {"running", "confirm", "error"}:
                if not is_led_daemon_alive():
                    need_emit = True
                elif (now - self._last_emit_ts) >= 90.0:
                    need_emit = True
            if not need_emit:
                return {"emitted": False, "state": target_state}

            try:
                res = subprocess.run(
                    [LED_BIN, target_state],
                    capture_output=True,
                    text=True,
                    timeout=3.0,
                )
                out_msg = (res.stdout or res.stderr or "").strip().replace("\n", " | ")
                self._last_emitted = target_state
                self._last_emit_ts = now
                log_hub(f"emit state={target_state} rc={res.returncode} reason={reason} out={out_msg}")
                return {"emitted": True, "rc": res.returncode, "out": out_msg, "state": target_state}
            except Exception as exc:
                log_hub(f"emit state={target_state} reason={reason} err={exc}")
                return {"emitted": True, "rc": -1, "err": str(exc), "state": target_state}

    def report_state(self, source: str, state: str, detail: str = "") -> dict:
        src = (source or "unknown").strip().lower()
        st = (state or "idle").strip().lower()
        if st not in VALID_STATES:
            return {"ok": False, "error": f"invalid state: {st}"}

        now = time.time()
        with self._lock:
            if st == "idle":
                self._sources.pop(src, None)
            else:
                self._sources[src] = {
                    "state": st,
                    "detail": detail,
                    "ts": now,
                }
            resolved, winner = self._resolve_locked(now)
            snapshot_sources = dict(self._sources)

        emit_info = self._emit_led_if_needed(resolved, reason=f"{src}:{st}({detail})")
        return {
            "ok": True,
            "source": src,
            "reported": st,
            "resolved": resolved,
            "winner": winner,
            "sources": snapshot_sources,
            "led": emit_info,
        }

    def set_focus(self, active: bool, site: str, browser: str, tab_id=None) -> dict:
        focus = write_web_focus(active, site, browser, tab_id)
        with self._lock:
            self._web_focus = focus
        return focus

    def enqueue_action(self, action: str) -> dict:
        act = (action or "").strip()
        if not act:
            return {"ok": False, "error": "empty action"}
        with self._action_cond:
            item = {
                "id": self._next_action_id,
                "action": act,
                "ts": time.time(),
            }
            self._next_action_id += 1
            self._actions.append(item)
            if len(self._actions) > 64:
                self._actions = self._actions[-32:]
            self._action_cond.notify_all()
        log_hub(f"enqueue web_action id={item['id']} action={act}")
        return {"ok": True, "item": item}

    def poll_actions(self, since_id: int, timeout_sec: float = 20.0) -> dict:
        timeout_sec = max(0.0, min(20.0, timeout_sec))
        deadline = time.monotonic() + timeout_sec
        with self._action_cond:
            while True:
                pending = [a for a in self._actions if a["id"] > since_id]
                if pending:
                    return {"ok": True, "actions": pending, "lastId": pending[-1]["id"]}
                rem = deadline - time.monotonic()
                if rem <= 0:
                    cur_last = self._actions[-1]["id"] if self._actions else since_id
                    return {"ok": True, "actions": [], "lastId": cur_last}
                self._action_cond.wait(timeout=rem)

    def snapshot(self) -> dict:
        now = time.time()
        with self._lock:
            resolved, winner = self._resolve_locked(now)
            return {
                "ok": True,
                "ledBin": LED_BIN,
                "resolved": resolved,
                "winner": winner,
                "lastEmitted": self._last_emitted,
                "daemonAlive": is_led_daemon_alive(),
                "sources": dict(self._sources),
                "webFocus": dict(self._web_focus),
            }

    def expiry_tick(self) -> None:
        now = time.time()
        with self._lock:
            prev_last = self._last_emitted
            resolved, winner = self._resolve_locked(now)
        if prev_last and resolved != prev_last:
            self._emit_led_if_needed(resolved, reason=f"ttl_resolve({winner or 'none'})")


def parse_codex_record(obj: dict) -> tuple[str, str] | None:
    rec_type = obj.get("type")
    payload = obj.get("payload")
    if not isinstance(payload, dict):
        return None
    ptype = payload.get("type")

    if rec_type == "event_msg":
        if ptype == "task_started":
            return ("running", "codex:task_started")
        if ptype in ("exec_approval_request", "apply_patch_approval_request"):
            return ("confirm", f"codex:{ptype}")
        if ptype in ("turn_aborted", "error"):
            return ("error", f"codex:{ptype}")
        if ptype == "task_complete":
            msg = payload.get("last_agent_message") or ""
            if isinstance(msg, str) and text_needs_confirmation(msg):
                return ("confirm", "codex:task_complete_confirm")
            return ("success", "codex:task_complete")
    elif rec_type == "response_item":
        if ptype in ("reasoning", "function_call", "custom_tool_call"):
            return ("running", f"codex:{ptype}")
    return None


class CodexWatcher(threading.Thread):
    def __init__(self, hub: StateHub, sessions_root: str = CODEX_SESSIONS_ROOT) -> None:
        super().__init__(daemon=True)
        self._hub = hub
        self._root = sessions_root
        self._offsets: dict[str, int] = {}
        self._watcher_seeded = False

    def _candidate_files(self) -> list[str]:
        if not os.path.isdir(self._root):
            return []
        pattern = os.path.join(self._root, "*", "*", "*", "*.jsonl")
        now = time.time()
        files = []
        for fp in glob.glob(pattern):
            try:
                if (now - os.path.getmtime(fp)) <= 600.0 or fp in self._offsets:
                    files.append(fp)
            except OSError:
                continue
        return sorted(files)

    def _seed_existing(self) -> None:
        for fp in self._candidate_files():
            try:
                self._offsets[fp] = os.path.getsize(fp)
            except OSError:
                pass
        self._watcher_seeded = True

    def poll_once(self) -> None:
        if not self._watcher_seeded:
            self._seed_existing()
            return

        for fp in self._candidate_files():
            try:
                size = os.path.getsize(fp)
            except OSError:
                continue
            prev_off = self._offsets.get(fp, 0)
            if size < prev_off:
                prev_off = 0
            if size == prev_off:
                continue

            try:
                with open(fp, "r", encoding="utf-8", errors="ignore") as fh:
                    fh.seek(prev_off)
                    chunk = fh.read()
                    new_off = fh.tell()
                self._offsets[fp] = new_off
            except OSError:
                continue

            latest_signal = None
            for line in chunk.splitlines():
                line = line.strip()
                if not line.startswith("{"):
                    continue
                try:
                    obj = json.loads(line)
                except Exception:
                    continue
                sig = parse_codex_record(obj)
                if sig is not None:
                    latest_signal = sig

            if latest_signal is not None:
                st, detail = latest_signal
                self._hub.report_state("codex", st, detail)

    def run(self) -> None:
        self._seed_existing()
        tick = 0
        while True:
            try:
                self.poll_once()
                tick += 1
                if tick % 10 == 0:
                    self._hub.expiry_tick()
            except Exception as exc:
                log_hub(f"CodexWatcher err={exc}")
            time.sleep(0.4)


def make_handler(hub: StateHub):
    class HubHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format, *args):
            return

        def _send_json(self, code: int, obj: dict) -> None:
            raw = json.dumps(obj, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(raw)

        def _read_json(self) -> dict:
            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                length = 0
            if length <= 0 or length > 1_048_576:
                return {}
            body = self.rfile.read(length)
            try:
                obj = json.loads(body.decode("utf-8", errors="ignore"))
                return obj if isinstance(obj, dict) else {}
            except Exception:
                return {}

        def do_OPTIONS(self):
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            if parsed.path == "/health":
                self._send_json(200, hub.snapshot())
                return
            if parsed.path == "/poll":
                qs = urllib.parse.parse_qs(parsed.query)
                try:
                    since = int((qs.get("since") or ["0"])[0])
                except ValueError:
                    since = 0
                try:
                    timeout = float((qs.get("timeout") or ["20"])[0])
                except ValueError:
                    timeout = 20.0
                self._send_json(200, hub.poll_actions(since_id=since, timeout_sec=timeout))
                return
            self._send_json(404, {"ok": False, "error": "not found"})

        def do_POST(self):
            parsed = urllib.parse.urlparse(self.path)
            data = self._read_json()

            if parsed.path == "/state":
                source = str(data.get("source") or "unknown")
                state = str(data.get("state") or "idle")
                detail = str(data.get("detail") or "")
                if "active" in data:
                    hub.set_focus(
                        active=bool(data.get("active")),
                        site=str(data.get("site") or ""),
                        browser=str(data.get("browser") or ""),
                        tab_id=data.get("tabId"),
                    )
                res = hub.report_state(source, state, detail)
                self._send_json(200 if res.get("ok") else 400, res)
                return

            if parsed.path == "/focus":
                focus = hub.set_focus(
                    active=bool(data.get("active")),
                    site=str(data.get("site") or ""),
                    browser=str(data.get("browser") or ""),
                    tab_id=data.get("tabId"),
                )
                self._send_json(200, {"ok": True, "webFocus": focus})
                return

            if parsed.path == "/web-action":
                action = str(data.get("action") or "")
                res = hub.enqueue_action(action)
                self._send_json(200 if res.get("ok") else 400, res)
                return

            self._send_json(404, {"ok": False, "error": "not found"})

    return HubHandler


class HubHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def main() -> None:
    hub = StateHub()
    watcher = CodexWatcher(hub)
    watcher.start()
    server = HubHTTPServer((HOST, PORT), make_handler(hub))
    log_hub(f"yogo-ai-hub started on http://{HOST}:{PORT} led_bin={LED_BIN}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
