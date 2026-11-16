"""Fish startup checks and isolated Starship configuration migration fixtures."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[1]
FISH = shutil.which('fish')
ANSIBLE = shutil.which('ansible-playbook')
BINDINGS = ROOT / 'roles/fish/files/fish/functions/fish_user_key_bindings.fish'
INTEGRATION = '''function fzf_key_bindings
    function fzf-file-widget
    end
end
'''


@unittest.skipUnless(FISH, 'requires Fish')
class FishStartupTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.env = dict(os.environ, HOME=str(self.root), PATH=str(self.bin),
                        XDG_CONFIG_HOME=str(self.root / 'config'),
                        XDG_DATA_HOME=str(self.root / 'data'),
                        XDG_CACHE_HOME=str(self.root / 'cache'))

    def stub_fzf(self, path, modern):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f'#!{sys.executable}\n' +
                        (f'print({INTEGRATION!r})\n' if modern else 'raise SystemExit(2)\n'))
        path.chmod(0o755)

    def fish(self, code):
        out = subprocess.run([FISH, '--no-config', '-c',
                              'set --global fish_function_path '
                              '"$XDG_CONFIG_HOME/fish/functions" $fish_function_path; '
                              f'source {json.dumps(str(BINDINGS))}; {code}'],
                             env=self.env, text=True, capture_output=True)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stderr, '')
        return out.stdout

    def assert_fzf_bindings(self):
        out = self.fish('fish_user_key_bindings; functions -q fzf_key_bindings; '
                        'or exit 1; bind -M insert \\et')
        self.assertIn('fzf-file-widget', out)

    def test_missing_fzf_keeps_custom_bindings_without_startup_error(self):
        out = self.fish('fish_user_key_bindings; bind -M insert \\ei')
        self.assertIn('quick_insert', out)

    def test_modern_fzf_loads_embedded_integration(self):
        self.stub_fzf(self.bin / 'fzf', modern=True)
        self.assert_fzf_bindings()

    def test_legacy_fzf_adds_clone_to_path_and_loads_script(self):
        self.stub_fzf(self.root / '.fzf/bin/fzf', modern=False)
        script = self.root / '.fzf/shell/key-bindings.fish'
        script.parent.mkdir(parents=True)
        script.write_text(INTEGRATION)
        self.assert_fzf_bindings()

    def test_fzf_without_integration_does_not_error(self):
        self.stub_fzf(self.bin / 'fzf', modern=False)
        self.fish('fish_user_key_bindings')

    def test_existing_autoloaded_integration_is_used(self):
        self.stub_fzf(self.bin / 'fzf', modern=False)
        autoload = self.root / 'config/fish/functions/fzf_key_bindings.fish'
        autoload.parent.mkdir(parents=True)
        autoload.write_text(INTEGRATION)
        self.assert_fzf_bindings()

    @unittest.skipUnless(shutil.which('fzf'), 'requires fzf')
    def test_actual_fzf_integration(self):
        (self.bin / 'fzf').symlink_to(shutil.which('fzf'))
        self.assert_fzf_bindings()


class StarshipConfigTest(unittest.TestCase):
    def test_repository_config_has_azure_section(self):
        data = tomllib.loads((ROOT / 'scripts/startship.toml').read_text())
        self.assertNotIn('symbol', data)
        self.assertNotIn('disabled', data)
        self.assertEqual(data['azure'], {'symbol': '☁️ az ', 'disabled': True})

    @unittest.skipUnless(ANSIBLE, 'requires Ansible')
    def test_migration_preserves_user_settings_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            legacy = "symbol = '☁️ az '\ndisabled = true\n\n[gcloud]\ndisabled = true\n# user setting\n[character]\nsuccess_symbol = '>'\n"
            samples = {'legacy': legacy, 'modern': '[azure]\n' + legacy,
                       'custom': '[character]\nsuccess_symbol = "custom"\n',
                       'missing': None}
            plays = []
            files = {}
            for name, content in samples.items():
                home = base / name
                config = home / '.config/starship.toml'
                config.parent.mkdir(parents=True)
                if content is not None:
                    config.write_text(content)
                files[name] = config
                plays.append({'name': name, 'hosts': 'localhost', 'gather_facts': False,
                              'vars': {'ansible_env': {'HOME': str(home)}},
                              'tasks': [{'ansible.builtin.import_tasks': str(
                                  ROOT / 'roles/developer-packages/tasks/config-starship.yml')}]})
            # Also honor an explicitly configured Starship path.
            alternate = base / 'alternate.toml'
            alternate.write_text(legacy)
            plays.append({'hosts': 'localhost', 'gather_facts': False,
                          'vars': {'ansible_env': {'HOME': str(base),
                                                  'STARSHIP_CONFIG': str(alternate)}},
                          'tasks': [{'ansible.builtin.import_tasks': str(
                              ROOT / 'roles/developer-packages/tasks/config-starship.yml')}]})
            playbook = base / 'migration.json'
            playbook.write_text(json.dumps(plays))
            env = dict(os.environ, HOME=str(base), TMPDIR=str(base),
                       ANSIBLE_LOCAL_TEMP=str(base / 'ansible-local'),
                       ANSIBLE_REMOTE_TEMP=str(base / 'ansible-remote'),
                       ANSIBLE_STDOUT_CALLBACK='default', ANSIBLE_NOCOLOR='1')
            command = [ANSIBLE, '-i', 'localhost,', '-c', 'local', str(playbook),
                       '-e', f'ansible_python_interpreter={sys.executable}']
            first = subprocess.run(command, env=env, capture_output=True, text=True)
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            self.assertEqual(files['legacy'].read_text(), '[azure]\n' + legacy)
            self.assertEqual(files['modern'].read_text(), samples['modern'])
            self.assertEqual(files['custom'].read_text(), samples['custom'])
            self.assertFalse(files['missing'].exists())
            self.assertEqual(alternate.read_text(), '[azure]\n' + legacy)
            second = subprocess.run(command, env=env, capture_output=True, text=True)
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertRegex(second.stdout, r'changed=0\s')


if __name__ == '__main__':
    unittest.main()
