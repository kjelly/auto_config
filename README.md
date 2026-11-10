# auto_config

The goal of the project is that make me life easy. All of configurations
is managed by Ansible. We don't need to modify configurations manually.

## How to use

```
$ git clone https://github.com/kjelly/auto_config
$ cd auto_config
$ ./install-deb-dependency.sh # for ubuntu 16.04. It's needed only once.
$ cp playbook-full.yml pc.yml
$ # modify pc.yml
$ sudo ls # It's needed for installing softwares.
$ ./run.py -p pc.yml -a deploy # install softwares and generate configurations for them
$ ./run.py -p pc.yml -a config # generate configurations only
```

## init nvim
```
curl https://raw.githubusercontent.com/kjelly/auto_config/master/scripts/init_nvim.sh | bash &&
nu -c (http get https://raw.githubusercontent.com/kjelly/auto_config/master/scripts/init_nvimrc.nu)
```


## Developer and desktop tools

`developer-packages` owns build/Python dependencies and the shared CLI tools
Starship, zoxide, carapace, bat, fd, and Oh My Posh. Python development dependencies and
virtualenvwrapper use distribution packages rather than system-wide pip installs.
Fish and Nushell roles own their shell initialization. Nushell defaults to
Starship; select `nushell_prompt: oh-my-posh` explicitly to use Oh My Posh.
Missing Starship does not implicitly activate Oh My Posh.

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
