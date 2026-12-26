import copy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
import smartfan_daemon as daemon
from fan_config import DEFAULT, load_config, save_json, validate
from test_controller import MOCK_FANS


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.hw = dict(fans=copy.deepcopy(MOCK_FANS), sensors={"TC1C": 45}, force_bits=3)
        self.smc = Mock()
        self.smc.status.return_value = self.hw
        with patch.object(daemon, "NativeSMCClient", return_value=self.smc), patch.object(daemon, "PowerMonitor"):
            self.ctrl = daemon.SmartFanController(load_config(DEFAULT))
        self.ctrl.power.read.return_value = "ac"
        self.addCleanup(self.ctrl.close)

    def test_loss_and_stable_recovery(self):
        self.hw["sensors"] = {"TCGC": 40, "TC1C": 0}
        self.assertEqual(self.ctrl.step()["mode"], "auto")
        self.smc.set_auto.assert_called_once()
        self.hw.update(sensors={"TC0F": 65}, force_bits=0)
        for _ in range(2):
            self.assertEqual(self.ctrl.step()["mode"], "auto")
        self.smc.set_fan.assert_not_called()
        self.assertEqual(self.ctrl.step()["mode"], "balanced")

    def test_emergency_during_recovery(self):
        self.hw["sensors"] = {}
        self.ctrl.step()
        self.hw["sensors"] = {"TC0E": 98}
        self.assertTrue(self.ctrl.step()["emergency"])
        self.smc.set_fan.assert_any_call(0, 6156)

    def test_partial_write_failure(self):
        self.smc.set_fan.side_effect = [None, OSError("fan 1")]
        self.assertIn("fan 1", self.ctrl.step()["warning"])
        self.assertFalse(self.ctrl.last_target_rpm)
        self.smc.set_auto.assert_called_once()

    def test_unconfirmed_auto(self):
        self.smc.status.side_effect = OSError("offline")
        self.smc.set_auto.side_effect = OSError("cannot restore")
        with patch.object(daemon.subprocess, "run", side_effect=OSError("offline")):
            state = self.ctrl.step()
        self.assertEqual(state["mode"], "unknown")
        self.assertIn("UNCONFIRMED", state["warning"])
        self.assertFalse(self.ctrl.in_auto_mode)

    def test_native_auto_readback(self):
        client = Mock()
        client.read_raw.return_value = ("ui16", bytes([0, 1]))
        with self.assertRaises(RuntimeError):
            daemon.NativeSMCClient.set_auto(client)

    def test_no_redundant_writes_and_reclaim(self):
        self.ctrl.step()
        for _ in range(100):
            self.ctrl.step()
        self.assertEqual(self.smc.set_fan.call_count, 2)
        self.hw["fans"][0]["forced"] = False
        self.hw["fans"][1]["target"] += 20
        self.ctrl.step()
        self.assertEqual(self.smc.set_fan.call_count, 4)
        self.ctrl.last_tick_wall -= 60
        self.ctrl.step()
        self.assertEqual(self.smc.set_fan.call_count, 6)

    def test_fan_fault_duration(self):
        for actual, forced, label in [(0, True, "feedback"), (800, True, "low RPM"), (2160, False, "mismatch")]:
            self.ctrl.last_target_rpm = {0: 2160}
            fans = [dict(MOCK_FANS[0], actual=actual, forced=forced)]
            self.assertFalse(self.ctrl.check_fans(fans, 0))
            self.assertIn(label, self.ctrl.check_fans(fans, 10))
            self.assertFalse(self.ctrl.check_fans(MOCK_FANS, 12))

    def test_emergency_cooldown(self):
        with patch.object(daemon.time, "monotonic", side_effect=[0, 2, 5, 6, 12]):
            decisions = [self.ctrl.compute_targets(MOCK_FANS, {"TC1C": t}, "ac")
                         for t in [94, 84, 86, 85, 85]]
        self.assertEqual([d["emergency"] for d in decisions], [True]*4 + [False])

    def test_boost_only_on_fast_rise(self):
        with patch.object(daemon.time, "monotonic", side_effect=[0, 2, 4]):
            self.ctrl.compute_targets(MOCK_FANS, {"TC1C": 60}, "ac")
            d = self.ctrl.compute_targets(MOCK_FANS, {"TC1C": 70}, "ac")
            steady = self.ctrl.compute_targets(MOCK_FANS, {"TC1C": 70}, "ac")
        curve = self.ctrl.config["profiles"]["balanced"]["curve"]
        self.assertGreater(d["duty_pct"], daemon.interpolate_curve(d["ema_temp"], curve))
        self.assertAlmostEqual(steady["duty_pct"], daemon.interpolate_curve(steady["ema_temp"], curve), delta=0.1)


class ConfigTests(unittest.TestCase):
    def test_reject_invalid(self):
        cfg = load_config(DEFAULT)
        self.assertEqual(cfg["mode"], "balanced")
        for key, value in [("mode", "oops"), ("ema_alpha_up", 2), ("emergency_cpu_max_c", 120),
                           ("poll_interval_sec", float("nan")), ("manual_rpm", True)]:
            with self.assertRaises(ValueError):
                validate(dict(cfg, **{key: value}))
        for curve in [[[20, 50], [20, 100]], [[10, 30], [40, 20]], [[20, 10], [40, 101]]]:
            cfg["profiles"]["balanced"]["curve"] = curve
            with self.assertRaises(ValueError):
                validate(cfg)

    def test_atomic_failure_preserves_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config.json"
            save_json(path, load_config(DEFAULT))
            with self.assertRaises(ValueError):
                save_json(path, {"bad": float("nan")})
            self.assertEqual(load_config(path), load_config(DEFAULT))
            self.assertEqual(list(path.parent.iterdir()), [path])

    def test_reload_rejects_bad_edit_and_accepts_repair(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp) / "config.json"
            save_json(cfg, dict(load_config(DEFAULT), mode="performance"))
            states = []

            def capture(path, state):
                states.append(state)
                if len(states) == 1:
                    cfg.write_text("{")
                elif len(states) == 2:
                    save_json(cfg, dict(load_config(DEFAULT), mode="silent"))

            hw = dict(fans=MOCK_FANS, sensors={"TC1C": 50}, force_bits=3)
            with patch.object(daemon, "CONFIG_PATH", cfg), \
                 patch.object(daemon, "STATE_PATH", Path(tmp) / "state"), \
                 patch.object(daemon, "NativeSMCClient") as client, \
                 patch.object(daemon, "PowerMonitor") as power, \
                 patch.object(daemon, "Event") as event, \
                 patch.object(daemon.signal, "signal"), \
                 patch.object(daemon, "save_json", side_effect=capture), \
                 patch.object(daemon.subprocess, "run"), patch.object(sys, "argv", ["daemon"]):
                power.return_value.read.return_value = "ac"
                event.return_value.is_set.side_effect = [False, False, False, True]
                client.return_value.status.return_value = hw
                self.assertEqual(daemon.main(), 0)
                client.return_value.set_auto.assert_called_once()
            self.assertEqual([s["mode"] for s in states], ["performance", "performance", "silent"])
            self.assertIn("Config:", states[1]["warning"])
            self.assertIsNone(states[2]["warning"])
