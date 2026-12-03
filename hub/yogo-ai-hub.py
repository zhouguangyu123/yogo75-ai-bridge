#!/usr/bin/env python3
"""YOGO 75 PRO Unified Local AI State Hub + Codex Session Watcher + Web Action Bridge."""
from __future__ import annotations

import datetime
import glob
import json
import math
import os
import re
import subprocess
import tempfile
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = os.environ.get("YOGO_HUB_HOST", "127.0.0.1")
PORT = int(os.environ.get("YOGO_HUB_PORT", "17575"))
HERE = os.path.dirname(os.path.abspath(__file__))
SUPPORT_DIR = os.path.expanduser("~/Library/Application Support/YogoAIBridge")
CONFIG_DIR = HERE if os.path.isfile(os.path.join(HERE, "led-config.json")) else SUPPORT_DIR
HUB_CONFIG_PATH = os.environ.get("HUB_CONFIG_PATH", os.path.join(CONFIG_DIR, "hub-config.json"))
LED_CONFIG_PATH = os.path.abspath(os.path.expanduser(os.environ.get("LED_CONFIG_PATH", os.path.join(CONFIG_DIR, "led-config.json"))))
LED_ENV = dict(os.environ, YOGO_LED_CONFIG=LED_CONFIG_PATH, YOGO_HUB_MANAGED="1")
RULES_PATH = os.environ.get("RULES_PATH", os.path.join(CONFIG_DIR, "rules.json"))
PREVIEW_PATH = "/tmp/yogo-preview-style.json"

LOGS_DIR = os.path.expanduser("~/Library/Logs")
HUB_LOG = os.path.join(LOGS_DIR, "YogoAIHub.log")
PID_FILE = os.path.join(LOGS_DIR, "YogoLED.pid")
WEB_FOCUS_FILE = os.environ.get("YOGO_WEB_FOCUS_FILE", "/tmp/yogo-web-active.json")

CODEX_SESSIONS_ROOT = os.path.expanduser("~/.codex/sessions")
STATE_PRIORITY = {"error": 5, "running": 4, "thinking": 3, "confirm": 2, "success": 1, "idle": 0}
STATE_TTL_SEC = {"running": 300, "thinking": 300, "confirm": 300, "error": 60, "success": 180, "idle": 0}
VALID_STATES = set(STATE_PRIORITY)
BUSY_STATES = {"error", "running", "thinking", "confirm"}
LINKAGE_MODES = ("smart", "desktop_only", "web_only", "all_recent", "paused")
DEFAULT_HUB_CONFIG = {
    "uiLanguage": "zh",
    "linkageMode": "smart",
    "webSideKeysEnabled": True,
    "axProbeEnabled": True,
    "enabledDesktopSources": dict.fromkeys(("antigravity", "codex", "claude-code", "desktop-ai"), True),
    "enabledWebSites": dict.fromkeys((
        "gemini", "glic", "chatgpt", "claude", "deepseek", "kimi", "doubao",
        "perplexity", "grok", "aistudio", "qianwen", "yuanbao",
    ), True),
    "customWebDomains": [],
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


def read_json_file(path: str) -> dict:
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict):
        raise ValueError(f"{os.path.basename(path)} must contain a JSON object")
    return data


def write_json_file(path: str, data: dict) -> None:
    directory = os.path.dirname(os.path.abspath(path))
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=f".{os.path.basename(path)}-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(data, fh, ensure_ascii=False, indent=2, allow_nan=False)
            fh.write("\n")
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, path)
    finally:
        try:
            os.unlink(tmp)
        except FileNotFoundError:
            pass


def int_range(low, high):
    return lambda v: type(v) is int and low <= v <= high


def number_range(low, high):
    return lambda v: type(v) in (int, float) and low <= v <= high


def hex_color(value):
    return isinstance(value, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", value) is not None


LED_FIELDS = {
    "fps": int_range(1, 20), "successIdleSec": int_range(0, 86400),
    "alertIdleSec": int_range(1, 86400), "runningMaxSec": int_range(1, 86400),
}
STYLE_FIELDS = {
    "kind": lambda v: v in ("effect", "static", "random", "preset", "custom"),
    "colorMode": lambda v: v in ("signature", "rainbow", "neon", "custom"),
    "primaryHex": hex_color, "secondaryHex": hex_color, "brightness": int_range(0, 100),
    "periodSec": number_range(0.5, 12), "speedScale": number_range(0.15, 3.5),
    "rotation": lambda v: type(v) is int, "presetMode": int_range(0, 255),
    "speed": int_range(1, 5), "randomSwitchSec": int_range(0, 60),
    "customFrames": lambda v: isinstance(v, list) and 1 <= len(v) <= 4 and all(
        isinstance(f, list) and len(f) <= 36 and all(hex_color(px) for px in f) for f in v),
    **dict.fromkeys(("effect", "staticPattern", "randomPool", "motionStyle", "direction"),
                    lambda v: isinstance(v, str)),
}


def validate_led_config(cfg: dict, *, legacy=False) -> dict:
    # Old files can contain mistyped fields. Omit those only when reading an existing file.
    def fields(values, rules, prefix=""):
        result = {}
        for key, check in rules.items():
            if key in values:
                if check(values[key]):
                    result[key] = values[key]
                elif not legacy:
                    raise ValueError(f"invalid {prefix}{key}")
        return result

    if not isinstance(cfg, dict):
        raise ValueError("LED config must be a JSON object")
    clean = fields(cfg, LED_FIELDS)
    if "states" in cfg:
        if not isinstance(cfg["states"], dict):
            if legacy:
                return clean
            raise ValueError("states must be a JSON object")
        clean["states"] = {}
        for state, style in cfg["states"].items():
            if state not in VALID_STATES | {"off"} or not isinstance(style, dict):
                if legacy:
                    continue
                raise ValueError(f"invalid states.{state}")
            clean["states"][state] = fields(style, STYLE_FIELDS, f"states.{state}.")
    return clean


def led_keys(config: dict) -> dict:
    return {**{k: v for k, v in config.items() if k != "states"},
            **{f"states.{k}": v for k, v in config.get("states", {}).items()}}


def source_ttls(config: dict) -> dict:
    result = STATE_TTL_SEC.copy()
    for key, states in (("runningMaxSec", ("running", "thinking")),
                        ("alertIdleSec", ("confirm", "error")), ("successIdleSec", ("success",))):
        if LED_FIELDS[key](config.get(key)):
            result.update(dict.fromkeys(states, config[key]))
    return result


class LEDRevisionConflict(Exception):
    def __init__(self, current: dict):
        self.current = current


def merge_hub_config(base: dict, patch: dict) -> dict:
    config = {**base, **patch}
    if config["uiLanguage"] not in ("zh", "en"):
        raise ValueError("uiLanguage must be zh or en")
    if config["linkageMode"] not in LINKAGE_MODES:
        raise ValueError(f"linkageMode must be one of {', '.join(LINKAGE_MODES)}")
    for key in ("webSideKeysEnabled", "axProbeEnabled"):
        if not isinstance(config[key], bool):
            raise ValueError(f"{key} must be a boolean")
    for key in ("enabledDesktopSources", "enabledWebSites"):
        flags = config[key]
        if not isinstance(flags, dict) or not all(isinstance(v, bool) for v in flags.values()):
            raise ValueError(f"{key} must map source names to booleans")
        config[key] = {**base[key], **flags}
    domains = config["customWebDomains"]
    if not isinstance(domains, list) or not all(isinstance(d, str) and d.strip() for d in domains):
        raise ValueError("customWebDomains must be a list of non-empty domain names")
    return config


def load_hub_config() -> dict:
    try:
        return merge_hub_config(DEFAULT_HUB_CONFIG, read_json_file(HUB_CONFIG_PATH))
    except FileNotFoundError:
        write_json_file(HUB_CONFIG_PATH, DEFAULT_HUB_CONFIG)
    except (OSError, ValueError) as exc:
        log_hub(f"load hub-config err={exc}")
    return merge_hub_config(DEFAULT_HUB_CONFIG, {})


def site_enabled(config: dict, site: str) -> bool:
    if site == "custom":
        return bool(config["customWebDomains"])
    return config["enabledWebSites"].get(site, False)


def web_keys_enabled(config: dict) -> bool:
    return config["webSideKeysEnabled"] and config["linkageMode"] not in ("desktop_only", "paused")


def write_web_focus(active: bool, site: str, browser: str, tab_id=None) -> dict:
    payload = {
        "active": bool(active),
        "site": site or "",
        "browser": browser or "",
        "tabId": tab_id,
        "ts": time.time(),
    }
    write_json_file(WEB_FOCUS_FILE, payload)
    return payload


class StateHub:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        # Serialize changes that drive the LED. Readers never wait for a LED command.
        self._led_lock = threading.Lock()
        self._config = load_hub_config()
        self._sources: dict = {}
        self._last_emitted: str = ""
        self._last_emit_ts: float = 0.0
        self._output = ""
        self._output_dirty = False
        self._led_revision = 1
        self._key_revisions: dict[str, int] = {}
        try:
            initial_led = read_json_file(LED_CONFIG_PATH)
        except (OSError, ValueError):
            initial_led = {}
        self._refresh_led_settings(validate_led_config(initial_led, legacy=True))
        self._preview_timer: threading.Timer | None = None
        self._preview_target = ""
        # Set by /release; keeps the firmware in control until a real AI event arrives.
        self._released = False
        self._focus_request = (False, "", "", None)
        self._focus_request_ts = 0.0
        self._web_focus: dict = write_web_focus(False, "", "", None)
        self._refresh_hardware()

        self._action_cond = threading.Condition()
        self._actions: list = []
        self._next_action_id: int = 1

    def _refresh_led_settings(self, config: dict) -> None:
        self._state_ttl = source_ttls(config)
        # Managed presets have no frame or idle daemon. Its absence is expected on a heartbeat.
        self._preset_states = {s for s, style in config.get("states", {}).items() if style.get("kind") == "preset"}

    def _prune_expired_locked(self, now: float) -> None:
        expired = []
        for src, info in self._sources.items():
            st = info.get("state", "idle")
            ttl = self._state_ttl[st]
            if ttl and (now - info["ts"]) >= ttl:
                expired.append(src)
        for src in expired:
            del self._sources[src]

    def _source_enabled(self, source: str) -> bool:
        if source.startswith("web-"):
            return site_enabled(self._config, source[4:])
        return source == "manual" or self._config["enabledDesktopSources"].get(source, False)

    def _resolve_locked(self, now: float) -> tuple[str, str]:
        self._prune_expired_locked(now)
        mode = self._config["linkageMode"]
        if mode == "paused":
            return "idle", ""
        candidates = []
        desktop_busy = False
        for src, info in self._sources.items():
            web = src.startswith("web-")
            if (web and mode == "desktop_only") or (not web and mode == "web_only"):
                continue
            if not web and info["state"] in BUSY_STATES:
                desktop_busy = True
            candidates.append((src, info))
        if mode == "smart" and desktop_busy:
            candidates = [item for item in candidates if not item[0].startswith("web-")]
        if not candidates:
            return "idle", ""

        def rank(item):
            info = item[1]
            priority = STATE_PRIORITY[info["state"]]
            return (info["ts"], priority) if mode == "all_recent" else (priority, info["ts"])

        winner, info = max(candidates, key=rank)
        return info["state"], winner

    def _output_target_locked(self, resolved: str) -> str:
        if self._config["linkageMode"] == "paused" or (self._released and resolved == "idle"):
            return "onboard"
        return resolved

    def _emit_led_if_needed(self, target_state: str, reason: str, force: bool = False) -> dict:
        # Caller holds _led_lock from arbitration through command completion.
        now = time.monotonic()
        if not force and self._preview_timer and target_state == self._preview_target:
            return {"emitted": False, "state": target_state}
        if not force and not self._output_dirty and target_state == self._last_emitted:
            if (target_state not in BUSY_STATES or target_state in self._preset_states
                    or (is_led_daemon_alive() and now - self._last_emit_ts < 90)):
                return {"emitted": False, "state": target_state}
        if self._preview_timer:
            self._cancel_preview_locked()
        with self._lock:
            self._output = ""
            self._output_dirty = True
        try:
            res = subprocess.run([LED_BIN, target_state], env=LED_ENV, capture_output=True, text=True, timeout=8)
            out_msg = (res.stdout or res.stderr or "").strip().replace("\n", " | ")
            if res.returncode == 0:
                with self._lock:
                    self._last_emitted = target_state
                    self._last_emit_ts = now
                    self._output = target_state
                    self._output_dirty = False
            log_hub(f"emit state={target_state} rc={res.returncode} reason={reason} out={out_msg}")
            return {"emitted": True, "rc": res.returncode, "out": out_msg, "state": target_state}
        except (OSError, subprocess.SubprocessError) as exc:
            log_hub(f"emit state={target_state} reason={reason} err={exc}")
            return {"emitted": True, "rc": -1, "err": str(exc), "state": target_state}

    def report_state(self, source: str, state: str, detail: str = "", *, clear_all: bool = False) -> dict:
        src = (source or "unknown").strip().lower()
        st = (state or "idle").strip().lower()
        if st not in VALID_STATES:
            return {"ok": False, "error": f"invalid state: {st}"}

        with self._led_lock:
            with self._lock:
                now = time.time()
                enabled = self._source_enabled(src) and self._config["linkageMode"] != "paused"
                if clear_all:
                    self._sources.clear()
                elif st == "idle":
                    self._sources.pop(src, None)
                elif enabled:
                    self._sources[src] = {"state": st, "detail": detail, "ts": now}
                    self._released = False
                resolved, winner = self._resolve_locked(now)
                emit_target = self._output_target_locked(resolved)
                snapshot_sources = dict(self._sources)
            emit_info = self._emit_led_if_needed(emit_target, reason=f"{src}:{st}({detail})",
                                                 force=clear_all or (src == "manual" and self._preview_timer is not None))
        return {
            "ok": True,
            "source": src,
            "reported": st,
            "resolved": resolved,
            "winner": winner,
            "sources": snapshot_sources,
            "led": emit_info,
        }

    def _apply_focus_locked(self) -> dict:
        active, site, browser, tab_id = self._focus_request
        allowed = web_keys_enabled(self._config) and site_enabled(self._config, site)
        fresh = time.time() - self._focus_request_ts < 30
        self._web_focus = write_web_focus(active and allowed and fresh, site, browser, tab_id)
        return self._web_focus

    def set_focus(self, active: bool, site: str, browser: str, tab_id=None) -> dict:
        with self._lock:
            self._focus_request = (active, site.strip().lower(), browser, tab_id)
            self._focus_request_ts = time.time()
            return self._apply_focus_locked()

    def hub_config(self) -> dict:
        with self._lock:
            return self._config

    def update_hub_config(self, patch: dict) -> dict:
        with self._led_lock:
            with self._lock:
                prev_mode = self._config.get("linkageMode")
                config = merge_hub_config(self._config, patch)
                write_json_file(HUB_CONFIG_PATH, config)
                self._config = config
                self._sources = {s: v for s, v in self._sources.items()
                                 if config["linkageMode"] != "paused" and self._source_enabled(s)}
                self._apply_focus_locked()
                resolved, _ = self._resolve_locked(time.time())
            if config["linkageMode"] == "paused":
                self._emit_led_if_needed("onboard", "hub-config:paused",
                                         force=prev_mode != "paused" or self._preview_timer is not None)
            else:
                with self._lock:
                    target = self._output_target_locked(resolved)
                self._emit_led_if_needed(target, "hub-config", force=prev_mode == "paused")
            return config

    def startup_sync(self) -> None:
        with self._led_lock:
            with self._lock:
                paused = self._config["linkageMode"] == "paused"
            if paused:
                self._emit_led_if_needed("onboard", "startup:paused", force=True)

    def release_to_onboard(self) -> dict:
        with self._led_lock:
            with self._lock:
                self._sources.clear()
                self._released = True
            emit_info = self._emit_led_if_needed("onboard", "manual:release", force=True)
        return {"ok": True, "resolved": "idle", "winner": "", "led": emit_info}

    def led_config(self) -> dict:
        with self._lock:
            return {**read_json_file(LED_CONFIG_PATH), "_revision": self._led_revision}

    def save_led_config(self, data: dict) -> dict:
        if not isinstance(data, dict):
            raise ValueError("LED config must be a JSON object")
        with self._led_lock:
            with self._lock:
                try:
                    old = validate_led_config(read_json_file(LED_CONFIG_PATH), legacy=True)
                except FileNotFoundError:
                    old = {}
                except ValueError:
                    if "patch" in data:
                        raise
                    old = {}  # A full replacement can repair an unreadable JSON document.
                if "patch" in data:
                    patch = validate_led_config(data["patch"])
                    base = data.get("baseRevision")
                    if type(base) is not int or base < 1:
                        raise ValueError("baseRevision must be a positive integer")
                    conflicts = [k for k in led_keys(patch)
                                 if base > self._led_revision or self._key_revisions.get(k, 1) > base]
                    if conflicts or base > self._led_revision:
                        raise LEDRevisionConflict({**old, "_revision": self._led_revision, "_conflicts": conflicts})
                    config = {**old, **patch}
                    if "states" in patch:
                        config["states"] = {**old.get("states", {}), **patch["states"]}
                else:
                    config = validate_led_config(data)
                write_json_file(LED_CONFIG_PATH, config)
                self._led_revision += 1
                revision = self._led_revision
                before, after = led_keys(old), led_keys(config)
                for key in before.keys() | after.keys():
                    if before.get(key) != after.get(key):
                        self._key_revisions[key] = revision
                self._refresh_led_settings(config)
                self._released = False
                paused = self._config.get("linkageMode") == "paused"
                state, _ = self._resolve_locked(time.time())
            led_rc = 0
            if not paused:
                led_rc = self._emit_led_if_needed(state, "led-config", force=True).get("rc", 0)
        return {**config, "_revision": revision, "_ledRc": led_rc}

    def _cancel_preview_locked(self) -> None:
        if self._preview_timer:
            self._preview_timer.cancel()
            self._preview_timer = None
        self._preview_target = ""
        try:
            os.unlink(PREVIEW_PATH)
        except FileNotFoundError:
            pass
        except OSError as exc:
            log_hub(f"preview file cleanup err={exc}")

    def _finish_preview(self) -> None:
        with self._led_lock:
            # A cancelled timer may already be waiting on the lock behind a newer preview.
            if self._preview_timer is not threading.current_thread():
                return
            self._cancel_preview_locked()
            self._restore_output("preview ended")

    def _restore_output(self, reason: str) -> None:
        # Caller holds _led_lock. Resolve again because sources may have expired during preview.
        with self._lock:
            state, _ = self._resolve_locked(time.time())
            target = self._output_target_locked(state)
        self._emit_led_if_needed(target, reason, force=True)

    def preview(self, data: dict) -> dict:
        duration = data.get("durationSec", 6)
        if type(duration) not in (float, int) or (type(duration) is float and not math.isfinite(duration)):
            raise ValueError("durationSec must be a finite number")
        duration = max(1, min(15, duration))  # The LED driver accepts 1–15 seconds.
        candidate = data.get("candidateId")
        if candidate is not None and (not isinstance(candidate, str) or not re.fullmatch(r"[A-Za-z0-9_]+", candidate)):
            raise ValueError("invalid candidateId")
        style = data.get("style", {k: v for k, v in data.items() if k not in ("durationSec", "candidateId")})
        if not isinstance(style, dict):
            raise ValueError("style must be a JSON object")
        with self._led_lock:
            if self._preview_timer:
                self._cancel_preview_locked()
            with self._lock:
                self._output_dirty = True
                self._output = ""
                state, _ = self._resolve_locked(time.time())
                self._preview_target = self._output_target_locked(state)
            try:
                write_json_file(PREVIEW_PATH, style)
                args = [LED_BIN, "--preview-json", PREVIEW_PATH, f"{duration:g}"]
                if candidate:
                    args.append(candidate)
                result = subprocess.run(args, env=LED_ENV,
                                        capture_output=True, text=True, timeout=max(8, duration + 3), check=True)
                with self._lock:
                    self._output = "preview"
                self._preview_timer = threading.Timer(duration, self._finish_preview)
                self._preview_timer.daemon = True
                self._preview_timer.start()
            except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
                self._cancel_preview_locked()
                self._restore_output("preview launch failed")
                raise
            return {"ok": True, "durationSec": duration, "out": result.stdout.strip()}

    def enqueue_action(self, action: str) -> dict:
        act = (action or "").strip()
        if not act:
            return {"ok": False, "error": "empty action"}
        with self._lock:
            if not web_keys_enabled(self._config):
                return {"ok": True, "ignored": True}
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
            if since_id >= self._next_action_id:
                since_id = 0  # An extension can outlive a restarted hub.
            while True:
                pending = [a for a in self._actions if a["id"] > since_id]
                if pending:
                    return {"ok": True, "actions": pending, "lastId": pending[-1]["id"]}
                rem = deadline - time.monotonic()
                if rem <= 0:
                    cur_last = self._actions[-1]["id"] if self._actions else since_id
                    return {"ok": True, "actions": [], "lastId": cur_last}
                self._action_cond.wait(timeout=rem)

    def _refresh_hardware(self) -> None:
        try:
            res = subprocess.run([LED_BIN, "--status"], env=LED_ENV, capture_output=True, text=True, timeout=2, check=True)
            hardware = json.loads(res.stdout)
            if not isinstance(hardware, dict):
                raise ValueError("invalid --status response")
        except (OSError, ValueError, subprocess.SubprocessError) as exc:
            hardware = {"connected": None, "error": str(exc)}
        with self._lock:
            self._hardware = hardware
            self._hardware_due = time.monotonic() + 4

    def snapshot(self) -> dict:
        with self._lock:
            if time.monotonic() >= self._hardware_due:
                self._hardware_due = float("inf")
                threading.Thread(target=self._refresh_hardware, daemon=True).start()
            resolved, winner = self._resolve_locked(time.time())
            return {
                "ok": True,
                "ledBin": LED_BIN,
                "resolved": resolved,
                "winner": winner,
                "lastEmitted": self._last_emitted,
                "output": self._output,
                "ledRevision": self._led_revision,
                "daemonAlive": is_led_daemon_alive(),
                "hardware": self._hardware,
                "hubConfig": self._config,
                "sources": dict(self._sources),
                "webFocus": dict(self._web_focus),
            }

    def expiry_tick(self) -> None:
        with self._led_lock:
            with self._lock:
                resolved, winner = self._resolve_locked(time.time())
                emit_target = self._output_target_locked(resolved)
            if self._preview_timer:
                if emit_target == self._preview_target:
                    return
            elif not self._output_dirty and self._last_emitted in ("", emit_target):
                return
            self._emit_led_if_needed(emit_target, reason=f"ttl_resolve({winner or 'none'})")


def parse_codex_record(obj: dict) -> tuple[str, str] | None:
    rec_type = obj.get("type")
    payload = obj.get("payload")
    if not isinstance(payload, dict):
        return None
    ptype = payload.get("type")

    if rec_type == "event_msg":
        if ptype in ("task_started", "function_call", "custom_tool_call"):
            return ("running", f"codex:{ptype}")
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
        if ptype == "reasoning":
            return ("thinking", "codex:reasoning")
        if ptype in ("function_call", "custom_tool_call"):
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
                with open(fp, "rb") as fh:
                    fh.seek(prev_off)
                    raw = fh.read()
            except OSError:
                continue
            last_nl = raw.rfind(b"\n")
            if last_nl < 0:
                continue  # Half-written line; retry next poll.
            self._offsets[fp] = prev_off + last_nl + 1
            chunk = raw[:last_nl + 1].decode("utf-8", errors="ignore")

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
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > 1_048_576:
                self.close_connection = True
                raise ValueError("expected a JSON body of at most 1 MiB")
            obj = json.loads(self.rfile.read(length).decode("utf-8"))
            if not isinstance(obj, dict):
                raise ValueError("expected a JSON object")
            return obj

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
            if parsed.path == "/hub-config":
                self._send_json(200, hub.hub_config())
                return
            if parsed.path in ("/led-config", "/rules"):
                try:
                    config = hub.led_config() if parsed.path == "/led-config" else read_json_file(RULES_PATH)
                except (OSError, ValueError) as exc:
                    self._send_json(500, {"ok": False, "error": str(exc)})
                    return
                self._send_json(200, config)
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
            try:
                self._post(urllib.parse.urlparse(self.path).path, self._read_json())
            except LEDRevisionConflict as exc:
                self._send_json(409, exc.current)
            except ValueError as exc:
                self._send_json(400, {"ok": False, "error": str(exc)})
            except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
                self._send_json(500, {"ok": False, "error": str(exc)})

        def _post(self, path: str, data: dict) -> None:
            if path == "/hub-config":
                self._send_json(200, hub.update_hub_config(data))
                return
            if path == "/led-config":
                self._send_json(200, hub.save_led_config(data))
                return
            if path == "/rules":
                write_json_file(RULES_PATH, data)
                self._send_json(200, data)
                return
            if path == "/preview":
                self._send_json(200, hub.preview(data))
                return
            if path == "/release":
                self._send_json(200, hub.release_to_onboard())
                return
            if path == "/force-state":
                state = str(data.get("state") or "").strip().lower()
                if state not in VALID_STATES:
                    raise ValueError("invalid or missing state")
                res = hub.report_state("manual", state, "force-state", clear_all=state == "idle")
                self._send_json(200, res)
                return
            if path == "/state":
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

            if path == "/focus":
                focus = hub.set_focus(
                    active=bool(data.get("active")),
                    site=str(data.get("site") or ""),
                    browser=str(data.get("browser") or ""),
                    tab_id=data.get("tabId"),
                )
                self._send_json(200, {"ok": True, "webFocus": focus})
                return

            if path == "/web-action":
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
    hub.startup_sync()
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
