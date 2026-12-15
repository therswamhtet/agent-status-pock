import importlib.util
import json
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
