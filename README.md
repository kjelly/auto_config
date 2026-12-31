# auto_config

The goal of the project is that make me life easy. All of configurations
is managed by Ansible. We don't need to modify configurations manually.

## How to use

```
$ git clone https://github.com/kjelly/auto_config
$ cd auto_config
$ ./install-deb-dependency.sh # for ubuntu 16.04. It's needed only once.
$ cp playbook/playbook-full.yml pc.yml
$ # modify pc.yml
$ sudo ls # It's needed for installing softwares.
$ ./nrun.py -p pc.yml -a deploy # install softwares and generate configurations for them
$ ./nrun.py -p pc.yml -a config # generate configurations only
```

Use `nrun.py -r vim fish -a config` to select roles directly, or
`nrun.py --playbook pc.yml -a config` to use an existing playbook. `--role` and
`--playbook` are mutually exclusive. `./nrun.py --help` shows grouped options,
defaults and examples; `./nrun.py --list-roles` lists local roles from the
repository and configured role paths. Similar unknown role names produce a
suggestion; Ansible still resolves roles, including collection roles.

Use `--` to forward Ansible arguments without wrapper interpretation:

```bash
./nrun.py -r vim fish -- --check --diff
./nrun.py -p pc.yml -- -e '{"developer_packages_optional_tools": ["sbt", "vifm"]}'
```

Forwarding extra arguments without `--` remains supported. Options after `--`
belong entirely to Ansible, including `--user` and `--inventory`; put wrapper
options before it. Wrapper `--user` sets the Ansible connection user.
`--sudo-user USER` runs the controller under `sudo -u USER` independently:

```bash
./nrun.py -r vim --user ubuntu --sudo-user root -- --become --ask-become-pass
```

Target privilege escalation is controlled by Ansible's `--become` options.
Legacy `--sudo` retains controller sudo as the resolved connection user and
prints a migration hint; it cannot be combined with `--sudo-user`.

Role mode defaults to `programming=true`; add `--no-programming` (or the Ansible
argument `-e programming=false`) to match the mini playbook. `--programming` and
`--no-programming` apply only to role mode. Playbook mode preserves the file's
variables, roles and tasks.
Piped JSON settings remain supported, for example
`printf '%s' '{"programming": false}' | ./nrun.py -r vim`.
Accepted JSON keys are `user`, `action`, `inventory`, `roles`, `programming`,
`host`, and the legacy targeting fields `group` and `remote_host`. Unknown keys
and invalid types are rejected. Settings use this precedence:
defaults < stdin JSON < explicitly supplied wrapper options. This changes the
old behavior where stdin could override explicit CLI arguments. In particular,
`-r` overrides JSON `roles`, and `--host` overrides JSON `group`/`remote_host`.
Without `--host`, legacy `group`/`remote_host` override the values derived from
the resolved `host`. JSON `programming` affects only generated role playbooks.
Ansible `-e` arguments are appended last and override wrapper variables and
playbook variables according to Ansible's precedence rules.

`./nrun.py -r vim --print-command` previews the command and generated playbook
without invoking Ansible or sudo or creating temporary files. Its command uses
`<generated-playbook>` as a placeholder; it is a preview, not a reusable script.
For an existing playbook, the preview shows the command referencing that file.
Run from the repository root so Ansible finds its configuration and roles.

With the default inventory, `--host ubuntu26` adds `ubuntu26` to the `remote`
group through a temporary inventory source. Task output and PLAY RECAP show
`ubuntu26`, and SSH still resolves that alias through your SSH configuration.
The repository inventory remains loaded for its group/host variables. Generated
inventory files are removed after execution and shown by `--print-command`.
Custom `-i/--inventory` sources are used as supplied; their inventory host names
determine the names displayed by Ansible.

`run.py -p ...` remains a compatibility entry point using the same runner, with
its historical `-vvvv` default. Both entry points return Ansible's exit status,
preserve argument boundaries, and clean generated playbooks after execution.

## init nvim
```
curl https://raw.githubusercontent.com/kjelly/auto_config/master/scripts/init_nvim.sh | bash &&
nu -c (http get https://raw.githubusercontent.com/kjelly/auto_config/master/scripts/init_nvimrc.nu)
```


## Developer and desktop tools

`developer-packages` owns build/Python dependencies and the shared CLI tools
Starship, zoxide, carapace, bat, fd, and Oh My Posh. Python development dependencies and
virtualenvwrapper use distribution packages rather than system-wide pip installs.
Fish, Zsh, and Nushell roles own their shell initialization. Nushell defaults to
Starship; select `nushell_prompt: oh-my-posh` explicitly to use Oh My Posh.
Missing Starship does not implicitly activate Oh My Posh.

In Nushell, Esc considers the latest 500 commands from the Git project or
current directory. Local commands fill the menu first. A frequently reused
argument variant of at least 12 characters can take the final slot. With space
available, up to two variants appear, one per program. Use Right to see the rest.

`下一步` predicts a different command, including another argument combination
of the same program. It requires at least two observations and a 15% share of
the weighted transitions from the current group. A month-old observation has
half the weight of a new one. Older databases use 100 entries instead of a month.

Within one shell, Esc reuses the last SQLite recommendation list for up to
60 seconds. A different directory, Git root, prefix, terminal height, Git
action list or set of global suggestions causes a fresh ranking. The menu
checks the latest history ID and the size and modification time of the
database and its write-ahead log. Text history bypasses this cache.
Templates are still read on each opening.

Ansible and the standalone Nushell initializer update
`gamepad-templates-default.nuon` in `$nu.default-config-dir`. It includes Git log
and file diff templates, plus `tmux-ai issue-loop` and `tmux-ai pr-loop`.
Type `tmux-ai pr-loop `, press Esc and then `t`. Choose the plain command,
`--generic-prompts --wait-ci` or `--observe`, then enter one or more positive
IDs separated by spaces. For example, entering `12 34` in the plain template
stages `tmux-ai pr-loop 12 34` for review.

Two optional NUON files live under `$nu.default-config-dir`. Keep both local.
The role leaves them untouched. They are read as data when opening the menu.

- `gamepad-global.nuon` contains a list of exact command strings. With SQLite,
  `全域` fills spare slots with listed commands that succeeded in at least three
  directories among the latest 2,000 entries. The 30-second cache checks for
  changes to the list. Without a valid list, global suggestions are disabled.
- `gamepad-templates.nuon` contains a list of records with `label`, `command`
  and `parameters`, using the same format as parameterized favorites.
  The `numbers` field accepts positive integers separated by spaces. Enter them
  at the keyboard prompt or select digits with the controller. When a typed
  prefix or visible command matches a personal or shared template, `t` on the
  home menu opens the matching templates. Personal entries take precedence
  over shared entries with the same command string or label.

Selecting a command fills the line for review. Press Enter again to run it.

Type a prefix before pressing Esc to filter both local and global suggestions.
The menu matches the text to the left of the cursor literally, ignoring leading
whitespace. For example, `git ` excludes `gitk`. SQLite returns the latest 500
matching local entries. Each argument combination gets its own row. Esc cancels
without changing the input or cursor. An empty prefix keeps the usual ranking.

With fzf, press the key shown in brackets to select a row directly. The Esc
menu numbers recommendations from `1` to `9`, then `0`. More recommendations
uses the next number or `r` when all ten are taken. Press `m` for other tools,
then `f` for favorites, `h` for history, `g` for Git or `a` for the AI assistant.
The full recommendation list and argument variants continue with `a` through
`z` after `0`. Arrow keys, Tab and Enter still work throughout. Search fields
keep letters and digits for typing. Without fzf, use the native list controls.

The tools menu contains up to 13 entries. It hides Git outside a repository,
tmux and nvim actions when the executables are absent, and snippets when the
command line is blank. Project tools appear for supported task files or a
matching project command among the latest 500 project history entries.
An empty command line or a Git prefix shows relevant Git status actions on the
home screen. The menu reads Git status and prepares history in parallel.
The menu remembers the Git root for up to five minutes. Changing directories
or removing the root's `.git` file or directory triggers a fresh lookup.
Outside a repository, the menu checks again after ten seconds.
A successful status check is reused for up to three seconds in the same Git
worktree, so a recent change may take three seconds to appear. Failed checks are
retried on the next relevant opening. Equivalent history suggestions are
omitted. Switch branches under Git tools. When no recommendations, templates
or Git actions match, Esc opens the tools menu directly, even with a prefix.

| Tools menu | Keyboard and controller navigation |
| --- | --- |
| `f` Favorites | Choose a saved command or parameterized favorite directly. `r` opens personal, shared and built-in templates, `a` saves the current line and `x` opens removal. |
| `h` History | Use Ctrl-P to filter by program. With a controller, press Left while already in local history. The native list has an explicit program filter. |
| `n` Command line | `u` undoes, `x` clears, `e` edits in nvim, `s` opens drafts, `b` prepares a Bash command and `m` opens cursor and text editing. |

All submenu actions are also selectable with the direction keys and Enter.
Use Backspace to return from a plain menu, or select Back in the native list.

Optional tools are selected in playbook variables (none are enabled by default):

```yaml
vars:
  developer_packages_optional_tools: [sbt, micro, vifm]
  developer_packages_install_flutter: false
```

The full playbook keeps sbt and vifm enabled. `developer_packages_install_flutter`
defaults to `true`; the old `developer_packages_install_legacy_runtimes` flag is
accepted as a fallback for Flutter only.

Node.js and Go are not installed by this repository. mise is available for
project-local tools: maintain a project's `mise.toml`, then use `mise install`
and `mise exec -- <command>` inside that project. No global Node/Go version
configuration is created. Bash, Zsh, Fish, and Nushell activate mise for project
switching, preserving GOPATH, GOBIN, and existing cache locations. Fish uses
Starship for its prompt and does not compile Go helpers.

`desktop-packages` owns xbindkeys, Xmodmap, and the Python 3 key helper. Configure
`desktop_caps_option` (default `ctrl:nocaps`) to select the Caps mapping. The
persistent keyboard setting preserves other XKB options and applies on the next
session; deployment does not change the current display's keymap.

## Zsh interaction

Zsh uses Starship, zoxide (`z`/`zi`), carapace, fzf and direnv when available.
Oh My Zsh supplies Git/Docker helpers; autosuggestions and highlighting load after
custom widgets. Without Oh My Zsh, native completion remains available.
`Ctrl-R` searches history, `Ctrl-T` selects files and `Alt-C` selects directories
through fzf. `Ctrl-P`/`Ctrl-N` search history by prefix; `Alt-O`/`Alt-Q` (also
`Ctrl-O`) select a workspace using `workspace -p`. Editing defaults to Emacs keys.
History saves immediately while navigation stays local to each terminal.

Run `./nrun.py -r zsh -a config` to update configuration without installing tools.
Managed settings live in `~/.config/zsh/auto_config.zsh`; the loader preserves
content outside its block in `~/.zshrc`. Put personal overrides in
`~/.local_zshrc`, loaded after the shared settings. Restart Zsh after deployment.
For installations using the historical full-file template, back up `.zshrc` and
remove its old managed initialization while retaining personal additions, to
avoid loading Oh My Zsh, fzf or mise twice.

The install/deploy action also installs a pinned fzf-tab plugin. When fzf and
the plugin are available, Tab opens a searchable completion menu (including
carapace completions); completing `cd` previews directory contents. Config-only
runs do not download plugins and keep native completion if fzf-tab is missing.
`Ctrl-X Ctrl-E` opens the current command in `$VISUAL`/`$EDITOR` (Neovim by
default), then returns it to the prompt for review and execution.

`zmv` is autoloaded for batch renaming. Preview before applying:

```zsh
zmv -n '(*).jpeg' '$1.jpg' # preview
zmv '(*).jpeg' '$1.jpg'    # rename
```

Native glob qualifiers work without another plugin. These examples assume
matching files exist; Zsh reports an error for an unmatched pattern:

```zsh
print -rl -- **/*.log(.m-7) # regular log files modified less than seven days ago
ls -lhS -- *(.OL[1,10])    # ten largest regular files in the current directory
```

## Repository utilities

- `just vim-config` runs the Vim role's configuration-only `simple` action.
- `nu scripts/setup-k9s-eink.nu` selects the transparent k9s skin while preserving
  other configuration keys. It uses `$XDG_CONFIG_HOME/k9s` (default
  `~/.config/k9s`); `--config-dir <directory>` overrides that directory.
- `nu find-big-dir.nu <directory>` lists immediate subdirectories, including
  hidden ones, by allocated disk size. It requires GNU `du`, never invokes sudo,
  and reports unreadable entries in the `error` column. Each traversal stays on
  its starting filesystem.
- `nvim --startuptime startup.log` produces a timing log;
  `just vim-startup startup.log` sorts sourced scripts by their **self** time,
  retaining full filenames. `show-clock.py` also accepts stdin.

For an Ansible JSON report, use the `ansible.posix.json` callback (requires the
`ansible.posix` collection), then inspect it through the Justfile workflow:

```bash
ANSIBLE_STDOUT_CALLBACK=ansible.posix.json \
  ansible-playbook -i hosts pc.yml -e group=local -e action=config > report.json
just ansible-report report.json
```

`run.py` and `nrun.py` also support this capture: command diagnostics go to stderr,
leaving stdout for Ansible output (for example, substitute
`./nrun.py -p pc.yml -a config` for the command above). Keep the original command's
exit status as well. `ansible_task_view.py` accepts a filename or stdin; it exits
0 for success, 1 for failed/unreachable tasks or recap counts, and 2 for invalid
or incomplete reports. It reports task failures even if later ignored/rescued.
Reports may contain host details and module output; keep them out of Git.

`local.nu` exports `tmuxr` (open a window in the current directory) and
`tn [directory]` (focus a Neovim pane in that directory or open one). Without a
directory, `tn` asks zoxide interactively. The configured Nushell directory-change
hook loads these project helpers. The root `vimrc` is retained as a historical
reference; current deployments use `roles/vim/files/` and do not source it.

Utility regression checks: `python3 -m unittest discover -s tests -v`.
