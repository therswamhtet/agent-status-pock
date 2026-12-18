import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

spec = importlib.util.spec_from_file_location("t3_stack", Path(__file__).with_name("t3_stack.py"))
stack = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stack)


class FakeT3(BaseHTTPRequestHandler):
    calls = []

    def log_message(self, *args):
        pass

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.calls.append(request)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Mcp-Session-Id", "test-session")
        self.end_headers()
        if "id" not in request:
            return
        if request["method"] == "tools/call":
            result = {"structuredContent": {"threads": [
                {"threadId": "parent", "title": "Build app", "status": "running",
                 "providerInstanceId": "codex", "updatedAt": "2026-12-16"},
                {"threadId": "child", "parentThreadId": "parent", "relationshipToParent": "subagent",
                 "title": "Review changes", "status": "waiting", "waitingForInput": True,
                 "providerInstanceId": "pi", "updatedAt": "2026-12-16"},
                {"threadId": "grandchild", "parentThreadId": "child", "relationshipToParent": "subagent",
                 "title": "Check tests", "status": "running", "providerInstanceId": "antigravity",
                 "updatedAt": "2026-12-16"},
            ], "nextCursor": None}}
        else:
            result = {"protocolVersion": "2025-06-18"}
        self.wfile.write(json.dumps({"jsonrpc": "2.0", "id": request["id"], "result": result}).encode())


class StackTests(unittest.TestCase):
    def test_provider_takes_precedence_over_model(self):
        for provider in ("opencode", "pi"):
            self.assertEqual(stack.provider_of({"providerInstanceId": provider,
                                                "model": "claude-sonnet-4-5"}), provider)
        self.assertEqual(stack.provider_of({"providerInstanceId": "cursor"}), "grok")
        self.assertEqual(stack.provider_of({"model": "claude-sonnet-4-5"}), "claude")

    def test_selection_id_is_stable_without_publishing_thread_id(self):
        thread = {"threadId": "private-thread-id", "status": "running", "title": "Task"}
        first = stack.summarize([thread])
        second = stack.summarize([dict(thread, title="Renamed", status="waiting")])
        self.assertNotIn(thread["threadId"], json.dumps(first))
        self.assertEqual(first[0]["agents"][0]["id"], second[0]["agents"][0]["id"])

    def test_local_connection_renewal_and_uninstall_outside_path(self):
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            commands = home / "commands"
            commands.mkdir()
            for name in ("dirname", "mktemp", "mkdir", "cat", "rm", "id"):
                (commands / name).symlink_to(shutil.which(name))
            (commands / "python3").symlink_to(sys.executable)
            launchctl = commands / "launchctl"
            launchctl.write_text("#!/bin/bash\nexit 0\n")
            launchctl.chmod(0o700)
            cli = home / ".local/bin/t3"
            cli.parent.mkdir(parents=True)
            cli.write_text("""#!/bin/bash
case "$1 $2 $3" in
    "mcp url --json") exit 1 ;;
    "auth session issue")
        printf '{"sessionId":"%s","token":"fixture","scopes":["orchestration:read"]}' "$SESSION"
        ;;
    "auth session revoke")
        echo "$4" >> "$HOME/revocations"
        exit "${REVOKE_EXIT:-0}"
        ;;
    *) exit 1 ;;
esac
""")
            cli.chmod(0o700)
            runtime = home / ".t3/userdata/server-runtime.json"
            runtime.parent.mkdir(parents=True)
            runtime.write_text(json.dumps({"pid": os.getpid(), "origin": "http://127.0.0.1:4312"}))
            env = {"HOME": directory, "PATH": str(commands), "SESSION": "first"}
            connect = ["/bin/bash", str(root / "scripts/connect-t3.sh")]
            subprocess.run(connect, env=env, check=True, capture_output=True)
            config = home / ".agentbridge/t3.json"
            self.assertEqual(json.loads(config.read_text())["url"], "http://127.0.0.1:4312/mcp")
            self.assertEqual(config.stat().st_mode & 0o777, 0o600)
            subprocess.run(connect, env=dict(env, SESSION="second"), check=True, capture_output=True)
            self.assertEqual(json.loads(config.read_text())["sessionId"], "second")
            result = subprocess.run(["/bin/bash", str(root / "uninstall.sh")],
                                    env=dict(env, REVOKE_EXIT="1"), check=True,
                                    capture_output=True, text=True)
            self.assertEqual((home / "revocations").read_text().splitlines(), ["first", "second"])
            self.assertIn("Could not revoke", result.stderr)
            self.assertFalse(config.exists())

    def test_read_only_thread_snapshot_and_asking_child(self):
        server = HTTPServer(("127.0.0.1", 0), FakeT3)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            client = stack.McpClient(f"http://127.0.0.1:{server.server_port}/mcp", "test-token")
            groups = stack.summarize(client.threads())
            self.assertEqual(groups[0]["parentTitle"], "Build app")
            self.assertEqual(groups[0]["agents"][0]["provider"], "pi")
            self.assertEqual(groups[0]["agents"][0]["status"], "asking")
            self.assertEqual(len(groups), 1)
            self.assertIn("antigravity", [agent["provider"] for agent in groups[0]["agents"]])
            calls = [call for call in FakeT3.calls if call.get("method") == "tools/call"]
            self.assertEqual([call["params"]["name"] for call in calls], ["t3_thread_list"])
            self.assertTrue(calls[0]["params"]["arguments"]["includeSubagents"])
        finally:
            server.shutdown()
            server.server_close()

    def test_refuses_remote_server(self):
        with self.assertRaises(ValueError):
            stack.McpClient("https://example.com/mcp", "token")


if __name__ == "__main__":
    unittest.main()
