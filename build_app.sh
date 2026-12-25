#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="FocusWindow"
BUNDLE_ID="${BUNDLE_ID:-com.focuswindow.macos}"
APP_BUNDLE="${PROJECT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
BUILD_DIR="${PROJECT_DIR}/.build_direct"
BIN_PATH="${BUILD_DIR}/${APP_NAME}"

UNIVERSAL=0
INSTALL_APP=0
for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --install) INSTALL_APP=1 ;;
    -h|--help)
      echo "Usage: ./build_app.sh [--universal] [--install]"
      echo "  --universal   Build Universal Binary (arm64 + x86_64)"
      echo "  --install     Copy built FocusWindow.app into /Applications"
      exit 0
      ;;
  esac
done

# Pick an SDK compatible with the active swiftc toolchain (handles machines where
# CommandLineTools has both a newer MacOSX26.sdk and a matching MacOSX15/14.sdk).
pick_compatible_sdk() {
  local default_sdk
  default_sdk="$(xcrun --show-sdk-path)"
  local candidates=("${default_sdk}")
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX14*.sdk; do
    [[ -d "$sdk" ]] && candidates+=("$sdk")
  done
  for sdk in "${candidates[@]}"; do
    if echo "import Foundation" | xcrun swiftc -sdk "$sdk" -typecheck - >/dev/null 2>&1; then
      echo "$sdk"
      return 0
    fi
  done
  echo "${default_sdk}"
}

SDK_PATH="$(pick_compatible_sdk)"
HOST_ARCH="$(uname -m)"
echo "==> Using macOS SDK: ${SDK_PATH}"

mkdir -p "${BUILD_DIR}"

SOURCES=(
  "${PROJECT_DIR}/Sources/FocusWindow/Models.swift"
  "${PROJECT_DIR}/Sources/FocusWindow/GlobalHotKey.swift"
  "${PROJECT_DIR}/Sources/FocusWindow/AccessibilityEngine.swift"
  "${PROJECT_DIR}/Sources/FocusWindow/RailView.swift"
  "${PROJECT_DIR}/Sources/FocusWindow/AppDelegate.swift"
)

COMMON_FLAGS=(
  -O
  -whole-module-optimization
  -parse-as-library
  -sdk "${SDK_PATH}"
  -framework AppKit
  -framework ApplicationServices
  -framework Carbon
  -framework SwiftUI
)

if [[ "${UNIVERSAL}" -eq 1 ]]; then
  echo "==> Compiling ${APP_NAME} Universal Binary (arm64 + x86_64)..."
  xcrun swiftc "${COMMON_FLAGS[@]}" -target arm64-apple-macosx14.0 "${SOURCES[@]}" -o "${BIN_PATH}_arm64"
  xcrun swiftc "${COMMON_FLAGS[@]}" -target x86_64-apple-macosx14.0 "${SOURCES[@]}" -o "${BIN_PATH}_x86_64"
  lipo -create -output "${BIN_PATH}" "${BIN_PATH}_arm64" "${BIN_PATH}_x86_64"
  rm -f "${BIN_PATH}_arm64" "${BIN_PATH}_x86_64"
else
  echo "==> Compiling ${APP_NAME} (${HOST_ARCH} release via swiftc)..."
  xcrun swiftc "${COMMON_FLAGS[@]}" -target "${HOST_ARCH}-apple-macosx14.0" "${SOURCES[@]}" -o "${BIN_PATH}"
fi

echo "==> Packaging ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${CONTENTS_DIR}/Resources"
cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

ICON_ICNS="${PROJECT_DIR}/Resources/AppIcon.icns"
if [[ -f "${ICON_ICNS}" ]]; then
  echo "==> Embedding AppIcon.icns..."
  cp "${ICON_ICNS}" "${CONTENTS_DIR}/Resources/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"

if [[ "${INSTALL_APP}" -eq 1 ]]; then
  echo "==> Installing to /Applications/${APP_NAME}.app..."
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
fi

echo "==> Done: ${APP_BUNDLE}"
ls -lh "${MACOS_DIR}/${APP_NAME}"
