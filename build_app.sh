#!/bin/bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${BASE_DIR}/SmartFan.app"
CONTENTS="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RES_DIR="${CONTENTS}/Resources"
VERSION="${SMARTFAN_VERSION:-2.2.0}"

# Build Intel x86_64 smc-tool (works on both Intel and Apple Silicon build hosts)
echo "Compiling bin/smc-tool (x86_64)..."
mkdir -p "${BASE_DIR}/bin"
clang -O2 -arch x86_64 -mmacosx-version-min=12.0 -Wall \
  -framework IOKit -framework CoreFoundation -lm \
  "${BASE_DIR}/src/smc_tool.c" -o "${BASE_DIR}/bin/smc-tool"

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RES_DIR}/bin" "${RES_DIR}/src"

echo "Compiling SmartFan.app (x86_64)..."
MODULE_CACHE="${SWIFT_MODULECACHE_PATH:-${TMPDIR:-/tmp}/smartfan-modules-$(id -u)}"
swiftc -module-cache-path "$MODULE_CACHE" -O -target x86_64-apple-macos12.0 -framework Cocoa -framework Foundation \
  "${BASE_DIR}"/src/*.swift \
  -o "${MACOS_DIR}/SmartFan"

echo "Generating AppIcon.icns..."
swift -module-cache-path "$MODULE_CACHE" "${BASE_DIR}/scripts/generate_icon.swift" "${RES_DIR}/AppIcon.icns"

# Bundle all runtime files inside SmartFan.app/Contents/Resources so the .app is 100% self-contained
cp "${BASE_DIR}/bin/smc-tool" "${RES_DIR}/bin/smc-tool"
cp "${BASE_DIR}/bin/smartfan" "${RES_DIR}/bin/smartfan"
cp "${BASE_DIR}/src/smartfan_daemon.py" "${RES_DIR}/src/smartfan_daemon.py"
cp "${BASE_DIR}/src/fan_config.py" "${BASE_DIR}/src/power.py" "${RES_DIR}/src/"
cp "${BASE_DIR}/config.default.json" "${RES_DIR}/"
cp "${BASE_DIR}/com.local.smartfan.plist.template" "${RES_DIR}/com.local.smartfan.plist.template"
cp "${BASE_DIR}/install.sh" "${RES_DIR}/install.sh"
cp "${BASE_DIR}/uninstall.sh" "${RES_DIR}/uninstall.sh"
chmod +x "${RES_DIR}/bin/smc-tool" "${RES_DIR}/bin/smartfan" "${RES_DIR}/src/smartfan_daemon.py" "${RES_DIR}/install.sh" "${RES_DIR}/uninstall.sh"

cat > "${CONTENTS}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>SmartFan</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.smartfan.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SmartFan</string>
    <key>CFBundleDisplayName</key>
    <string>SmartFan</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Ad-hoc sign so macOS LaunchServices is happy
codesign --force --deep --sign - "${APP_DIR}" 2>/dev/null || true

echo "Built self-contained app: ${APP_DIR}"
