#!/bin/bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${BASE_DIR}/SmartFan.app"
CONTENTS="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RES_DIR="${CONTENTS}/Resources"

# Also ensure native smc-tool is compiled
if [[ ! -x "${BASE_DIR}/bin/smc-tool" ]]; then
  echo "Compiling bin/smc-tool..."
  mkdir -p "${BASE_DIR}/bin"
  clang -O2 -Wall -framework IOKit -framework CoreFoundation -lm \
    "${BASE_DIR}/src/smc_tool.c" -o "${BASE_DIR}/bin/smc-tool"
fi

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RES_DIR}"

echo "Compiling SmartFan.app..."
swiftc -O -framework Cocoa -framework Foundation \
  "${BASE_DIR}/src/SmartFanApp.swift" \
  -o "${MACOS_DIR}/SmartFan"

cat > "${CONTENTS}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>SmartFan</string>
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
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>SmartFanBaseDir</key>
    <string>${BASE_DIR}</string>
</dict>
</plist>
EOF

# Ad-hoc sign so macOS LaunchServices is happy
codesign --force --deep --sign - "${APP_DIR}" 2>/dev/null || true

echo "Built: ${APP_DIR}"
