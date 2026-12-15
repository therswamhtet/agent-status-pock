#!/bin/bash
# Builds the vendored PockKit framework-dylib and both Pock widgets.
set -euo pipefail
cd "$(dirname "$0")"

DIST="dist"
ARCHS=("arm64" "x86_64")
MIN_MACOS="15.0"
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
MODULE_DIR="$DIST/PockKit.swiftmodule"
POCKKIT_INSTALL_NAME="@rpath/PockKit.framework/PockKit"

# Single source of truth for every Agent Status artifact.
source version.env

rm -rf "$DIST"
mkdir -p "$DIST/archs" "$MODULE_DIR" "$DIST/lib"

echo "==> Building PockKit ($POCKKIT_INSTALL_NAME)"
for arch in "${ARCHS[@]}"; do
    swiftc -target "${arch}-apple-macos${MIN_MACOS}" -sdk "$SDKROOT" \
        -emit-library -emit-module -module-name PockKit -O \
        -emit-module-path "$MODULE_DIR/${arch}.swiftmodule" \
        -Xlinker -install_name -Xlinker "$POCKKIT_INSTALL_NAME" \
        -o "$DIST/archs/PockKit-${arch}" \
        Vendor/PockKit/*.swift
done
lipo -create "$DIST"/archs/PockKit-* -output "$DIST/lib/libPockKit.dylib"

# Shim so test executables can resolve @rpath/PockKit.framework/PockKit.
mkdir -p "$DIST/lib/PockKit.framework"
ln -sf ../libPockKit.dylib "$DIST/lib/PockKit.framework/PockKit"

echo "==> Building AgentTouchBar widget"
# The widget resolves PockKit symbols at load time from Pock's own embedded
# framework (plugin-style, -undefined dynamic_lookup). This makes the bundle
# load in ANY Pock version regardless of how its PockKit was built.
# SharedModels is compiled in so the widget uses the same wire types as the bridge.
SHARED_MODELS="../SharedModels/Sources/AgentBridgeModels/Models.swift"
STATUS_SOURCES=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/AgentStackWidget.swift" &&
          "$source" != "Sources/ProviderIcons.swift" ]]; then
        STATUS_SOURCES+=("$source")
    fi
done
for arch in "${ARCHS[@]}"; do
    swiftc -target "${arch}-apple-macos${MIN_MACOS}" -sdk "$SDKROOT" \
        -emit-library -module-name AgentTouchBar -O \
        -I "$DIST" \
        -Xlinker -undefined -Xlinker dynamic_lookup \
        "$SHARED_MODELS" \
        "${STATUS_SOURCES[@]}" \
        -o "$DIST/archs/AgentTouchBar-${arch}"
done

echo "==> Building Agent Stack widget"
for arch in "${ARCHS[@]}"; do
    swiftc -target "${arch}-apple-macos${MIN_MACOS}" -sdk "$SDKROOT" \
        -emit-library -module-name AgentStack -O \
        -I "$DIST" \
        -Xlinker -undefined -Xlinker dynamic_lookup \
        Sources/AgentStackWidget.swift Sources/ProviderIcons.swift Sources/ShimmerLabel.swift \
        -o "$DIST/archs/AgentStack-${arch}"
done

BUNDLE="$DIST/AgentTouchBar.pock"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
lipo -create "$DIST"/archs/AgentTouchBar-* -output "$BUNDLE/Contents/MacOS/AgentTouchBar"
cp Info.plist "$BUNDLE/Contents/Info.plist"
cp Resources/*.png "$BUNDLE/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $AGENT_TOUCH_BAR_VERSION" "$BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $AGENT_TOUCH_BAR_BUILD" "$BUNDLE/Contents/Info.plist"

STACK_BUNDLE="$DIST/AgentStack.pock"
mkdir -p "$STACK_BUNDLE/Contents/MacOS" "$STACK_BUNDLE/Contents/Resources"
lipo -create "$DIST"/archs/AgentStack-* -output "$STACK_BUNDLE/Contents/MacOS/AgentStack"
cp AgentStack-Info.plist "$STACK_BUNDLE/Contents/Info.plist"
cp Resources/*.png "$STACK_BUNDLE/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $AGENT_TOUCH_BAR_VERSION" "$STACK_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $AGENT_TOUCH_BAR_BUILD" "$STACK_BUNDLE/Contents/Info.plist"

echo "==> Bundle: $BUNDLE"
otool -L "$BUNDLE/Contents/MacOS/AgentTouchBar" | head -6
echo "==> Agent Status version: $AGENT_TOUCH_BAR_VERSION ($AGENT_TOUCH_BAR_BUILD)"

# Always emit installable archives so the .pock and .pkarchive can never
# drift to different versions. Pock expects the .pock folder at archive root.
(
    cd "$DIST"
    rm -f AgentTouchBar.pkarchive "AgentTouchBar-$AGENT_TOUCH_BAR_VERSION.pkarchive"
    zip -r -q AgentTouchBar.pkarchive AgentTouchBar.pock
    cp AgentTouchBar.pkarchive "AgentTouchBar-$AGENT_TOUCH_BAR_VERSION.pkarchive"
    zip -r -q AgentStack.pkarchive AgentStack.pock
    cp AgentStack.pkarchive "AgentStack-$AGENT_TOUCH_BAR_VERSION.pkarchive"
)
echo "==> Archive: $DIST/AgentTouchBar.pkarchive"
echo "==> Archive: $DIST/AgentTouchBar-$AGENT_TOUCH_BAR_VERSION.pkarchive"
echo "==> Archive: $DIST/AgentStack-$AGENT_TOUCH_BAR_VERSION.pkarchive"

if [[ "${1:-}" == "--install" ]]; then
    WIDGETS_DIR="$HOME/Library/Application Support/Pock/Widgets"
    mkdir -p "$WIDGETS_DIR"
    rm -rf "$WIDGETS_DIR/AgentTouchBar.pock"
    cp -R "$BUNDLE" "$WIDGETS_DIR/AgentTouchBar.pock"
    rm -rf "$WIDGETS_DIR/AgentStack.pock"
    cp -R "$STACK_BUNDLE" "$WIDGETS_DIR/AgentStack.pock"
    echo "==> Installed to $WIDGETS_DIR/AgentTouchBar.pock"
    echo "==> Installed to $WIDGETS_DIR/AgentStack.pock"
    echo "==> Restart Pock (menu bar icon → Relaunch) to load the widget."
fi
