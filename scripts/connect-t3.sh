#!/bin/bash
# One-time, read-only connection from Agent Stack to the local T3 Code server.
set -euo pipefail
umask 077

T3_CLI="$(command -v t3 2>/dev/null || true)"
if [[ -z "$T3_CLI" ]]; then
    for candidate in "$HOME/.local/bin/t3" "$HOME/bin/t3" /opt/homebrew/bin/t3 /usr/local/bin/t3; do
        if [[ -x "$candidate" ]]; then T3_CLI="$candidate"; break; fi
    done
fi
if [[ -z "$T3_CLI" ]]; then
    echo "T3 Code is installed, but its t3 command is unavailable to Terminal." >&2
    echo "In T3 Code, open Settings → About → t3 command, choose Install/Add to PATH," >&2
    echo "then open a new Terminal window and run this setup again." >&2
    exit 1
fi
command -v python3 >/dev/null 2>&1 || { echo "Python 3 is required." >&2; exit 1; }

T3_MCP_ERROR="$(mktemp)"
trap 'rm -f "$T3_MCP_ERROR"' EXIT
T3_MCP_OUTPUT="$("$T3_CLI" mcp url --json 2>"$T3_MCP_ERROR")" || true
T3_MCP_URL="$(printf '%s' "$T3_MCP_OUTPUT" | python3 -c '
import json,os,pathlib,sys,urllib.parse
try:
    url=json.loads(sys.stdin.read()).get("url","")
    p=urllib.parse.urlparse(url)
    if p.scheme=="http" and p.hostname in ("localhost","127.0.0.1","::1") and p.port and p.path=="/mcp" and not (p.username or p.password or p.query or p.fragment):
        print(url)
        raise SystemExit(0)
except (ValueError,TypeError,AttributeError):
    pass
# T3 Connect may advertise a remote URL even when its server runs on this Mac.
base=pathlib.Path(os.environ.get("T3CODE_HOME") or pathlib.Path.home()/".t3")
for variant in ("userdata","dev"):
    try:
        state=json.loads((base/variant/"server-runtime.json").read_text())
        pid=int(state["pid"])
        os.kill(pid,0)
        local=urllib.parse.urlparse(state["origin"])
        if local.scheme=="http" and local.hostname in ("localhost","127.0.0.1","::1") and local.port:
            print(f"http://127.0.0.1:{local.port}/mcp")
            raise SystemExit(0)
    except (OSError,ValueError,KeyError,json.JSONDecodeError):
        pass
raise SystemExit("No running local T3 Code server found.")
')" || {
    if [[ -s "$T3_MCP_ERROR" ]]; then
        echo "T3 Code said:" >&2
        cat "$T3_MCP_ERROR" >&2
    fi
    echo "Open T3 Code on this Mac, then try this setup again." >&2
    exit 1
}

SESSION_JSON="$("$T3_CLI" auth session issue --scope orchestration:read --ttl 30d --label 'Agent Stack' --json)"
[[ -n "$SESSION_JSON" ]] || { echo "T3 Code did not issue a read-only connection." >&2; exit 1; }
export T3_MCP_URL
OLD_SESSION_ID="$(printf '%s' "$SESSION_JSON" | python3 -c '
import json,os,pathlib,sys,tempfile
root=pathlib.Path.home()/".agentbridge"
root.mkdir(mode=0o700, exist_ok=True)
issued=json.load(sys.stdin)
if issued.get("scopes")!=["orchestration:read"] or not issued.get("token") or not issued.get("sessionId"):
    raise SystemExit("T3 Code did not issue a read-only token.")
target=root/"t3.json"
old=json.loads(target.read_text()).get("sessionId","") if target.exists() else ""
fd,name=tempfile.mkstemp(prefix="t3-config-",dir=root)
try:
    with os.fdopen(fd,"w") as out:
        json.dump({"url":os.environ["T3_MCP_URL"],"token":issued["token"],"sessionId":issued["sessionId"]},out)
    os.chmod(name,0o600)
    os.replace(name,target)
finally:
    if os.path.exists(name): os.unlink(name)
print(old)
')"
unset SESSION_JSON
if [[ -n "$OLD_SESSION_ID" ]]; then
    "$T3_CLI" auth session revoke "$OLD_SESSION_ID" >/dev/null 2>&1 || true
fi
PLIST="$HOME/Library/LaunchAgents/com.touchbar.agentbridge.t3.plist"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.touchbar.agentbridge.t3</string>
  <key>ProgramArguments</key><array>
    <string>$(command -v python3)</string>
    <string>$HOME/.agentbridge/scripts/t3_stack.py</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/.agentbridge/logs/t3-stdout.log</string>
  <key>StandardErrorPath</key><string>$HOME/.agentbridge/logs/t3-stderr.log</string>
</dict></plist>
EOF
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Agent Stack is connected to T3 Code with read-only access for 30 days."
echo "If it stops updating after 30 days, run this setup again."
