# Agent Status for Pock

<p align="center">
  <img src="docs/hero.jpg" alt="Agent Status running on a MacBook Pro Touch Bar" width="100%">
</p>

<p align="center">
  <strong>ONE TOUCH BAR. THREE AI CODING AGENTS.</strong>
</p>

<h2 align="center">Works with Claude Code, Codex CLI, and OpenCode</h2>

<p align="center">
  See what your AI agent is doing without switching windows.<br>
  Thinking, editing, running commands, asking questions, and ready states appear live on your Touch Bar.
</p>

<p align="center">
  <a href="https://github.com/therswamhtet/agent-status-pock/actions/workflows/ci.yml"><img src="https://github.com/therswamhtet/agent-status-pock/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <a href="https://github.com/therswamhtet/agent-status-pock/releases/latest"><img src="https://img.shields.io/github/v/release/therswamhtet/agent-status-pock" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/therswamhtet/agent-status-pock" alt="MIT license"></a>
</p>

## Install

Requirements: macOS 15 or newer, a MacBook Pro with a Touch Bar,
[Pock](https://pock.app) 0.9.0-22 or later, and Python 3.8 or newer.
To migrate or remove AgentBridge entries in Codex `config.toml`, use
[Python 3.11 or newer](https://www.python.org/downloads/macos/) as `python3`.

Run one command in Terminal. It downloads the latest prebuilt universal release,
installs the widget and local bridge, configures **Claude Code, Codex CLI, and
OpenCode**, and verifies that the bridge started:

```bash
curl -fsSL https://raw.githubusercontent.com/therswamhtet/agent-status-pock/main/install.sh | bash
```

The prebuilt release does not compile project code or require `sudo`. The
installer only writes to your home directory and preserves existing agent
configuration.

After installation:

1. Relaunch Pock from its menu bar icon.
2. Open **Customize Pock** and drag **Agent Status** into the Touch Bar.
3. Restart active Claude Code, Codex CLI, or OpenCode sessions. Codex may ask you to trust the hooks once through `/hooks`.

### Install with an AI agent

Give Claude Code, Codex CLI, OpenCode, or another installation agent this
repository URL:

```text
https://github.com/therswamhtet/agent-status-pock
```

Use this instruction:

```text
Install Agent Status from this repository using its documented one-command installer. Do not modify the repository. Verify http://127.0.0.1:3939/v1/health after installation and report the remaining Pock setup step.
```

### Other install methods

Download `agent-status-pock-<version>-ready.zip` from the
[latest release](https://github.com/therswamhtet/agent-status-pock/releases/latest),
extract it, and run `./install.sh`. To build locally instead:

```bash
git clone https://github.com/therswamhtet/agent-status-pock.git
cd agent-status-pock
./install.sh
```

A source build also requires Xcode Command Line Tools.

## Features

- **Live activity:** shows thinking, answering, editing, reading, searching, and shell execution with a subtle shimmer.
- **Usage at a glance:** shows the remaining Codex weekly allowance, CPU usage, and memory pressure beside the agent status.
- **Question alerts:** turns amber when an agent needs input so you know to return to the terminal.
- **Multi-agent status:** follows the most recently active agent; tap the widget to cycle through active agents.
- **Local activity:** the bridge listens only on `127.0.0.1`. Optional quota updates use your signed-in Codex CLI.
- **Universal release:** includes arm64 and x86_64 binaries with no compiler required.
- **Broad Pock compatibility:** resolves PockKit symbols at load time instead of binding to a specific Pock build.

## How It Works

```text
Claude Code ── hooks ──┐
Codex CLI  ─── hooks ──┼──> agentbridge-hook ──> AgentBridge (127.0.0.1:3939)
opencode   ─── plugin ─┘                              │
                                          ~/.agentbridge/state.json
                                                      │ DispatchSource
                                                      ▼
                                                 Pock widget
```

Agent hooks send small activity events through a lightweight local CLI to
AgentBridge. The bridge atomically writes `~/.agentbridge/state.json` on
every change (plus a 1s tick for time-based expiry); the Pock widget watches
that file and renders immediately. HTTP `/v1/state` remains for debugging and
as a fallback. AgentBridge runs as a per-user macOS LaunchAgent from
`~/.agentbridge`.

| Activity | Claude Code | Codex CLI | OpenCode |
|---|---:|---:|---:|
| Tool activity | Yes | Yes | Yes |
| Thinking and answering | Yes | Yes | Yes |
| Question alert | Yes | Yes | Not yet |
| Idle and ready | Yes | Yes | Yes |

## Privacy and upgrades

Install the daemon, hooks and widget together and restart Pock and agent sessions.
Older components cannot access authenticated endpoints. The installer creates
a private key at `~/.agentbridge/token`. Keep it private. Local processes running
as your user can still read it. Health checks remain public on loopback.
Use AGENTBRIDGE_PORT for custom ports. Remote AGENTBRIDGE_URL overrides are ignored.

The bundled hooks send status and tool names without command arguments, prompts,
file paths or notification text. The bridge no longer writes event history.
Upgrades leave any old `~/.agentbridge/logs/events.log` untouched. It may contain
sensitive text. Remove it if you no longer need it.

Weekly quota monitoring is on by default. At startup and at most once every
10 minutes, the bridge asks `codex app-server` for account rate limits. This
can contact the Codex service. Between queries or if one fails, the bridge
checks local session files in `~/.codex/sessions` every two minutes. It reads
file tails locally to find the newest weekly reading, not to send conversation
text. A five-hour window alone does not produce a weekly indicator. To prevent
both sources from being queried, set `usageEnabled` to false before installation
or use the setting below. A query already in progress may finish.

## Configuration

### Agent Stack for T3 Code

The optional **Agent Stack (for T3 Code)** Pock widget shows the working agents
in T3 Code, including delegated and provider-native subagents. Each working
provider logo shimmers; an agent asking for your input shows an amber marker
and stops shimmering. An amber overflow count means a hidden agent also
needs input. Tap to cycle through agents and tasks. The selected agent
stays selected across updates while it remains in the stack.

Install this project, start T3 Code on the same Mac, then run:

```bash
~/.agentbridge/scripts/connect-t3.sh
```

If Terminal cannot find T3's `t3` command, open **T3 Code → Settings → About
→ t3 command**, choose **Install/Add to PATH**, then open a new Terminal
window. The setup also checks `~/.local/bin/t3` and `~/bin/t3` directly.
T3 Code 0.1.16 does not have `t3 mcp url`; the setup reads the running local
server's state file when that command is unavailable.

This grants only T3 Code's `orchestration:read` permission for 30 days.
The connection accepts a loopback T3 Code server only. The bridge stores
its credential in `~/.agentbridge/t3.json` with mode 0600. The local widget
state contains short titles, provider names, statuses, hashed thread IDs for
selection, connection status and the last update time. Renewal and uninstall
try to revoke the previous session and warn if you need to revoke it in T3
Code yourself. Run the setup again after the credential expires. In Pock's Manage
Widgets, select Agent Stack to choose whether it appears and how many logos
to show. This is an unofficial companion, not affiliated with T3 Code.

Provider logos for Antigravity, Pi, Kiro, Muse, Grok Build, and fx were adapted from the
MIT-licensed T3 Code source. Their names and logos belong to their respective
owners; no T3 Code logo is bundled.

Widget preferences are available in **Pock > Manage Widgets > Agent Status**.
You can choose which agents appear, show or hide the Codex weekly usage and
system CPU/RAM chips, change idle visibility, and toggle the shimmer animation.
Scroll inside the preferences pane to reach the information and appearance
switches when the Widgets Manager window is short.
Turn off **Codex weekly usage** to stop future quota checks by the bridge.
The Touch Bar updates when you change a switch. Relaunch Pock if the
preferences pane does not appear after updating the widget.

| Environment variable | Default | Purpose |
|---|---:|---|
| `AGENTBRIDGE_PORT` | `3939` | Local bridge port |
| `AGENTBRIDGE_STATE` | `~/.agentbridge/state.json` | State file the widget watches |

If you change the port in the LaunchAgent plist, the widget and hooks must use
the same port.

Both chips default to on. The same settings are also available from Terminal.
The first setting disables future quota collection and display. The second
hides the combined CPU/RAM chip. Relaunch Pock after changing them in Terminal:

```bash
defaults write com.touchbar.agentstatus usageEnabled -bool false
defaults write com.touchbar.agentstatus memoryEnabled -bool false
```

Restore them with `defaults delete com.touchbar.agentstatus usageEnabled` (or
`memoryEnabled`).

## Troubleshooting

Check bridge health:

```bash
curl -fsS http://127.0.0.1:3939/v1/health
```

Expected response: `{"ok":true}`.

- **Widget is missing:** confirm `AgentTouchBar.pock` exists in `~/Library/Application Support/Pock/Widgets/`, then relaunch Pock.
- **Status does not update:** inspect `~/.agentbridge/logs/stderr.log`, then rerun the installer.
- **Codex hooks do not run:** enter `/hooks` in Codex and trust the AgentBridge hooks.
- **The default Touch Bar returns after sleep:** relaunch Pock. This is a known Pock behavior on newer macOS releases.

When reporting a problem, include your macOS version, Mac architecture, Pock
version, agent name, and bridge log output with sensitive paths removed.

## Uninstall

```bash
~/.agentbridge/uninstall.sh
```

The uninstaller removes Agent Status files and only the hook entries installed
by this project. It preserves unrelated Claude Code, Codex CLI, and OpenCode setup.

## Development

```bash
make bridge
make widget
make test
make install
```

The widget is plain Swift in `widget/Sources/` and builds with `swiftc`; there
is no Xcode project. PockKit is vendored from
[pock/pockkit](https://github.com/pock/pockkit) for compile-time use under its
MIT license. Render tests write each UI state to `widget/dist/` for inspection
without a Touch Bar.

Create a ready-to-use release locally with `./scripts/make-release.sh`.
Version tags matching `v*` are built and published by GitHub Actions.

## Contributing

Bug reports and focused pull requests are welcome. Read
[CONTRIBUTING.md](CONTRIBUTING.md) before submitting a change. For security
issues, follow [SECURITY.md](SECURITY.md) instead of opening a public issue.

## Acknowledgments

Thank you to everyone who has proposed improvements to Agent Status.

- [@captainyyds](https://github.com/captainyyds) flagged [unbounded event logging](https://github.com/therswamhtet/agent-status-pock/pull/1) and [stuck status messages](https://github.com/therswamhtet/agent-status-pock/pull/3). Those reports informed the [privacy and status fixes](https://github.com/therswamhtet/agent-status-pock/pull/6). They also proposed [reusing local connections](https://github.com/therswamhtet/agent-status-pock/pull/2).
- [@JJasonSun](https://github.com/JJasonSun) raised [installer compatibility issues](https://github.com/therswamhtet/agent-status-pock/pull/4) and proposed [Codex quota monitoring and widget updates](https://github.com/therswamhtet/agent-status-pock/pull/5).

## License

Agent Status is open source under the [MIT License](LICENSE).
