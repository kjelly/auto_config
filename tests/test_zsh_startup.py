"""Exercise Zsh startup without touching the user's shell or history."""
import json
import os
from pathlib import Path
import shutil
import shlex
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
ZSH = shutil.which('zsh')
ANSIBLE = shutil.which('ansible-playbook')
TEMPLATE = ROOT / 'roles/zsh/templates/zshrc'


@unittest.skipUnless(ZSH, 'requires Zsh')
class ZshStartupTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        self.bin = self.home / 'bin'
        self.bin.mkdir()
        self.config = self.home / 'settings.zsh'
        self.config.write_text(TEMPLATE.read_text().replace(
            '{{ ZSH_EXTRA_PATH | quote }}', shlex.quote(str(self.bin))))
        # Avoid external compinit dependencies in the isolated PATH.
        omz = self.home / '.oh-my-zsh'
        omz.mkdir()
        (omz / 'oh-my-zsh.sh').write_text('function compdef { :; }\n')
        self.env = dict(os.environ, HOME=str(self.home), PATH=str(self.bin),
                        ZDOTDIR=str(self.home), ZSH=str(omz),
                        XDG_CONFIG_HOME=str(self.home / '.config'),
                        XDG_DATA_HOME=str(self.home / '.local/share'),
                        XDG_CACHE_HOME=str(self.home / '.cache'))

    def run_zsh(self, code):
        result = subprocess.run([ZSH, '-d', '-f', '-i', '-c',
                                 f'source {self.config}; {code}'],
                                env=self.env, capture_output=True, text=True,
                                timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, '')
        return result.stdout

    def stub(self, name, body):
        path = self.bin / name
        path.write_text(f'#!{sys.executable}\n' + body)
        path.chmod(0o755)

    def test_optional_tools_missing_and_reload_keeps_personal_overrides(self):
        (self.home / '.local_zshrc').write_text(
            '(( personal_loads += 1 ))\nEDITOR=personal-editor\n')
        output = self.run_zsh(f'source {self.config}; '
                             'print -r -- "$EDITOR:$personal_loads"; '
                             '[[ -o incappendhistory && ! -o sharehistory ]]')
        self.assertEqual(output, 'personal-editor:1\n')

    def test_vim_fallback_preserves_arguments_without_recursion(self):
        self.stub('vim', 'import sys, json\nprint(json.dumps(sys.argv[1:]))\n')
        output = self.run_zsh('vim "a b" "*.txt" -- -file')
        self.assertEqual(json.loads(output), ['a b', '*.txt', '--', '-file'])

    def test_nvim_used_when_nvr_missing_even_inside_vim(self):
        self.stub('nvim', 'import sys, json\nprint(json.dumps(sys.argv[1:]))\n')
        self.env['IN_VIM'] = '1'
        self.assertEqual(json.loads(self.run_zsh('vim "a b"')), ['a b'])

    def test_modern_fzf_registers_widgets(self):
        self.stub('fzf', 'print("function fzf-history-widget { :; }; "\n'
                         '      "zle -N fzf-history-widget; "\n'
                         '      "bindkey \'^R\' fzf-history-widget")\n')
        self.assertIn('fzf-history-widget', self.run_zsh("bindkey '^R'"))

    def test_legacy_fzf_registers_widgets(self):
        self.stub('fzf', 'raise SystemExit(2)\n')
        script = self.home / '.fzf/shell/key-bindings.zsh'
        script.parent.mkdir(parents=True)
        script.write_text("function fzf-history-widget { :; }\n"
                          "zle -N fzf-history-widget\n"
                          "bindkey '^R' fzf-history-widget\n")
        self.assertIn('fzf-history-widget', self.run_zsh("bindkey '^R'"))

    def test_cancelled_workspace_preserves_current_directory(self):
        self.stub('workspace', 'raise SystemExit(1)\n')
        self.run_zsh('function zle { :; }; before=$PWD; '
                     'workspace-widget; [[ $PWD == "$before" ]]')

    def test_external_editor_binding_and_autoload(self):
        self.assertIn('edit-command-line', self.run_zsh(
            "bindkey '^X^E'; (( ${+functions[edit-command-line]} ))"))

    def test_zmv_preview_rename_and_collision(self):
        (self.bin / 'mv').symlink_to(shutil.which('mv'))
        original = self.home / 'photo one.jpeg'
        original.write_text('image')
        self.run_zsh(f'cd {shlex.quote(str(self.home))}; '
                     "zmv -n '(*).jpeg' '$1.jpg'")
        self.assertTrue(original.exists())
        renamed = self.home / 'photo one.jpg'
        self.assertFalse(renamed.exists())
        self.run_zsh(f'cd {shlex.quote(str(self.home))}; '
                     "zmv '(*).jpeg' '$1.jpg'")
        self.assertFalse(original.exists())
        self.assertEqual(renamed.read_text(), 'image')
        original.write_text('second image')
        self.run_zsh(f'cd {shlex.quote(str(self.home))}; '
                     "if zmv '(*).jpeg' '$1.jpg' 2>/dev/null; then exit 1; fi")
        self.assertEqual(original.read_text(), 'second image')
        self.assertEqual(renamed.read_text(), 'image')

    def test_documented_globs_filter_type_age_and_sort_size(self):
        fixtures = self.home / 'glob'
        fixtures.mkdir()
        (fixtures / 'small.log').write_text('x')
        (fixtures / 'large.log').write_text('xxx')
        old = fixtures / 'old.log'
        old.write_text('xx')
        os.utime(old, (0, 0))
        (fixtures / 'directory.log').mkdir()
        output = self.run_zsh(f'cd {shlex.quote(str(fixtures))}; '
                              'print -rl -- **/*.log(.m-7); '
                              'print -rl -- *(.OL[1,2])')
        self.assertEqual(output.splitlines(),
                         ['large.log', 'small.log', 'large.log', 'old.log'])

    def test_fzf_tab_loads_after_fzf_and_before_highlighting(self):
        self.stub('fzf', 'print("typeset -g fzf_ready=1")\n')
        plugin = self.home / '.local/share/zsh/plugins/fzf-tab/fzf-tab.plugin.zsh'
        plugin.parent.mkdir(parents=True)
        plugin.write_text('[[ $fzf_ready == 1 ]] || return 1\n'
                          'typeset -g tab_ready=1\n'
                          'function fzf-tab-complete { :; }\n'
                          'zle -N fzf-tab-complete\n'
                          "bindkey '^I' fzf-tab-complete\n")
        highlighting = self.home / '.oh-my-zsh/custom/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh'
        highlighting.parent.mkdir(parents=True)
        highlighting.write_text('[[ $tab_ready == 1 ]] || return 1\n'
                                'typeset -g highlight_ready=1\n')
        output = self.run_zsh("[[ $highlight_ready == 1 ]] || exit 1; "
                              "zstyle -L ':completion:*' menu; bindkey '^I'")
        self.assertIn('menu no', output)
        self.assertIn('fzf-tab-complete', output)


@unittest.skipUnless(ANSIBLE and ZSH, 'requires Ansible and Zsh')
class ZshDeploymentTest(unittest.TestCase):
    def test_deployment_preserves_startup_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            role = base / 'roles/fixture'
            (role / 'tasks').mkdir(parents=True)
            (role / 'templates').mkdir()
            shutil.copyfile(ROOT / 'roles/zsh/tasks/config.yml', role / 'tasks/main.yml')
            shutil.copyfile(TEMPLATE, role / 'templates/zshrc')
            home = base / 'home'
            home.mkdir()
            startup = home / '.zshrc'
            startup.write_text('# personal configuration\nexport PERSONAL=retained\n')
            play = base / 'play.json'
            play.write_text(json.dumps([{
                'hosts': 'localhost', 'gather_facts': False,
                'vars': {'ansible_env': {'HOME': str(home)}, 'ZSH_EXTRA_PATH': ''},
                'roles': ['fixture'],
            }]))
            env = dict(os.environ, ANSIBLE_LOCAL_TEMP=str(base / 'ansible'),
                       ANSIBLE_REMOTE_TEMP=str(base / 'remote'))
            for run in range(2):
                result = subprocess.run([ANSIBLE, '-i', 'localhost,', '-c', 'local', str(play)],
                                        env=env, capture_output=True, text=True, timeout=60)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                if run == 1:
                    self.assertIn('changed=0', result.stdout)
            self.assertTrue(startup.read_text().startswith(
                '# personal configuration\nexport PERSONAL=retained\n'))
            self.assertEqual(startup.read_text().count('# BEGIN ANSIBLE MANAGED ZSH'), 1)
            self.assertTrue((home / '.config/zsh/auto_config.zsh').is_file())
