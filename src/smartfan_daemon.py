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

import ctypes
import json
import os
import signal
import struct
import subprocess
import sys
import time
from pathlib import Path
from typing import Dict, List, Optional, Tuple

BASE_DIR = Path(__file__).resolve().parent.parent
SMC_TOOL = BASE_DIR / "bin" / "smc-tool"
CONFIG_PATH = BASE_DIR / "config.json"
STATE_PATH = Path("/tmp/smartfan_state.json")

SENSOR_KEYS = (
    "TC1C", "TC2C", "TC3C", "TC4C",
    "TC0E", "TC0F", "TC0P",
    "TCGC", "TCSA", "TPCD",
    "Th1H", "Th2H",
    "TH0a", "TH0b", "TH0c", "TH0P",
    "Ts0P", "Ts1P",
    "TB0T", "TB1T", "TB2T",
    "TW0P",
)


class _SMCKeyDataVers(ctypes.Structure):
    _fields_ = [
        ("major", ctypes.c_uint8),
        ("minor", ctypes.c_uint8),
        ("build", ctypes.c_uint8),
        ("reserved", ctypes.c_uint8),
        ("release", ctypes.c_uint16),
    ]


class _SMCKeyDataPLimit(ctypes.Structure):
    _fields_ = [
        ("version", ctypes.c_uint16),
        ("length", ctypes.c_uint16),
        ("cpuPLimit", ctypes.c_uint32),
        ("gpuPLimit", ctypes.c_uint32),
        ("memPLimit", ctypes.c_uint32),
    ]


class _SMCKeyDataKeyInfo(ctypes.Structure):
    _fields_ = [
        ("dataSize", ctypes.c_uint32),
        ("dataType", ctypes.c_uint32),
        ("dataAttributes", ctypes.c_uint8),
    ]


class _SMCKeyData(ctypes.Structure):
    _fields_ = [
        ("key", ctypes.c_uint32),
        ("vers", _SMCKeyDataVers),
        ("pLimitData", _SMCKeyDataPLimit),
        ("keyInfo", _SMCKeyDataKeyInfo),
        ("result", ctypes.c_uint8),
        ("status", ctypes.c_uint8),
        ("data8", ctypes.c_uint8),
        ("data32", ctypes.c_uint32),
        ("bytes", ctypes.c_uint8 * 32),
    ]


class NativeSMCClient:
    """Persistent in-process AppleSMC client via IOKit (zero subprocess forks)."""

    KERNEL_INDEX_SMC = 2
    CMD_READ_BYTES = 5
    CMD_WRITE_BYTES = 6
    CMD_READ_KEYINFO = 9

    def __init__(self) -> None:
        self._iokit = ctypes.cdll.LoadLibrary("/System/Library/Frameworks/IOKit.framework/IOKit")
        self._libc = ctypes.cdll.LoadLibrary("/usr/lib/libSystem.B.dylib")

        self._iokit.IOServiceMatching.restype = ctypes.c_void_p
        self._iokit.IOServiceMatching.argtypes = [ctypes.c_char_p]
        self._iokit.IOServiceGetMatchingService.restype = ctypes.c_uint32
        self._iokit.IOServiceGetMatchingService.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
        self._iokit.IOServiceOpen.restype = ctypes.c_int32
        self._iokit.IOServiceOpen.argtypes = [ctypes.c_uint32, ctypes.c_uint32, ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32)]
        self._iokit.IOServiceClose.restype = ctypes.c_int32
        self._iokit.IOServiceClose.argtypes = [ctypes.c_uint32]
        self._iokit.IOObjectRelease.restype = ctypes.c_int32
        self._iokit.IOObjectRelease.argtypes = [ctypes.c_uint32]
        self._iokit.IOConnectCallStructMethod.restype = ctypes.c_int32
        self._iokit.IOConnectCallStructMethod.argtypes = [
            ctypes.c_uint32, ctypes.c_uint32,
            ctypes.c_void_p, ctypes.c_size_t,
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_size_t),
        ]
        self._libc.mach_task_self.restype = ctypes.c_uint32

        self._conn = ctypes.c_uint32(0)
        self._key_info_cache: Dict[str, Optional[Tuple[int, str]]] = {}
        self._fan_meta: Optional[List[Tuple[int, str, float, float]]] = None
        self._open()

    def _open(self) -> None:
        matching = self._iokit.IOServiceMatching(b"AppleSMC")
        if not matching:
            raise RuntimeError("IOServiceMatching(AppleSMC) failed")
        service = self._iokit.IOServiceGetMatchingService(0, matching)
        if not service:
            raise RuntimeError("AppleSMC service not found")
        kr = self._iokit.IOServiceOpen(service, self._libc.mach_task_self(), 0, ctypes.byref(self._conn))
        self._iokit.IOObjectRelease(service)
        if kr != 0 or not self._conn.value:
            raise RuntimeError(f"IOServiceOpen(AppleSMC) failed: {kr}")

    def close(self) -> None:
        if self._conn.value:
            self._iokit.IOServiceClose(self._conn)
            self._conn = ctypes.c_uint32(0)

    def _call(self, inp: _SMCKeyData, out: _SMCKeyData) -> bool:
        out_size = ctypes.c_size_t(ctypes.sizeof(_SMCKeyData))
        kr = self._iokit.IOConnectCallStructMethod(
            self._conn,
            self.KERNEL_INDEX_SMC,
            ctypes.byref(inp),
            ctypes.sizeof(_SMCKeyData),
            ctypes.byref(out),
            ctypes.byref(out_size),
        )
        return kr == 0 and out.result == 0

    def _get_key_info(self, key: str) -> Optional[Tuple[int, str]]:
        if key in self._key_info_cache:
            return self._key_info_cache[key]
        inp = _SMCKeyData()
        out = _SMCKeyData()
        inp.key = struct.unpack(">I", key.ljust(4)[:4].encode("ascii"))[0]
        inp.data8 = self.CMD_READ_KEYINFO
        if not self._call(inp, out):
            self._key_info_cache[key] = None
            return None
        dsize = int(out.keyInfo.dataSize)
        if dsize <= 0 or dsize > 32:
            self._key_info_cache[key] = None
            return None
        dtype = struct.pack(">I", out.keyInfo.dataType).decode("ascii", errors="ignore")
        info = (dsize, dtype)
        self._key_info_cache[key] = info
        return info

    def read_raw(self, key: str) -> Optional[Tuple[str, bytes]]:
        info = self._get_key_info(key)
        if info is None:
            return None
        dsize, dtype = info
        inp = _SMCKeyData()
        out = _SMCKeyData()
        inp.key = struct.unpack(">I", key.ljust(4)[:4].encode("ascii"))[0]
        inp.keyInfo.dataSize = dsize
        inp.data8 = self.CMD_READ_BYTES
        if not self._call(inp, out):
            return None
        return dtype, bytes(out.bytes[:dsize])

    def write_raw(self, key: str, payload: bytes) -> bool:
        info = self._get_key_info(key)
        if info is None or info[0] != len(payload):
            return False
        inp = _SMCKeyData()
        out = _SMCKeyData()
        inp.key = struct.unpack(">I", key.ljust(4)[:4].encode("ascii"))[0]
        inp.keyInfo.dataSize = len(payload)
        inp.data8 = self.CMD_WRITE_BYTES
        for i, b in enumerate(payload):
            inp.bytes[i] = b
        return self._call(inp, out)

    @staticmethod
    def _decode_fpe2(raw: bytes) -> float:
        return ((raw[0] << 8) | raw[1]) / 4.0

    @staticmethod
    def _decode_sp78(raw: bytes) -> float:
        return struct.unpack(">h", raw[:2])[0] / 256.0

    @staticmethod
    def _decode_ui16(raw: bytes) -> int:
        return raw[0] if len(raw) == 1 else ((raw[0] << 8) | raw[1])

    def _load_fan_meta(self) -> List[Tuple[int, str, float, float]]:
        if self._fan_meta is not None:
            return self._fan_meta
        meta: List[Tuple[int, str, float, float]] = []
        r = self.read_raw("FNum")
        fan_count = r[1][0] if r else 0
        for i in range(fan_count):
            r_mn = self.read_raw(f"F{i}Mn")
            r_mx = self.read_raw(f"F{i}Mx")
            r_id = self.read_raw(f"F{i}ID")
            mn = self._decode_fpe2(r_mn[1]) if r_mn else 2000.0
            mx = self._decode_fpe2(r_mx[1]) if r_mx else 6000.0
            name = f"Fan {i}"
            if r_id and len(r_id[1]) >= 16:
                raw_name = r_id[1][4:].split(b"\x00", 1)[0].decode("ascii", errors="ignore").strip()
                if raw_name:
                    name = raw_name
            meta.append((i, name, mn, mx))
        self._fan_meta = meta
        return meta

    def status(self) -> dict:
        r_fs = self.read_raw("FS! ")
        force_bits = self._decode_ui16(r_fs[1]) if r_fs else 0

        fans: List[dict] = []
        for i, name, mn, mx in self._load_fan_meta():
            r_ac = self.read_raw(f"F{i}Ac")
            r_tg = self.read_raw(f"F{i}Tg")
            ac = self._decode_fpe2(r_ac[1]) if r_ac else mn
            tg = self._decode_fpe2(r_tg[1]) if r_tg else mn
            fans.append({
                "id": i,
                "name": name,
                "actual": round(ac, 1),
                "min": round(mn, 1),
                "max": round(mx, 1),
                "target": round(tg, 1),
                "forced": bool(force_bits & (1 << i)),
            })

        sensors: Dict[str, float] = {}
        for k in SENSOR_KEYS:
            r = self.read_raw(k)
            if r and r[0] == "sp78" and len(r[1]) >= 2:
                t = self._decode_sp78(r[1])
                if -10.0 <= t <= 130.0:
                    sensors[k] = round(t, 2)

        return {"force_bits": force_bits, "fans": fans, "sensors": sensors}

    def set_fan(self, fan_id: int, rpm: float) -> None:
        meta = self._load_fan_meta()
        mn, mx = 2000.0, 6000.0
        for i, _name, f_mn, f_mx in meta:
            if i == fan_id:
                mn, mx = f_mn, f_mx
                break
        clamped = max(mn, min(mx, rpm))

        r_fs = self.read_raw("FS! ")
        cur_fs = self._decode_ui16(r_fs[1]) if r_fs else 0
        new_fs = cur_fs | (1 << fan_id)
        if new_fs != cur_fs:
            if not self.write_raw("FS! ", struct.pack(">H", new_fs)):
                raise RuntimeError("Failed to write FS!  (need root?)")

        raw_rpm = int(round(clamped * 4.0))
        if not self.write_raw(f"F{fan_id}Tg", struct.pack(">H", raw_rpm)):
            raise RuntimeError(f"Failed to write F{fan_id}Tg (need root?)")

    def set_auto(self) -> None:
        self.write_raw("FS! ", b"\x00\x00")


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
        self._smc: Optional[NativeSMCClient] = None
        try:
            self._smc = NativeSMCClient()
        except Exception as exc:
            log(f"Native IOKit SMC unavailable ({exc}), falling back to smc-tool CLI")

    def close(self) -> None:
        if self._smc is not None:
            self._smc.close()
            self._smc = None

    def update_config(self, config: dict) -> None:
        self.config = config

    def smc_status(self) -> dict:
        if self._smc is not None:
            return self._smc.status()
        out = subprocess.check_output([str(SMC_TOOL), "status"], timeout=3, text=True)
        return json.loads(out)

    def smc_set(self, fan_id: int, rpm: float) -> None:
        if self.dry_run:
            return
        if self._smc is not None:
            self._smc.set_fan(fan_id, rpm)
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
        if self._smc is not None:
            self._smc.set_auto()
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
        controller.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
