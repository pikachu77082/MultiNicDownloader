#!/usr/bin/env bash
#
# build_dmg.sh
# Multi-NIC Bandwidth Aggregator
# Compiles Release build via xcodebuild and packages into a styled DMG installer.
#

set -e

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_ROOT"

APP_NAME="MultiNicDownloader"
SCHEME_NAME="MultiNicDownloader"
CONFIGURATION="Release"
BUILD_DIR="$PROJECT_ROOT/build"
DERIVED_DATA_DIR="$BUILD_DIR/DerivedData"
STAGING_DIR="$BUILD_DIR/dmg_staging"
DMG_NAME="MultiNicDownloader.dmg"
OUTPUT_DMG="$PROJECT_ROOT/$DMG_NAME"
VOLUME_NAME="Multi-NIC Aggregator"

echo "============================================================"
echo "  Multi-NIC Bandwidth Aggregator — Automated DMG Builder"
echo "  macOS 14+ (Sonoma / Sequoia) Native Swift & SwiftUI"
echo "============================================================"
echo ""

# 1. Clean previous build artifacts
echo "🧹 [1/5] Cleaning previous build artifacts..."
rm -rf "$BUILD_DIR"
rm -f "$OUTPUT_DMG"
mkdir -p "$BUILD_DIR"
mkdir -p "$STAGING_DIR"

# 2. Compile Release application with xcodebuild
echo "🔨 [2/5] Compiling $APP_NAME with xcodebuild ($CONFIGURATION)..."
xcodebuild \
    -scheme "$SCHEME_NAME" \
    -configuration "$CONFIGURATION" \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    clean build

BUILT_APP="$DERIVED_DATA_DIR/Build/Products/$CONFIGURATION/$APP_NAME.app"
if [ ! -d "$BUILT_APP" ]; then
    echo "❌ Error: Built application not found at $BUILT_APP"
    exit 1
fi
echo "✅ Build succeeded: $BUILT_APP"

# 3. Embed App Icon into bundle
echo "🎨 [3/5] Embedding application icon..."
mkdir -p "$BUILT_APP/Contents/Resources"
if [ -f "$PROJECT_ROOT/Resources/AppIcon.icns" ]; then
    cp "$PROJECT_ROOT/Resources/AppIcon.icns" "$BUILT_APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$BUILT_APP/Contents/Info.plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$BUILT_APP/Contents/Info.plist" 2>/dev/null || true
fi

# 4. Ad-hoc Codesign with Sandboxing Entitlements
echo "🔒 [4/5] Ad-hoc codesigning with App Sandbox entitlements..."
if [ -f "$PROJECT_ROOT/Resources/MultiNicDownloader.entitlements" ]; then
    codesign --force --deep --sign - \
        --entitlements "$PROJECT_ROOT/Resources/MultiNicDownloader.entitlements" \
        "$BUILT_APP"
else
    codesign --force --deep --sign - "$BUILT_APP"
fi
codesign -v "$BUILT_APP" && echo "✅ Code signature verified"

# 5. Prepare Staging directory & Symlink
echo "📦 [5/5] Packaging into styled Drag-and-Drop DMG..."
cp -R "$BUILT_APP" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

# Add styled background and volume icon
mkdir -p "$STAGING_DIR/.background"
if [ -f "$PROJECT_ROOT/Resources/dmg_background.png" ]; then
    cp "$PROJECT_ROOT/Resources/dmg_background.png" "$STAGING_DIR/.background/background.png"
fi

if [ -f "$PROJECT_ROOT/Resources/AppIcon.icns" ]; then
    cp "$PROJECT_ROOT/Resources/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
fi

# Create UDZO compressed DMG
echo "💿 Generating disk image ($DMG_NAME)..."
hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$OUTPUT_DMG"

# Set custom volume icon on DMG if SetFile is available
if command -v SetFile &> /dev/null && [ -f "$STAGING_DIR/.VolumeIcon.icns" ]; then
    SetFile -a C "$OUTPUT_DMG" 2>/dev/null || true
fi

# Cleanup staging directory
rm -rf "$STAGING_DIR"

echo ""
echo "============================================================"
echo "🎉 DMG Packaging Complete!"
echo "   Artifact: $OUTPUT_DMG"
echo "   Size:     $(du -h "$OUTPUT_DMG" | cut -f1)"
echo "============================================================"
