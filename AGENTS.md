# auto_config

Ansible roles manage development tools, shell configuration and desktop settings.
See [README.md](README.md) for tool ownership and optional package variables.

## Entry points

- Run from the repository root so `ansible.cfg`, `roles/`, and `library/` resolve.
- Selected roles: `./nrun.py -r vim fish -a deploy --host ubuntu26`.
- Selected playbook: `./nrun.py -p playbook/playbook-mini.yml -a config`.
  `--role` and `--playbook` are mutually exclusive; `run.py -p ...` remains a
  compatibility entry point with verbose output enabled by default.
- Use `--` to forward Ansible arguments verbatim. `--list-roles` lists local
  roles; `--print-command` previews without execution. Wrapper diagnostics use
  stderr, leaving stdout for Ansible output.
- `--user` selects the Ansible connection user; `--sudo-user USER` selects the
  controller's sudo user. Legacy `--sudo` retains its original behavior.
- Settings precedence is defaults < stdin JSON < explicit wrapper options;
  Ansible `-e` arguments are appended last. See README for supported JSON keys.
- `--host` selects an SSH alias through the remote inventory; omit it for local.
  Remote/system changes require authorization for the target and action.
- Actions dispatch through `roles/<role>/tasks/main.yml` to `install`, `config`,
  or `deploy`; some roles also support `simple`. Inspect the role before using it.
- Both Python wrappers propagate Ansible's exit status. Inspect PLAY RECAP as
  well. `just ansible-report report.json` checks JSON callback output.

## Ownership

- `developer-packages` owns shared executables, asdf, mise and optional sbt,
  micro and vifm. Shell roles own activation and prompt configuration.
- Fish and Nushell default to Starship. Node/Go are not installed and mise global
  versions are not configured. Preserve user GOPATH, GOBIN and cache locations.
- Flutter is independently controlled by `developer_packages_install_flutter`.
- `desktop-packages` owns Caps mapping and xbindkeys; i3 owns their startup.
- Versions, URLs and checksums belong in `group_vars/all`; optional defaults belong
  in the owning role's `defaults/main.yml`.
- Preserve user configuration outside managed blocks. Config-only actions must
  not install packages. Templates can lack `.j2`; Fish templates end in `.fish`.
- `vimrc` is a historical reference, not deployed configuration. Active Neovim
  settings live in `roles/vim/files/`. Root `local.nu` exports project tmux helpers
  through the configured Nushell directory-change hook.
- Keep private settings and credentials out of tracked files.

## Interaction design: small screens and gamepad input

- Treat phones and handheld gaming devices as first-class targets when adding or
  changing UI, TUI, menus, keybindings, navigation, or interaction workflows.
- Design for narrow and short viewports in both portrait and landscape. Use
  adaptive layouts, scrolling and compact menus; avoid fixed-size dialogs,
  clipped controls, unnecessary split panes and excessive horizontal scrolling.
  Keep the focused item, essential status and confirmation controls visible.
- Assume the gamepad emulates a mouse and only these keyboard keys: arrow keys
  (Up, Down, Left, Right), Tab, Space, Backspace, Esc and Enter. Do not assume
  modifier keys, letter keys, function keys or native gamepad APIs are available.
- All core non-text-entry workflows must be achievable with these keys alone,
  with mouse interaction as an additional supported path. Provide an accessible
  menu or equivalent fallback for commands that otherwise require shortcuts.
  Free-form text entry may use a physical or on-screen keyboard when necessary.
- Keep navigation semantics consistent: arrows move selection or scroll, Tab
  moves focus, Enter activates or confirms, Space selects/toggles or opens a
  context-appropriate menu, Esc cancels/closes, and Backspace navigates back
  outside text entry. Preserve normal editing semantics in text-entry contexts.
- Avoid focus traps and dead ends. Users must be able to return to the parent
  view, switch to another item and reopen global menus from nested views without
  typing commands. Preserve existing keybindings where possible; inspect conflicts
  and provide an alternative accessible path rather than silently overriding them.
- Minimize repeated navigation, deep menu nesting and precision mouse operations.
  Keep focus indicators clear, mouse targets usable, and destructive actions
  explicitly confirmable and cancellable with the supported keys.
- For interaction changes, validate representative small portrait and landscape
  viewports, gamepad-equivalent keyboard-only navigation, mouse interaction, and
  existing desktop workflows. Exercise opening, switching, confirming, cancelling
  and returning from nested views; check focus visibility, clipping and keybinding
  regressions. Report tested viewport sizes, input paths and any untested cases.

## Focused validation

- Utility checks: `python3 -m unittest discover -s tests -v` (requires Nu).
- Shell integration: `python3 -m unittest discover -s roles/nushell/files/tests -p '*_test.py'`.
- Playbook syntax: `ansible-playbook -i hosts playbook/playbook-mini.yml --syntax-check -e group=local -e action=config`.
- For changed deployment tasks, use the authorized VM and selected roles; inspect
  generated configuration and repeat deployment to check idempotence. Syntax
  checks alone do not establish installation success.
- Keep disposable fixtures and logs in one private task directory under `/tmp`,
  set TMPDIR for subprocesses, and clean owned artifacts on success and failure.
