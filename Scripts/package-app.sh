#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${1:-release}"
APP_DIR="$ROOT_DIR/build/SayIt.app"
CONTENTS_DIR="$APP_DIR/Contents"
CODE_SIGN_IDENTITY="${SAYIT_CODE_SIGN_IDENTITY:-}"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"

swift build -c "$CONFIGURATION"
BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_DIR/SayIt" "$MACOS_DIR/SayIt"
if [ -f "$ROOT_DIR/Assets/SayItIcon.icns" ]; then
    cp "$ROOT_DIR/Assets/SayItIcon.icns" "$RESOURCES_DIR/SayItIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>SayIt</string>
    <key>CFBundleExecutable</key>
    <string>SayIt</string>
    <key>CFBundleIdentifier</key>
    <string>com.krzysztof.sayit</string>
    <key>CFBundleIconFile</key>
    <string>SayItIcon</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SayIt</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.2</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>SayIt records short dictation clips so it can transcribe them into text.</string>
    <key>NSInputMonitoringUsageDescription</key>
    <string>SayIt listens for the global dictation shortcut while it runs in the menu bar.</string>
</dict>
</plist>
PLIST

if command -v xattr >/dev/null 2>&1; then
    xattr -cr "$APP_DIR"
fi

if [ -z "$CODE_SIGN_IDENTITY" ] && command -v security >/dev/null 2>&1; then
    CODE_SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ { print $2; exit }')"
fi

if [ -z "$CODE_SIGN_IDENTITY" ]; then
    CODE_SIGN_IDENTITY="-"
fi

if command -v codesign >/dev/null 2>&1; then
    echo "Signing SayIt.app with identity: $CODE_SIGN_IDENTITY"
    codesign --force --deep --sign "$CODE_SIGN_IDENTITY" "$APP_DIR" >/dev/null || {
        echo "Warning: ad-hoc codesign failed. The local app bundle was still created." >&2
    }
fi

echo "$APP_DIR"
