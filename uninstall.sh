#!/bin/bash
set -euo pipefail
umask 077

ROOT="$(cd "$(dirname "$0")" && pwd)"
PLIST="$HOME/Library/LaunchAgents/com.touchbar.agentbridge.plist"
T3_PLIST="$HOME/Library/LaunchAgents/com.touchbar.agentbridge.t3.plist"

echo "==> Removing Claude Code and Codex hooks"
python3 "$ROOT/scripts/merge_agent_hooks.py" uninstall

echo "==> Stopping AgentBridge"
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
launchctl bootout "gui/$(id -u)" "$T3_PLIST" 2>/dev/null || true
rm -f "$PLIST"
rm -f "$T3_PLIST"
if [[ -f "$HOME/.agentbridge/t3.json" ]]; then
    source "$ROOT/scripts/t3-cli.sh"
    T3_SESSION_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("sessionId",""))' "$HOME/.agentbridge/t3.json" 2>/dev/null || true)"
    if [[ -n "$T3_SESSION_ID" ]]; then
        revoke_t3_session "$T3_SESSION_ID"
    else
        echo "Could not read the Agent Stack session ID. Revoke the session in T3 Code." >&2
    fi
fi

echo "==> Removing Pock widget"
rm -rf "$HOME/Library/Application Support/Pock/Widgets/AgentTouchBar.pock"
rm -rf "$HOME/Library/Application Support/Pock/Widgets/AgentStack.pock"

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
