"""Read-only discovery and staged-command tests using temporary projects.

Run: python3 tests/gamepad_tools_test.py
Real tmux IPC test: GAMEPAD_TEST_REAL_TMUX=1 python3 tests/gamepad_tools_test.py ToolTests.test_real_tmux_discovery
"""
import json
import os
from pathlib import Path
import shutil
import sqlite3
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
        self.env = dict(os.environ, GAMEPAD_CONFIG_DIR=str(self.base), GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null")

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

        self.assertNotIn('切分支…', actions())
        self.assertIn('Git 工具', actions())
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
        self.assertNotIn('全部加入', rows)
        self.assertNotIn('全部加入並提交…', rows)
        self.assertIn('提交已暫存變更…', rows)
        self.assertEqual(before, self.git('status', '--porcelain'))

    def test_git_root_cache_tracks_directory_and_expires(self):
        (self.root / '.git').touch()  # A linked worktree uses a file.
        log = self.base / 'roots'
        env = self.stub('git', f"""
import os
with open({str(log)!r}, 'a') as stream:
    stream.write(os.getcwd() + '\\n')
print(os.getcwd())
""")
        roots = self.nu("""
            let first = (menu cached-git-root)
            $env.GAMEPAD_ROOT_CACHE.at = (date now) - 299sec
            let second = (menu cached-git-root)
            $env.GAMEPAD_ROOT_CACHE.at = (date now) - 300sec
            let expired = (menu cached-git-root)
            cd src
            [$first $second $expired (menu cached-git-root)]
        """, env=env)
        self.assertEqual(roots, [str(self.root)] * 3 + [str(self.child)])
        self.assertEqual(log.read_text().splitlines(), [str(self.root)] * 2 + [str(self.child)])

    def test_git_root_cache_detects_removed_metadata_and_short_negative_ttl(self):
        self.repository()
        result = self.nu("""
            let initial = (menu cached-git-root)
            mv .git saved-metadata
            let removed = (menu cached-git-root)
            mv saved-metadata .git
            $env.GAMEPAD_ROOT_CACHE.at = (date now) - 9sec
            let negative = (menu cached-git-root)
            $env.GAMEPAD_ROOT_CACHE.at = (date now) - 10sec
            [$initial $removed $negative (menu cached-git-root)]
        """)
        self.assertEqual(result, [str(self.root), None, None, str(self.root)])

    def test_recommendation_cache_tracks_history_edits_and_new_ids(self):
        env = self.global_history([('old', str(self.root), 0)])
        db = sqlite3.connect(env['NU_HISTORY_DATABASE'])
        try:
            db.execute('PRAGMA journal_mode=WAL')
            result = self.nu("""
                let first = (menu actions | get 0.command)
                $env.GAMEPAD_RECOMMENDATION_CACHE.at = (date now) - 59sec
                let at = $env.GAMEPAD_RECOMMENDATION_CACHE.at
                menu actions | ignore
                let reused = $at == $env.GAMEPAD_RECOMMENDATION_CACHE.at
                open $env.NU_HISTORY_DATABASE | query db "UPDATE history SET command_line = 'new'" | ignore
                let updated = (menu actions | get 0.command)
                open $env.NU_HISTORY_DATABASE | query db "INSERT INTO history (command_line,cwd,exit_status) VALUES ('added',?,0)" --params [$env.PWD] | ignore
                let added = (menu actions | get 0.command)
                $env.GAMEPAD_RECOMMENDATION_CACHE.at = (date now) - 60sec
                let expired = $env.GAMEPAD_RECOMMENDATION_CACHE.at
                menu actions | ignore
                [$first $reused $updated $added ($expired != $env.GAMEPAD_RECOMMENDATION_CACHE.at)]
            """, env=env)
        finally:
            db.close()
        self.assertEqual(result, ['old', True, 'new', 'added', True])

    def test_recommendation_cache_tracks_context_and_git_exclusions(self):
        self.repository()
        env = self.global_history([('git diff', str(self.root), 0), ('ls', str(self.child), 0)]
                                  + [('df -h', cwd, 0) for cwd in ['/a', '/b', '/c']])
        result = self.nu("""
            let before = (menu actions | get label)
            'changed' | save -f old.txt
            $env.GAMEPAD_GIT_CACHE.at = (date now) - 3sec
            let changed = (menu actions | get label)
            '[]' | save -f ($env.GAMEPAD_CONFIG_DIR | path join gamepad-global.nuon)
            let local = (menu actions | get label)
            let prefix = (menu actions --prefix 'ls' | get label)
            cd src
            menu actions --prefix 'ls' | ignore
            let moved = $env.GAMEPAD_RECOMMENDATION_CACHE.key.cwd == $env.PWD
            $env.GAMEPAD_RECOMMENDATION_CACHE.key.height = -1
            menu actions --prefix 'ls' | ignore
            [$before $changed $local $prefix $moved ($env.GAMEPAD_RECOMMENDATION_CACHE.key.height != -1)]
        """, env=env)
        before, changed, local, prefix, moved, resized = result
        self.assertIn('git diff  〔最近〕', before)
        self.assertNotIn('git diff  〔最近〕', changed)
        self.assertIn('df -h  〔全域〕', changed)
        self.assertNotIn('df -h  〔全域〕', local)
        self.assertEqual(prefix, ['ls  〔最近〕', '其他工具…'])
        self.assertTrue(moved and resized)

    def test_git_cache_reuses_clean_status_expires_and_respects_project(self):
        log = self.base / 'calls'
        env = self.stub('git', f"""
import os, sys
from pathlib import Path
if 'status' in sys.argv:
    with open({str(log)!r}, 'a') as stream:
        stream.write(os.getcwd() + '\\n')
else:
    print(os.getcwd())
""")
        self.nu("""
            menu actions | ignore
            $env.GAMEPAD_GIT_CACHE.at = (date now) - 2sec
            menu actions --prefix 'git ' | ignore
            $env.GAMEPAD_GIT_CACHE.at = (date now) - 3sec
            menu actions --prefix 'go ' | ignore
            menu actions | ignore
            cd src
            menu actions | ignore
            menu actions | length
        """, env=env)
        self.assertEqual(log.read_text().splitlines(), [str(self.root), str(self.root), str(self.child)])

    def test_failed_status_is_retried_and_cached_actions_still_filter_history(self):
        log = self.base / 'calls'
        env = self.stub('git', f"""
import os, sys
from pathlib import Path
if 'status' in sys.argv:
    log = Path({str(log)!r})
    with log.open('a') as stream:
        stream.write('x')
    if log.read_text() == 'x':
        sys.exit(1)
    print('1 .M tracked')
else:
    print(os.getcwd())
""")
        env['NU_HISTORY_DATABASE'] = self.global_history([
            ('git diff', str(self.root), 0), ('git diff --stat', str(self.root), 0)
        ])['NU_HISTORY_DATABASE']
        first, second, cached = self.nu("""
            let first = (menu actions | get label)
            let second = (menu actions | get label)
            let cached = (menu actions --prefix 'git ' | get label)
            [$first $second $cached]
        """, env=env)
        self.assertEqual(first, ['git diff --stat  〔最近〕 · 2 種參數', '其他工具…'])
        self.assertIn('1 個檔案已修改 → 看差異', second)
        self.assertEqual(cached, ['git diff --stat  〔最近〕', '1 個檔案已修改 → 看差異', '其他工具…'])
        self.assertEqual(log.read_text(), 'xx')

    def test_disabled_history_still_opens_tools(self):
        code = f'source {literal(SOURCE)}; menu actions | get action | to json'
        result = subprocess.run([NU, '-n', '--no-history', '-c', code], cwd=self.root,
                                env=self.env, text=True, capture_output=True, check=True)
        self.assertIn('favorites', json.loads(result.stdout))

    def test_repeated_commands_keep_positions_and_literal_keys(self):
        commands = ['git log', '123', 'tool.name', 'git log', 'tool.name', 'A', 'a']
        rows = self.nu(json.dumps(commands) + ' | each {|cmd| {command: $cmd, cwd: $env.PWD} } '
                       '| menu recommendation-rows $env.PWD | select position group')
        self.assertEqual(rows, [{'position': i, 'group': cmd}
                                for i, cmd in enumerate(reversed(commands))])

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
        self.assertEqual(self.nu('menu actions', env=env), self.nu('menu more-actions', env=env))
        self.assertEqual(log.read_text(), 'status')

    def test_context_tools_hide_missing_binaries_and_empty_project(self):
        tools, commands = self.nu('$env.PATH = []; [(menu more-actions | get action) '
                                  '(menu command-tools | get action)]')
        self.assertEqual(tools, ['favorites', 'history_here', 'directories', 'insert_paths',
                                 'clipboard', 'command_tools', 'ai'])
        self.assertEqual(commands, ['undo', 'clear', 'drafts', 'bash', 'manage'])

    def test_git_context_deduplicates_only_equivalent_commands(self):
        self.repository()
        (self.root / 'old.txt').write_text('updated')
        env = self.global_history([(cmd, str(self.root), 0) for cmd in
                                   ['git diff', '^git diff', 'git diff --stat', 'go test ./...']])
        labels = self.nu("menu actions --prefix 'git ' | get label", env=env)
        self.assertEqual(labels, ['git diff --stat  〔最近〕', '1 個檔案已修改 → 看差異', '其他工具…'])
        self.assertEqual(self.nu("menu actions --prefix 'go' | get label", env=env),
                         ['go test ./...  〔最近〕', '其他工具…'])

    def test_shortcuts_cover_tools_and_stop_after_z(self):
        self.repository()
        (self.root / 'go.mod').touch()
        keys = self.nu('menu shortcuts (menu more-actions --buffer git) tools')
        self.assertEqual(''.join(keys), 'fhspgeditkcna')
        self.assertEqual(len(keys), len(set(keys)))
        ranked = self.nu('menu shortcuts (1..40 | each {|i| {label: $"row ($i)"} }) list')
        self.assertEqual(''.join(ranked), '1234567890abcdefghijklmnopqrstuvwxyz')
        home = self.nu("""let recommendations = (1..11 | each {|i| {label: $"row ($i)"} })
            menu shortcuts ($recommendations | append {shortcut: 'm', action: more}) home""")
        self.assertEqual(''.join(home), '1234567890rm')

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
        ] | menu recommendations $env.PWD --git-count 4""")
        self.assertEqual(rows[-1]['action'], 'recommendations')
        self.assertEqual(rows[-1]['ranked'][-1]['group'], 'ls')
        self.assertEqual([r['group'] for r in rows[:-1]],
                         ['git diff', 'git status', 'go build', 'go test', 'nvim', 'make check'])
        self.assertEqual([v['command'] for v in rows[4]['variants']], ['nvim last', 'nvim first'])
        self.assertEqual(len(rows[5]['variants']), 1)
        self.assertIn('常用', rows[5]['label'])

    def test_shared_templates_filter_and_render_without_personal_settings(self):
        shared = Path(__file__).resolve().parents[1] / 'gamepad-templates-default.nuon'
        shutil.copy(shared, self.base)
        for sub in ('issue-loop', 'pr-loop'):
            prefix = f'tmux-ai {sub} '
            rendered = self.nu(f'menu actions --prefix "{prefix}" | where action == matching_templates '
                               '| get 0.templates | each {|t| menu render-template $t {ids: "12 34"} }')
            self.assertEqual(rendered, [prefix + '12 34' + suffix for suffix in
                                        ('', ' --generic-prompts --wait-ci', ' --observe')])
        self.assertEqual(self.nu('menu configured-templates | where command =~ "^git " '
                                 '| each {|t| menu render-template $t {count: "10", file: "a b"} }'),
                         ['git log --oneline -n "10"', 'git diff -- "a b"'])

    def test_personal_templates_override_shared_by_command_or_label(self):
        shared = Path(__file__).resolve().parents[1] / 'gamepad-templates-default.nuon'
        shutil.copy(shared, self.base)
        personal = self.base / 'gamepad-templates.nuon'
        personal.write_text('invalid [')
        defaults = self.nu('menu configured-templates')
        self.assertEqual(len(defaults), 8)
        custom = [dict(defaults[0], label='Custom'), dict(defaults[1], command='custom {{ids}}')]
        personal.write_text(json.dumps(custom, ensure_ascii=False))
        self.assertEqual(self.nu('menu configured-templates'), custom + defaults[2:])
        self.assertEqual(self.nu('menu template-items | first 8'), custom + defaults[2:])

    def test_next_commands_rank_exact_variants_and_share_home_slots(self):
        commands = ['make check', 'make check', 'pwd', 'pwd', 'ls', 'ls',
                    'git status', 'git diff --stat'] + [
                        'git status -s', 'git diff --stat', 'git status', 'go test ./...',
                        'git status', 'go build', 'date', 'hostname', 'whoami'] * 2
        commands += ['git diff --cached', '^git status']
        rows = self.nu(json.dumps(commands) + ' | each {|c| {command: $c, cwd: $env.PWD} }'
                       ' | menu recommendations $env.PWD')
        home = [r for r in rows if 'command' in r]
        self.assertEqual([r['command'] for r in home[:2]], ['git diff --stat', 'go build'])
        self.assertEqual([v['command'] for v in home[0]['variants']],
                         ['git diff --cached', 'git diff --stat'])
        self.assertEqual(len({r['group'] for r in home}), 8)
        for label, expected in [('下一步', 2), ('最近', 3), ('常用', 3)]:
            self.assertEqual(sum(label in r['label'] for r in home), expected)

    def test_next_commands_require_repeated_valid_transitions(self):
        db_path = self.base / 'history.sqlite3'
        env = dict(self.env, NU_HISTORY_DATABASE=str(db_path))
        here = str(self.root)
        with sqlite3.connect(db_path) as db:
            db.execute('CREATE TABLE history (id INTEGER PRIMARY KEY, command_line TEXT, '
                       'cwd TEXT, session_id INTEGER, exit_status INTEGER)')
            db.executemany('INSERT INTO history VALUES (NULL, ?, ?, ?, ?)', [
                ('git status', here, 1, 0), ('git diff', here, 1, 0),
                ('git status', here, 1, 0), ('git diff', here, 2, 0),
                ('git status', here, 2, 0), ('git diff', here, 2, 1),
                ('git status', here, 2, 0), ('pwd', '/elsewhere', 2, 0),
                ('git diff', here, 2, 0), ('git status', here, 2, 0),
                ('git status', here, 2, 0), ('git status', here, 2, 0),
            ])
        db.close()
        self.assertFalse(any('下一步' in r['label'] for r in self.nu('menu actions', env=env)))

    def global_history(self, rows):
        (self.base / 'gamepad-global.nuon').write_text(json.dumps(
            ['df -h', 'docker ps', 'pwd', 'git status', 'git diff', 'git diff --stat', 'git branch', 'ps']))
        path = self.base / 'global.sqlite3'
        with sqlite3.connect(path) as db:
            db.execute('CREATE TABLE history (id INTEGER PRIMARY KEY, command_line TEXT, '
                       'cwd TEXT, exit_status INTEGER)')
            db.executemany('INSERT INTO history VALUES (NULL, ?, ?, ?)', rows)
        db.close()
        return dict(self.env, NU_HISTORY_DATABASE=str(path))

    def test_global_recommendations_require_portable_successes_in_three_directories(self):
        commands = ['df -h', 'docker ps', 'pwd', 'git status', 'git diff', 'git branch',
                    'git diff /private/file', 'ls /tmp', 'df -h; rm -rf x', 'git push',
                    'curl -H "Authorization: Bearer private"', 'docker ps | save file']
        rows = [(cmd, cwd, 0) for cmd in commands for cwd in ['/a', '/b', '/c']]
        rows += [('ps', '/a', 0)] * 5 + [('ps', '/b', 0), ('ps', '/c', 1), ('df -h', '/a', 0)]
        env = self.global_history(rows)
        items = self.nu('menu actions | where label =~ 全域 | get command', env=env)
        self.assertEqual(items, ['df -h', 'git branch', 'git diff', 'pwd', 'docker ps'])

    def test_prefix_filters_before_limit_and_before_global_grouping(self):
        rows = [('git diff --cached', str(self.root), 0)] + [('unrelated', str(self.root), 0)] * 501
        rows += [(cmd, cwd, 0) for cmd in ['git diff --stat', 'git diff', 'df -h', 'git diff private']
                 for cwd in ['/a', '/b', '/c']]
        env = self.global_history(rows)
        results = self.nu("""
            let narrow = (menu actions --prefix 'git diff --' | get label)
            let wide = (menu actions --prefix 'git diff' | get label)
            [$narrow $wide]
        """, env=env)
        self.assertEqual(results[0], ['git diff --cached  〔最近〕', 'git diff --stat  〔全域〕', '其他工具…'])
        self.assertEqual(results[1], ['git diff --cached  〔最近〕', 'git diff  〔全域〕',
                                     'git diff --stat  〔全域〕', '其他工具…'])

    def test_prefix_native_rows_are_literal_and_more_contains_only_matches(self):
        rows = self.nu("""1..13 | each {|i| {command: $"  cmd [%_] ($i)", cwd: $env.PWD} }
            | append {command: 'cmd other', cwd: $env.PWD}
            | menu recommendations $env.PWD --prefix 'cmd [%_]'""")
        self.assertEqual(len(rows[:-1]), 8)
        self.assertEqual(len(rows[-1]['ranked']), 13)
        self.assertTrue(all(r['command'].startswith('  cmd [%_]') for r in rows[-1]['ranked']))

    def test_global_slots_keep_local_variants_and_next_commands(self):
        rows = [(cmd, cwd, 0) for cmd in ['df -h', 'docker ps', 'git diff']
                for cwd in ['/a', '/b', '/c']]
        cmds = ['a', 'b', 'a', 'b', 'c', 'd', 'e', 'f', 'git diff --cached', 'status', 'build',
                'status', 'check', 'status', 'build', 'status', 'check', 'status']
        env = self.global_history(rows + [(cmd, str(self.root), 0) for cmd in cmds])
        labels = self.nu('let g = (menu global-commands); shell history-rows --here --recommendations '
                         '| menu recommendations $env.PWD --global-items $g | get label', env=env)
        self.assertEqual(sum('下一步' in label for label in labels), 2)
        self.assertFalse(any('全域' in label for label in labels))
        self.assertEqual(len(labels), 9)
        self.assertIn('更多推薦…', labels)

    def test_global_only_fills_remaining_capacity(self):
        env = self.global_history([(cmd, cwd, 0) for cmd in ['df -h', 'docker ps', 'pwd', 'ps']
                                   for cwd in ['/a', '/b', '/c']])
        for local, expected in [(1, 4), (7, 1), (8, 0)]:
            labels = self.nu(f'let g = (menu global-commands); 1..{local} | each {{|n| '
                             '{command: $"local($n)", cwd: $env.PWD} } '
                             '| menu recommendations $env.PWD --global-items $g | get label', env=env)
            self.assertEqual(sum('全域' in label for label in labels), expected)
            self.assertEqual(len(labels), local + expected)

    def test_global_settings_are_live_exact_and_fail_closed(self):
        env = self.global_history([(cmd, cwd, 0) for cmd in ['tool', 'tool --private']
                                   for cwd in ['/a', '/b', '/c']])
        result = self.nu("""
            let file = ($env.GAMEPAD_CONFIG_DIR | path join gamepad-global.nuon)
            '[tool]' | save -f $file
            let initial = (menu global-commands | get command)
            '[broken' | save -f $file
            let invalid = (menu global-commands)
            rm $file
            [$initial $invalid (menu global-commands)]
        """, env=env)
        self.assertEqual(result, [['tool'], [], []])

    def test_frequent_long_variant_uses_final_slot_and_preserves_more(self):
        commands = ['tool --popular', 'tool --popular', 'tool --other', 'tool --bad', 'tool --bad',
                    'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'tool --latest']
        rows = self.nu(json.dumps(commands) + ' | each {|x| {command: $x, cwd: $env.PWD, '
                       'exit_status: (if $x == "tool --bad" { 1 } else { 0 })} } | menu recommendations $env.PWD')
        self.assertEqual(rows[0]['command'], 'tool --latest')
        self.assertEqual(rows[7]['label'], 'tool --popular  〔常用參數〕')
        self.assertEqual(rows[8]['action'], 'recommendations')
        self.assertEqual(len({row['command'] for row in rows[:8]}), 8)

    def test_next_commands_discount_old_transitions_and_suppress_weak_predictions(self):
        pairs = [('run --old', 300)] * 4 + [('run --new', 0)] * 2
        rows = self.nu('let now = ((date now | into int) // 1000000); ' + json.dumps(pairs) +
                       ' | each {|pair| ["run" $pair.0] | each {|x| {command: $x, cwd: $env.PWD, '
                       'started_ms: ($now - $pair.1 * 86400000)} } } | flatten '
                       '| append {command: "run", cwd: $env.PWD} | menu recommendations $env.PWD')
        self.assertEqual(rows[0]['command'], 'run --new')
        self.assertIn('下一步', rows[0]['label'])
        cmds = ['run', 'rare'] * 2 + ['run'] * 18
        labels = self.nu(json.dumps(cmds) + ' | each {|x| {command: $x, cwd: $env.PWD} } '
                         '| menu recommendations $env.PWD | get label')
        self.assertFalse(any('下一步' in label for label in labels))

    def test_next_commands_include_exactly_fifteen_percent(self):
        # Equal weights for three matches out of 20 or 21 transitions.
        for total in (20, 21):
            cmds = ['run', 'rare'] * 3 + ['run'] * (total - 2)
            labels = self.nu('let stamp = ((date now | into int) // 1000000 + 60000); '
                             + json.dumps(cmds) + ' | each {|x| {command: $x, cwd: $env.PWD, '
                             'started_ms: $stamp} } | menu recommendations $env.PWD | get label')
            self.assertEqual(any('下一步' in label for label in labels), total == 20)

    def test_global_cache_expires_and_query_limits_before_filtering(self):
        rows = [('df -h', cwd, 0) for cwd in ['/a', '/b', '/c']]
        rows += [('failed', '/a', 1)] * 2000
        env = self.global_history(rows)
        result = self.nu("""
            let before = (menu global-commands)
            open $env.NU_HISTORY_DATABASE | query db "DELETE FROM history WHERE exit_status = 1" | ignore
            let cached = (menu global-commands)
            $env.GAMEPAD_GLOBAL_CACHE.at = (date now) - 31sec
            let refreshed = (menu global-commands | get command)
            [$before $cached $refreshed]
        """, env=env)
        self.assertEqual(result, [[], [], ['df -h']])

    def test_recommendation_limits_and_ranked_list(self):
        for height, git, recent, frequent in [(23, 0, 3, 1), (24, 0, 5, 3), (39, 3, 5, 3),
                                             (40, 3, 6, 4), (60, 4, 4, 2)]:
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
