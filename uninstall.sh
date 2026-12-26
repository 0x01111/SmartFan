#!/bin/bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Please run with sudo: sudo $0"
  exit 1
fi

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTALL_DIR="/usr/local/share/smartfan"
PLIST_DST="/Library/LaunchDaemons/com.local.smartfan.plist"
CLI_LINK="/usr/local/bin/smartfan"

echo "[1/3] Stopping and removing LaunchDaemon..."
launchctl bootout system "${PLIST_DST}" 2>/dev/null || launchctl unload -w "${PLIST_DST}" 2>/dev/null || true
rm -f "${PLIST_DST}" "${CLI_LINK}" /var/run/smartfan_state.json

echo "[2/3] Restoring Apple SMC automatic fan control..."
if [[ -x "${INSTALL_DIR}/bin/smc-tool" ]]; then
  "${INSTALL_DIR}/bin/smc-tool" auto
elif [[ -x "${SRC_DIR}/bin/smc-tool" ]]; then
  "${SRC_DIR}/bin/smc-tool" auto
else
  echo "Cannot verify automatic fan control" >&2
  exit 1
fi

rm -rf "${INSTALL_DIR}"

echo "[3/3] Uninstalled! Fan control has been returned to macOS SMC."
