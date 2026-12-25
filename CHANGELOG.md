# Changelog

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
