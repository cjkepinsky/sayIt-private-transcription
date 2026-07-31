#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SayIt"
APP_DIR="$ROOT_DIR/build/$APP_NAME.app"
RELEASE_DIR="$ROOT_DIR/build/release"
STAGING_DIR="$ROOT_DIR/build/release-staging"
PACKAGE_SCRIPT="$ROOT_DIR/Scripts/package-app.sh"

cd "$ROOT_DIR"

if [ ! -x "$PACKAGE_SCRIPT" ]; then
    echo "Missing executable package script: $PACKAGE_SCRIPT" >&2
    exit 1
fi

"$PACKAGE_SCRIPT" release

INFO_PLIST="$APP_DIR/Contents/Info.plist"
if [ ! -f "$INFO_PLIST" ]; then
    echo "Missing Info.plist in packaged app: $INFO_PLIST" >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO_PLIST")"
ARTIFACT_NAME="$APP_NAME-$VERSION"
DMG_PATH="$RELEASE_DIR/$ARTIFACT_NAME.dmg"
ZIP_PATH="$RELEASE_DIR/$ARTIFACT_NAME.zip"

mkdir -p "$RELEASE_DIR"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"

ditto "$APP_DIR" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_PATH" "$ZIP_PATH" "$DMG_PATH.sha256" "$ZIP_PATH.sha256"

if command -v codesign >/dev/null 2>&1; then
    codesign --verify --deep --strict --verbose=2 "$APP_DIR"
fi

hdiutil create \
    -volname "$APP_NAME $VERSION" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

DITTONORSRC=1 ditto -c -k --norsrc --keepParent "$APP_DIR" "$ZIP_PATH"

(
    cd "$RELEASE_DIR"
    shasum -a 256 "$(basename "$DMG_PATH")" > "$(basename "$DMG_PATH").sha256"
    shasum -a 256 "$(basename "$ZIP_PATH")" > "$(basename "$ZIP_PATH").sha256"
)

rm -rf "$STAGING_DIR"

cat <<EOF
Release artifacts created for $APP_NAME $VERSION ($BUILD_NUMBER):

  $DMG_PATH
  $ZIP_PATH
  $DMG_PATH.sha256
  $ZIP_PATH.sha256

The DMG is signed by Scripts/package-app.sh with Apple Development when available, otherwise ad-hoc.
It is not notarized. For public distribution without Gatekeeper warnings, sign with a Developer ID certificate and notarize with Apple.
EOF
