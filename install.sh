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

echo "[1/5] Checking and stopping Macs Fan Control (to avoid SMC conflict)..."
if pgrep -x "Macs Fan Control" >/dev/null 2>&1; then
  killall "Macs Fan Control" || true
  sleep 1
fi

echo "[2/5] Installing runtime files to ${INSTALL_DIR}..."
mkdir -p "${INSTALL_DIR}/bin" "${INSTALL_DIR}/src"

if [[ ! -x "${SRC_DIR}/bin/smc-tool" || "${SRC_DIR}/src/smc_tool.c" -nt "${SRC_DIR}/bin/smc-tool" ]]; then
  clang -O2 -arch x86_64 -mmacosx-version-min=12.0 -Wall \
    -framework IOKit -framework CoreFoundation -lm \
    "${SRC_DIR}/src/smc_tool.c" -o "${SRC_DIR}/bin/smc-tool"
fi

cp "${SRC_DIR}/bin/smc-tool" "${INSTALL_DIR}/bin/smc-tool"
cp "${SRC_DIR}/bin/smartfan" "${INSTALL_DIR}/bin/smartfan"
cp "${SRC_DIR}/src/smartfan_daemon.py" "${INSTALL_DIR}/src/smartfan_daemon.py"
cp "${SRC_DIR}/com.local.smartfan.plist.template" "${INSTALL_DIR}/com.local.smartfan.plist.template"
cp "${SRC_DIR}/uninstall.sh" "${INSTALL_DIR}/uninstall.sh"

cp "${SRC_DIR}/src/fan_config.py" "${SRC_DIR}/src/power.py" "${INSTALL_DIR}/src/"
cp "${SRC_DIR}/config.default.json" "${INSTALL_DIR}/"

# Keep writable settings separate from privileged programs. Never follow a
# user-created config symlink as root on reinstall.
SETTINGS="${INSTALL_DIR}/settings"
if [[ ! -d "$SETTINGS" ]]; then
  OWNER="${SUDO_USER:-$(stat -f %Su /dev/console)}"
  STAGE="$(mktemp -d "${INSTALL_DIR}/.settings.XXXXXX")"
  SOURCE="${INSTALL_DIR}/config.default.json"
  if [[ -f "${INSTALL_DIR}/config.json" && ! -L "${INSTALL_DIR}/config.json" ]]; then
    SOURCE="${INSTALL_DIR}/config.json"
  fi
  install -m 644 -o "$OWNER" "$SOURCE" "$STAGE/config.json"
  chmod 755 "$STAGE"
  chown "$OWNER" "$STAGE"
  mv "$STAGE" "$SETTINGS"
  if [[ "$SOURCE" == "${INSTALL_DIR}/config.json" ]]; then
    mv "$SOURCE" "${INSTALL_DIR}/config.legacy.json"
    chmod 600 "${INSTALL_DIR}/config.legacy.json"
  fi
fi
chmod 755 "${INSTALL_DIR}/bin/smc-tool" "${INSTALL_DIR}/bin/smartfan" "${INSTALL_DIR}/src/smartfan_daemon.py" "${INSTALL_DIR}/uninstall.sh"

echo "[3/5] Installing LaunchDaemon service..."
launchctl bootout system "${PLIST_DST}" 2>/dev/null || launchctl unload -w "${PLIST_DST}" 2>/dev/null || true
sed "s|__BASE_DIR__|${INSTALL_DIR}|g" "${INSTALL_DIR}/com.local.smartfan.plist.template" > "${PLIST_DST}"
chown root:wheel "${PLIST_DST}"
chmod 644 "${PLIST_DST}"

echo "[4/5] Linking CLI command ${CLI_LINK}..."
mkdir -p /usr/local/bin
ln -sf "${INSTALL_DIR}/bin/smartfan" "${CLI_LINK}"

echo "[5/5] Starting SmartFan daemon..."
launchctl bootstrap system "${PLIST_DST}" 2>/dev/null || launchctl load -w "${PLIST_DST}"
sleep 3

echo ""
"${CLI_LINK}" status
echo ""
echo "Installation complete!"
