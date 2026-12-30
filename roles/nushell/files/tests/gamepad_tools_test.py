"""Read-only discovery and staged-command tests using temporary projects.

Run: python3 tests/gamepad_tools_test.py
Real tmux IPC test: GAMEPAD_TEST_REAL_TMUX=1 python3 tests/gamepad_tools_test.py ToolTests.test_real_tmux_discovery
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from gamepad_test import NU, SOURCE, literal


class ToolTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="gamepad-tools-")
        self.base = Path(self.temp.name)
        self.root = self.base / "project 'quoted' $(literal)"
        self.root.mkdir()
        self.child = self.root / "src"
        self.child.mkdir()
        self.env = dict(os.environ, GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null")

    def tearDown(self):
        self.temp.cleanup()

    def nu(self, expression, cwd=None, env=None):
        code = f"source {literal(SOURCE)}; {expression} | to json"
        result = subprocess.run([NU, "-n", "-c", code], cwd=cwd or self.root,
                                env=env or self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.root), *args], env=self.env,
                              text=True, capture_output=True, check=True).stdout

    def repository(self):
        self.git("init", "--initial-branch=main")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "core.hooksPath", "/dev/null")
        self.git("config", "commit.gpgsign", "false")
        (self.root / ".gitignore").write_text("ignored\n")
        (self.root / "old.txt").write_text("original\n")
        self.git("add", ".")
        self.git("commit", "-m", "fixture")

    def stub(self, name, body):
        bindir = self.base / "bin"
        bindir.mkdir(exist_ok=True)
        executable = bindir / name
        executable.write_text(f"#!{sys.executable}\n" + body)
        executable.chmod(0o700)
        return dict(self.env, PATH=str(bindir) + os.pathsep + self.env["PATH"])

    def test_command_quoting_round_trip(self):
        args = ["-c", "import json,sys; print(json.dumps(sys.argv[1:]))",
                "spaces 'quotes' \"double\" $(literal) `backticks`\n中文"]
        command = self.nu(f"menu command python3 {json.dumps(args, ensure_ascii=False)}")
        result = subprocess.run([NU, "-n", "-c", command], env=self.env,
                                text=True, capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout), args[2:])

    def test_menu_namespace_and_history_help_are_available(self):
        names = self.nu('scope commands | get name')
        self.assertIn('menu', names)
        self.assertIn('menu history', names)
        self.assertIn('menu run', names)
        self.assertIn('menu task-start', names)
        self.assertFalse(any(name == 'gamepad' or name.startswith('gamepad ') for name in names))
        help_text = self.nu('help menu history')
        self.assertIn('--global', help_text)

    def test_history_skips_launchers_and_preserves_actual_commands(self):
        launchers = ['menu', 'menu history', 'menu history --global', 'menu run main',
                     'menu run history_here', 'menu run history_all']
        commands = ['print "menu history"', 'menu task-start "print task"', 'menu history-data']
        rows = [{'command': command, 'cwd': str(self.root)} for command in launchers + commands]
        actual = self.nu(json.dumps(rows) + ' | menu history-items --here | get command')
        self.assertEqual(actual, list(reversed(commands)))

    def test_bash_wrapper_preserves_script_output_and_exit_status(self):
        env = dict(self.env, BASH_ENV='/dev/null')
        scripts = [
            'value="中文 \'quoted\'"; printf "%s\\n" "$value" "$(printf substitution)"',
            'printf "one\\ntwo\\n" | grep two > result.txt; cat result.txt',
            'for word in alpha beta; do printf "%s\\n" "$word"; done\n'
            "cat <<'EOF'\n$HOME $(literal) `literal` 'single' \"double\" 中文\nEOF\n",
            'printf stdout; printf stderr >&2; exit 7',
        ]
        for script in scripts:
            with self.subTest(script=script):
                command = self.nu(f'menu bash-command {literal(script)}', env=env)
                self.assertFalse((self.root / 'result.txt').exists())
                actual = subprocess.run([NU, '-n', '-c', command], cwd=self.root,
                                        env=env, text=True, capture_output=True)
                expected = subprocess.run(['bash', '--noprofile', '--norc', '-c', script],
                                          cwd=self.root, env=env, text=True, capture_output=True)
                self.assertEqual((actual.stdout, actual.stderr, actual.returncode),
                                 (expected.stdout, expected.stderr, expected.returncode))
                (self.root / 'result.txt').unlink(missing_ok=True)

    def test_go_command_runs_in_project_root_from_subdirectory(self):
        (self.root / "go.mod").write_text("module example.test/project\n")
        self.assertEqual(self.nu("menu project-root", cwd=self.child), str(self.root))
        items = self.nu(f"menu project-items {literal(self.root)}", cwd=self.child)
        command = next(item["command"] for item in items if item["label"] == "Go：執行本專案")
        env = self.stub("go", "import os,sys,json\nprint(json.dumps({'cwd':os.getcwd(),'args':sys.argv[1:]}))\n")
        result = subprocess.run([NU, "-n", "-c", command], cwd=self.child,
                                env=env, text=True, capture_output=True, check=True)
        self.assertEqual(json.loads(result.stdout), {"cwd": str(self.root), "args": ["run", "."]})

    def test_just_and_make_discovery_does_not_run_recipes(self):
        (self.root / "justfile").write_text("hello:\n    touch UNEXPECTED\n\n[private]\nhidden:\n    touch UNEXPECTED\n")
        (self.root / "Makefile").write_text("build:\n\ttouch UNEXPECTED\n\ntest:\n\ttouch UNEXPECTED\n")
        just = self.nu(f"menu project-tasks {literal(self.root)} just")
        make = self.nu(f"menu project-tasks {literal(self.root)} make")
        self.assertEqual([item["label"] for item in just], ["hello"])
        self.assertEqual([item["label"] for item in make], ["build", "test"])
        self.assertFalse((self.root / "UNEXPECTED").exists())

    def test_nur_discovery_uses_project_nurfile(self):
        (self.root / "nurfile").touch()
        log = self.base / "nur-args.json"
        env = self.stub("nur", f"import sys,json,pathlib,os\nassert sys.argv[1:]==['--list','--quiet'], 'unsupported nur flags'\nassert pathlib.Path('nurfile').is_file()\npathlib.Path({str(log)!r}).write_text(json.dumps({{'args':sys.argv[1:],'cwd':os.getcwd()}}))\nprint('build\\ntest')\n")
        result = self.nu(f"let items = (menu project-tasks {literal(self.root)} nur); {{items: $items, cwd: $env.PWD}}", cwd=self.child, env=env)
        items = result["items"]
        self.assertEqual([item["label"] for item in items], ["build", "test"])
        self.assertEqual(json.loads(log.read_text()), {"args": ["--list", "--quiet"], "cwd": str(self.root)})
        self.assertEqual(result["cwd"], str(self.child))

    def test_real_nur_lists_root_tasks_without_executing_them(self):
        (self.root / "nurfile").write_text(
            'def "nur controller-build" [] { "unexpected" | save TASK_RAN }\n'
            'def "nur controller-test" [] { "unexpected" | save TASK_RAN }\n'
        )
        (self.child / "nurfile").write_text('def "nur child-only" [] {}\n')
        result = self.nu(
            f"let items = (menu project-tasks {literal(self.root)} nur); {{items: $items, cwd: $env.PWD}}",
            cwd=self.child,
        )
        self.assertEqual([item["label"] for item in result["items"]], ["controller-build", "controller-test"])
        self.assertEqual(result["cwd"], str(self.child))
        self.assertFalse((self.root / "TASK_RAN").exists())

    def test_history_status_filters_keep_unknown_only_in_all(self):
        rows = [{"command": "success", "cwd": str(self.root), "exit_status": 0},
                {"command": "failed", "cwd": str(self.root), "exit_status": 1},
                {"command": "interrupted", "cwd": str(self.root), "exit_status": 130},
                {"command": "unknown", "cwd": str(self.root)}]
        fixture = self.base / "history.json"
        fixture.write_text(json.dumps(rows))
        for status, expected in [("all", ["unknown", "interrupted", "failed", "success"]),
                                 ("success", ["success"]), ("failed", ["interrupted", "failed"])]:
            actual = self.nu(f"open {literal(fixture)} | menu history-items --here --status {status} | get command")
            self.assertEqual(actual, expected)

    def test_project_history_preserves_cwd_and_excludes_prefix_sibling(self):
        rows = [{"command": "go run .", "cwd": str(self.child), "exit_status": 0},
                {"command": "go build", "cwd": str(self.root) + "-other", "exit_status": 0}]
        fixture = self.base / "history.json"
        fixture.write_text(json.dumps(rows))
        actual = self.nu(f"open {literal(fixture)} | menu history-items --project {literal(self.root)}")
        self.assertEqual(len(actual), 1)
        self.assertEqual(actual[0]["cwd"], str(self.child))

    def test_context_status_from_subdirectory_and_upstream_counts(self):
        self.repository()

        def actions():
            return {row['label']: row.get('command') for row in self.nu('menu actions', cwd=self.child)}

        self.assertEqual(list(actions()), ['切分支…', '其他工具…'])
        self.git('branch', 'upstream')
        self.git('branch', '--set-upstream-to=upstream')
        for number in range(2):
            self.git('commit', '--allow-empty', '-m', str(number))
        self.assertEqual(actions()['推送（領先 2）'], f'^git "-C" {literal(self.root)} "push"')
        self.git('switch', 'upstream')
        self.git('branch', '--set-upstream-to=main')
        self.assertEqual(actions()['拉取（落後 2）'], f'^git "-C" {literal(self.root)} "pull" "--ff-only"')
        self.git('mv', 'old.txt', 'new.txt')
        (self.root / 'new.txt').write_text('changed')
        (self.root / '.gitignore').write_text('updated')
        before = self.git('status', '--porcelain')
        rows = actions()
        self.assertIn('2 個檔案已修改 → 看差異', rows)
        self.assertIn('1 個檔案已暫存 → 看已暫存的差異', rows)
        self.assertIn('全部加入並提交…', rows)
        self.assertIn('提交已暫存變更…', rows)
        self.assertEqual(before, self.git('status', '--porcelain'))

    @unittest.skipUnless(shutil.which('timeout'), 'requires timeout')
    def test_slow_status_is_skipped_after_one_attempt(self):
        log = self.base / 'calls'
        env = self.stub('git', f"""
import sys, time
from pathlib import Path
if 'status' in sys.argv:
    with open({str(log)!r}, 'a') as stream:
        stream.write('status')
    time.sleep(1)
else:
    print({str(self.root)!r})
""")
        self.assertEqual(self.nu('menu actions', env=env), self.nu('menu more-actions'))
        self.assertEqual(log.read_text(), 'status')

    def test_recommendations_score_repeats_and_keep_unique_variants(self):
        rows = self.nu("""[
            {command: 'outside', cwd: '/elsewhere', exit_status: 0}
            {command: 'make check', cwd: $env.PWD, exit_status: 0}
            {command: 'make check', cwd: $env.PWD, exit_status: 0}
            {command: 'nvim first', cwd: $env.PWD, exit_status: 0}
            {command: 'nvim last', cwd: $env.PWD, exit_status: 0}
            {command: 'ls old', cwd: ($env.PWD | path join src), exit_status: 1}
            {command: 'ls new', cwd: ($env.PWD | path join src), exit_status: 1}
            {command: 'go test ./...', cwd: $env.PWD}
            {command: 'go build', cwd: $env.PWD}
            {command: 'git status -s', cwd: $env.PWD}
            {command: '^git diff', cwd: $env.PWD}
        ] | menu recommendations $env.PWD""")
        self.assertEqual(rows[-1]['action'], 'recommendations')
        self.assertEqual(rows[-1]['ranked'][-1]['group'], 'ls')
        self.assertEqual([r['group'] for r in rows[:-1]],
                         ['git diff', 'git status', 'go build', 'go test', 'nvim', 'make check'])
        self.assertEqual([v['command'] for v in rows[4]['variants']], ['nvim last', 'nvim first'])
        self.assertEqual(len(rows[5]['variants']), 1)
        self.assertIn('常用', rows[5]['label'])

    def test_recommendation_limits_and_ranked_list(self):
        for height, git, recent, frequent in [(23, 0, 3, 1), (24, 0, 4, 2), (39, 3, 4, 2),
                                             (40, 3, 5, 3), (60, 4, 3, 1)]:
            with self.subTest(height=height, git=git):
                rows = self.nu("""1..25 | each {|i| {command: $"tool($i)", cwd: $env.PWD} } | collect {|rows| $rows ++ $rows } | menu recommendations $env.PWD"""
                    + f" --height {height} --git-count {git}")
                home, ranked = rows[:-1], rows[-1]['ranked']
                self.assertEqual(sum('最近' in r['label'] for r in home), recent)
                self.assertEqual(sum('常用' in r['label'] for r in home), frequent)
                self.assertEqual(len(ranked), 20)
                self.assertEqual([r['command'] for r in ranked], [f'tool{i}' for i in range(25, 5, -1)])

    def test_sparse_history_uses_recent_slots_without_redundant_submenu(self):
        rows = self.nu('1..4 | each {|i| {command: $"tool($i)", cwd: $env.PWD} } | menu recommendations $env.PWD --height 20')
        self.assertEqual([r['command'] for r in rows], ['tool4', 'tool3', 'tool2', 'tool1'])

    def test_empty_context_opens_tools_directly(self):
        self.assertEqual(self.nu('menu actions'), self.nu('menu more-actions'))

    def test_git_files_preserve_renames_newlines_and_untracked_paths(self):
        self.repository()
        renamed = 'new "quoted" $(literal).txt'
        untracked = "two\nlines.txt"
        self.git("mv", "old.txt", renamed)
        (self.root / untracked).write_text("untracked")
        (self.root / "ignored").write_text("ignored")
        changed = self.nu(f"menu git-files {literal(self.root)}")
        self.assertEqual(len(changed), 2)
        self.assertTrue(any(renamed in item["label"] for item in changed))
        self.assertTrue(any(untracked in item["label"] for item in changed))
        files = self.nu(f"menu project-files {literal(self.root)}")
        names = {item["label"] for item in files}
        self.assertEqual(names, {".gitignore", renamed, untracked})
        self.assertEqual(self.nu("menu project-root", cwd=self.child), str(self.root))

    def test_git_branch_command_switches_selected_literal_branch(self):
        self.repository()
        branch = "feature/$literal"
        self.git("branch", branch)
        items = self.nu(f"menu git-branches {literal(self.root)}")
        command = next(item["command"] for item in items if item["label"] == branch)
        self.assertEqual(self.git("branch", "--show-current").strip(), "main")
        result = subprocess.run([NU, "-n", "-c", command], env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git("branch", "--show-current").strip(), branch)

    def test_git_root_returns_null_outside_repository_and_finds_parent(self):
        self.assertIsNone(self.nu("menu git-root", cwd=self.child))
        self.repository()
        self.assertEqual(self.nu("menu git-root", cwd=self.child), str(self.root))

    def test_git_worktree_is_recognized_from_subdirectory(self):
        self.repository()
        worktree = self.base / "linked 'worktree'"
        self.git("worktree", "add", "-b", "linked", str(worktree))
        nested = worktree / "nested"
        nested.mkdir()
        self.assertEqual(self.nu("menu git-root", cwd=nested), str(worktree))
        self.assertTrue((worktree / ".git").is_file())
        files = self.nu(f"menu project-files {literal(worktree)}", cwd=nested)
        self.assertIn("old.txt", [item["label"] for item in files])

    def test_all_git_view_commands_execute_against_real_repository(self):
        self.repository()
        (self.root / "old.txt").write_text("changed\n")
        items = self.nu(f"menu git-items {literal(self.root)}", cwd=self.child)
        commands = [item["command"] for item in items if "command" in item]
        self.assertEqual(len(commands), 5)
        for command in commands:
            result = subprocess.run([NU, "-n", "-c", command], cwd=self.child,
                                    env=self.env, text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, f"{command}\n{result.stderr}")

    def test_non_git_project_files_excludes_dependency_directories(self):
        (self.child / "normal.txt").touch()
        for name in [".git", "node_modules", "target", "vendor"]:
            (self.root / name).mkdir()
            (self.root / name / "excluded.txt").touch()
        # .git is not a real repository, so remove it before fallback discovery.
        shutil.rmtree(self.root / ".git")
        files = self.nu(f"menu project-files {literal(self.root)}")
        self.assertEqual([item["label"] for item in files], ["src/normal.txt"])

    def test_tmux_commands_target_ids_and_do_not_execute_on_discovery(self):
        env = self.stub("tmux", "import sys\nassert sys.argv[1]=='list-panes'\nprint('$1\\t@2\\t%3\\tworkspace:0.0 editor')\n")
        env.pop("TMUX", None)
        outside = self.nu("menu tmux-items", env=env)
        self.assertIn("attach-session", outside[0]["command"])
        for target in ["$1", "@2", "%3"]:
            self.assertIn(target, outside[0]["command"])
        inside = self.nu("menu tmux-items", env=dict(env, TMUX="test"))
        self.assertIn("switch-client", inside[0]["command"])
        self.assertIn("new-window", inside[-1]["command"])

    @unittest.skipUnless(os.environ.get("GAMEPAD_TEST_REAL_TMUX"), "requires local Unix socket permission")
    def test_real_tmux_discovery(self):
        env = dict(self.env, TMUX_TMPDIR=str(self.base))
        env.pop("TMUX", None)
        started = subprocess.run(["tmux", "-f", "/dev/null", "new-session", "-d", "-s", "controller-test", "sleep 120"],
                                 env=env, text=True, capture_output=True)
        self.assertEqual(started.returncode, 0, started.stderr)
        try:
            subprocess.run(["tmux", "split-window", "-h", "-t", "controller-test", "sleep 120"], env=env, check=True)
            items = self.nu("menu tmux-items", env=env)
            self.assertEqual(len(items), 3)  # two panes and new session
            self.assertTrue(all("controller-test" in item["label"] for item in items[:2]))
        finally:
            subprocess.run(["tmux", "kill-server"], env=env, capture_output=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)
