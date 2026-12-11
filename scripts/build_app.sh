#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MyGrammar"
BUNDLE_ID="com.mygrammar.app"
BUILD_CONFIG="${1:-release}"
DIST_DIR="${ROOT_DIR}/build"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

echo "==> Building ${APP_NAME} (${BUILD_CONFIG})..."
cd "${ROOT_DIR}"
swift build -c "${BUILD_CONFIG}"

BIN_PATH="$(swift build -c "${BUILD_CONFIG}" --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: compiled binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

plutil -lint "${CONTENTS_DIR}/Info.plist" >/dev/null

echo "==> Ad-hoc signing ${APP_BUNDLE} (unsandboxed)..."
codesign \
    --force \
    --deep \
    --options runtime \
    --entitlements "${ROOT_DIR}/Resources/MyGrammar.entitlements" \
    --identifier "${BUNDLE_ID}" \
    --sign - \
    "${APP_BUNDLE}"

echo "==> Verifying signature..."
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "==> Done! App bundle created at: ${APP_BUNDLE}"
echo "    Launch with: open \"${APP_BUNDLE}\""
