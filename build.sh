#!/bin/bash
set -e

APP_NAME="AntigravityTokenMonitor"
BUILD_DIR="build"
BUNDLE_DIR="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${BUNDLE_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ICON_SOURCE="assets/AntigravityIcon.png"

echo "🔨 Creating build directory structure..."
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

echo "⚡ Compiling Swift source files..."
mkdir -p "/tmp/antigravity-token-monitor-clang-cache" "/tmp/antigravity-token-monitor-swift-cache"
export CLANG_MODULE_CACHE_PATH="/tmp/antigravity-token-monitor-clang-cache"
export SWIFT_MODULECACHE_PATH="/tmp/antigravity-token-monitor-swift-cache"
swiftc -parse-as-library main.swift AntigravityFetcher.swift -o "${MACOS_DIR}/${APP_NAME}" -O

echo "📄 Generating Info.plist..."
if [ -f "${ICON_SOURCE}" ]; then
    cp "${ICON_SOURCE}" "${RESOURCES_DIR}/AntigravityIcon.png"
fi

cat <<EOF > "${CONTENTS_DIR}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>com.antigravity.tokenmonitor</string>
    <key>CFBundleName</key>
    <string>Antigravity Token Monitor</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>11.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleIconFile</key>
    <string>AntigravityIcon.png</string>
</dict>
</plist>
EOF

echo "✅ Build complete! App created at: ${BUNDLE_DIR}"
