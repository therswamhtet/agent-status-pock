#!/usr/bin/env python3
"""Install or remove AgentBridge hooks without replacing unrelated settings."""
import json
import os
import re
import shlex
import shutil
import sys
import tempfile
from pathlib import Path


def write_config(path, text):
    path = Path(path)
    if path.is_symlink():
        raise ValueError(f"Refusing to replace a symlink: {path}")
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    mode = 0o600
    if path.exists():
        mode = path.stat().st_mode & 0o777
        backup = Path(str(path) + '.bak-agentbridge')
        if backup.is_symlink() or (backup.exists() and not backup.is_file()):
            raise ValueError(f'Invalid backup path: {backup}')
        if not backup.exists():
            shutil.copy2(path, backup)
    if text is None:
        path.unlink()
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        temp.write(text.encode('utf-8'))
    try:
        os.chmod(temp.name, mode)
        os.replace(temp.name, path)
    finally:
        Path(temp.name).unlink(missing_ok=True)


def managed(item, agent):
    if not isinstance(item, dict) or item.get('type') != 'command':
        return False
    command = item.get('command')
    if not isinstance(command, str) or 'agentbridge-hook' not in command:
        return False
    try:
        args = shlex.split(command)
    except ValueError:
        return False
    if len(args) == 3 and args[0] == '/usr/bin/python3':
        args = args[1:]
    if len(args) != 2 or args[1] != agent:
        return False
    return any(args[0] == f'{home}/.agentbridge/{relative}'
               for home in (Path.home().as_posix(), '~', '$HOME', '${HOME}')
               for relative in ('hooks/agentbridge-hook.py', 'bin/agentbridge-hook'))


def without_managed(groups, agent):
    kept = []
    for group in groups:
        commands = group.get('hooks') if isinstance(group, dict) else None
        if not isinstance(commands, list):
            kept.append(group)
            continue
        other = [item for item in commands if not managed(item, agent)]
        if len(other) == len(commands):
            kept.append(group)
        elif other:
            kept.append(dict(group, hooks=other))
    return kept


def merge_json(path, agent, additions, covered=()):
    path = Path(path)
    original = path.read_text(encoding='utf-8') if path.exists() else '{}'
    document = json.loads(original)
    if not isinstance(document, dict) or not isinstance(document.get('hooks', {}), dict):
        raise ValueError(f"Invalid settings in {path}; leaving it untouched")
    events = document.get('hooks', {})
    changed = False
    for event in list(events) + [key for key in additions if key not in events]:
        groups = events.get(event, [])
        if not isinstance(groups, list):
            if event in additions:
                raise ValueError(f"Invalid hooks.{event} in {path}; expected an array, leaving it untouched")
            continue
        kept = without_managed(groups, agent)
        if covered and kept == groups:
            continue
        for group in additions.get(event, []):
            if group not in kept:
                kept.append(group)
        if groups == kept:
            continue
        changed = True
        if kept:
            events[event] = kept
        else:
            del events[event]
    if not changed:
        return
    if events:
        document['hooks'] = events
    else:
        document.pop('hooks', None)
    if not document and agent == 'codex':
        write_config(path, None)
    else:
        write_config(path, json.dumps(document, indent=2) + '\n')


def install_claude(settings_path, snippet_path):
    snippet = json.loads(Path(snippet_path).read_text(encoding='utf-8'))
    try:
        merge_json(settings_path, 'claude', snippet['hooks'])
    except PermissionError as error:
        print(f"Could not update Claude settings: {error}", file=sys.stderr)
        return False
    return True


def install_codex(hooks_path, template_path, hook_path, covered=()):
    template = json.loads(Path(template_path).read_text(encoding='utf-8'))
    for event in covered:
        template['hooks'].pop(event, None)
    for groups in template['hooks'].values():
        for group in groups:
            for item in group['hooks']:
                item['command'] = item['command'].replace('@@HOOK_PATH@@', shlex.quote(hook_path))
    merge_json(hooks_path, 'codex', template['hooks'], covered)


def remove_json_hooks(path, agent):
    merge_json(path, agent, {})


def remove_codex_hooks(hooks_path):
    remove_json_hooks(hooks_path, 'codex')


def migrate_codex_config_toml(config_path, hook_path):
    cfg = Path(config_path)
    if not cfg.exists():
        return set()
    text = cfg.read_bytes().decode('utf-8')
    if 'agentbridge-hook' not in text:
        return set()
    try:
        import tomllib
    except ImportError:
        raise ValueError('Python 3.11+ is required to edit AgentBridge hooks in config.toml') from None
    expected = tomllib.loads(text)
    events = expected.get('hooks', {})
    if not isinstance(events, dict):
        raise ValueError('Invalid hooks table in config.toml')
    blocks = re.split(r'(?m)(?=^[ \t]*\[)', text)
    headers = {}
    for index, block in enumerate(blocks):
        match = re.match(r'\s*\[\[\s*hooks\.(\w+)(\.hooks)?\s*\]\]', block)
        if match:
            event, child = match.groups()
            parents = headers.setdefault(event, [])
            if not child:
                parents.append([index])
            elif parents:
                parents[-1].append(index)

    covered = set()
    for event, groups in list(events.items()):
        if not isinstance(groups, list) or event == 'state':
            continue
        for position, group in enumerate(groups):
            if not isinstance(group, dict) or not isinstance(group.get('hooks'), list):
                continue
            items = group['hooks']
            owned = [offset for offset, item in enumerate(items) if managed(item, 'codex')]
            if not owned:
                continue
            covered.add(event)
            parents = headers.get(event, [])
            if len(parents) != len(groups) or len(parents[position]) != len(items) + 1:
                raise ValueError(f'Unsupported hooks.{event} layout; leaving {cfg} untouched')
            parent, *children = parents[position]
            for offset in owned:
                index = children[offset]
                if hook_path is None:
                    blocks[index] = ''
                else:
                    command = shlex.quote(hook_path) + ' codex'
                    items[offset]['command'] = command
                    blocks[index] = re.sub(
                        r'''(?m)^([ \t]*command\s*=\s*)(?:"(?:\\.|[^"\\])*"|'[^']*')''',
                        lambda match: match[1] + json.dumps(command, ensure_ascii=False),
                        blocks[index], count=1)
            if hook_path is None and len(owned) == len(items):
                blocks[parent] = ''
        if hook_path is None and groups:
            remaining = without_managed(groups, 'codex')
            if remaining:
                events[event] = remaining
            else:
                del events[event]
    if not covered:
        return covered
    result = ''.join(blocks)
    actual = tomllib.loads(result)
    if not events and 'hooks' not in actual:
        expected.pop('hooks', None)
    if actual != expected:
        raise ValueError(f'Cannot safely update {cfg}; leaving it untouched')
    if result != text:
        write_config(cfg, result)
    return covered


def configure_codex(config_path, hooks_path, template_path, hook_path):
    covered = migrate_codex_config_toml(config_path, hook_path)
    install_codex(hooks_path, template_path, hook_path, covered)


def main(args):
    home = Path.home()
    settings = home / '.claude/settings.json'
    config = home / '.codex/config.toml'
    hooks = home / '.codex/hooks.json'
    if args == ['uninstall']:
        migrate_codex_config_toml(config, None)
        remove_codex_hooks(hooks)
        remove_json_hooks(settings, 'claude')
    elif len(args) == 2 and args[0] == 'install':
        root = Path(args[1]) / 'hooks'
        if not install_claude(settings, root / 'claude/settings.hooks.json'):
            return 1
        configure_codex(config, hooks, root / 'codex/hooks.json.template',
                        str(home / '.agentbridge/bin/agentbridge-hook'))
    else:
        raise ValueError('Expected install <bundle-root> or uninstall')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError) as error:
        sys.exit(f'Could not update hooks: {error}')
