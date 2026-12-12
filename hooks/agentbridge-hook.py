#!/usr/bin/env python3
"""AgentBridge hook for Claude Code and Codex.

Reads the hook JSON on stdin and forwards activity events to the local
AgentBridge daemon (fire-and-forget, never blocks the agent).

Usage: agentbridge-hook.py <claude|codex>
"""

import json
import os
import time
import sys
import http.client
from pathlib import Path


def fire_and_forget(payload):
    try:
        token = (Path.home() / ".agentbridge/token").read_text().strip()
        if len(token) != 64:
            return
        port = int(os.environ.get("AGENTBRIDGE_PORT", "3939"))
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=0.25)
        try:
            payload["ts"] = time.time_ns() / 1e9
            conn.request("POST", "/v1/event", json.dumps(payload),
                         {"Content-Type": "application/json", "Authorization": "Bearer " + token})
            conn.getresponse().close()
        finally:
            conn.close()
    except (OSError, ValueError, http.client.HTTPException):
        return


def main():
    agent = sys.argv[1] if len(sys.argv) > 1 else "claude"
    try:
        data = json.load(sys.stdin)
    except Exception:
        sys.exit(0)

    event = data.get("hook_event_name", "")
    tool_name = data.get("tool_name", "")

    if event == "PreToolUse":
        if tool_name == "AskUserQuestion":
            fire_and_forget({"agent": agent, "event": "needs_input",
                             "detail": "Agent is asking a question"})
        else:
            fire_and_forget({
                "agent": agent,
                "event": "tool_start",
                "tool": tool_name,
            })
    elif event == "MessageDisplay":
        fire_and_forget({"agent": agent, "event": "answering"})
    elif event == "UserPromptSubmit":
        fire_and_forget({"agent": agent, "event": "prompt"})
    elif event in ("PostToolUse", "PostToolUseFailure",
                   "SubagentStart", "SubagentStop", "PreCompact", "PostCompact"):
        fire_and_forget({"agent": agent, "event": "thinking"})
    elif event == "SessionStart":
        fire_and_forget({"agent": agent, "event": "session_start"})
    elif event in ("Stop", "StopFailure"):
        fire_and_forget({"agent": agent, "event": "stop"})
    elif event == "SessionEnd":
        fire_and_forget({"agent": agent, "event": "session_end"})
    elif event == "Notification":
        notification_type = (data.get("notification_type") or data.get("message") or "").lower()
        if "input" in notification_type or "question" in notification_type:
            fire_and_forget({"agent": agent, "event": "needs_input",
                             "detail": "Agent is asking a question"})
        elif "idle" in notification_type or "completed" in notification_type:
            fire_and_forget({"agent": agent, "event": "ready"})
        else:
            fire_and_forget({"agent": agent, "event": "notification"})


if __name__ == "__main__":
    main()