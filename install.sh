#!/bin/bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "请使用 sudo 运行安装脚本: sudo $0"
  exit 1
fi

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
PLIST_TPL="${BASE_DIR}/com.local.smartfan.plist.template"
PLIST_DST="/Library/LaunchDaemons/com.local.smartfan.plist"
CLI_LINK="/usr/local/bin/smartfan"

echo "[1/5] 检查并退出 Macs Fan Control（避免冲突）..."
if pgrep -x "Macs Fan Control" >/dev/null 2>&1; then
  killall "Macs Fan Control" || true
  sleep 1
fi

echo "[2/5] 检查原生 SMC 工具..."
if [[ ! -x "${BASE_DIR}/bin/smc-tool" ]]; then
  mkdir -p "${BASE_DIR}/bin"
  clang -O2 -Wall -framework IOKit -framework CoreFoundation -lm \
    "${BASE_DIR}/src/smc_tool.c" -o "${BASE_DIR}/bin/smc-tool"
fi
chmod +x "${BASE_DIR}/bin/smc-tool" "${BASE_DIR}/bin/smartfan" "${BASE_DIR}/src/smartfan_daemon.py"

echo "[3/5] 生成并安装 LaunchDaemon 服务..."
launchctl bootout system "${PLIST_DST}" 2>/dev/null || launchctl unload -w "${PLIST_DST}" 2>/dev/null || true
sed "s|__BASE_DIR__|${BASE_DIR}|g" "${PLIST_TPL}" > "${PLIST_DST}"
chown root:wheel "${PLIST_DST}"
chmod 644 "${PLIST_DST}"

echo "[4/5] 创建命令行快捷方式 ${CLI_LINK}..."
mkdir -p /usr/local/bin
ln -sf "${BASE_DIR}/bin/smartfan" "${CLI_LINK}"

echo "[5/5] 启动 SmartFan 守护进程..."
launchctl bootstrap system "${PLIST_DST}" 2>/dev/null || launchctl load -w "${PLIST_DST}"
sleep 3

echo ""
"${CLI_LINK}" status
echo ""
echo "安装完成！提示：如果 Macs Fan Control 设置了开机自启，建议在其偏好设置中关闭开机自启，以免重启后冲突。"
