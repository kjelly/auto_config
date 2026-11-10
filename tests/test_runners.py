"""Exercise both CLI entry points without deploying or invoking sudo."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class RunnerTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.scratch = self.root / 'scratch'
        self.scratch.mkdir()
        self.capture = self.root / 'capture.json'
        stub = self.root / 'ansible-playbook'
        stub.write_text(f'#!{sys.executable}\n' + '''import json, os, pathlib, sys
args = sys.argv[1:]
index = 0
inventories = []
while args[index] == '-i':
    inventories.append(args[index + 1])
    index += 2
playbook = pathlib.Path(args[index])
record = {'args': args, 'playbook': str(playbook)}
if len(inventories) > 1:
    record['inventory_path'] = inventories[1]
    record['inventory'] = json.loads(pathlib.Path(inventories[1]).read_text())
if playbook.suffix == '.json':
    record['generated'] = json.loads(playbook.read_text())
pathlib.Path(os.environ['CAPTURE']).write_text(json.dumps(record))
print('{"ansible": "output"}')
sys.exit(int(os.environ.get('ANSIBLE_STATUS', '0')))
''')
        stub.chmod(0o755)
        sudo = self.root / 'sudo'
        sudo.write_text(f'#!{sys.executable}\n' + '''import json, os, pathlib, sys
pathlib.Path(os.environ['CAPTURE'] + '.sudo').write_text(json.dumps(sys.argv[1:5]))
os.execvp(sys.argv[5], sys.argv[5:])
''')
        sudo.chmod(0o755)
        self.env = dict(os.environ, PATH=f'{self.root}:{os.environ["PATH"]}',
                        TMPDIR=str(self.scratch), CAPTURE=str(self.capture),
                        PYTHONDONTWRITEBYTECODE='1')

    def run_cli(self, *args, script='nrun.py', stdin='', status=0):
        return subprocess.run([sys.executable, str(ROOT / script), *args],
                              input=stdin, capture_output=True, text=True, cwd=ROOT,
                              env=dict(self.env, ANSIBLE_STATUS=str(status)))

    def record(self):
        return json.loads(self.capture.read_text())

    def test_roles_remote_and_cleanup_on_failure(self):
        out = self.run_cli('-r', 'vim', 'fish', '--host', 'ubuntu26',
                           '-a', 'deploy', '-u', 'test user', status=4)
        self.assertEqual(out.returncode, 4, out.stderr)
        record = self.record()
        play = record['generated'][0]
        self.assertEqual(play['roles'], ['vim', 'fish'])
        self.assertEqual(play['hosts'], 'remote')
        self.assertEqual(play['remote_user'], 'test user')
        self.assertTrue(play['vars']['programming'])
        variables = json.loads(record['args'][record['args'].index('-e') + 1])
        self.assertEqual(variables['remote_host'], 'ubuntu26')
        self.assertEqual(variables['action'], 'deploy')
        self.assertEqual(record['inventory'], {'remote': {'hosts': {'ubuntu26': {}}}})
        self.assertFalse(Path(record['inventory_path']).exists())
        self.assertFalse(Path(record['playbook']).exists())
        self.assertEqual(list(self.scratch.iterdir()), [])

    def test_remote_inventory_for_both_playbook_entry_points(self):
        for script in ['nrun.py', 'run.py']:
            with self.subTest(script=script):
                out = self.run_cli('-p', 'playbook/playbook-mini.yml',
                                   '--host', 'ubuntu26', script=script)
                self.assertEqual(out.returncode, 0, out.stderr)
                record = self.record()
                self.assertEqual(record['inventory'], {'remote': {'hosts': {'ubuntu26': {}}}})
                self.assertFalse(Path(record['inventory_path']).exists())
                self.assertEqual(list(self.scratch.iterdir()), [])

    def test_custom_inventory_is_not_augmented(self):
        out = self.run_cli('-r', 'vim', '--host', 'ubuntu26', '-i', 'custom hosts')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(self.record()['args'][1], 'custom hosts')
        self.assertNotIn('inventory', self.record())

    def test_remote_preview_shows_inventory_without_creating_files(self):
        out = self.run_cli('-r', 'vim', '--host', 'ubuntu26', '--print-command')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertIn('<generated-inventory>', out.stdout)
        inventory = json.loads(out.stdout.split('Generated inventory:\n', 1)[1])
        self.assertEqual(inventory, {'remote': {'hosts': {'ubuntu26': {}}}})
        self.assertFalse(self.capture.exists())
        self.assertEqual(list(self.scratch.iterdir()), [])

    @unittest.skipUnless(shutil.which('ansible-playbook'), 'requires Ansible')
    def test_real_ansible_displays_remote_alias_without_connecting(self):
        # debug is a controller action; gathering facts is disabled, so no SSH runs.
        playbook = self.root / 'display.yml'
        playbook.write_text(json.dumps([{
            'hosts': '{{ group }}', 'gather_facts': False,
            'tasks': [{'name': 'Show host for loop items',
                       'ansible.builtin.debug': {'msg': '{{ inventory_hostname }}'},
                       'loop': ['lua', 'lsp', 'colors', 'tests']}],
        }]))
        self.env.update(PATH=os.environ['PATH'], ANSIBLE_STDOUT_CALLBACK='default',
                        ANSIBLE_NOCOLOR='1', ANSIBLE_LOCAL_TEMP=str(self.scratch / 'ansible'))
        out = self.run_cli('-p', str(playbook), '--host', 'ubuntu26')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.count('ok: [ubuntu26]'), 4, out.stdout)
        self.assertNotIn('{{ remote_host }}', out.stdout)
        self.assertNotIn('Unable to parse', out.stderr)
        self.assertEqual(list(self.scratch.glob('auto_config-*')), [])

    def test_playbook_and_legacy_entry_point(self):
        playbook = self.root / 'custom playbook.yml'
        playbook.write_text('[]\n')
        for script in ['nrun.py', 'run.py']:
            with self.subTest(script=script):
                out = self.run_cli('--playbook', str(playbook), script=script, status=2)
                self.assertEqual(out.returncode, 2, out.stderr)
                record = self.record()
                self.assertEqual(record['playbook'], str(playbook))
                self.assertEqual('-vvvv' in record['args'], script == 'run.py')
                self.assertNotIn('generated', record)
                self.assertNotIn('programming', json.loads(record['args'][4]))
                self.assertEqual(playbook.read_text(), '[]\n')
                self.assertEqual(list(self.scratch.iterdir()), [])

    def test_extra_arguments_are_preserved_and_not_executed(self):
        marker = self.root / 'must not exist'
        extra = json.dumps({'message': f'hello world $(touch "{marker}")',
                            'developer_packages_optional_tools': ['sbt', 'vifm']})
        out = self.run_cli('-r', 'vim', '-e', extra, '--check', '-vvvv')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(self.record()['args'][-4:], ['-e', extra, '--check', '-vvvv'])
        self.assertFalse(marker.exists())

    def test_piped_settings_and_sudo(self):
        out = self.run_cli('-r', 'vim', '--sudo', stdin=json.dumps({
            'programming': False, 'roles': ['fish'], 'user': 'other user'}))
        self.assertEqual(out.returncode, 0, out.stderr)
        play = self.record()['generated'][0]
        self.assertFalse(play['vars']['programming'])
        self.assertEqual(play['roles'], ['vim'])
        self.assertEqual(play['remote_user'], 'other user')
        self.assertIn('--sudo is a legacy controller option', out.stderr)
        self.assertEqual(json.loads(Path(str(self.capture) + '.sudo').read_text()),
                         ['-E', '-P', '-u', 'other user'])
        self.assertEqual(list(self.scratch.iterdir()), [])

    def test_explicit_settings_override_json_and_defaults(self):
        settings = {'user': 'json user', 'action': 'deploy', 'inventory': 'json hosts',
                    'host': 'json host', 'group': 'legacy group',
                    'remote_host': 'legacy host', 'programming': True, 'roles': ['fish']}
        out = self.run_cli('-r', 'vim', '--user', 'cli user', '-a', 'simple',
                           '-i', 'cli hosts', '--host', 'local', '--no-programming',
                           stdin=json.dumps(settings))
        self.assertEqual(out.returncode, 0, out.stderr)
        record = self.record()
        self.assertEqual(record['args'][1], 'cli hosts')
        variables = json.loads(record['args'][4])
        self.assertEqual(variables, {'ansible_user': 'cli user', 'action': 'simple',
                                    'group': 'local', 'remote_host': None})
        self.assertEqual(record['generated'][0]['roles'], ['vim'])
        self.assertFalse(record['generated'][0]['vars']['programming'])

    def test_sudo_user_is_independent_of_connection_user(self):
        out = self.run_cli('-r', 'vim', '--user', 'remote user', '--sudo-user', 'root',
                           '--', '--become', '--ask-become-pass')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(json.loads(Path(str(self.capture) + '.sudo').read_text()),
                         ['-E', '-P', '-u', 'root'])
        self.assertEqual(self.record()['generated'][0]['remote_user'], 'remote user')
        self.assertEqual(self.record()['args'][-2:], ['--become', '--ask-become-pass'])

    def test_separator_prevents_wrapper_parsing(self):
        extra = ['--user', 'ansible user', '--inventory', 'extra hosts',
                 '-e', '{"programming": false, "message": "hello world"}']
        out = self.run_cli('-r', 'vim', '--', *extra)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(self.record()['args'][-len(extra):], extra)
        self.assertNotEqual(self.record()['generated'][0]['remote_user'], 'ansible user')

    def test_stdout_contains_only_ansible_output(self):
        out = self.run_cli('-r', 'vim')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(json.loads(out.stdout), {'ansible': 'output'})
        self.assertIn('ansible-playbook', out.stderr)

    def test_preview_needs_no_executables_or_temporary_files(self):
        self.env['PATH'] = str(self.scratch)
        for args in [('-r', 'vim', '--no-programming', '--sudo-user', 'root'),
                     ('-p', 'playbook/playbook-mini.yml')]:
            with self.subTest(args=args):
                out = self.run_cli(*args, '--print-command')
                self.assertEqual(out.returncode, 0, out.stderr)
                self.assertIn('ansible-playbook', out.stdout)
                self.assertFalse(self.capture.exists())
                self.assertEqual(list(self.scratch.iterdir()), [])
                if args[0] == '-r':
                    self.assertIn('<generated-playbook>', out.stdout)
                    play = json.loads(out.stdout.split('\n', 1)[1])
                    self.assertFalse(play[0]['vars']['programming'])
                    self.assertIn('sudo -E -P -u root', out.stdout)

    def test_list_roles_and_typo_hint(self):
        private = self.root / 'private roles'
        (private / 'custom-role').mkdir(parents=True)
        self.env['ANSIBLE_ROLES_PATH'] = str(private)
        out = self.run_cli('--list-roles')
        self.assertEqual(out.returncode, 0, out.stderr)
        roles = out.stdout.splitlines()
        self.assertEqual(roles, sorted(set(roles)))
        self.assertIn('vim', roles)
        self.assertIn('custom-role', roles)
        self.assertFalse(self.capture.exists())
        out = self.run_cli('-r', 'nush ell', '--print-command')
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertIn("did you mean 'nushell'", out.stderr)

    def test_help_describes_defaults_and_examples(self):
        out = self.run_cli('--help')
        self.assertEqual(out.returncode, 0, out.stderr)
        for text in ['deployment source', 'target and settings', 'execution',
                     'Examples:', 'default: config', 'stdin JSON', '--sudo-user']:
            self.assertIn(text, out.stdout)

    def test_invalid_source_and_stdin(self):
        for args, stdin in [([], ''), (['-r', 'vim', '-p', 'anything'], ''),
                            (['-r', 'vim'], '{broken'), (['-r', 'vim'], '[]'),
                            (['-r', 'vim'], '{"roles": null}'),
                            (['-r', 'vim'], '{"programing": false}'),
                            (['-r', 'vim'], '{"user": 123}'),
                            (['-r', 'vim'], '{"programming": "false"}'),
                            (['-r', 'vim', '--sudo', '--sudo-user', 'root'], ''),
                            (['--list-roles', '--', '--check'], ''),
                            (['-p', 'anything', '--no-programming'], '')]:
            with self.subTest(args=args, stdin=stdin):
                out = self.run_cli(*args, stdin=stdin)
                self.assertEqual(out.returncode, 2, out.stderr)
                self.assertFalse(self.capture.exists())
                self.assertEqual(list(self.scratch.iterdir()), [])

    def test_missing_executable_cleans_temporary_playbook(self):
        (self.root / 'ansible-playbook').unlink()
        self.env['PATH'] = str(self.root)
        out = self.run_cli('-r', 'vim')
        self.assertEqual(out.returncode, 127, out.stderr)
        self.assertEqual(list(self.scratch.iterdir()), [])


if __name__ == '__main__':
    unittest.main()
