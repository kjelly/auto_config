#!/usr/bin/env nu

def main [ ] {
  mkdir ~/.config/nushell
  let script_dir = ($nu.default-config-dir | path join 'scripts')
  mkdir $script_dir
  for name in [gamepad.nu gamepad-ai.nu gamepad-tools.nu gamepad-edit.nu gamepad-workflows.nu gamepad-tasks.nu gamepad-task-worker.nu history-query.nu shell-integration.nu secure-edit.nu login-env.nu] {
    http get --raw $"https://raw.githubusercontent.com/kjelly/auto_config/master/roles/nushell/files/scripts/($name)"
    | save --force ($script_dir | path join $name)
  }
  http get --raw 'https://raw.githubusercontent.com/kjelly/auto_config/master/roles/nushell/files/gamepad-templates-default.nuon'
  | save --force ($nu.default-config-dir | path join 'gamepad-templates-default.nuon')
  let favorites = ($nu.default-config-dir | path join 'gamepad-favorites.nuon')
  if not ($favorites | path exists) {
    http get --raw 'https://raw.githubusercontent.com/kjelly/auto_config/master/roles/nushell/files/gamepad-favorites.nuon'
    | save $favorites
  }
  let login = ($nu.default-config-dir | path join 'login.nu')
  let login_source = "source ($nu.default-config-dir | path join 'scripts' 'login-env.nu')"
  let existing_login = (if ($login | path exists) { open --raw $login } else { '' })
  if not ($existing_login | str contains $login_source) {
    $"\n# BEGIN AUTO_CONFIG LOGIN ENV\n($login_source)\n# END AUTO_CONFIG LOGIN ENV\n" | save --append $login
  }
  config nu --default | save -f $nu.config-path
  config env --default|save -f $nu.env-path

  [
    "https://raw.githubusercontent.com/kjelly/auto_config/master/roles/nushell/files/config.nu",
    "https://raw.githubusercontent.com/kjelly/auto_config/master/roles/nushell/files/clipboard.nu",
    "https://raw.githubusercontent.com/kjelly/auto_config/master/roles/nushell/files/pueue.nu",
    "https://raw.githubusercontent.com/ddanier/nur/main/scripts/nur-completions.nu",
  ] | par-each -t 1 {|it|
    "\n" + (http get $it)
  } | str join "\n" | save -a $nu.config-path

  [
    "https://raw.githubusercontent.com/kjelly/auto_config/master/roles/nushell/files/env.nu",
  ] | par-each -t 1 {|it|
    "\n" + (http get $it)
  } | str join "\n" | save -a $nu.env-path

  touch ~/.config/custom.nu

  mkdir ~/.config/nushell/scripts
  if (which pueue | is-not-empty ) {
    let path = ($nu.default-config-dir | path join 'scripts' pueue.nu)
    pueue completions nushell| save -f $path
    "\nuse ($nu.default-config-dir | path join 'scripts' 'pueue.nu') *\n" | save -f -a $nu.config-path
  }

  if ("~/.asdf/asdf.nu" | path exists) {
    "\n$env.ASDF_DIR = ($env.HOME | path join '.asdf')\nsource " + ($env.HOME | path join '.asdf/asdf.nu') | save --append $nu.config-path
  }

  mkdir ~/.config/nushell/autoload
  if (which mise | is-not-empty) {
    ^mise activate nu
    | str replace 'from csv --noheaders --no-infer' 'from csv --noheaders'
    | save -f ~/.config/nushell/autoload/mise.nu
  }

  def download-github-module [ name_list: list, repo: string, --prefix:string=""] {
    let url = $"https://github.com/($repo)/archive/refs/heads/main.zip"
    let path = ($nu.default-config-dir | path join 'scripts')
    mkdir $path
    let project = ($repo|split row '/'|last)
    wget $url -O /tmp/a.zip
    cd /tmp/
    unzip -o /tmp/a.zip
    $name_list | each {|name|
      let p = ( [$prefix, $name] | path join)
      print $p
      cp -r $"/tmp/($project)-main/($p)" $path
    }
  }

  download-github-module [git docker nvim argx lg] "nushell/nu_scripts" --prefix "modules"
  # Nushell 0.118 counts ranges upward, even when the end is smaller.
  let docker = ($script_dir | path join docker mod.nu)
  let module = (open --raw $docker | str replace 'for i in 2..0 {' 'for i in [2 1 0] {')
  $module | save -f $docker
  download-github-module ["kubernetes"] "fj0r/kubernetes.nu"
  download-github-module ["argx"] "fj0r/argx.nu"


  "
  use ($nu.default-config-dir | path join 'scripts' 'kubernetes') *
  use ($nu.default-config-dir | path join 'scripts' 'kubernetes' 'shortcut.nu') *
  use ($nu.default-config-dir | path join 'scripts' 'docker') *
  " | save -f $"($nu.default-config-dir)/autoload/my-modules.nu"

}
