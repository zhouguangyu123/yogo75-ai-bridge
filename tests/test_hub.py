"""Offline Hub regressions. The HTTP handlers use memory streams and every driver call is replaced."""
import importlib.util
import io
import json
import os
import subprocess
import tempfile
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import Mock, patch


HUB = Path(__file__).resolve().parents[1] / "hub" / "yogo-ai-hub.py"
CONFIG = {"fps": 8, "runningMaxSec": 11, "alertIdleSec": 7, "successIdleSec": 3,
          "states": {"running": {"kind": "random", "randomSwitchSec": 0}, "idle": {"kind": "preset"}}}


class ManualTimer:
    def __init__(self, seconds, callback):
        self.seconds = seconds
        self.callback = callback
        self.cancelled = False

    def start(self):
        pass

    def cancel(self):
        self.cancelled = True

    def fire(self):
        # Also permits a cancelled callback which was already waiting for the LED lock.
        with patch.object(threading, "current_thread", return_value=self):
            self.callback()


class HubTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.led = root / "led.json"
        self.led.write_text(json.dumps(CONFIG))
        env = {"LED_CONFIG_PATH": str(self.led), "HUB_CONFIG_PATH": str(root / "hub.json"),
               "YOGO_WEB_FOCUS_FILE": str(root / "focus.json")}
        spec = importlib.util.spec_from_file_location("yogo_hub_test", HUB)
        self.module = importlib.util.module_from_spec(spec)
        with patch.dict(os.environ, env):
            spec.loader.exec_module(self.module)
        self.module.PREVIEW_PATH = str(root / "preview.json")
        self.now = 1000
        self.codes = {}
        self.commands = []
        self.styles = []
        mocks = [
            patch.object(self.module.subprocess, "run", side_effect=self.driver),
            patch.object(self.module, "log_hub"),
            patch.object(self.module, "is_led_daemon_alive", return_value=True),
            patch.object(self.module.threading, "Timer", ManualTimer),
            patch.object(self.module.time, "time", lambda: self.now),
        ]
        for mock in mocks:
            mock.start()
            self.addCleanup(mock.stop)
        self.hub = self.module.StateHub()

    def driver(self, args, *, env, check=False, **kwargs):
        self.assertEqual(env["YOGO_HUB_MANAGED"], "1")
        self.assertEqual(env["YOGO_LED_CONFIG"], str(self.led))
        self.commands.append(args[1:])
        if args[1] == "--preview-json":
            self.styles.append(json.loads(Path(args[2]).read_text()))
        codes = self.codes.get(args[1], [])
        rc = codes.pop(0) if codes else 0
        result = subprocess.CompletedProcess(args, rc, '{"connected":true}', "")
        if check:
            result.check_returncode()
        return result

    def request(self, path, body=None):
        handler_type = self.module.make_handler(self.hub)
        handler = handler_type.__new__(handler_type)
        handler.path = path
        handler._send_json = Mock()
        if body is None:
            handler.do_GET()
        else:
            raw = json.dumps(body).encode()
            handler.headers = {"Content-Length": str(len(raw))}
            handler.rfile = io.BytesIO(raw)
            handler.do_POST()
        return handler._send_json.call_args.args

    def save(self, patch_data, base=1):
        return self.request("/led-config", {"patch": patch_data, "baseRevision": base})

    def output(self):
        return self.request("/health")[1]["output"]

    def test_failed_restore_retries_until_ack_then_stops(self):
        self.assertEqual(self.output(), "")
        self.hub.release_to_onboard()
        self.hub.preview({"style": {"kind": "preset"}})
        self.assertEqual(self.output(), "preview")
        self.hub.expiry_tick()
        self.assertEqual(self.commands[-1][0], "--preview-json")
        self.codes["onboard"] = [1, 2, 0]
        self.hub._preview_timer.fire()
        self.assertEqual(self.output(), "")
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "")
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "onboard")
        length = len(self.commands)
        self.hub.expiry_tick()
        self.assertEqual(len(self.commands), length)
        self.assertEqual(self.commands[-3:], [["onboard"]] * 3)

    def test_failed_replacement_restores_immediately_and_retries(self):
        self.hub.report_state("codex", "running")
        self.hub.preview({"kind": "static"})
        old = self.hub._preview_timer
        self.codes["--preview-json"] = [1]
        self.codes["running"] = [1]
        self.assertEqual(self.request("/preview", {"kind": "preset"})[0], 500)
        self.assertTrue(old.cancelled)
        self.assertEqual(self.commands[-1], ["running"])
        self.assertEqual(self.output(), "")
        old.fire()
        self.now += 11
        self.hub.expiry_tick()
        self.assertEqual(self.commands[-1], ["idle"])
        self.assertEqual(self.output(), "idle")

    def test_preview_candidate_stale_timer_and_same_target_force(self):
        self.hub.report_state("codex", "running")
        self.hub.preview({"style": {"kind": "preset"}})
        old = self.hub._preview_timer
        code, _ = self.request("/preview", {"kind": "random", "randomSwitchSec": 0,
                                           "durationSec": 3, "candidateId": "logo_gemini"})
        self.assertEqual(code, 200)
        self.assertEqual(self.styles[-1], {"kind": "random", "randomSwitchSec": 0})
        self.assertEqual(self.commands[-1], ["--preview-json", self.module.PREVIEW_PATH, "3", "logo_gemini"])
        old.fire()
        self.assertEqual(self.output(), "preview")
        self.assertIsNotNone(self.hub._preview_timer)
        self.assertEqual(self.request("/preview", {"style": {}, "candidateId": "--no-restore"})[0], 400)
        self.hub.report_state("codex", "running")  # A duplicate heartbeat leaves the preview alone.
        self.assertEqual(self.output(), "preview")
        self.request("/force-state", {"state": "running"})
        self.assertEqual(self.output(), "running")
        self.assertIsNone(self.hub._preview_timer)

    def test_paused_startup_and_manual_release_latch(self):
        self.hub.update_hub_config({"linkageMode": "paused"})
        self.hub = self.module.StateHub()
        self.codes["onboard"] = [1]
        self.hub.startup_sync()
        self.assertEqual(self.output(), "")
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "onboard")
        self.hub.preview({"style": {"kind": "static"}})
        self.hub._preview_timer.fire()
        self.assertEqual(self.output(), "onboard")
        self.hub.update_hub_config({"linkageMode": "smart"})
        self.hub.release_to_onboard()
        self.hub.report_state("codex", "idle")
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "onboard")
        self.hub.report_state("codex", "thinking")
        self.assertEqual(self.output(), "thinking")

    def test_first_preview_survives_idle_heartbeat_and_timer_failure_is_recoverable(self):
        self.hub.preview({"kind": "effect"})
        self.hub.report_state("codex", "idle")
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "preview")
        self.codes["idle"] = [1]
        with patch.object(ManualTimer, "start", side_effect=RuntimeError("timer unavailable")):
            self.assertEqual(self.request("/preview", {"kind": "preset"})[0], 500)
        self.assertIsNone(self.hub._preview_timer)
        self.assertEqual(self.commands[-1], ["idle"])
        self.assertEqual(self.output(), "")
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "idle")

    def test_managed_busy_preset_needs_no_daemon_for_duplicate_heartbeat(self):
        self.save({"states": {"running": {"kind": "preset", "presetMode": 6}}})
        with patch.object(self.module, "is_led_daemon_alive", return_value=False):
            self.hub.report_state("codex", "running")
            count = len(self.commands)
            self.hub.report_state("codex", "running")
            self.assertEqual(len(self.commands), count)
            self.now += 11
            self.hub.expiry_tick()
            self.assertEqual(self.output(), "idle")

    def test_source_ttls_and_zero_success(self):
        for state, ttl in (("running", 11), ("thinking", 11), ("error", 7), ("confirm", 7), ("success", 3)):
            with self.subTest(state=state):
                self.hub.report_state("codex", state)
                self.now += ttl - 0.01
                self.assertEqual(self.hub.snapshot()["resolved"], state)
                self.now += 0.02
                self.hub.expiry_tick()
                self.assertEqual(self.output(), "idle")
        self.hub.report_state("codex", "success")
        self.save({"successIdleSec": 0})
        self.now += 1_000_000
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "success")
        self.save({"successIdleSec": 5}, 2)
        self.assertEqual(self.output(), "idle")

    def test_unreadable_ttl_uses_original_defaults(self):
        self.led.write_text("{")
        self.hub = self.module.StateHub()
        self.hub.report_state("codex", "error")
        self.now += 59
        self.assertEqual(self.hub.snapshot()["resolved"], "error")
        self.now += 1
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "idle")

    def test_invalid_full_and_patch_writes_are_atomic(self):
        with self.assertRaises(ValueError):
            self.hub.save_led_config(None)
        cases = [{"fps": x} for x in (True, 0, 21, 8.5, "8")]
        cases += [{"successIdleSec": -1}, {"successIdleSec": 86401}, {"alertIdleSec": 0},
                  {"runningMaxSec": 86401}, {"states": []}, {"states": {"other": {}}}, {"states": {"off": None}}]
        bad_style = [("kind", "unknown"), ("colorMode", []), ("primaryHex", "FFFFFF"), ("secondaryHex", "#12GG00"),
                     ("brightness", True), ("brightness", 101), ("periodSec", 12.1), ("periodSec", float("nan")),
                     ("speedScale", 0.14), ("speedScale", False), ("rotation", 1.1), ("presetMode", 256),
                     ("speed", 0), ("randomSwitchSec", 61), ("effect", 1), ("direction", True),
                     ("customFrames", []), ("customFrames", [[]] * 5), ("customFrames", [["#FFFFFF"] * 37]),
                     ("customFrames", [["white"]]), ("customFrames", ["#000000"])]
        cases += [{"states": {"idle": {field: value}}} for field, value in bad_style]
        original = self.led.read_bytes()
        for bad in cases:
            with self.subTest(bad=bad):
                self.assertEqual(self.save(bad)[0], 400)
                self.assertEqual(self.request("/led-config", bad)[0], 400)
        for base in (True, "1", 0, None):
            self.assertEqual(self.save({"fps": 10}, base)[0], 400)
        self.assertEqual(self.led.read_bytes(), original)
        self.assertEqual(self.request("/led-config")[1]["_revision"], 1)
        self.assertEqual(self.commands, [["--status"]])

    def test_valid_limits_unknown_fields_and_legacy_full_replacement(self):
        style = {"kind": "custom", "colorMode": "neon", "primaryHex": "#aa00FF", "secondaryHex": "#000000",
                 "rotation": -450, "brightness": 0, "periodSec": 0.5, "speedScale": 3.5, "presetMode": 255,
                 "speed": 5, "randomSwitchSec": 60, "customFrames": [["#ABCDEF"] * 36] * 4}
        full = {"fps": 20, "successIdleSec": 0, "alertIdleSec": 1, "runningMaxSec": 86400,
                "states": {"off": {**style, "unknownStyle": 1}}, "unknown": 7, "_revision": 99}
        code, saved = self.request("/led-config", full)
        self.assertEqual((code, saved["_revision"], saved["_ledRc"]), (200, 2, 0))
        disk = json.loads(self.led.read_text())
        self.assertEqual(disk["states"], {"off": style})
        self.assertTrue(disk.keys().isdisjoint({"_revision", "_ledRc", "unknown"}))
        self.assertEqual(self.request("/led-config")[1], {**disk, "_revision": 2})
        self.assertEqual(self.hub.snapshot()["ledRevision"], 2)
        self.assertEqual(self.save({"states": {"running": {"brightness": 90}}})[0], 409)  # Deleted by full write.

    def test_two_concurrent_clients_modify_disjoint_or_same_states(self):
        def race(left, right, base):
            gate = threading.Barrier(2)
            def send(data):
                gate.wait(timeout=3)
                return self.save(data, base)
            with ThreadPoolExecutor(max_workers=2) as workers:
                return list(workers.map(send, (left, right)))

        a, b = race({"states": {"running": {"brightness": 40}}}, {"states": {"idle": {"kind": "static"}}}, 1)
        self.assertEqual((a[0], b[0]), (200, 200))
        self.assertEqual(self.request("/led-config")[1]["states"], {"running": {"brightness": 40}, "idle": {"kind": "static"}})
        a, b = sorted(race({"states": {"running": {"brightness": 50}}}, {"states": {"running": {"brightness": 60}}}, 3),
                      key=lambda response: response[0])
        self.assertEqual((a[0], b[0]), (200, 409))
        self.assertEqual(b[1]["_revision"], 4)
        self.assertEqual(b[1]["_conflicts"], ["states.running"])
        self.assertEqual(b[1]["states"], json.loads(self.led.read_text())["states"])

    def test_conflict_even_if_value_changed_back_and_rejects_whole_patch(self):
        self.save({"fps": 12})
        self.save({"fps": 8}, 2)
        code, current = self.save({"fps": 9, "states": {"idle": {"speed": 5}}})
        self.assertEqual((code, current["_conflicts"], current["_revision"]), (409, ["fps"], 3))
        self.assertEqual(current["states"]["idle"], CONFIG["states"]["idle"])
        self.assertEqual(self.save({"fps": 8}, 99)[0], 409)
        self.assertEqual(self.save({"runningMaxSec": 15})[0], 200)

    def test_write_failure_leaves_version_and_output_unchanged(self):
        self.hub.release_to_onboard()
        with patch.object(self.module, "write_json_file", side_effect=OSError("disk full")):
            self.assertEqual(self.save({"fps": 10})[0], 500)
        self.assertEqual(self.request("/led-config")[1], {**CONFIG, "_revision": 1})
        self.assertEqual(self.output(), "onboard")
        self.codes["idle"] = [1]
        code, saved = self.save({"fps": 10})
        self.assertEqual((code, saved["_ledRc"], saved["_revision"]), (200, 1, 2))
        self.assertEqual(self.output(), "")
        self.hub.expiry_tick()
        self.assertEqual(self.output(), "idle")

    def test_old_mistyped_file_can_be_edited_with_a_valid_patch(self):
        self.led.write_text(json.dumps({**CONFIG, "fps": "8"}))
        self.assertEqual(self.save({"states": {"idle": {"kind": "effect"}}})[0], 200)
        disk = json.loads(self.led.read_text())
        self.assertNotIn("fps", disk)
        self.assertEqual(disk["states"]["running"], CONFIG["states"]["running"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
