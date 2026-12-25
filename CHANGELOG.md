# Changelog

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
