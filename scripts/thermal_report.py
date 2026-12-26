"""Print a shareable Markdown summary of fresh SmartFan telemetry."""
import argparse
import json
import math
import statistics
import subprocess
import time
from pathlib import Path

STATE = Path("/var/run/smartfan_state.json")


def numeric(value):
    return type(value) in (float, int) and math.isfinite(value)


def sample(state, now, previous):
    if not isinstance(state, dict):
        return
    stamp = state.get("timestamp")
    if not numeric(stamp) or stamp <= previous or not 0 <= now - stamp <= 10:
        return
    summary = state.get("summary")
    if not isinstance(summary, dict) or not numeric(summary.get("cpu_max")):
        return
    row = {"Hottest CPU core (°C)": summary["cpu_max"]}
    for key in ("gpu", "ssd"):
        if numeric(summary.get(key)) and summary[key] > 0:
            row[key.upper() + " (°C)"] = summary[key]
    for fan in state.get("fans") or []:
        if isinstance(fan, dict) and fan.get("id") in (0, 1) and numeric(fan.get("actual")):
            row[f"Fan {int(fan['id'])} (RPM)"] = fan["actual"]
    return stamp, row


def window_cpu():
    output = subprocess.check_output(["/bin/ps", "-A", "-o", "%cpu=,ucomm="], text=True)
    for line in output.splitlines():
        fields = line.split()
        if len(fields) == 2 and fields[1] == "WindowServer":
            return float(fields[0].replace(",", "."))


def report(rows, attempts):
    print(f"SmartFan — {len(rows)}/{attempts} fresh samples\n")
    print("| Metric | Count | Median | Peak |")
    print("|---|---:|---:|---:|")
    for key in dict.fromkeys(k for row in rows for k in row):
        values = [row[key] for row in rows if key in row]
        print(f"| {key} | {len(values)} | {statistics.median(values):.1f} | {max(values):.1f} |")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--samples", type=int, default=30, help="polls at 3s intervals")
    args = parser.parse_args()
    if args.samples < 1:
        parser.error("expected at least one poll")
    rows = []
    previous = 0
    for i in range(args.samples):
        if i:
            time.sleep(3)
        try:
            state = json.loads(STATE.read_text())
        except (OSError, ValueError):
            continue
        result = sample(state, time.time(), previous)
        if result:
            previous, row = result
            cpu = window_cpu()
            if cpu is not None:
                row["WindowServer CPU (%)"] = cpu
            rows.append(row)
    if not rows:
        parser.error("No fresh telemetry. Check the SmartFan daemon and state file permissions.")
    report(rows, args.samples)


if __name__ == "__main__":
    main()
