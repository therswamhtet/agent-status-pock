#!/bin/bash
# Builds the "ready-to-use" release bundle: prebuilt bridge + widgets +
# hooks, packaged with a no-compiler install script.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

source widget/version.env
VERSION="$AGENT_TOUCH_BAR_VERSION"
BUILD="$AGENT_TOUCH_BAR_BUILD"
STAGE="$ROOT/.release/agent-status-pock-$VERSION"
ZIP="$ROOT/.release/agent-status-pock-$VERSION-ready.zip"

echo "==> Building bridge (universal)"
cd "$ROOT/bridge"
build_args=(-c release --arch arm64 --arch x86_64)
swift build "${build_args[@]}"
bridge_bin="$(swift build "${build_args[@]}" --show-bin-path)/AgentBridge"
lipo "$bridge_bin" -verify_arch arm64 x86_64

echo "==> Building widgets"
cd "$ROOT/widget"
./build.sh >/dev/null 2>&1

echo "==> Staging release bundle"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/hooks/claude" "$STAGE/hooks/codex" "$STAGE/plugin-opencode"

cp "$bridge_bin" "$STAGE/bin/agentbridge"
chmod +x "$STAGE/bin/agentbridge"

cp "$(dirname "$bridge_bin")/AgentBridgeHook" "$STAGE/bin/agentbridge-hook"
chmod +x "$STAGE/bin/agentbridge-hook"

cp "$ROOT/hooks/claude/settings.hooks.json" "$STAGE/hooks/claude/"
cp "$ROOT/hooks/codex/hooks.json.template" "$STAGE/hooks/codex/"
cp "$ROOT/plugin-opencode/agentbridge.js" "$STAGE/plugin-opencode/"

cp -R "$ROOT/widget/dist/AgentTouchBar.pock" "$STAGE/"
cp -R "$ROOT/widget/dist/AgentStack.pock" "$STAGE/"

cp "$ROOT/scripts/install-release.sh" "$STAGE/install.sh"
mkdir -p "$STAGE/scripts"
cp "$ROOT/scripts/install-release.sh" "$STAGE/scripts/install-release.sh"
cp "$ROOT/scripts/merge_agent_hooks.py" "$STAGE/scripts/merge_agent_hooks.py"
cp "$ROOT/scripts/t3_stack.py" "$STAGE/scripts/t3_stack.py"
cp "$ROOT/scripts/connect-t3.sh" "$STAGE/scripts/connect-t3.sh"
cp "$ROOT/scripts/t3-cli.sh" "$STAGE/scripts/t3-cli.sh"
cp "$ROOT/uninstall.sh" "$STAGE/uninstall.sh"
cp "$ROOT/scripts/RELEASE-README.md" "$STAGE/README.md"
cp "$ROOT/LICENSE" "$STAGE/LICENSE"
chmod +x "$STAGE/install.sh" "$STAGE/uninstall.sh"

echo "==> Packaging $ZIP"
(cd "$STAGE/.." && rm -f "$ZIP" && zip -r -q "$ZIP" "agent-status-pock-$VERSION")
cp "$ZIP" "$ROOT/.release/agent-status-pock-ready.zip"

echo "==> Done"
echo "    Version : $VERSION (build $BUILD)"
echo "    Artifact: $ZIP"
echo "    Size    : $(du -h "$ZIP" | cut -f1)"
