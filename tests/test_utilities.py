"""Isolated checks for report parsers, k9s configuration and project helpers."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class UtilitiesTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def run_python(self, script, text):
        return subprocess.run(['python3', str(ROOT / script)], input=text,
                              capture_output=True, text=True, check=False)

    def nu(self, code, env=None):
        return subprocess.run(['nu', '--no-config-file', '-c', code], cwd=ROOT,
                              env=env, capture_output=True, text=True, check=False)

    def report(self, stats, result=None):
        return json.dumps({'stats': {'vm': stats}, 'plays': [{'tasks': [{
            'task': {'name': 'install tool'}, 'hosts': {'vm': result or {}}
        }]}]})

    def test_ansible_success(self):
        self.assertEqual(self.run_python('ansible_task_view.py', self.report({})).returncode, 0)

    def test_ansible_failed_and_unreachable(self):
        for state in ['failed', 'unreachable']:
            with self.subTest(state=state):
                out = self.run_python('ansible_task_view.py', self.report({}, {state: True}))
                self.assertEqual(out.returncode, 1)
                self.assertIn(f'{state}: vm: install tool', out.stdout)

    def test_ansible_recap_only(self):
        for state in ['failures', 'unreachable']:
            out = self.run_python('ansible_task_view.py', self.report({state: 1}))
            self.assertEqual(out.returncode, 1)
            self.assertIn('recap: vm:', out.stdout)

    def test_ansible_invalid_report(self):
        for text in ['', '{}', '[]', '{"stats": {}}', self.report({'failures': '1'})]:
            self.assertEqual(self.run_python('ansible_task_view.py', text).returncode, 2)

    def test_startup_self_times_and_spaces(self):
        log = ('clock self+sourced self: sourced script\n'
               '000.020 000.010: event init\n'
               '100.000 20.000 2.000: sourcing /a/path with spaces.vim\n'
               '110.000 8.000: sourcing /b.vim\n'
               'bad: sourcing nope\n'
               '--- Startup times for process: Embedded ---\n'
               '002.000 0.500 0.100: sourcing /c.vim\n')
        out = self.run_python('show-clock.py', log)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.splitlines(), ['8.000 ms  /b.vim',
                         '2.000 ms  /a/path with spaces.vim', '0.100 ms  /c.vim'])

    def test_startup_missing_records(self):
        self.assertEqual(self.run_python('show-clock.py', 'random text').returncode, 1)

    def test_k9s_preserves_settings_and_is_idempotent(self):
        config = self.root / 'k9s'
        config.mkdir()
        file = config / 'config.yaml'
        file.write_text('k9s:\n  refreshRate: 7\n  ui:\n    headless: true\n    skin: old\nother: keep\n')
        command = f'nu scripts/setup-k9s-eink.nu --config-dir {json.dumps(str(config))}'
        out = self.nu(command)
        self.assertEqual(out.returncode, 0, out.stderr)
        check = self.nu(f'open {json.dumps(str(file))} | to json --raw')
        data = json.loads(check.stdout)
        self.assertEqual(data['other'], 'keep')
        self.assertEqual(data['k9s']['refreshRate'], 7)
        self.assertTrue(data['k9s']['ui']['headless'])
        self.assertEqual(data['k9s']['ui']['skin'], 'transparent')
        baseline = file.read_bytes()
        self.assertEqual(self.nu(command).returncode, 0)
        self.assertEqual(file.read_bytes(), baseline)
        skin = self.nu(f'open {json.dumps(str(config / "skins/transparent.yaml"))} | to json --raw')
        self.assertEqual(json.loads(skin.stdout)['k9s']['body']['bgColor'], 'default')

    def test_k9s_new_and_malformed(self):
        config = self.root / 'new config'
        command = f'nu scripts/setup-k9s-eink.nu --config-dir {json.dumps(str(config))}'
        self.assertEqual(self.nu(command).returncode, 0)
        file = config / 'config.yaml'
        file.write_text('k9s: [invalid\n')
        skin = config / 'skins/transparent.yaml'
        skin.unlink()
        out = self.nu(command)
        self.assertNotEqual(out.returncode, 0)
        self.assertEqual(file.read_text(), 'k9s: [invalid\n')
        self.assertFalse(skin.exists())

    def test_directory_sizes_hidden_spaces_and_symlinks(self):
        for name in ['a space', '.hidden']:
            p = self.root / name
            p.mkdir()
            (p / 'data').write_bytes(b'x' * 8192)
        (self.root / 'link').symlink_to(self.root / '.hidden', target_is_directory=True)
        (self.root / 'file').touch()
        code = f'source find-big-dir.nu; main {json.dumps(str(self.root))} | to json --raw'
        out = self.nu(code)
        self.assertEqual(out.returncode, 0, out.stderr)
        rows = json.loads(out.stdout)
        self.assertEqual({Path(r['name']).name for r in rows}, {'a space', '.hidden'})
        self.assertTrue(all(r['error'] is None for r in rows))

    def test_local_tmux_helpers(self):
        log = self.root / 'calls'
        stub = self.root / 'tmux'
        target = self.root / 'project space'
        target.mkdir()
        stub.write_text('#!/usr/bin/env python3\nimport json,os,sys\n'
                        'with open(os.environ["CALLS"], "a") as f: f.write(json.dumps(sys.argv[1:])+"\\n")\n'
                        'if sys.argv[1] == "list-panes": print(os.environ["TARGET"]+"\\tnvim\\t%9")\n')
        stub.chmod(0o755)
        env = dict(os.environ, PATH=f'{self.root}:{os.environ["PATH"]}',
                   TMUX='fixture', TARGET=str(target), CALLS=str(log))
        out = self.nu(f'use local.nu *; tn {json.dumps(str(target))}; tmuxr echo "a b"', env)
        self.assertEqual(out.returncode, 0, out.stderr)
        calls = [json.loads(line) for line in log.read_text().splitlines()]
        self.assertIn(['select-window', '-t', '%9'], calls)
        self.assertIn(['select-pane', '-t', '%9'], calls)
        self.assertEqual(calls[-1][-2:], ['echo', 'a b'])
        log.unlink()
        out = self.nu(f'use local.nu *; tn {json.dumps(str(self.root))}', env)
        self.assertEqual(out.returncode, 0, out.stderr)
        calls = [json.loads(line) for line in log.read_text().splitlines()]
        self.assertEqual(calls[-1], ['new-window', '-b', '-c', str(self.root), 'nvim'])


if __name__ == '__main__':
    unittest.main()
