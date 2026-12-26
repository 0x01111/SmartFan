# Changelog

## [v2.2.0] - 2026-12-26

- Verify handoff to macOS after control failures and wait for stable readings before resuming.
- Add temperature trend compensation, emergency cooldown and fan feedback warnings.
- Reduce repeated writes and reuse live daemon snapshots in the app and CLI.
- Migrate settings to a dedicated directory with atomic saves and validated reloads.
- Split the Swift app into modules and expand regression coverage.

After replacing the app, choose **Reinstall / Restart Service** to migrate existing settings.

## [v2.1.2] - 2026-12-25

### Fixed
- Fixed a permission error where non-root mode switching and curve tuning failed when `/usr/local/share/smartfan/config.json` (`0666`) lived inside a root-owned directory (`0755`). Both `SmartFan.app` and `smartfan` CLI now write `config.json` in-place instead of creating a `.tmp` file in the root-owned directory.

## [v2.1.1] - 2026-12-25

### Improved
- **Zero-Fork Daemon SMC I/O**: Added a persistent in-process `ctypes` IOKit `AppleSMC` client (`NativeSMCClient`) with cached key metadata in `src/smartfan_daemon.py`, eliminating per-tick `smc-tool` subprocess forks (3.5× faster sensor polling, ~9× faster full read+write ticks, 0 forks/tick, with automatic fallback to `bin/smc-tool`).

## [v2.1.0] - 2026-12-25

### Added
- **Interactive Curve Tuning in Control Panel**: Adjust Start Temp and Full-Speed Temp directly below the live curve chart with one-click Reset to default (hot-reloads within 2s, no manual JSON editing).
- **Temperature Unit Toggle (`°C / °F`)**: Switch between Celsius and Fahrenheit across the menu bar, dropdown, curve chart, and all 8 sensor tiles.
- **Single-Fan & Dual-Fan Intel Mac Adaptation**: Automatically hides the secondary fan row on single-fan Intel Macs (13" MacBook Pro, MacBook Air, Mac mini).
- **GitHub Actions CI Workflow (`.github/workflows/ci.yml`)** and **Check for Updates** menu bar item (checks GitHub Releases API).

### Improved
- **Zero-Fork UI Telemetry**: `SmartFan.app` now reads live `fans` and `sensors` directly from `/tmp/smartfan_state.json` whenever the daemon is active, eliminating redundant `smc-tool` subprocess spawns every 2 seconds.

## [v2.0.0] - 2026-12-25

### Added
- **Live Thermal Curve Chart**: Real-time piecewise curve visualization with a glowing operating-point indicator inside the Control Panel.
- **Manual Constant RPM Mode (`manual`)**: Drag the slider in the Control Panel (or run `smartfan mode manual --rpm 3500`) to hold any custom RPM while keeping `>= 92°C` emergency protection active.
- **Two-Line Compact Menu Bar & Custom Sensor Selector**: Displays both temperature and fan RPM stacked in two compact lines (`46° / 2.2k`), with selectable sensor (CPU Avg, CPU Max, PECI, iGPU, SSD, Battery, Palm Rest).
- **One-Click Launch at Login**: Toggle auto-start for the menu bar app via user `LaunchAgents` (no `sudo` required).
- **Internal SSD & Heatsink Thermal Monitoring**: Reads native AppleSMC `TH0a`/`TH0b`/`TH0c` SSD sensors and `Th1H`/`Th2H` heatsink sensors, fusing SSD thermal protection (`> 55°C`) into the daemon.
- **Sleep / Wake Smooth Re-Engagement**: Detects macOS sleep/wake transitions to reset stale pre-sleep EMA state and smoothly re-engage fans without post-wake spikes.

## [v1.3.2] - 2026-12-25

### Fixed
- Fixed an issue where `SmartFan.app` could write mode changes to its bundled `Resources/config.json` instead of the active daemon's `config.json`. The daemon now publishes `config_path` in `/tmp/smartfan_state.json` and the app also inspects `/Library/LaunchDaemons/com.local.smartfan.plist` to guarantee app and daemon always share the exact same config file.

## [v1.3.1] - 2026-12-25

### Added
- Native macOS application icon (`AppIcon.icns`) generated from the menu bar `wind` SF Symbol via `scripts/generate_icon.swift` and automatically bundled by `build_app.sh`.

## [v1.3.0] - 2026-12-25

### Added
- **Full Blast (`full_blast`)** mode in daemon, CLI, menu bar, and control panel (spins all fans at 100% maximum RPM immediately).

### Fixed
- Fixed an AppKit `NSMenuItem` reuse bug where switching the menu bar language (`Language / 语言 -> English / 简体中文`) failed to update the top-right menu bar dropdown.

## [v1.2.0] - 2026-12-25

### Added
- Bilingual English / Simplified Chinese localization in `SmartFan.app` (auto-detects macOS system language with manual override in the menu bar).
- Control panel & colorful menu bar screenshots in `docs/screenshots/` embedded into `README.md` and `README.zh-CN.md`.

### Fixed
- Polished `NSBox` card title spacing and top banner height in the Control Panel window.

## [v1.1.0] - 2026-12-25

### Added
- Self-contained `SmartFan.app` bundling `smc-tool`, daemon, CLI, and install/uninstall scripts inside `Contents/Resources/` (no Xcode Command Line Tools required for end users).
- Automated `.dmg` and `.zip` installer packager (`package_dmg.sh`).
- GitHub Actions Release workflow (`.github/workflows/release.yml`) that builds and publishes `SmartFan-v*-macOS-Intel.dmg` and `.zip` automatically on version tags.

### Changed
- `install.sh` now installs runtime files cleanly to `/usr/local/share/smartfan` and preserves existing user `config.json`.

## [v1.0.0] - 2026-12-25

### Added
- Native C AppleSMC CLI (`src/smc_tool.c`) using macOS IOKit (`status`, `set`, `auto`, `read`).
- Multi-sensor intelligent fan daemon (`src/smartfan_daemon.py`) with:
  - Sensor fusion across CPU cores, PECI, iGPU, PCH, Battery, and Palm Rest.
  - Asymmetric EMA smoothing, hysteresis deadband, and RPM rate limiting.
  - AC vs. Battery power awareness.
  - 4 hot-reloadable modes (`balanced`, `silent`, `performance`, `auto`).
  - Emergency thermal override (`>= 92°C` core / `>= 94°C` PECI) and automatic SMC handover on exit.
- Native Swift/AppKit menu bar app (`src/SmartFanApp.swift`) with 6 color themes, gradient fan gauges, color-coded sensor cards, and one-click service install/uninstall.
- CLI controller (`bin/smartfan`), unit tests (`tests/test_controller.py`), and `launchd` install/uninstall scripts.
- Bilingual documentation (`README.md` in English, `README.zh-CN.md` in Simplified Chinese) with feature comparison.
