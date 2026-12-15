#!/bin/bash
set -euo pipefail
umask 077

ROOT="$(cd "$(dirname "$0")" && pwd)"
PLIST="$HOME/Library/LaunchAgents/com.touchbar.agentbridge.plist"

echo "==> Removing Claude Code and Codex hooks"
python3 "$ROOT/scripts/merge_agent_hooks.py" uninstall

echo "==> Stopping AgentBridge"
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
rm -f "$PLIST"

echo "==> Removing Pock widget"
rm -rf "$HOME/Library/Application Support/Pock/Widgets/AgentTouchBar.pock"

echo "==> Removing opencode plugin"
OPENCODE_PLUGIN="$HOME/.config/opencode/plugins/agentbridge.js"
rm -f "$OPENCODE_PLUGIN"
if [[ -f "$OPENCODE_PLUGIN.bak-agentbridge" ]]; then
    mv "$OPENCODE_PLUGIN.bak-agentbridge" "$OPENCODE_PLUGIN"
    echo "    restored the previous opencode plugin"
fi

echo "==> Removing bridge files"
rm -rf "$HOME/.agentbridge"

echo "Done."
