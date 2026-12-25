#!/bin/bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "请使用 sudo 运行卸载脚本: sudo $0"
  exit 1
fi

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
PLIST_DST="/Library/LaunchDaemons/com.local.smartfan.plist"
CLI_LINK="/usr/local/bin/smartfan"

echo "[1/3] 停止并移除 LaunchDaemon..."
launchctl bootout system "${PLIST_DST}" 2>/dev/null || launchctl unload -w "${PLIST_DST}" 2>/dev/null || true
rm -f "${PLIST_DST}" "${CLI_LINK}" /tmp/smartfan_state.json

echo "[2/3] 恢复苹果系统 SMC 自动温控..."
if [[ -x "${BASE_DIR}/bin/smc-tool" ]]; then
  "${BASE_DIR}/bin/smc-tool" auto || true
fi

echo "[3/3] 卸载完成！风扇已交回 macOS 系统自动控制。"
