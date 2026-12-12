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

[Download v2.4.0 for Mac](https://github.com/therswamhtet/agent-status-pock/releases/download/v2.4.0/agent-status-pock-2.4.0-ready.zip) · [Release notes and checksum](https://github.com/therswamhtet/agent-status-pock/releases/tag/v2.4.0) · [Troubleshooting](#troubleshooting)

## What's new in v2.4.0

- The bridge no longer saves a history of agent activity. The widget and hooks use a private key to communicate on your Mac.
- **Response ready** stays visible through background activity after an answer. A new prompt starts the next turn immediately.
- A **Ready** status clears after ten minutes without activity, even if the agent closed without sending a final update.

## Install

You'll need a MacBook Pro with a Touch Bar, macOS 15 or later, [Pock](https://pock.app) 0.9.0-22 or later, and [Python 3](https://www.python.org/downloads/macos/) for installation and the Claude Code and Codex hooks. The download supports Intel and Apple silicon.

**Upgrading from v2.3.0 or earlier?** Run the installer again to update the widget, bridge and hooks together. Older components can't authenticate with the new bridge. Restart Pock and your agent sessions afterward. [Review what happens to older logs](#privacy-and-upgrades).

### One-command installation

Paste this command into Terminal. It downloads the latest prebuilt ZIP, checks its SHA-256 checksum against GitHub's release information, installs the components and checks that the bridge started.

```bash
curl -fsSL https://raw.githubusercontent.com/therswamhtet/agent-status-pock/main/install.sh | bash
```

The prebuilt version needs no compiler or administrator password. The installer adds a background service to your account and updates the Claude Code, Codex CLI and OpenCode integrations. Back up any custom hook settings first.

### Finish setup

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
unzip it, and run `./install.sh` in Terminal from the extracted folder. Then [finish setup](#finish-setup).

To build from source on macOS with Xcode Command Line Tools and Python 3, run the following commands.

```bash
git clone https://github.com/therswamhtet/agent-status-pock.git
cd agent-status-pock
./install.sh
```

After the build, [finish setup](#finish-setup).

## Features

- **Live activity:** shows thinking, answering, editing, reading, searching, and shell execution with a subtle shimmer.
- **Question alerts:** turns amber when an agent needs input so you know to return to the terminal.
- **Multi-agent status:** follows the most recently active agent; tap the widget to cycle through active agents.
- **Native and local:** the bridge listens only on `127.0.0.1`; no account, cloud service, or telemetry.
- **Universal release:** includes arm64 and x86_64 binaries with no compiler required.
- **Broad Pock compatibility:** resolves PockKit symbols at load time instead of binding to a specific Pock build.

## How It Works

```text
Claude Code ── hooks ──┐
Codex CLI  ─── hooks ──┼──> AgentBridge (127.0.0.1:3939) <── Pock widget
opencode   ─── plugin ─┘              local HTTP polling
```

Agent hooks send small activity events to AgentBridge. The Pock widget polls
the local bridge every 300 ms and renders the latest agent state. AgentBridge
runs as a per-user macOS LaunchAgent from `~/.agentbridge`.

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
Use `AGENTBRIDGE_PORT` for custom ports. The widget and hooks ignore `AGENTBRIDGE_URL`.

The bundled hooks send status and tool names without command arguments, prompts,
file paths or notification text. The bridge no longer writes event history.
Upgrades leave any old `~/.agentbridge/logs/events.log` untouched. It may contain
sensitive text. Remove it if you no longer need it.

## Configuration

Widget preferences are available in **Pock > Manage Widgets > Agent Status**.
You can choose which agents appear and toggle the shimmer animation.

| Environment variable | Default | Purpose |
|---|---:|---|
| `AGENTBRIDGE_PORT` | `3939` | Local bridge port |

If you change the port in the LaunchAgent plist, the widget and hooks must use
the same port.

## Troubleshooting

Check bridge health:

```bash
curl -fsS http://127.0.0.1:3939/v1/health
```

A response of `{"ok":true}` confirms the bridge is running. To check the full connection, start a new agent session and watch for the widget to update when you send a prompt.

- **Widget is missing:** confirm `AgentTouchBar.pock` exists in `~/Library/Application Support/Pock/Widgets/`, then relaunch Pock.
- **Status does not update:** inspect `~/.agentbridge/logs/stderr.log`, then rerun the installer.
- **Codex hooks do not run:** enter `/hooks` in Codex and trust the AgentBridge hooks.
- **The default Touch Bar returns after sleep:** relaunch Pock. This is a known Pock behavior on newer macOS releases.

When reporting a problem, include your macOS version, Mac architecture, Pock
version and agent name. Share only relevant error lines with private details removed. Never post the contents of `~/.agentbridge/token`.

## Uninstall

```bash
~/.agentbridge/uninstall.sh
```

The uninstaller removes Agent Status files and only the hook entries installed
by this project. It preserves unrelated Claude Code, Codex CLI, and OpenCode setup.

## Development

Use macOS with Xcode Command Line Tools, Python 3 and Node.js. The test suite uses the installed Pock frameworks when available and the bundled PockKit library otherwise.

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

Changes to `main` require a pull request, a passing macOS test run on an up-to-date branch and approval from another reviewer with write access. Resolve review conversations before merging.

Bug reports and focused pull requests are welcome. Read
[CONTRIBUTING.md](CONTRIBUTING.md) before submitting a change. For security
issues, follow [SECURITY.md](SECURITY.md) instead of opening a public issue.

## Acknowledgments

Thank you to everyone who has proposed improvements to Agent Status.

- [@captainyyds](https://github.com/captainyyds) flagged [unbounded event logging](https://github.com/therswamhtet/agent-status-pock/pull/1) and [stuck status messages](https://github.com/therswamhtet/agent-status-pock/pull/3). Those reports informed the [privacy and status fixes](https://github.com/therswamhtet/agent-status-pock/pull/6). They also proposed [reusing local connections](https://github.com/therswamhtet/agent-status-pock/pull/2).
- [@JJasonSun](https://github.com/JJasonSun) raised [installer compatibility issues](https://github.com/therswamhtet/agent-status-pock/pull/4) and proposed [Codex quota monitoring and widget updates](https://github.com/therswamhtet/agent-status-pock/pull/5).

## License

Agent Status is open source under the [MIT License](LICENSE).
