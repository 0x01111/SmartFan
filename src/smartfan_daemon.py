#!/usr/bin/python3
"""
SmartFan Daemon - Intelligent multi-sensor fan controller for Intel MacBook Pro.

Features:
- Multi-sensor thermal fusion (CPU cores, PECI, iGPU, PCH, Battery, Palm Rest)
- Asymmetric EMA smoothing (fast ramp-up, smooth cool-down)
- Piecewise linear curves with hot-reloadable modes (balanced/silent/performance/auto)
- AC vs Battery power source awareness
- Hysteresis deadband + asymmetric RPM rate limiting
- Emergency thermal override + verified SMC auto-restore on exit
"""

import ctypes
import json
import os
import signal
import struct
import subprocess
import sys
import time
from threading import Event
from pathlib import Path
from typing import Dict, List, Optional, Tuple

BASE_DIR = Path(__file__).resolve().parent.parent
SMC_TOOL = BASE_DIR / "bin" / "smc-tool"
from fan_config import CONFIG as CONFIG_PATH, DEFAULT, STATE as STATE_PATH, load_config, save_json
from power import PowerMonitor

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
        self._retry_key = {}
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
        if time.monotonic() < self._retry_key.get(key, 0):
            return None
        inp = _SMCKeyData()
        out = _SMCKeyData()
        inp.key = struct.unpack(">I", key.ljust(4)[:4].encode("ascii"))[0]
        inp.data8 = self.CMD_READ_KEYINFO
        if not self._call(inp, out):
            # Missing optional keys are common across Intel Mac models.
            if key in SENSOR_KEYS[6:]:
                self._retry_key[key] = time.monotonic() + 60
            return None
        dsize = int(out.keyInfo.dataSize)
        if dsize <= 0 or dsize > 32:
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
        if not 1 <= fan_count <= 10:
            raise RuntimeError("Invalid fan count")
        for i in range(fan_count):
            r_mn = self.read_raw(f"F{i}Mn")
            r_mx = self.read_raw(f"F{i}Mx")
            r_id = self.read_raw(f"F{i}ID")
            if not r_mn or not r_mx:
                raise RuntimeError("Fan limits unavailable")
            mn, mx = self._decode_fpe2(r_mn[1]), self._decode_fpe2(r_mx[1])
            if not 0 < mn < mx:
                raise RuntimeError("Invalid fan limits")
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
        if not r_fs or len(r_fs[1]) != 2:
            raise RuntimeError("Cannot read fan control flags")
        force_bits = self._decode_ui16(r_fs[1])

        fans: List[dict] = []
        for i, name, mn, mx in self._load_fan_meta():
            r_ac = self.read_raw(f"F{i}Ac")
            r_tg = self.read_raw(f"F{i}Tg")
            ac = self._decode_fpe2(r_ac[1]) if r_ac else 0
            tg = self._decode_fpe2(r_tg[1]) if r_tg else 0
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
        if not r_fs or len(r_fs[1]) != 2:
            raise RuntimeError("Cannot read fan control flags")
        cur_fs = self._decode_ui16(r_fs[1])
        new_fs = cur_fs | (1 << fan_id)
        if new_fs != cur_fs:
            if not self.write_raw("FS! ", struct.pack(">H", new_fs)):
                raise RuntimeError("Failed to write FS!  (need root?)")

        raw_rpm = int(round(clamped * 4.0))
        if not self.write_raw(f"F{fan_id}Tg", struct.pack(">H", raw_rpm)):
            raise RuntimeError(f"Failed to write F{fan_id}Tg (need root?)")

    def set_auto(self) -> None:
        if not self.write_raw("FS! ", bytes(2)):
            raise RuntimeError("Automatic control write failed")
        flags = self.read_raw("FS! ")
        if not flags or flags[1] != bytes(2):
            raise RuntimeError("Automatic control not confirmed")


def log(msg: str) -> None:
    ts = time.strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{ts}] {msg}", flush=True)


def compute_effective_temp(sensors: Dict[str, float]) -> Tuple[float, str, Dict[str, float]]:
    """Fuse multiple thermal sensors into an effective control temperature."""
    cores = [sensors[k] for k in ("TC1C", "TC2C", "TC3C", "TC4C") if k in sensors]
    peci = [sensors[k] for k in ("TC0E", "TC0F") if k in sensors]
    if not cores and not peci:
        raise RuntimeError("CPU sensor data unavailable")
    cpu_avg = sum(cores) / len(cores) if cores else max(peci)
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
        self.power = PowerMonitor()
        self.failures = self.good_samples = 0
        self.recovering = False
        self.emergency = False
        self.cool_since = self.previous_sample = None
        self.fault_since = {}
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
        self.power.close()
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
            try:
                self._smc.set_auto()
                return
            except Exception as exc:
                log(f"Native auto restore failed, retrying via CLI: {exc}")
                self._smc.close()
                self._smc = None
        subprocess.run(
            [str(SMC_TOOL), "auto"],
            check=True,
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
        sensors = {k: v for k, v in sensors.items() if 0 < v <= 130}
        raw_temp, driver, summary = compute_effective_temp(sensors)
        now = time.monotonic()
        boost = 0.0
        if self.previous_sample:
            last_time, last_temp, last_driver = self.previous_sample
            dt = now - last_time
            if 0.25 <= dt <= 12 and driver == last_driver:
                boost = min(5.0, max(0.0, (raw_temp - last_temp) / dt - 1.0))
        self.previous_sample = now, raw_temp, driver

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

        if emergency:
            self.emergency = True
            self.cool_since = None
        elif self.emergency:
            if max(summary["cpu_max"], summary["cpu_peci"]) <= min(emerg_cpu, emerg_peci) - 7:
                if self.cool_since is None:
                    self.cool_since = now
                if now - self.cool_since >= 6:
                    self.emergency = False
            else:
                self.cool_since = None
        emergency = self.emergency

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
        temp_for_curve = self.ema_temp + boost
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
                    pct = max(0.0, min(100.0, pct + right_offset))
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

    def restore(self):
        self.in_auto_mode = False
        self.smc_auto()
        self.in_auto_mode = True
        self.last_target_rpm.clear()

    def reset_history(self):
        self.previous_sample = self.ema_temp = self.cool_since = None
        self.fault_since.clear()
        self.last_target_rpm.clear()

    def step(self) -> dict:
        try:
            return self.control()
        except Exception as exc:
            self.failures += 1
            self.good_samples = 0
            self.recovering = True
            self.reset_history()
            warning = f"{exc} ({self.failures})"
            try:
                if self.dry_run:
                    self.in_auto_mode = False
                    warning += " / dry run"
                else:
                    self.restore()
                    warning += " / SMC auto"
            except Exception as restore_error:
                warning += f" / AUTO UNCONFIRMED: {restore_error}"
            if self.failures <= 3 or self.failures % 30 == 0:
                log(warning)
            return dict(timestamp=time.time(), pid=os.getpid(), config_path=str(CONFIG_PATH),
                        mode="auto" if self.in_auto_mode else "unknown", emergency=False,
                        power_source=self.power_source, driver="—", warning=warning,
                        fans=[], sensors={})

    def check_fans(self, fans, now):
        warnings = []
        for fan in fans:
            fid = fan["id"]
            expected = self.last_target_rpm.get(fid)
            problem = None
            if fan["actual"] <= 0:
                problem = "no RPM feedback"
            elif expected is not None:
                if not fan["forced"] or abs(expected - fan["target"]) > 1:
                    problem = "control mismatch"
                elif fan["actual"] < expected * 0.7:
                    problem = "low RPM"
            if problem is None:
                self.fault_since.pop(fid, None)
            elif now - self.fault_since.setdefault(fid, now) >= 10:
                warnings.append(f"Fan {fid}: {problem}")
        return ", ".join(warnings)

    def control(self) -> dict:
        now = time.time()
        interval = float(self.config.get("poll_interval_sec", 2.0))
        woke_from_sleep = (
            self.last_tick_wall is not None
            and (now - self.last_tick_wall) > max(12.0, interval * 5.0)
        )
        self.last_tick_wall = now

        if woke_from_sleep or self.power.pending() or now - self.last_power_check >= (60 if self.power.source else 10):
            self.power_source = self.power.read()
            self.last_power_check = now

        hw = self.smc_status()
        fans = hw.get("fans", [])
        sensors = hw.get("sensors", {})

        if not fans or any(not 0 < f["min"] < f["max"] for f in fans):
            raise RuntimeError("Invalid fan telemetry")
        if woke_from_sleep:
            self.reset_history()
            self.good_samples = 0

        decision = self.compute_targets(fans, sensors, self.power_source)
        warning = self.check_fans(fans, time.monotonic())
        if self.recovering:
            self.good_samples += 1
            if self.good_samples < 3 and not decision["emergency"]:
                decision.update(mode="auto", targets={}, duty_pct=None)
                warning = "Recovering / SMC auto"
            else:
                self.recovering = False

        if decision["mode"] == "auto" and not decision["emergency"]:
            if not self.in_auto_mode or hw.get("force_bits") != 0:
                self.restore()
        else:
            self.in_auto_mode = False
            for fan in fans:
                fid = fan["id"]
                rpm = decision["targets"][fid]
                if (woke_from_sleep or not fan["forced"] or
                        self.last_target_rpm.get(fid) != rpm or abs(fan["target"] - rpm) > 1):
                    self.smc_set(fid, rpm)
                    self.last_target_rpm[fid] = rpm

        self.failures = 0
        state = {
            "timestamp": now,
            "warning": warning or None,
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


def main() -> int:
    dry_run = "--dry-run" in sys.argv
    config = load_config(DEFAULT)
    config["mode"] = "auto"
    controller = SmartFanController(config, dry_run=dry_run)
    config_path = CONFIG_PATH
    if config_path.parent == BASE_DIR and not config_path.exists():
        config_path = DEFAULT
    config_version = None
    config_error = None
    stop = Event()

    def handle_signal(signum, _frame):
        log(f"Received signal {signum}, shutting down safely...")
        stop.set()

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    try:
        while not stop.is_set():
            try:
                stat = config_path.lstat()
                version = (stat.st_ino, stat.st_mtime_ns, stat.st_size)
                if version != config_version:
                    controller.update_config(load_config(config_path))
                    config_version = version
                    log(f"Config loaded: {controller.config['mode']}")
                config_error = None
            except (OSError, ValueError, RecursionError) as exc:
                if str(exc) != config_error:
                    log(f"Config rejected: {exc}")
                config_error = str(exc)

            state = controller.step()
            if config_error:
                state["warning"] = (state.get("warning") or "") + f" Config: {config_error}"
            if dry_run:
                print(json.dumps(state, ensure_ascii=False, indent=2))
                return int(bool(state.get("warning")))
            try:
                save_json(STATE_PATH, state)
            except OSError as exc:
                log(f"State write failed: {exc}")
            stop.wait(controller.config.get("poll_interval_sec", 2))
    finally:
        try:
            if not dry_run:
                controller.restore()
        finally:
            controller.close()
            if not dry_run:
                STATE_PATH.unlink(missing_ok=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
