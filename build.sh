#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$SCRIPT_DIR/QuotaPulse.app"

mkdir -p "$APP_DIR/Contents/MacOS"
cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"

swiftc -O \
  -module-cache-path /tmp/swift-module-cache \
  -framework Cocoa \
  -framework SwiftUI \
  "$SCRIPT_DIR/QuotaPulse.swift" \
  -o "$APP_DIR/Contents/MacOS/QuotaPulse"

codesign --force --deep --sign - "$APP_DIR"

pkill -9 -x QuotaPulse 2>/dev/null || true
sleep 0.5
rm -rf /Applications/QuotaPulse.app
cp -R "$APP_DIR" /Applications/QuotaPulse.app
open /Applications/QuotaPulse.app

echo "QuotaPulse installed and launched."
