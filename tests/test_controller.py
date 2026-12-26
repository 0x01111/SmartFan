#!/usr/bin/python3
import sys
import unittest
from unittest.mock import patch
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))

from smartfan_daemon import (
    SmartFanController,
    compute_effective_temp,
    interpolate_curve,
    load_config,
)

MOCK_FANS = [
    {"id": 0, "name": "Left side", "actual": 2160.0, "min": 2160.0, "max": 6156.0, "target": 2160.0, "forced": True},
    {"id": 1, "name": "Right side", "actual": 2000.0, "min": 2000.0, "max": 5700.0, "target": 2000.0, "forced": True},
]


class TestSmartFanController(unittest.TestCase):
    def setUp(self):
        for name in ("NativeSMCClient", "PowerMonitor"):
            mock = patch("smartfan_daemon." + name)
            mock.start()
            self.addCleanup(mock.stop)
        self.cfg = load_config(ROOT / "config.default.json")
        self.cfg["mode"] = "balanced"

    def test_interpolate_curve_endpoints_and_midpoints(self):
        curve = [[55, 0], [65, 20], [75, 50], [88, 100]]
        self.assertEqual(interpolate_curve(40, curve), 0.0)
        self.assertEqual(interpolate_curve(55, curve), 0.0)
        self.assertAlmostEqual(interpolate_curve(60, curve), 10.0)
        self.assertAlmostEqual(interpolate_curve(70, curve), 35.0)
        self.assertEqual(interpolate_curve(88, curve), 100.0)
        self.assertEqual(interpolate_curve(95, curve), 100.0)

    def test_multi_sensor_fusion_battery_and_palm(self):
        # Cool CPU but hot battery -> Battery should drive control
        sensors = {"TC1C": 45.0, "TC2C": 45.0, "TC0E": 46.0, "TB0T": 40.0, "Ts0P": 28.0}
        eff, driver, _ = compute_effective_temp(sensors)
        self.assertEqual(driver, "Battery")
        self.assertAlmostEqual(eff, 55.0 + (40.0 - 34.0) * 3.0)

        # Cool CPU & battery, hot palm rest -> Palm should drive control
        sensors2 = {"TC1C": 45.0, "TC2C": 45.0, "TC0E": 46.0, "TB0T": 30.0, "Ts0P": 38.0}
        eff2, driver2, _ = compute_effective_temp(sensors2)
        self.assertEqual(driver2, "Palm")
        self.assertAlmostEqual(eff2, 55.0 + (38.0 - 33.0) * 3.5)

    def test_rate_limit_and_hysteresis(self):
        ctrl = SmartFanController(self.cfg, dry_run=True)
        # First tick at 50C -> min RPM
        d1 = ctrl.compute_targets(MOCK_FANS, {"TC1C": 50.0, "TC2C": 50.0, "TC0E": 50.0}, "ac")
        self.assertEqual(d1["targets"][0], 2160)
        self.assertEqual(d1["targets"][1], 2000)
        ctrl.last_target_rpm = dict(d1["targets"])

        # Sudden jump to 85C -> rate-limited to +450 RPM/tick
        ctrl.ema_temp = 85.0
        d2 = ctrl.compute_targets(MOCK_FANS, {"TC1C": 85.0, "TC2C": 85.0, "TC0E": 85.0}, "ac")
        self.assertEqual(d2["targets"][0], 2160 + 450)
        self.assertEqual(d2["targets"][1], 2000 + 450)

    def test_emergency_override_bypasses_rate_limit(self):
        ctrl = SmartFanController(self.cfg, dry_run=True)
        ctrl.last_target_rpm = {0: 2160.0, 1: 2000.0}
        ctrl.ema_temp = 60.0
        # CPU core hits 93C -> instant full speed!
        d = ctrl.compute_targets(MOCK_FANS, {"TC1C": 93.0, "TC2C": 70.0, "TC0E": 90.0}, "ac")
        self.assertTrue(d["emergency"])
        self.assertEqual(d["targets"][0], 6156)
        self.assertEqual(d["targets"][1], 5700)

    def test_battery_power_offset_quieter(self):
        ctrl_ac = SmartFanController(self.cfg, dry_run=True)
        ctrl_bat = SmartFanController(self.cfg, dry_run=True)
        sensors = {"TC1C": 70.0, "TC2C": 70.0, "TC0E": 70.0}
        d_ac = ctrl_ac.compute_targets(MOCK_FANS, sensors, "ac")
        d_bat = ctrl_bat.compute_targets(MOCK_FANS, sensors, "battery")
        self.assertLess(d_bat["duty_pct"], d_ac["duty_pct"])

    def test_auto_mode(self):
        cfg = dict(self.cfg)
        cfg["mode"] = "auto"
        ctrl = SmartFanController(cfg, dry_run=True)
        d = ctrl.compute_targets(MOCK_FANS, {"TC1C": 55.0, "TC2C": 55.0, "TC0E": 55.0}, "ac")
        self.assertEqual(d["mode"], "auto")
        self.assertEqual(d["targets"], {})

    def test_full_blast_mode(self):
        cfg = dict(self.cfg)
        cfg["mode"] = "full_blast"
        ctrl = SmartFanController(cfg, dry_run=True)
        ctrl.last_target_rpm = {0: 2160.0, 1: 2000.0}
        d = ctrl.compute_targets(MOCK_FANS, {"TC1C": 42.0, "TC2C": 42.0, "TC0E": 43.0}, "battery")
        self.assertEqual(d["mode"], "full_blast")
        self.assertEqual(d["duty_pct"], 100.0)
        self.assertEqual(d["targets"][0], 6156)
        self.assertEqual(d["targets"][1], 5700)

    def test_manual_rpm_mode_and_emergency_override(self):
        cfg = dict(self.cfg)
        cfg["mode"] = "manual"
        cfg["manual_rpm"] = 3500
        ctrl = SmartFanController(cfg, dry_run=True)
        ctrl.last_target_rpm = {0: 3400.0, 1: 3400.0}
        d = ctrl.compute_targets(MOCK_FANS, {"TC1C": 50.0, "TC2C": 50.0, "TC0E": 50.0}, "ac")
        self.assertEqual(d["mode"], "manual")
        self.assertEqual(d["targets"][0], 3500)
        self.assertEqual(d["targets"][1], 3500)
        # Emergency still overrides manual mode at >= 92C
        d_hot = ctrl.compute_targets(MOCK_FANS, {"TC1C": 93.0, "TC2C": 60.0, "TC0E": 85.0}, "ac")
        self.assertTrue(d_hot["emergency"])
        self.assertEqual(d_hot["targets"][0], 6156)

    def test_ssd_sensor_fusion(self):
        sensors = {"TC1C": 45.0, "TC2C": 45.0, "TC0E": 45.0, "TH0a": 65.0}
        eff, driver, summary = compute_effective_temp(sensors)
        self.assertEqual(driver, "SSD")
        self.assertEqual(summary["ssd"], 65.0)
        self.assertAlmostEqual(eff, 55.0 + (65.0 - 55.0) * 2.5)


if __name__ == "__main__":
    unittest.main()
