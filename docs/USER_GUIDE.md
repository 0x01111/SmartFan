# SmartFan User Guide

[English](USER_GUIDE.md) | [简体中文](USER_GUIDE.zh-CN.md)

This guide covers installation, menu bar & control panel usage, algorithm details, `config.json` tuning, CLI commands, and troubleshooting for **SmartFan v2.1.2**.

---

## 1. Installation & Upgrade

### Option A: Prebuilt DMG Installer (Recommended)
1. Download **`SmartFan-v2.1.2-macOS-Intel.dmg`** from [GitHub Releases](https://github.com/0x01111/SmartFan/releases).
2. Double-click the `.dmg` file and drag **`SmartFan.app`** into the **Applications** folder.
3. Open **`SmartFan.app`** from Applications.
   - **First-launch Gatekeeper notice**: Because SmartFan is open-source and ad-hoc signed (not notarized with a paid Apple Developer ID), macOS may warn *"SmartFan cannot be opened because the developer cannot be verified"*.
   - **Fix**: Right-click `SmartFan.app` → click **Open** → click **Open** in the dialog. Alternatively, run:
     ```bash
     xattr -cr /Applications/SmartFan.app
     ```
4. In the Control Panel window that opens, click **Install / Start Service** and enter your macOS administrator password once.
   - This installs runtime files into `/usr/local/share/smartfan`, creates `/Library/LaunchDaemons/com.local.smartfan.plist`, links `/usr/local/bin/smartfan`, and starts the background daemon.
   - If Macs Fan Control is currently running, the installer automatically stops it to prevent SMC write conflicts. Remember to disable Macs Fan Control's *"Start minimized with system"* option so it does not conflict after reboot.

### Option B: Build from Source
```bash
git clone https://github.com/0x01111/SmartFan.git
cd SmartFan
./build_app.sh          # Builds self-contained SmartFan.app & bin/smc-tool
./package_dmg.sh        # Optional: builds dist/*.dmg and dist/*.zip
cp -R SmartFan.app /Applications/
open /Applications/SmartFan.app
```

### Upgrading from an Older Version
1. Replace `/Applications/SmartFan.app` with the new version and open it.
2. Click **Reinstall / Restart Service** in the Control Panel so the background daemon updates to the latest version. Your existing `config.json` is automatically preserved.

---

## 2. Menu Bar & Control Panel Walkthrough

### Menu Bar Features
Click the wind icon in the top-right macOS menu bar to access:
- **Status Header**: Shows whether the daemon is running, current power source (`AC` / `Battery`), driving thermal sensor, smoothed effective temperature, and target duty cycle.
- **Thermal Mode (6 Modes)**: One-click switching between `Balanced`, `Silent`, `Performance`, `Manual RPM`, `Full Blast (100%)`, and `System Auto`. Changes hot-reload on the next poll (2 seconds by default) without `sudo`.
- **Live Telemetry**: Instant readout of Left/Right fan RPMs, CPU Avg/Max, PECI, SSD, iGPU, PCH, Battery, and Palm Rest temperatures.
- **Menu Bar Color (6 Themes)**:
  - `Thermal Auto (Default)`: Dynamically shifts Cyan (`<55°C`) → Green (`55–70°C`) → Amber (`70–82°C`) → Red (`≥82°C`).
  - Fixed colors: `Cyber Cyan`, `Emerald Green`, `Vibrant Orange`, `Neon Purple`, or `Monochrome (System)`.
- **Menu Bar Display (4 Styles)**:
  - `Two-Line Compact (Temp / RPM)` *(Default)*: Stacked temperature + RPM (`46° / 2.2k`) in ~48px width — ideal for crowded menu bars.
  - `Temp Only (Compact)`: Temperature only (`46°`).
  - `Temp + RPM (Single Line)`: Single-line readout (`46° 2160`).
  - `RPM Only`: Fan speed only (`2160`).
- **Menu Bar Sensor (7 Sensors)**: Choose which temperature appears in the menu bar (`CPU Core Average`, `CPU Hottest Core`, `CPU PECI`, `Intel iGPU`, `Internal SSD`, `Battery`, or `Palm Rest`).
- **Temperature Unit (`°C / °F`)**: Switch globally between Celsius and Fahrenheit across the menu bar, dropdown, curve chart, and all 8 sensor tiles.
- **Language / 语言**: Automatically follows your macOS system language (`Follow System`), or manually override to `English` / `简体中文`.
- **Launch at Login**: One-click toggle that writes/removes `~/Library/LaunchAgents/com.local.smartfan.app.plist` (no `sudo` required).
- **Check for Updates...**: Queries GitHub Releases to check if a newer version is available and opens the download page in one click.

> **Tip**: Hold `⌘ Command` and drag the SmartFan menu bar icon left or right to place it anywhere you prefer. macOS remembers its position automatically.

### Control Panel Window
Open via **Open Control Panel...** (`⌘O`) or by double-clicking `SmartFan.app`:
- **Live Thermal Curve Chart & Inline Curve Tuner**: Plots the active mode's temperature-to-duty curve (`35°C–100°C` vs `0%–100%`) with a glowing real-time operating-point dot. Use the **Start** / **Full** steppers and **Reset Curve** button directly below the chart to tune curves live without editing JSON.
- **Manual RPM Slider & Single/Dual-Fan Adaptation**: Drag to any RPM within your Mac's hardware limits and release to switch to `Manual` mode smoothly. On single-fan Intel Macs (13" MacBook Pro, MacBook Air, Mac mini), the second fan slot is hidden automatically. Emergency thermal protection (`≥92°C`) remains active even in Manual mode.
- **8 Color-Coded Sensor Tiles**: Real-time monitoring of CPU (Avg/Max), CPU PECI, Intel iGPU, SSD Flash, PCH Chipset, Heatsink, Battery, and Palm Rest.
- **Zero-Fork Efficiency**: Both the background daemon (persistent in-process `ctypes` IOKit client, ~0.1% CPU / ~5 MB RAM) and `SmartFan.app` (reads `/var/run/smartfan_state.json` directly when daemon is active) avoid per-tick subprocess spawns.

---

## 3. How the Smart Control Algorithm Works

1. **Multi-Sensor Thermal Fusion**:
   Every 2 seconds, the daemon reads all SMC sensors and computes an effective temperature `T_eff = max(...)`:
   - **CPU**: `max(0.6 * cpu_avg + 0.4 * cpu_max, cpu_peci - 1.5)`
   - **Intel iGPU (`TCGC`)**: Direct equivalent
   - **PCH Chipset (`TPCD`)**: `pch - 5.0`
   - **Internal SSD (`TH0a`/`TH0b`/`TH0c`)**: When `> 55°C`, mapped as `55 + (ssd - 55) * 2.5`
   - **Battery (`TB0T`–`TB2T`)**: When `> 34°C`, mapped as `55 + (battery - 34) * 3.0`
   - **Palm Rest (`Ts0P`/`Ts1P`)**: When `> 33°C`, mapped as `55 + (palm - 33) * 3.5`
2. **Asymmetric EMA Smoothing**:
   - Rising temperature uses `ema_alpha_up = 0.45` (reacts quickly to load spikes).
   - Falling temperature uses `ema_alpha_down = 0.18` (cools down smoothly without fan hunting).
3. **AC vs. Battery Adaptation**:
   - On battery power, `balanced` and `silent` subtract `battery_temp_offset_c` (`3°C`) before curve lookup for quieter, longer battery life.
4. **Hysteresis & Asymmetric Rate Limiting**:
   - Ignores tiny oscillations smaller than `hysteresis_rpm` (`80 RPM`).
   - Limits speed changes to `+450 RPM / 2s` ramping up and `-250 RPM / 2s` ramping down for smooth acoustics.
   - Right fan trails left fan by `-3%` in quiet/mid ranges (`right_fan_offset_pct`) to reduce resonance, while both hit 100% together under heavy load.
5. **Sleep / Wake Recovery**:
   - Detects macOS sleep/wake wall-clock jumps, clears stale pre-sleep EMA history, and seeds rate limiting from current actual RPM to prevent post-wake fan blasts.
6. **Hardware Safety Failsafes**:
   - If any CPU core reaches `emergency_cpu_max_c` (`92°C`) or PECI reaches `emergency_peci_c` (`94°C`), all fans immediately jump to 100% bypassing rate limits (even in `silent` or `manual` mode).
   - Emergency mode clears after six seconds at least 7°C below the lower threshold (85°C by default). A rise above 1°C/s adds up to 5°C to curve lookup.
   - Loss of all critical CPU readings, control errors and orderly shutdown trigger an attempt to restore and verify automatic control. Check for `AUTO UNCONFIRMED` on failure. Control resumes after three healthy samples, with immediate emergency override. Forced termination may bypass cleanup.
   - Missing RPM, ownership or target mismatch, and speeds below 70% of the last target trigger a warning after ten seconds.

---

## 4. `config.json` Configuration Reference

The active configuration file lives at `/usr/local/share/smartfan/settings/config.json` (click **Edit Curves** in the Control Panel to open it). Changes load on the next poll (default 2 seconds).

Reinstall the service on upgrade. New installs use `config.default.json`. Existing settings migrate to a separate directory managed by the installing or migrating user. Use at least two points with strictly increasing temperatures and nondecreasing duty in 0–100%. Invalid edits retain the last valid settings. Invalid startup configuration selects automatic mode with thermal override.

| Key | Type | Default | Description |
| :--- | :---: | :---: | :--- |
| `mode` | string | `"balanced"` | Active mode: `balanced`, `silent`, `performance`, `manual`, `full_blast`, `auto` |
| `manual_rpm` | number | `3500` | Target RPM when `mode` is `"manual"` |
| `manual_rpm_fans` | object | *(optional)* | Per-fan override in `manual` mode, e.g. `{"0": 3200, "1": 2800}` |
| `poll_interval_sec` | number | `2.0` | Control loop interval in seconds (`0.5`–`10`) |
| `battery_temp_offset_c` | number | `3.0` | Quieter offset (°C) applied on battery in `balanced`/`silent` modes |
| `ema_alpha_up` | number | `0.45` | EMA smoothing factor when temperature is rising (`0.001`–`1.0`) |
| `ema_alpha_down` | number | `0.18` | EMA smoothing factor when temperature is falling (`0.001`–`1.0`) |
| `hysteresis_rpm` | number | `80` | Minimum RPM delta required before adjusting target speed |
| `max_ramp_up_rpm` | number | `450` | Maximum RPM increase per tick |
| `max_ramp_down_rpm` | number | `250` | Maximum RPM decrease per tick |
| `right_fan_offset_pct` | number | `-3.0` | Subtle duty-cycle offset (%) for Fan 1 in quiet/mid range |
| `emergency_cpu_max_c` | number | `92.0` | Emergency 100% fan override threshold for hottest CPU core (°C) |
| `emergency_peci_c` | number | `94.0` | Emergency 100% fan override threshold for CPU PECI (°C) |
| `profiles.<name>.curve` | array | — | List of `[temp_c, duty_pct]` control points sorted by temperature |

---

## 5. CLI Cheat Sheet

After installing the background service, `/usr/local/bin/smartfan` is available everywhere (no `sudo` needed):

```bash
smartfan status                  # Print daemon status, all sensors, and fan speeds
smartfan watch                   # Live-refreshing terminal dashboard (Ctrl+C to exit)
smartfan watch -i 1              # Refresh every 1 second
smartfan mode                    # List all modes and highlight active mode
smartfan mode balanced           # Switch to balanced mode
smartfan mode silent             # Switch to silent mode
smartfan mode performance        # Switch to performance mode
smartfan mode manual --rpm 3600  # Hold fans at 3600 RPM
smartfan mode full_blast         # 100% maximum speed immediately
smartfan mode auto               # Hand control back to Apple SMC
smartfan test                    # Preview RPM table across temperatures for all curves
smartfan log -n 50               # Show last 50 lines of /var/log/smartfan.log
```

Low-level hardware diagnostics (read-only, no `sudo` needed):
```bash
/usr/local/share/smartfan/bin/smc-tool status
/usr/local/share/smartfan/bin/smc-tool read TC0E
```

---

## 6. Troubleshooting & Uninstall

### The menu bar icon is not visible
If you run many menu bar utilities (WeChat, Clash, Snipaste, AlDente, etc.), macOS hides icons that overflow behind the active app's left menu.
- Switch to **Two-Line Compact** or **Temp Only** in **Menu Bar Display**.
- Hold `⌘ Command` and drag SmartFan closer to the right edge next to Control Center / Clock.

### Clicking a mode does not change fan speed
1. Verify the background daemon is running:
   ```bash
   smartfan status
   sudo launchctl list | grep smartfan
   ```
2. Check `/var/log/smartfan.log` for reload events (`smartfan log`).
3. Ensure Macs Fan Control (or another fan utility) is not also running and fighting over SMC registers.
4. Click **Reinstall / Restart Service** in the Control Panel to sync the latest daemon binary and config path.

### Complete Uninstall
Click **Uninstall Service** in the Control Panel, or run:
```bash
sudo /usr/local/share/smartfan/uninstall.sh
rm -rf /Applications/SmartFan.app
rm -f ~/Library/LaunchAgents/com.local.smartfan.app.plist
```
The uninstall script stops the LaunchDaemon, removes `/Library/LaunchDaemons/com.local.smartfan.plist` and `/usr/local/bin/smartfan`, and runs `smc-tool auto` to restore Apple's default SMC fan control.
