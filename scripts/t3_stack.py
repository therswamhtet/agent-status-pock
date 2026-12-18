#!/usr/bin/env python3
"""Read T3 Code's local, read-only MCP thread list for the Agent Stack widget."""

import hashlib
import json
import os
import tempfile
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path.home() / ".agentbridge"
CONFIG = ROOT / "t3.json"
STATE = ROOT / "t3-stack.json"
ACTIVE = {"preparing", "queued", "starting", "running", "waiting"}
PROVIDERS = ("antigravity", "claude", "codex", "opencode", "cursor", "grok", "kiro", "pi", "muse", "fx")


def local_url(value):
    url = urllib.parse.urlparse(value)
    if (url.scheme != "http" or url.hostname not in ("localhost", "127.0.0.1", "::1")
            or url.path != "/mcp" or url.port is None or url.username or url.password
            or url.query or url.fragment):
        raise ValueError("T3 Code MCP URL must use local HTTP")
    return value


def provider_of(thread):
    for key in ("providerInstanceId", "model"):
        text = str(thread.get(key, "")).lower()
        for name in PROVIDERS:
            if text == name or text.startswith((name + "-", name + ":", name + "/")):
                return "grok" if name == "cursor" else name
    return "other"


def display_status(thread):
    if thread.get("waitingForInput") is True:
        return "asking"
    status = thread.get("status")
    return status if status in ACTIVE else None


def summarize(threads):
    by_id = {t.get("threadId"): t for t in threads}
    def root_of(thread):
        current = thread
        seen = set()
        while current.get("relationshipToParent") == "subagent":
            parent_id = current.get("parentThreadId")
            if not parent_id or parent_id in seen or parent_id not in by_id:
                break
            seen.add(parent_id)
            current = by_id[parent_id]
        return current
    groups = {}
    for thread in threads:
        status = display_status(thread)
        if status is None:
            continue
        root = root_of(thread)
        parent_id = root.get("threadId")
        group = groups.setdefault(parent_id, {"parentTitle": str(root.get("title") or "T3 Code task")[:80], "agents": [], "updatedAt": ""})
        group["agents"].append({
            "id": hashlib.sha256(thread["threadId"].encode()).hexdigest()[:24],
            "provider": provider_of(thread),
            "title": str(thread.get("title") or "Agent")[:55],
            "status": status,
        })
        group["updatedAt"] = max(group["updatedAt"], str(thread.get("updatedAt") or ""))
    ordered = sorted(groups.values(), key=lambda g: g["updatedAt"], reverse=True)
    for group in ordered:
        group.pop("updatedAt")
        group["agents"].sort(key=lambda a: (a["status"] != "asking", a["status"] != "running", a["title"]))
        group["agents"] = group["agents"][:20]
    return ordered[:5]


class McpClient:
    def __init__(self, url, token):
        self.url = local_url(url)
        self.token = token
        self.session_id = None
        self.next_id = 1
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, request, fp, code, msg, headers, newurl):
                raise ValueError("T3 Code redirected outside the local endpoint")
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

    def request(self, method, params=None):
        request_id = self.next_id
        self.next_id += 1
        message = {"jsonrpc": "2.0", "id": request_id, "method": method}
        if params is not None:
            message["params"] = params
        result = self.send(message)
        if "error" in result:
            raise RuntimeError("T3 Code refused a read-only request")
        return result.get("result", {})

    def send(self, message):
        headers = {
            "Authorization": "Bearer " + self.token,
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            "MCP-Protocol-Version": "2025-06-18",
        }
        if self.session_id:
            headers["Mcp-Session-Id"] = self.session_id
        req = urllib.request.Request(self.url, data=json.dumps(message).encode(), headers=headers)
        with self.opener.open(req, timeout=4) as response:
            self.session_id = response.headers.get("mcp-session-id", self.session_id)
            body = response.read(2_000_000).decode("utf-8")
            if "text/event-stream" in response.headers.get("content-type", ""):
                candidates = [json.loads(line[5:].strip()) for line in body.splitlines() if line.startswith("data:")]
                return next((item for item in candidates if item.get("id") == message.get("id")), {})
            return json.loads(body) if body else {}

    def threads(self):
        self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "agent-status-pock", "version": "2.5.0"}})
        self.send({"jsonrpc": "2.0", "method": "notifications/initialized"})
        threads = []
        cursor = 0
        for _ in range(10):
            result = self.request("tools/call", {"name": "t3_thread_list", "arguments": {"allProjects": True, "includeSubagents": True, "limit": 100, "cursor": cursor}})
            if result.get("isError"):
                raise RuntimeError("T3 Code thread list failed")
            page = result.get("structuredContent")
            if not isinstance(page, dict):
                raise RuntimeError("T3 Code returned an unsupported thread list")
            threads.extend(page.get("threads", []))
            cursor = page.get("nextCursor")
            if cursor is None:
                break
        return threads


def publish(groups, connected):
    ROOT.mkdir(mode=0o700, exist_ok=True)
    payload = {"connected": connected, "updatedAt": time.time(), "groups": groups}
    fd, name = tempfile.mkstemp(prefix="t3-stack-", dir=ROOT)
    try:
        with os.fdopen(fd, "w") as output:
            json.dump(payload, output, separators=(",", ":"))
        os.chmod(name, 0o600)
        os.replace(name, STATE)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def run_once():
    try:
        config = json.loads(CONFIG.read_text())
        client = McpClient(config["url"], config["token"])
        publish(summarize(client.threads()), True)
    except (OSError, ValueError, KeyError, RuntimeError, json.JSONDecodeError):
        publish([], False)


if __name__ == "__main__":
    while True:
        run_once()
        time.sleep(5)
