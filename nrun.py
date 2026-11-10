#!/usr/bin/env python3
"""Run selected roles or an existing Ansible playbook."""
import argparse
import configparser
from contextlib import nullcontext
import difflib
import getpass
import json
import os
from pathlib import Path
import select
import shlex
import subprocess
import sys
import tempfile


def find_base_dir():
    return os.path.realpath(os.path.dirname(__file__))


def available_roles():
    """Discover local roles; Ansible remains responsible for collection lookup."""
    base = Path(find_base_dir())
    paths = [str(base / 'roles'), str(base / 'private_roles')]
    config = configparser.ConfigParser(interpolation=None)
    config.read(os.environ.get('ANSIBLE_CONFIG', 'ansible.cfg'))
    configured = os.environ.get('ANSIBLE_ROLES_PATH')
    if configured is None:
        configured = config.get('defaults', 'roles_path', fallback='')
    paths.extend(configured.split(os.pathsep))
    paths.extend(['~/.ansible/roles', '/usr/share/ansible/roles', '/etc/ansible/roles'])
    names = set()
    for path in paths:
        if not path:
            continue
        directory = Path(os.path.expandvars(path)).expanduser()
        try:
            names.update(child.name for child in directory.iterdir() if child.is_dir())
        except (FileNotFoundError, NotADirectoryError, PermissionError):
            continue
    return sorted(names)


def stdin_settings(parser):
    """Read piped JSON without waiting on an interactive terminal."""
    if sys.stdin.isatty():
        return {}
    try:
        ready = select.select([sys.stdin], [], [], 0.0)[0]
    except (OSError, ValueError):
        return {}
    if not ready:
        return {}
    text = sys.stdin.read()
    if not text.strip():
        return {}
    try:
        settings = json.loads(text)
    except ValueError as exc:
        parser.error(f"invalid stdin JSON: {exc}")
    if not isinstance(settings, dict):
        parser.error("stdin JSON must be an object")
    allowed = {'user', 'action', 'inventory', 'roles', 'programming',
               'host', 'group', 'remote_host'}
    for key in sorted(settings.keys() - allowed):
        matches = difflib.get_close_matches(key, sorted(allowed), n=1)
        hint = f"; did you mean '{matches[0]}'?" if matches else ''
        parser.error(f"unknown stdin setting '{key}'{hint}")
    for key in ('user', 'action', 'inventory', 'host', 'group'):
        if key in settings and (not isinstance(settings[key], str) or not settings[key]):
            parser.error(f"stdin setting '{key}' must be a nonempty string")
    if 'remote_host' in settings and settings['remote_host'] is not None:
        if not isinstance(settings['remote_host'], str) or not settings['remote_host']:
            parser.error("stdin setting 'remote_host' must be null or a nonempty string")
    if 'programming' in settings and not isinstance(settings['programming'], bool):
        parser.error("stdin setting 'programming' must be a JSON boolean")
    if 'roles' in settings and (
        not isinstance(settings['roles'], list) or not settings['roles']
        or any(not isinstance(role, (str, dict)) or not role for role in settings['roles'])
    ):
        parser.error("stdin setting 'roles' must be a nonempty array of role names or objects")
    return settings


def build_parser():
    parser = argparse.ArgumentParser(
        description=__doc__, allow_abbrev=False,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog='''Examples:
  %(prog)s -r vim fish -a config
  %(prog)s -p playbook/playbook-full.yml --host ubuntu26 -a deploy
  %(prog)s -r vim -- --check --diff
  %(prog)s -r vim --sudo-user root -- --become --ask-become-pass
  %(prog)s -r vim --print-command
  %(prog)s --list-roles

Settings: defaults < stdin JSON < explicit wrapper options.
Ansible -e arguments are appended last and override playbook/wrapper variables.
Use -- to forward arguments verbatim; forwarding without -- is also supported.
Run from the repository root so Ansible finds ansible.cfg and local roles.''')
    source = parser.add_argument_group('deployment source (choose one)')
    choice = source.add_mutually_exclusive_group(required=True)
    choice.add_argument('--role', '-r', nargs='+', help='roles to run, in order')
    choice.add_argument('--playbook', '-p', help='existing playbook; preserves its plays and variables')
    choice.add_argument('--list-roles', action='store_true', help='list discoverable local roles and exit')
    target = parser.add_argument_group('target and settings')
    target.add_argument('-i', '--inventory', default=argparse.SUPPRESS,
                        help=f'inventory (default: {Path(find_base_dir()) / "hosts"})')
    target.add_argument('--host', default=argparse.SUPPRESS, help='SSH alias (default: local)')
    target.add_argument('-u', '--user', default=argparse.SUPPRESS,
                        help=f'Ansible connection user (default: {getpass.getuser()})')
    target.add_argument('-a', '--action', default=argparse.SUPPRESS,
                        help='role action, e.g. config, install, deploy or simple (default: config)')
    target.add_argument('--programming', action=argparse.BooleanOptionalAction,
                        default=argparse.SUPPRESS,
                        help='programming variable in role mode (default: enabled)')
    execution = parser.add_argument_group('execution')
    sudo = execution.add_mutually_exclusive_group()
    sudo.add_argument('--sudo-user', metavar='USER', help='run the controller under sudo -u USER')
    sudo.add_argument('--sudo', action='store_true',
                      help='legacy controller sudo as connection user; prefer --sudo-user USER')
    execution.add_argument('--print-command', action='store_true',
                           help='print command and generated playbook, then exit without running Ansible')
    return parser


def main(argv=None, *, require_playbook=False, default_verbose=False):
    parser = build_parser()
    argv = list(sys.argv[1:] if argv is None else argv)
    forwarded = []
    if '--' in argv:
        separator = argv.index('--')
        forwarded = argv[separator + 1:]
        argv = argv[:separator]
    args, unknown = parser.parse_known_args(argv)
    if require_playbook and not args.playbook:
        parser.error('run.py requires -p/--playbook; use nrun.py for roles')
    if args.list_roles:
        if unknown or forwarded:
            parser.error('--list-roles does not accept Ansible arguments')
        print('\n'.join(available_roles()))
        return 0
    if args.playbook and 'programming' in vars(args):
        parser.error('--programming/--no-programming applies only to --role')

    settings = stdin_settings(parser)
    data = {'user': getpass.getuser(), 'action': 'config',
            'inventory': str(Path(find_base_dir()) / 'hosts'),
            'roles': None, 'programming': True, 'host': 'local'}
    data.update(settings)
    for key in ('user', 'action', 'inventory', 'host', 'programming'):
        if key in vars(args):
            data[key] = getattr(args, key)
    if args.role is not None:
        data['roles'] = args.role
    data['group'] = 'local' if data['host'] == 'local' else 'remote'
    data['remote_host'] = None if data['host'] == 'local' else data['host']
    # Preserve legacy targeting fields unless --host explicitly selects a target.
    if 'host' not in vars(args):
        for key in ('group', 'remote_host'):
            if key in settings:
                data[key] = settings[key]

    play = None
    if not args.playbook:
        names = available_roles()
        for role in data['roles']:
            if isinstance(role, str) and role not in names:
                matches = difflib.get_close_matches(role, names, n=1, cutoff=0.7)
                if matches:
                    print(f"{parser.prog}: role '{role}' not found locally; "
                          f"did you mean '{matches[0]}'? Ansible will resolve it.", file=sys.stderr)
        play = [{'name': 'install', 'remote_user': data['user'], 'hosts': data['group'],
                 'vars': {'programming': data['programming'], 'group': data['group']},
                 'roles': data['roles']}]

    sudo_user = args.sudo_user
    if args.sudo:
        sudo_user = data['user']
        print(f'{parser.prog}: --sudo is a legacy controller option; '
              'use --sudo-user USER. For target privilege escalation use -- --become.',
              file=sys.stderr)

    # Keep the original inventory source so its group_vars/host_vars still load.
    # Hostnames cannot be Jinja templates: callbacks display inventory keys verbatim.
    remote_inventory = None
    if (Path(data['inventory']).resolve() == Path(find_base_dir()) / 'hosts'
            and data['remote_host'] is not None):
        remote_inventory = {'remote': {'hosts': {data['remote_host']: {}}}}

    # Preview uses placeholders; execution cleans all generated inventory/playbooks.
    workspace = (nullcontext() if args.print_command or (args.playbook and remote_inventory is None)
                 else tempfile.TemporaryDirectory(prefix='auto_config-'))
    try:
        with workspace as directory:
            playbook = args.playbook or '<generated-playbook>'
            if play is not None and not args.print_command:
                playbook = str(Path(directory) / 'playbook.json')
                Path(playbook).write_text(json.dumps(play), encoding='utf-8')
            command = ['ansible-playbook', '-i', data['inventory']]
            if remote_inventory is not None:
                inventory = '<generated-inventory>'
                if not args.print_command:
                    # JSON is valid YAML inventory and needs no external parser.
                    inventory = str(Path(directory) / 'inventory.yml')
                    Path(inventory).write_text(json.dumps(remote_inventory), encoding='utf-8')
                command.extend(['-i', inventory])
            command.extend([playbook, '-e', json.dumps({
                           'ansible_user': data['user'], 'group': data['group'],
                           'remote_host': data['remote_host'], 'action': data['action']})])
            if default_verbose:
                command.append('-vvvv')
            command.extend(unknown)
            command.extend(forwarded)
            if sudo_user is not None:
                command = ['sudo', '-E', '-P', '-u', sudo_user, *command]
            if args.print_command:
                print(shlex.join(command))
                if play is not None:
                    print(json.dumps(play, indent=2))
                if remote_inventory is not None:
                    print('Generated inventory:')
                    print(json.dumps(remote_inventory, indent=2))
                return 0
            print(shlex.join(command), file=sys.stderr, flush=True)
            result = subprocess.run(command, check=False)
            return result.returncode if result.returncode >= 0 else 128 - result.returncode
    except KeyboardInterrupt:
        return 130
    except OSError as exc:
        print(f'{parser.prog}: {exc}', file=sys.stderr)
        return 127 if isinstance(exc, FileNotFoundError) else 1


if __name__ == '__main__':
    sys.exit(main())
