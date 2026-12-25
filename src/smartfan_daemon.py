#!/usr/bin/python3
"""
SmartFan Daemon - Intelligent multi-sensor fan controller for Intel MacBook Pro.

Features:
- Multi-sensor thermal fusion (CPU cores, PECI, iGPU, PCH, Battery, Palm Rest)
- Asymmetric EMA smoothing (fast ramp-up, smooth cool-down)
- Piecewise linear curves with hot-reloadable modes (balanced/silent/performance/auto)
- AC vs Battery power source awareness
- Hysteresis deadband + asymmetric RPM rate limiting
- Emergency thermal override + guaranteed SMC auto-restore on exit
"""

import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Dict, List, Optional, Tuple

BASE_DIR = Path(__file__).resolve().parent.parent
SMC_TOOL = BASE_DIR / "bin" / "smc-tool"
CONFIG_PATH = BASE_DIR / "config.json"
STATE_PATH = Path("/tmp/smartfan_state.json")


def log(msg: str) -> None:
    ts = time.strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{ts}] {msg}", flush=True)


def load_config(path: Path = CONFIG_PATH) -> dict:
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def get_power_source() -> str:
    try:
        out = subprocess.check_output(
            ["/usr/bin/pmset", "-g", "batt"],
            stderr=subprocess.DEVNULL,
            timeout=2,
            text=True,
        )
        if "Battery Power" in out:
            return "battery"
        return "ac"
    except Exception:
        return "ac"


def compute_effective_temp(sensors: Dict[str, float]) -> Tuple[float, str, Dict[str, float]]:
    """Fuse multiple thermal sensors into an effective control temperature."""
    cores = [sensors[k] for k in ("TC1C", "TC2C", "TC3C", "TC4C") if k in sensors]
    cpu_avg = sum(cores) / len(cores) if cores else sensors.get("TC0E", 50.0)
    cpu_max = max(cores) if cores else cpu_avg
    cpu_peci = max(sensors.get("TC0E", cpu_avg), sensors.get("TC0F", cpu_avg))

    # Weighted CPU temperature: balances average load with hot single-core bursts
    cpu_fused = max(0.6 * cpu_avg + 0.4 * cpu_max, cpu_peci - 1.5)

    candidates: List[Tuple[float, str]] = [(cpu_fused, "CPU")]

    gpu = sensors.get("TCGC")
    if gpu is not None:
        candidates.append((gpu, "GPU"))

    pch = sensors.get("TPCD")
    if pch is not None:
        candidates.append((pch - 5.0, "PCH"))

    batt_vals = [sensors[k] for k in ("TB0T", "TB1T", "TB2T") if k in sensors]
    batt = max(batt_vals) if batt_vals else None
    if batt is not None and batt > 34.0:
        # Map battery > 34C aggressively so battery stays cool & healthy
        batt_eq = 55.0 + (batt - 34.0) * 3.0
        candidates.append((batt_eq, "Battery"))

    palm_vals = [sensors[k] for k in ("Ts0P", "Ts1P") if k in sensors]
    palm = max(palm_vals) if palm_vals else None
    if palm is not None and palm > 33.0:
        palm_eq = 55.0 + (palm - 33.0) * 3.5
        candidates.append((palm_eq, "Palm"))

    ssd_vals = [sensors[k] for k in ("TH0a", "TH0b", "TH0c", "TH0P") if k in sensors]
    ssd = max(ssd_vals) if ssd_vals else None
    if ssd is not None and ssd > 55.0:
        ssd_eq = 55.0 + (ssd - 55.0) * 2.5
        candidates.append((ssd_eq, "SSD"))

    heatsink_vals = [sensors[k] for k in ("Th1H", "Th2H") if k in sensors]
    heatsink = max(heatsink_vals) if heatsink_vals else None

    eff_temp, driver = max(candidates, key=lambda x: x[0])

    summary = {
        "cpu_avg": round(cpu_avg, 1),
        "cpu_max": round(cpu_max, 1),
        "cpu_peci": round(cpu_peci, 1),
        "gpu": round(gpu, 1) if gpu is not None else None,
        "pch": round(pch, 1) if pch is not None else None,
        "ssd": round(ssd, 1) if ssd is not None else None,
        "heatsink": round(heatsink, 1) if heatsink is not None else None,
        "battery": round(batt, 1) if batt is not None else None,
        "palm": round(palm, 1) if palm is not None else None,
    }
    return eff_temp, driver, summary


def interpolate_curve(temp: float, curve: List[List[float]]) -> float:
    """Piecewise linear interpolation returning fan duty cycle in [0, 100]."""
    if not curve:
        return 0.0
    if temp <= curve[0][0]:
        return float(curve[0][1])
    if temp >= curve[-1][0]:
        return float(curve[-1][1])
    for i in range(len(curve) - 1):
        t0, p0 = curve[i]
        t1, p1 = curve[i + 1]
        if t0 <= temp <= t1:
            if t1 == t0:
                return float(p1)
            ratio = (temp - t0) / (t1 - t0)
            return float(p0 + ratio * (p1 - p0))
    return float(curve[-1][1])


class SmartFanController:
    def __init__(self, config: dict, dry_run: bool = False) -> None:
        self.config = config
        self.dry_run = dry_run
        self.ema_temp: Optional[float] = None
        self.last_target_rpm: Dict[int, float] = {}
        self.power_source: str = "ac"
        self.last_power_check: float = 0.0
        self.last_tick_wall: Optional[float] = None
        self.in_auto_mode: bool = False

    def update_config(self, config: dict) -> None:
        self.config = config

    def smc_status(self) -> dict:
        out = subprocess.check_output([str(SMC_TOOL), "status"], timeout=3, text=True)
        return json.loads(out)

    def smc_set(self, fan_id: int, rpm: float) -> None:
        if self.dry_run:
            return
        subprocess.run(
            [str(SMC_TOOL), "set", str(fan_id), f"{rpm:.0f}"],
            check=True,
            timeout=3,
            stdout=subprocess.DEVNULL,
        )

    def smc_auto(self) -> None:
        if self.dry_run:
            return
        subprocess.run(
            [str(SMC_TOOL), "auto"],
            check=False,
            timeout=3,
            stdout=subprocess.DEVNULL,
        )

    def compute_targets(
        self,
        fans: List[dict],
        sensors: Dict[str, float],
        power_source: str,
    ) -> dict:
        mode = self.config.get("mode", "balanced")
        raw_temp, driver, summary = compute_effective_temp(sensors)

        # Asymmetric EMA smoothing
        if self.ema_temp is None:
            self.ema_temp = raw_temp
        else:
            alpha = (
                self.config.get("ema_alpha_up", 0.45)
                if raw_temp > self.ema_temp
                else self.config.get("ema_alpha_down", 0.18)
            )
            self.ema_temp = alpha * raw_temp + (1.0 - alpha) * self.ema_temp

        # Emergency thermal failsafe check
        emerg_cpu = self.config.get("emergency_cpu_max_c", 92.0)
        emerg_peci = self.config.get("emergency_peci_c", 94.0)
        emergency = (
            summary["cpu_max"] >= emerg_cpu or summary["cpu_peci"] >= emerg_peci
        )

        # Effective curve lookup
        profiles = self.config.get("profiles", {})
        if mode == "auto" and not emergency:
            return {
                "mode": "auto",
                "emergency": False,
                "power_source": power_source,
                "raw_temp": round(raw_temp, 2),
                "ema_temp": round(self.ema_temp, 2),
                "driver": driver,
                "duty_pct": None,
                "targets": {},
                "summary": summary,
            }

        is_full_blast = (mode == "full_blast") or emergency
        is_manual = (mode == "manual") and not emergency
        profile = profiles.get(mode) or profiles.get("balanced")
        curve = profile["curve"]

        # Battery offset makes balanced/silent slightly quieter on battery
        temp_for_curve = self.ema_temp
        if power_source == "battery" and mode in ("balanced", "silent"):
            temp_for_curve -= float(self.config.get("battery_temp_offset_c", 3.0))

        if is_full_blast:
            base_pct = 100.0
        elif is_manual:
            manual_rpm = float(self.config.get("manual_rpm", 3200))
            ref_min = float(fans[0]["min"]) if fans else 2160.0
            ref_max = float(fans[0]["max"]) if fans else 6156.0
            base_pct = max(0.0, min(100.0, (manual_rpm - ref_min) / max(1.0, ref_max - ref_min) * 100.0))
        else:
            base_pct = interpolate_curve(temp_for_curve, curve)

        hyst_rpm = float(self.config.get("hysteresis_rpm", 80))
        max_up = float(self.config.get("max_ramp_up_rpm", 450))
        max_down = float(self.config.get("max_ramp_down_rpm", 250))
        right_offset = float(self.config.get("right_fan_offset_pct", -3.0))

        targets: Dict[int, float] = {}
        for fan in fans:
            fid = int(fan["id"])
            mn = float(fan["min"])
            mx = float(fan["max"])

            if is_manual:
                per_fan = self.config.get("manual_rpm_fans", {})
                desired = float(per_fan.get(str(fid), self.config.get("manual_rpm", 3200)))
                desired = max(mn, min(mx, desired))
                pct = (desired - mn) / max(1.0, mx - mn) * 100.0
            else:
                pct = base_pct
                if fid == 1 and not is_full_blast and 0.0 < pct < 95.0:
                    pct = max(0.0, pct + right_offset)
                desired = mn + (mx - mn) * (pct / 100.0)

            prev = self.last_target_rpm.get(fid, float(fan.get("actual", mn)))

            if is_full_blast:
                final_rpm = mx
            else:
                # Hysteresis: ignore tiny oscillations unless snapping to min or max or manual
                at_extreme = is_manual or (pct <= 0.1) or (pct >= 99.9)
                if not at_extreme and abs(desired - prev) < hyst_rpm:
                    final_rpm = prev
                else:
                    delta = desired - prev
                    if delta > max_up:
                        final_rpm = prev + max_up
                    elif delta < -max_down:
                        final_rpm = prev - max_down
                    else:
                        final_rpm = desired

            final_rpm = max(mn, min(mx, round(final_rpm)))
            targets[fid] = final_rpm

        return {
            "mode": mode,
            "emergency": emergency,
            "power_source": power_source,
            "raw_temp": round(raw_temp, 2),
            "ema_temp": round(self.ema_temp, 2),
            "driver": driver,
            "duty_pct": round(base_pct, 1),
            "targets": targets,
            "summary": summary,
        }

    def step(self) -> dict:
        now = time.time()
        interval = float(self.config.get("poll_interval_sec", 2.0))
        woke_from_sleep = (
            self.last_tick_wall is not None
            and (now - self.last_tick_wall) > max(12.0, interval * 5.0)
        )
        self.last_tick_wall = now

        if woke_from_sleep or (now - self.last_power_check >= 10.0):
            self.power_source = get_power_source()
            self.last_power_check = now

        hw = self.smc_status()
        fans = hw.get("fans", [])
        sensors = hw.get("sensors", {})

        # Smooth wake recovery: reset stale pre-sleep EMA and seed from actual RPM
        if woke_from_sleep:
            log("System wake detected — smoothing fan re-engagement")
            self.ema_temp = None
            for fan in fans:
                self.last_target_rpm[int(fan["id"])] = float(fan.get("actual", fan.get("min", 2000)))

        decision = self.compute_targets(fans, sensors, self.power_source)

        if decision["mode"] == "auto" and not decision["emergency"]:
            if not self.in_auto_mode or hw.get("force_bits", 0) != 0:
                self.smc_auto()
                self.in_auto_mode = True
                self.last_target_rpm.clear()
                log("Switched to Apple SMC automatic control")
        else:
            self.in_auto_mode = False
            for fid, rpm in decision["targets"].items():
                self.smc_set(fid, rpm)
                self.last_target_rpm[fid] = rpm

        state = {
            "timestamp": now,
            "pid": os.getpid(),
            "config_path": str(CONFIG_PATH),
            "mode": decision["mode"],
            "emergency": decision["emergency"],
            "power_source": decision["power_source"],
            "raw_temp": decision["raw_temp"],
            "ema_temp": decision["ema_temp"],
            "driver": decision["driver"],
            "duty_pct": decision["duty_pct"],
            "summary": decision["summary"],
            "sensors": sensors,
            "fans": fans,
            "targets": {str(k): v for k, v in decision["targets"].items()},
        }
        return state


def write_state_atomic(state: dict) -> None:
    tmp = STATE_PATH.with_suffix(".json.tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(state, f, ensure_ascii=False, indent=2)
    os.chmod(tmp, 0o644)
    os.replace(tmp, STATE_PATH)


def main() -> int:
    dry_run = "--dry-run" in sys.argv
    config = load_config()
    config_mtime = CONFIG_PATH.stat().st_mtime
    controller = SmartFanController(config, dry_run=dry_run)

    running = True

    def handle_signal(signum, _frame):
        nonlocal running
        log(f"Received signal {signum}, shutting down safely...")
        running = False

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    log(f"SmartFan daemon started (mode={config.get('mode')}, dry_run={dry_run})")
    try:
        while running:
            try:
                cur_mtime = CONFIG_PATH.stat().st_mtime
                if cur_mtime != config_mtime:
                    new_cfg = load_config()
                    old_mode = controller.config.get("mode")
                    controller.update_config(new_cfg)
                    config_mtime = cur_mtime
                    if new_cfg.get("mode") != old_mode:
                        log(f"Config reloaded: mode {old_mode} -> {new_cfg.get('mode')}")
                    else:
                        log("Config reloaded")

                state = controller.step()
                if not dry_run:
                    write_state_atomic(state)
                else:
                    print(json.dumps(state, ensure_ascii=False, indent=2))
                    break
            except Exception as exc:
                log(f"Loop error: {exc}")

            interval = float(controller.config.get("poll_interval_sec", 2.0))
            time.sleep(max(0.5, interval))
    finally:
        if not dry_run:
            log("Restoring Apple SMC automatic fan control before exit...")
            controller.smc_auto()
            try:
                STATE_PATH.unlink()
            except FileNotFoundError:
                pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
