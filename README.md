# SmartFan

[English](README.md) | [简体中文](README.zh-CN.md) | [Full User Guide](docs/USER_GUIDE.md)

[![CI](https://github.com/0x01111/SmartFan/actions/workflows/ci.yml/badge.svg)](https://github.com/0x01111/SmartFan/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/platform-macOS%2012%2B%20(Intel)-blue.svg)](#compatibility--disclaimer)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Release](https://img.shields.io/badge/release-v2.2.0-orange.svg)](https://github.com/0x01111/SmartFan/releases)

A lightweight, open-source, multi-sensor intelligent fan control suite for **Intel Macs**, featuring:
- **Native AppleSMC CLI (`smc-tool`)**: Pure C + IOKit, zero external dependencies
- **Zero-Fork Smart Fan Daemon (`smartfan_daemon.py`)**: Persistent in-process `ctypes` IOKit `AppleSMC` client (~0.1% CPU, ~5 MB RAM, automatic fallback to `smc-tool`) + `launchd` background service
- **Native Color Menu Bar App (`SmartFan.app`)**: Swift + AppKit with zero-fork telemetry, automatic English / Simplified Chinese localization, `°C / °F` toggle, two-line compact menu bar, live thermal curve chart with inline Start/Full tuning, manual RPM slider, 6 color themes, single/dual-fan adaptation, Launch at Login, Check for Updates, and 8 color-coded sensor cards (including SSD & Heatsink)
- **CLI Controller (`smartfan`)**: Live terminal dashboard, curve preview, and passwordless hot mode switching

> **Compatibility & Disclaimer**
> - Designed for **Intel Macs** using AppleSMC (`fpe2` / `sp78` keys). Tested on `MacBookPro11,4` (macOS 12 Monterey).
> - **Apple Silicon (M1 / M2 / M3 / M4) is not currently supported.**
> - This tool writes directly to SMC fan speed registers. Although it includes emergency full-speed thermal protection and automatic SMC handover on exit, use at your own risk.

---

[A1398 field test](docs/A1398.md) · Compare display setups with a read-only thermal report.

## Screenshots

### Menu Bar Color Themes
![SmartFan Menu Bar Color Themes](./docs/screenshots/menubar-themes.png)

### Control Panel (Auto-Adapts to System Language: English / Chinese)
![SmartFan Control Panel (English)](./docs/screenshots/control-panel-en.png)

---

## Comparison

| Feature | **SmartFan (This Project)** | **Macs Fan Control (Free)** | **macOS Default SMC** |
| :--- | :---: | :---: | :---: |
| **Price & License** | Free & Open Source (MIT) | Free (Presets require Pro) | Built-in |
| **Multi-Sensor Fusion** (CPU + PECI + iGPU + SSD + PCH + Battery + Palm) | Yes | No (1 sensor per fan) | Partial (opaque) |
| **Multi-Point Non-Linear Curve & Live Chart** | Yes (5-point piecewise + live chart) | No (single linear ramp) | Fixed by Apple |
| **Asymmetric EMA + Hysteresis + Rate Limiting** | Yes (fast up, smooth down) | Basic tendency | Yes |
| **AC vs. Battery Auto-Adaptation** | Yes (`+3°C` quieter on battery) | No | Partial |
| **Multiple Saved Presets & Manual RPM Slider** | Yes (6 modes, hot-reload) | Pro only | No |
| **Sleep / Wake Smooth Re-Engagement** | Yes | Yes | Built-in |
| **Emergency Thermal Override & Exit Failsafe** | Yes (`>=92°C` full blast + auto restore) | Yes | Built-in |
| **Two-Line Compact Color Menu Bar + Launch at Login** | Yes (6 themes + selectable sensor) | Monochrome icon | No |
| **CLI & Scriptable JSON Config** | Yes (`smartfan` + `config.json`) | No | No |
| **Apple Silicon (M-series) Support** | Not yet | Yes | Built-in |

---

## Thermal Modes

Switch modes anytime from the menu bar, control panel, or CLI (hot-reloads on the next poll (2 seconds by default), no `sudo` needed):

| Mode | Ramp-Up Temp | Full-Speed Temp | Best For |
| :--- | :---: | :---: | :--- |
| **`balanced`** (Default) | 55°C | 88°C | Daily use — whisper-quiet under light load, smooth active cooling under load |
| **`silent`** | 62°C | 93°C | Nighttime, meetings, reading, and light browsing |
| **`performance`** | 48°C | 83°C | Compiling, video rendering, and sustained heavy workloads |
| **`manual`** | Fixed RPM | Fixed RPM | Hold fans at any custom RPM via slider or CLI (`>=92°C` failsafe still active) |
| **`full_blast`** | Immediate | Immediate | 100% maximum RPM on all fans for rapid cooling |
| **`auto`** | System SMC | System SMC | Hands fan control completely back to macOS default SMC |

- **Battery awareness**: On battery power, `balanced` and `silent` shift `+3°C` quieter automatically.
- **Universal failsafe**: In every mode (including `silent`), if any CPU core reaches `92°C` or PECI reaches `94°C`, fans immediately jump to 100% bypassing rate limits.

---

## Quick Start

### Option A: Download Prebuilt Installer (Recommended)
1. Download **`SmartFan-v2.2.0-macOS-Intel.dmg`** from [GitHub Releases](https://github.com/0x01111/SmartFan/releases).
2. Open the `.dmg` and drag **`SmartFan.app`** into **Applications**.
3. Open **`SmartFan.app`** (on first launch, right-click → **Open** if macOS warns about an ad-hoc signed app).
4. Click **Install / Start Service** in the control panel and enter your admin password once.

### Option B: Build from Source
Requirements: Intel Mac (macOS 12+) and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/0x01111/SmartFan.git
cd SmartFan
./build_app.sh
# Optional: create .dmg and .zip installers in dist/
./package_dmg.sh
```

```bash
# Copy to /Applications and launch
cp -R SmartFan.app /Applications/
open /Applications/SmartFan.app
```
Click **Install / Start Service** in the control panel (or run `sudo ./install.sh` in Terminal) to authorize once and start the `launchd` daemon.

> Tip: If you previously used Macs Fan Control or similar tools, disable its "Launch at login" setting to avoid two programs competing for SMC fan control.

---

## CLI Usage (No `sudo` Required After Install)

```bash
smartfan status            # Show live temperatures, driving sensor, and fan RPMs
smartfan watch             # Live-refreshing terminal monitor
smartfan mode              # List available modes
smartfan mode silent       # Switch to silent mode (hot-reloads in 2s)
smartfan mode balanced     # Switch to balanced mode
smartfan mode performance        # Switch to performance mode
smartfan mode manual --rpm 3500  # Hold fans at a fixed custom RPM
smartfan mode full_blast         # Spin all fans at 100% max RPM
smartfan mode auto               # Restore Apple SMC automatic control
smartfan test              # Preview target RPMs across temperatures
smartfan log               # View daemon logs
```

## Architecture

```mermaid
flowchart LR
    App["SmartFan.app (Swift / AppKit)"] -->|atomic mode & curve write| Cfg["config.json"]
    CLI["smartfan CLI"] -->|atomic mode write| Cfg
    Cfg -->|hot-reload every 2s| Daemon["smartfan_daemon.py (launchd root)"]
    Daemon -->|writes live telemetry & sensors| State["/var/run/smartfan_state.json"]
    State -->|zero-fork read| App
    State --> CLI
    Daemon <-->|persistent ctypes IOKit, 0 forks| HW["AppleSMC Hardware"]
    Daemon -.->|fallback| SMC["smc-tool (C / IOKit)"]
```

## Custom Curves & Tuning

Edit `profiles.*.curve` (`[temp_celsius, duty_percent]`) in `config.json`. The daemon hot-reloads changes automatically on the next poll (2 seconds by default). See the [Full User Guide](docs/USER_GUIDE.md) for the complete `config.json` parameter reference, algorithm formulas, and menu bar customization options.

## FAQ

- **macOS says "SmartFan cannot be opened because the developer cannot be verified"?**
  SmartFan is open-source and ad-hoc signed. Right-click `SmartFan.app` → **Open**, or run `xattr -cr /Applications/SmartFan.app`.
- **Menu bar icon hidden in a crowded menu bar?**
  Switch to **Two-Line Compact** (`46° / 2.2k`) in *Menu Bar Display*, then hold `⌘ Command` and drag SmartFan closer to the right edge.
- **How do I return to Apple's default fan behavior?**
  Select **Auto** mode anytime, or uninstall cleanly with **Uninstall Service** / `sudo /usr/local/share/smartfan/uninstall.sh`.

## Running Unit Tests

```bash
/usr/bin/python3 -m unittest discover -s tests -v
```

## Uninstall

Click **Uninstall Service** in the app control panel, or run:
```bash
sudo ./uninstall.sh
```
This cleanly removes the LaunchDaemon and immediately restores macOS SMC automatic fan control.

## Releases & Changelog

See [CHANGELOG.md](CHANGELOG.md) and [GitHub Releases](https://github.com/0x01111/SmartFan/releases).

## License

[MIT](LICENSE)
