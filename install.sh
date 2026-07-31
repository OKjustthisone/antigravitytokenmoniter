#!/bin/bash
set -e

APP_NAME="AntigravityTokenMonitor"
BUILD_APP="build/${APP_NAME}.app"
TARGET_DIR="/Applications"

if [ ! -d "$BUILD_APP" ]; then
    echo "⚙️ Building application..."
    ./build.sh
fi

echo "📦 Installing ${APP_NAME}.app to ${TARGET_DIR}..."
# Stop existing instance if running
pkill -f "${APP_NAME}" || true

rm -rf "${TARGET_DIR}/${APP_NAME}.app"
cp -R "$BUILD_APP" "${TARGET_DIR}/"

echo "🚀 Launching ${APP_NAME}.app..."
open "${TARGET_DIR}/${APP_NAME}.app"

echo "✅ Installed and started successfully! Check your macOS Menu Bar."
