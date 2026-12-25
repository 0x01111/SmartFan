#!/bin/bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="${1:-${SMARTFAN_VERSION:-1.1.0}}"
VERSION_CLEAN="${VERSION#v}"
DIST_DIR="${BASE_DIR}/dist"
STAGE_DIR="${DIST_DIR}/dmg-stage"

SMARTFAN_VERSION="${VERSION_CLEAN}" "${BASE_DIR}/build_app.sh"

rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}"

cp -R "${BASE_DIR}/SmartFan.app" "${STAGE_DIR}/SmartFan.app"
ln -s /Applications "${STAGE_DIR}/Applications"

DMG_PATH="${DIST_DIR}/SmartFan-v${VERSION_CLEAN}-macOS-Intel.dmg"
ZIP_PATH="${DIST_DIR}/SmartFan-v${VERSION_CLEAN}-macOS-Intel.zip"

rm -f "${DMG_PATH}" "${ZIP_PATH}"

echo "Creating DMG: ${DMG_PATH}"
hdiutil create \
  -volname "SmartFan v${VERSION_CLEAN}" \
  -srcfolder "${STAGE_DIR}" \
  -ov -format UDZO \
  "${DMG_PATH}"

echo "Creating ZIP: ${ZIP_PATH}"
(cd "${BASE_DIR}" && ditto -c -k --sequesterRsrc --keepParent SmartFan.app "${ZIP_PATH}")

rm -rf "${STAGE_DIR}"

echo "Packaged:"
ls -lh "${DMG_PATH}" "${ZIP_PATH}"
