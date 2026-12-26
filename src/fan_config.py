"""Shared configuration rules for the daemon and CLI."""
import json
import os
import stat
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parent.parent
DEFAULT = BASE / "config.default.json"
CONFIG = (BASE / "settings" if (BASE / "settings").is_dir() else BASE) / "config.json"
STATE = Path("/var/run/smartfan_state.json")


def validate(cfg):
    def number(name, value, low, high):
        if type(value) not in (int, float) or not low <= value <= high:
            raise ValueError(f"{name} must be in [{low}, {high}]")

    if not isinstance(cfg, dict) or not isinstance(cfg.get("profiles"), dict):
        raise ValueError("missing profiles")
    profiles = cfg["profiles"]
    if "balanced" not in profiles or cfg.get("mode") not in [*profiles, "manual", "auto", "full_blast"]:
        raise ValueError("invalid mode or missing balanced profile")
    for name, profile in profiles.items():
        curve = profile.get("curve") if isinstance(profile, dict) else None
        if not isinstance(curve, list) or len(curve) < 2:
            raise ValueError(f"{name}: expected at least two points")
        prev_t, prev_pct = -1, 0
        for point in curve:
            if not isinstance(point, list) or len(point) != 2:
                raise ValueError(f"{name}: expected [temperature, duty]")
            t, pct = point
            number(name, t, 0, 130)
            number(name, pct, prev_pct, 100)
            if t <= prev_t:
                raise ValueError(f"{name}: temperatures must increase")
            prev_t, prev_pct = t, pct
    for key, bounds in {
        "poll_interval_sec": (0.5, 10), "manual_rpm": (1, 16000),
        "ema_alpha_down": (0.001, 1), "ema_alpha_up": (0.001, 1),
        "emergency_cpu_max_c": (60, 100), "emergency_peci_c": (60, 100),
        "hysteresis_rpm": (0, 1000), "max_ramp_up_rpm": (1, 16000),
        "max_ramp_down_rpm": (1, 16000), "battery_temp_offset_c": (0, 10),
        "right_fan_offset_pct": (-100, 100),
    }.items():
        if key in cfg:
            number(key, cfg[key], *bounds)
    overrides = cfg.get("manual_rpm_fans", {})
    if not isinstance(overrides, dict):
        raise ValueError("invalid manual_rpm_fans")
    for rpm in overrides.values():
        number("manual_rpm_fans", rpm, 1, 16000)
    return cfg


def load_config(path=CONFIG):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, encoding="utf-8") as f:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise ValueError("expected regular config file")
        data = f.read(65537)
        if len(data) > 65536:
            raise ValueError("config too large")
        return validate(json.loads(data))


def save_json(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False, mode="w", encoding="utf-8") as f:
        tmp = Path(f.name)
        try:
            json.dump(data, f, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
            f.close()
            os.chmod(tmp, 0o644)
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)
