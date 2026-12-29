"""Exercise go-update against a local origin without installing binaries."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


@unittest.skipUnless(all(shutil.which(tool) for tool in ('nu', 'git', 'go')), 'requires Nu, Git and Go')
class GoUpdateTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name) / 'repo'
        self.repo.mkdir()
        config = (Path(__file__).resolve().parents[1] / 'config.nu').read_text()
        start = config.index('def go-update [')
        self.command = config[start:config.index('\n}', start) + 2]
        self.git('init', '-q', '-b', 'main')
        self.git('remote', 'add', 'origin', str(self.repo))
        (self.repo / 'go.mod').write_text('module example.com/widget/v12\n')

    def git(self, *args):
        return subprocess.check_output(
            ['git', '-c', 'user.name=Test', '-c', 'user.email=test@example.org', *args],
            cwd=self.repo, text=True)

    def plan(self, *targets):
        for target in targets:
            directory = self.repo / target
            directory.mkdir(parents=True, exist_ok=True)
            (directory / 'main.go').write_text('package main\nfunc main() {}\n')
        self.git('add', '.')
        self.git('commit', '-qm', 'fixture', '--no-gpg-sign')
        result = subprocess.run(
            ['nu', '-n', '-c', self.command + '\ngo-update --dry-run | to json'],
            cwd=self.repo, env=dict(os.environ, TMPDIR=str(self.repo.parent), GOFLAGS='-p=2', GOPROXY='off'),
            capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git('worktree', 'list', '--porcelain').count('worktree '), 1)
        return json.loads(result.stdout)

    def test_versioned_root_command(self):
        plan = self.plan('.')
        self.assertEqual(Path(plan['path']).name, 'widget')
        self.assertFalse(plan['installed'])

    def test_versioned_module_selects_matching_command(self):
        self.assertEqual(self.plan('cmd/widget', 'cmd/other')['target'], './cmd/widget')
