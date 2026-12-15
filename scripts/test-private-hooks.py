"""Exercise bundled hooks against an isolated loopback receiver with dummy data."""
from http.server import HTTPServer, BaseHTTPRequestHandler
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading

received = []


class Receiver(BaseHTTPRequestHandler):
    def do_POST(self):
        received.append((self.path, self.headers.get("Authorization"),
                         json.loads(self.rfile.read(int(self.headers["Content-Length"])))))
        self.send_response(200)
        self.end_headers()


with tempfile.TemporaryDirectory() as home, HTTPServer(("127.0.0.1", 0), Receiver) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    hook = "bridge/.build/release/AgentBridgeHook"
    env = dict(os.environ, HOME=home, AGENTBRIDGE_PORT=str(server.server_port),
               AGENTBRIDGE_TEST_TOKEN="a" * 64, AGENTBRIDGE_URL="http://127.0.0.1:1")
    token = Path(home, ".agentbridge/token")
    token.parent.mkdir()
    token.write_text("a" * 64)
    for event in ("PreToolUse", "Notification", "UserPromptSubmit"):
        payload = dict(hook_event_name=event, tool_name="Edit", message="PRIVATE",
                       tool_input=dict(command="PRIVATE", prompt="PRIVATE", file_path="PRIVATE"))
        subprocess.run([hook, "claude"],
                       input=json.dumps(payload), text=True, env=env, check=True, timeout=5)
    plugin = Path(home, "plugin.mjs")
    shutil.copyfile("plugin-opencode/agentbridge.js", plugin)
    subprocess.run(["node", "--input-type=module", "-e", """
        import {AgentBridge} from './plugin.mjs'
        const plugin = await AgentBridge()
        await plugin['tool.execute.before']({tool:'Edit',args:{command:'PRIVATE'}}, {})
    """], cwd=home, env=env, check=True, timeout=5)
    token.unlink()
    env["AGENTBRIDGE_TEST_TOKEN"] = ""
    subprocess.run([hook], input=json.dumps(payload),
                   text=True, env=env, check=True, timeout=5)
    server.shutdown()
    assert [p["event"] for _, _, p in received] == ["tool_start", "notification", "prompt", "tool_start"]
    for path, auth, body in received:
        assert path == "/v1/event" and auth == "Bearer " + "a" * 64
        assert "PRIVATE" not in json.dumps(body)
    print("Hook privacy tests passed")
