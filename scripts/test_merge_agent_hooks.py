#!/usr/bin/env python3
import contextlib
import io
import json
import os
import stat
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import merge_agent_hooks as hooks

ROOT = Path(__file__).resolve().parents[1]
HOOK = (Path.home() / ".agentbridge/bin/agentbridge-hook").as_posix()
LEGACY = "/usr/bin/python3 $HOME/.agentbridge/hooks/agentbridge-hook.py codex"


def group(*commands):
    return {"hooks": [{"type": "command", "command": command} for command in commands]}


def stop_table(*commands):
    return '[[hooks.Stop]]\n' + ''.join(
        '[[hooks.Stop.hooks]]\ntype = "command"\ncommand = "%s"\n' % command
        for command in commands)


def quiet(function, *args):
    with contextlib.redirect_stdout(io.StringIO()):
        return function(*args)


class InstallerTests(unittest.TestCase):

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = self.directory.name

    def path(self, name):
        return os.path.join(self.root, name)

    def write_json(self, name, value, mode=0o600):
        path = self.path(name)
        with open(path, "w") as f:
            json.dump(value, f)
        os.chmod(path, mode)
        return path

    def write_text(self, name, value, mode=0o600):
        path = self.path(name)
        with open(path, "w") as f:
            f.write(value)
        os.chmod(path, mode)
        return path

    def read_text(self, path):
        with open(path) as f:
            return f.read()

    def read_json(self, path):
        with open(path) as f:
            return json.load(f)

    def claude_snippet(self):
        return self.write_json("snippet.json", {
            "hooks": {
                "PreToolUse": [{
                    "hooks": [{"type": "command", "command": "new-hook claude"}]
                }]
            }
        })

    def test_wrong_typed_event_is_preserved(self):
        for agent in ("claude", "codex"):
            with self.subTest(agent=agent):
                path = self.write_json(agent + ".json", {"hooks": {"PreToolUse": {"foo": 1}}})
                original = self.read_text(path)
                with self.assertRaisesRegex(ValueError, "PreToolUse"):
                    if agent == "claude":
                        hooks.install_claude(path, self.claude_snippet())
                    else:
                        hooks.install_codex(path, ROOT / "hooks/codex/hooks.json.template", HOOK)
                self.assertEqual(self.read_text(path), original)
                self.assertFalse(os.path.exists(path + ".bak-agentbridge"))

    def test_custom_hook_names_survive_install_and_uninstall(self):
        for agent in ("claude", "codex"):
            commands = [prefix + "agentbridge-hook " + agent for prefix in
                        ("", "./custom/", "/other/.agentbridge/bin/")]
            path = self.write_json(agent + ".json", {"hooks": {"Stop": [group(*commands)]}})
            if agent == "claude":
                hooks.install_claude(path, ROOT / "hooks/claude/settings.hooks.json")
            else:
                hooks.install_codex(path, ROOT / "hooks/codex/hooks.json.template", HOOK)
            self.assertIn(group(*commands), self.read_json(path)["hooks"]["Stop"])
            hooks.remove_json_hooks(path, agent)
            self.assertEqual(self.read_json(path)["hooks"]["Stop"], [group(*commands)])
        original = stop_table("./custom/agentbridge-hook codex")
        config = self.write_text("config.toml", original)
        for target in (HOOK, None):
            self.assertEqual(hooks.migrate_codex_config_toml(config, target), set())
            self.assertEqual(self.read_text(config), original)

    def test_existing_mode_is_preserved(self):
        path = self.write_json("settings.json", {}, mode=0o600)
        quiet(hooks.install_claude, path, self.claude_snippet())
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)

    def test_unreadable_settings_are_not_overwritten(self):
        if os.geteuid() == 0:
            self.skipTest("root can read chmod 000 files")
        path = self.write_json("settings.json", {"permissions": {"allow": ["x"]}})
        os.chmod(path, 0o000)
        quiet(hooks.install_claude, path, self.claude_snippet())
        os.chmod(path, 0o600)
        with open(path) as f:
            self.assertEqual(json.load(f), {"permissions": {"allow": ["x"]}})
        self.assertFalse(os.path.exists(path + ".bak-agentbridge"))

    def test_codex_upgrade_removes_python_and_stale_swift_entries(self):
        path = self.write_json("hooks.json", {
            "hooks": {
                "Stop": [
                    {"hooks": [{"type": "command",
                                "command": "/usr/bin/python3 ~/.agentbridge/hooks/agentbridge-hook.py codex"}]},
                    {"hooks": [{"type": "command",
                                "command": "$HOME/.agentbridge/bin/agentbridge-hook codex"}]},
                    {"hooks": [{"type": "command", "command": "user-hook"}]},
                ]
            }
        })
        template = self.write_text("template.json", json.dumps({
            "hooks": {
                "Stop": [{"hooks": [{"type": "command", "command": "@@HOOK_PATH@@ codex"}]}]
            }
        }))
        quiet(hooks.install_codex, path, template, HOOK)
        entries = self.read_json(path)["hooks"]["Stop"]
        commands = [entry["hooks"][0]["command"] for entry in entries]
        self.assertNotIn("/usr/bin/python3 ~/.agentbridge/hooks/agentbridge-hook.py codex", commands)
        self.assertNotIn("$HOME/.agentbridge/bin/agentbridge-hook codex", commands)
        self.assertIn("user-hook", commands)
        self.assertIn(HOOK + " codex", commands)

    def test_config_migration_backs_up_and_rewrites(self):
        original = ('[[hooks.Stop]]\n'
                    '[[hooks.Stop.hooks]]\n'
                    'type = "command"\n'
                    'command = "/usr/bin/python3 $HOME/.agentbridge/hooks/agentbridge-hook.py codex"\n')
        path = self.write_text("config.toml", original)
        quiet(hooks.migrate_codex_config_toml, path, "new/agentbridge-hook")
        rewritten = self.read_text(path)
        self.assertIn("new/agentbridge-hook codex", rewritten)
        self.assertNotIn("agentbridge-hook.py", rewritten)
        self.assertTrue(os.path.exists(path + ".bak-agentbridge"))
        self.assertEqual(self.read_text(path + ".bak-agentbridge"), original)
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)

    def test_remove_hooks_json_keeps_user_entries(self):
        path = self.write_json("hooks.json", {
            "hooks": {
                "Stop": [
                    {"hooks": [{"type": "command", "command": HOOK + " codex"}]},
                    {"hooks": [{"type": "command", "command": "user-hook"}]},
                ]
            }
        })
        quiet(hooks.remove_codex_hooks, path)
        entries = self.read_json(path)["hooks"]["Stop"]
        self.assertEqual(len(entries), 1)
        self.assertEqual(entries[0]["hooks"][0]["command"], "user-hook")

    def test_preserve_sibling_commands_and_matchers(self):
        for agent in ("claude", "codex"):
            with self.subTest(agent=agent):
                keep = ["my-command", "echo agentbridge-hook", "agentbridge-hook-extra codex"]
                original = dict(group(HOOK + " " + agent, *keep), matcher="Bash")
                path = self.write_json(agent + ".json", {"hooks": {"Stop": [original]}})
                if agent == "claude":
                    quiet(hooks.install_claude, path, ROOT / "hooks/claude/settings.hooks.json")
                else:
                    quiet(hooks.install_codex, path, ROOT / "hooks/codex/hooks.json.template", HOOK)
                entries = self.read_json(path)["hooks"]["Stop"]
                self.assertEqual(entries[0], dict(group(*keep), matcher="Bash"))
                self.assertEqual(len(entries), 2)
                quiet(hooks.remove_json_hooks, path, agent)
                self.assertEqual(self.read_json(path)["hooks"]["Stop"], [entries[0]])

    def test_parse_failure_with_old_backup_preserves_latest_bytes(self):
        path = self.write_json("settings.json", {"old": True})
        quiet(hooks.install_claude, path, self.claude_snippet())
        latest = '{"after-install":true,}'
        self.write_text("settings.json", latest)
        with self.assertRaises(ValueError):
            quiet(hooks.install_claude, path, self.claude_snippet())
        self.assertEqual(self.read_text(path), latest)
        self.assertEqual(self.read_json(path + ".bak-agentbridge"), {"old": True})

    def test_uninstall_preserves_other_stop_groups(self):
        keep = stop_table("my-command")
        owned = stop_table(HOOK + " codex")
        for text in (owned + keep, keep + owned, stop_table(LEGACY, "my-command")):
            with self.subTest(text=text):
                path = self.write_text("config.toml", text)
                quiet(hooks.migrate_codex_config_toml, path, None)
                self.assertEqual(tomllib.loads(self.read_text(path)), tomllib.loads(keep))

    def test_comment_or_state_does_not_replace_active_hooks(self):
        text = '# agentbridge-hook\n[hooks.state.example]\nvalue = "agentbridge-hook"\n'
        cfg = self.write_text("config.toml", text)
        path = self.write_json("hooks.json", {"hooks": {"Stop": [group(LEGACY)]}})
        quiet(hooks.configure_codex, cfg, path, ROOT / "hooks/codex/hooks.json.template", HOOK)
        self.assertEqual(self.read_text(cfg), text)
        self.assertEqual(self.read_json(path)["hooks"]["Stop"][0]["hooks"][0]["command"], HOOK + " codex")

    def test_migration_is_idempotent_and_respects_group_boundaries(self):
        cfg = self.write_text("config.toml", '# ' + LEGACY + '\n' + stop_table(LEGACY, 'user'))
        path = self.write_json("hooks.json", {"hooks": {
            "Stop": [group(LEGACY, 'user-json')], "PreToolUse": [group(LEGACY)]}})
        for _ in range(2):
            quiet(hooks.configure_codex, cfg, path, ROOT / "hooks/codex/hooks.json.template", HOOK)
            text = self.read_text(cfg)
            self.assertTrue(text.startswith('# ' + LEGACY + '\n'))
            self.assertEqual(tomllib.loads(text)["hooks"]["Stop"], [group(HOOK + ' codex', 'user')])
            self.assertEqual(self.read_json(path)["hooks"]["Stop"], [group('user-json')])
            self.assertEqual(self.read_json(path)["hooks"]["PreToolUse"][0]["hooks"][0]["command"], HOOK + ' codex')

    def test_toml_only_does_not_create_second_hook_file(self):
        cfg = self.write_text("config.toml", stop_table(LEGACY))
        path = self.write_json("hooks.json", {"hooks": {"Stop": [group(LEGACY)]}})
        for _ in range(2):
            quiet(hooks.configure_codex, cfg, path, ROOT / "hooks/codex/hooks.json.template", HOOK)
            self.assertFalse(os.path.exists(path))
            self.assertEqual(tomllib.loads(self.read_text(cfg))["hooks"]["Stop"], [group(HOOK + " codex")])

    def test_invalid_toml_does_not_remove_json_hooks(self):
        cfg = self.write_text("config.toml", stop_table(LEGACY) + '[invalid')
        original = {"hooks": {"Stop": [group(LEGACY)]}}
        path = self.write_json("hooks.json", original)
        with self.assertRaises(ValueError):
            quiet(hooks.configure_codex, cfg, path, ROOT / "hooks/codex/hooks.json.template", HOOK)
        self.assertEqual(self.read_json(path), original)


if __name__ == "__main__":
    unittest.main()
