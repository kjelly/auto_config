source scripts/shell-integration.nu
source scripts/secure-edit.nu

mut $new_config = $env.config
$new_config.show_banner = false
$new_config.cursor_shape.emacs = "block"
$new_config.edit_mode = "emacs"

$env.EDITOR = "nvim"
$env.SHELL = "nu"

alias cd1 = cd ..
alias cd2 = cd ../../
alias cd3 = cd ../../../
alias cd4 = cd ../../../../
alias cd5 = cd ../../../../../
alias z1 = cd ..
alias z2 = cd ../../
alias z3 = cd ../../../
alias z4 = cd ../../../../
alias z5 = cd ../../../../../

use std-rfc *;
use std *;

$new_config = ($new_config | merge {
  history: {
    file_format: "sqlite"
    # Isolation scopes Up/Down navigation. SQLite always synchronizes history.
    isolation: true
    sync_on_enter: false
  }
})

$new_config.hooks.env_change.cloud = [
      { |before, after|
        if ( $env.cloud == 1 ) {
            $env.PROMPT_COMMAND = { || create_left_prompt }
        }
      }
]

def update-z [ path ] {
  ls -f $path | where type == dir | par-each { |it|
    let name = (readlink -f $it.name)
    if (zoxide query $name | str contains $name ) {
      echo $"($name) exists"
    } else {
      zoxide add $name
      echo $"Adding ($name)"
    }
  }
}

def --env update-eink-env [width?: int, --auto] {
  if (which tmux | is-not-empty) and ($env.TMUX? != null) {
    if $auto { ^tmux set-environment -g EINK_WIDTH ((term size).columns | into string) | complete | ignore } else if $width != null {
      ^tmux set-environment -g EINK_WIDTH ($width | into string) | complete | ignore
    }
  }
  if $auto { $env.EINK_WIDTH = (term size).columns } else if $width != null { $env.EINK_WIDTH = $width }
  refresh-eink-env
  update-nushell-theme
}

def vim [...file: string] {
  update-eink-env
  let af = ($file | each {|f| $f | path expand })

  mut editor = "vim"
  if ((which nvim |length ) > 0) {
    $editor = "nvim"
  }
  if ( $editor == "nvim" ) {
    if ( $env.IN_VIM? == null ) {
      let file_list = ["pyproject.toml", ""]
      let command_dict = {
        "pyproject.toml": ["poetry", "run"]
        "": []
      }
      for i in ($command_dict | items {|a, b| $a}) {
        try {
          if ($i != "") and ($i | path exists | not $in) {
            continue
          }
          let cmds = (($command_dict | get $i)|append [firejail  --noprofile --caps.drop=all --nonewprivs --seccomp --noroot --disable-mnt $"--read-only=($env.HOME)" $"--read-write=($env.HOME)/.local/state/nvim" $"--read-write=./*" $"--read-write=($env.HOME)/.config/nvim" $"--read-write=($env.HOME)/.vim_cache" ...($af|each {|it| $"--read-write=($it)"}) --appimage /usr/local/bin/nvim ...$af])
          let cmds = (($command_dict | get $i)|append [nvim  ...$af])
          run-external ($cmds | first) ...($cmds | skip 1)
          # firejail  --noprofile --caps.drop=all --nonewprivs --seccomp --noroot --disable-mnt --appimage /usr/local/bin/nvim ...$cmd ...$af
          break
        } catch {
        }
      }
    } else {
      let action = "edit"
      let cmd = $"<cmd>($action) ($af|str join ' ')<cr>"
      nvim --headless --noplugin --server $env.NVIM --remote-send $cmd
    }
  } else {
    /usr/bin/vim ...$af
  }
}

def "z-complete" [ context: string ] {
  let pattern = ($context | split row ' '| drop nth 0)
  mut lst = (zoxide query -l ...$pattern |lines|first 15 )
  $lst = ($lst | append (zoxide query -l ($context | split words | last) |lines|first 15  ))
  let len = ($pattern | length)
  if ( $len == 0) {
    $lst = ($lst | append (ls -f $env.PWD|where type == directory|get name ))
  }
  if ( $len == 1) {
    try {
      $lst = ($lst | append (ls -f $"($pattern|get 0)*" |where type == dir |get name ))
    } catch {
    }
  }
  $lst | uniq
}

def --env z [...rest:string] {
  let lst = (zoxide query -l -- ...$rest|lines)
  if ($lst | is-empty) {
    print "not found"
    return
  }
  if ($lst | length) == 1 {
    cd ($lst | get 0)
    return
  }
  cd $'($lst|input list --fuzzy | str trim -r -c "\n")'
}

def --env zl [ ] {
  cd (zoxide query -l|lines|where {|it| $it starts-with $"(pwd)/"}|each {|it| $it | str replace (pwd) '.'}|input list --fuzzy)
}

def --env gg [ ] {
  mut p = (pwd)
  while ($p != "/") {
    if ($p | path join ".git"|path exists) {
      break
    }
    $p = ($p | path join ".."|path expand)
  }
  if ($p != "/") {
    cd $p
  }
}

$env.PROMPT_COMMAND = {|| ([(my-prompt) $"($env.note?) " "\n" ->] | str join ' ') }
$env.PROMPT_COMMAND_RIGHT = ""
$env.TRANSIENT_PROMPT_COMMAND = {|| '❯ '}
$env.TRANSIENT_PROMPT_COMMAND_RIGHT = ''
$env.TRANSIENT_PROMPT_INDICATOR = ''
$new_config.hooks.pre_prompt = ($new_config.hooks.pre_prompt | append {|| refresh-eink-env; update-nushell-theme })

$new_config = ($new_config | upsert keybindings ( $new_config.keybindings | append [
  { name: completion_next_or_down modifier: alt keycode: char_n mode: [emacs vi_normal vi_insert]  event: { until: [
    { send: menunext }
    { send: Down }
  ]}}
  { name: completion_previous_or_up modifier: alt keycode: char_p mode: [emacs vi_normal vi_insert]  event: { until: [
    { send: menuprevious }
    { send: Up }
  ]}}
  {
        name: another_esc_command
        modifier: control
        keycode: char_s
        mode: [emacs, vi_normal, vi_insert]
        event: { until: [
            {
              send: menu
              name: ide_completion_menu
            }
            { send: esc }
        ]}
  }
  { name: completion_previous_or_left modifier: alt keycode: char_h mode: [emacs vi_normal vi_insert]  event: { until: [
    { send: menuprevious }
    { send: Left }
  ]}}
  { name: completion_next_or_right modifier: alt keycode: char_l mode: [emacs vi_normal vi_insert]  event: {  until: [
    { send: menunext }
    { send: Right }
  ] } }
  { name: completion_menu_down modifier: alt keycode: char_j mode: [emacs vi_normal vi_insert]  event: { until: [
    { send: menudown }
    { send: menu name: completion_menu }
  ]}}
  { name: completion_menu_up modifier: alt keycode: char_k mode: [emacs vi_normal vi_insert]  event: { until: [
    { send: menuup }
  ]}}
  { name: open_workspace modifier:alt keycode: char_q mode: [emacs vi_normal vi_insert]  event: [{edit: Clear}, {edit: InsertString, value: "workspace"}, {send: Enter}] }
  {
      name: "Run zoxide"
      modifier: Alt
      keycode: char_c
      mode: [emacs, vi_normal, vi_insert]
      event: {
        send: executehostcommand,
        cmd: "zl"
      }
  }

]))

$new_config.menus = ($env.config.menus? | default [ ] | append [
        {
            name: ide_completion_menu
            only_buffer_difference: false
            marker: "| "
            type: {
                layout: ide
                min_completion_width: 0,
                max_completion_width: 150,
                max_completion_height: 110,
                padding: 0,
                border: true,
                cursor_offset: 0,
                description_mode: "right"
                min_description_width: 0
                max_description_width: 150
                max_description_height: 110
                description_offset: 1
                correct_cursor_pos: true
            }
            style: {
                text: green
                selected_text: { attr: r }
                description_text: yellow
                match_text: { attr: u }
                selected_match_text: { attr: ur }
            }
        }
])


def h [ pattern ] {
  help commands | where name =~ $pattern or category =~ $pattern
}

# String hooks are parsed after their condition succeeds, allowing the overlay
# to be hidden only while it exists. Leaving a project restores its environment.
$new_config.hooks.env_change.PWD = [
  {
    condition: {|before, after| 'project_local' in (overlay list | where active | get name) }
    code: 'overlay hide --keep-env [PWD] project_local'
  }
  {
    condition: {|before, after| $after | path join local.nu | path exists }
    code: 'overlay use --reload local.nu as project_local'
  }
  {code: {|| shell-directory-env }}
]

# Report the working directory to the terminal (OSC 1337 CurrentDir) before every prompt,
# e.g. for Tabby's SFTP panel. Inside tmux it needs DCS passthrough (`allow-passthrough on`).
$new_config.hooks.pre_prompt = ($new_config.hooks.pre_prompt? | default [] | append [
        {||
            let seq = $"\e]1337;CurrentDir=($env.PWD)(char bel)"
            if "NVIM" in $env {
              print -n $seq
            } else if "TMUX" in $env {
              print -n $"\ePtmux;($seq | str replace --all "\e" "\e\e")\e\\"
            } else {
              print -n $seq
            }
        }
    ]
)

$new_config = ($new_config | upsert keybindings ( $new_config.keybindings | append [{
    name: "run the command in systemd"
    modifier: alt
    keycode: Enter
    mode: [emacs, vi_normal, vi_insert]
    event: {
        send: executehostcommand
        cmd: '
            let cmd = (commandline)
            if ( $cmd | is-empty ) {
            } else {
              commandline edit -r $"run ($cmd)"
            }
        '
    }
}] ))



$new_config = ($new_config | upsert keybindings ( $new_config.keybindings | append [{
    name: "run the command in pueue"
    modifier: shift_alt
    keycode: Enter
    mode: [emacs, vi_normal, vi_insert]
    event: {
        send: executehostcommand
        cmd: '
            let cmd = (commandline)
            if ( $cmd | is-empty ) {
            } else {
              commandline edit -r $"pueue follow \(pueue add -p -- ($cmd)\)"
            }
        '
    }
}] ))


$new_config = ($new_config | upsert keybindings ( $new_config.keybindings | append [{
    name: fuzzy_module
    modifier: alt
    keycode: char_m
    mode: [emacs, vi_normal, vi_insert]
    event: {
        send: executehostcommand
        cmd: '
            commandline edit --replace "use "
            commandline edit --insert (
                $env.NU_LIB_DIRS
                | each {|dir|
                    ls ($dir | path join "**" "*.nu")
                    | get name
                    | str replace $dir ""
                }
                | flatten
                | input list --fuzzy
                    $"Please choose a (ansi magenta)module(ansi reset) to (ansi cyan_underline)load(ansi reset):"
                )
        '
    }
}] ))

def m [ cmd ] {
  [$"https://raw.githubusercontent.com/tldr-pages/tldr/main/pages/linux/($cmd).md",
   $"https://raw.githubusercontent.com/tldr-pages/tldr/main/pages/common/($cmd).md"] | par-each -t 2 {|it| try { http get $it } }
}

let repo_list = [
  "nushell/nushell", "casey/just", "ajeetdsouza/zoxide", "Ryooooooga/croque",
  "denoland/deno", "Nukesor/pueue", "ellie/atuin", "ducaale/xh", "YesSeri/xny-cli", "denisidoro/navi",
  "orhun/halp", "starship/starship", "sharkdp/bat", "sharkdp/fd", "sharkdp/lscolors",
  "BurntSushi/ripgrep", "xo/usql", "ogham/dog", "derailed/k9s", "ahmetb/kubectx", "helm/helm",
  "rclone/rclone", "restic/restic", "kopia/kopia", "Genivia/ugrep", "junegunn/fzf", "open-policy-agent/conftest",
  "jqlang/jq", "tomnomnom/gron", "zyedidia/micro", "helix-editor/helix", "kovidgoyal/kitty", "tmux/tmux",
  "theryangeary/choose", "direnv/direnv", "loft-sh/devpod", "tsl0922/ttyd", "aristocratos/btop", "moncho/dry",
  "xxxserxxx/gotop", "orhun/kmon", "browsh-org/browsh", "mrusme/planor", "jesseduffield/lazydocker",
  "tsenart/vegeta", "nicolas-van/multirun", "rsteube/carapace-bin", "urbanogilson/lineselect",
  "ast-grep/ast-grep", "jirutka/tty-copy", "theimpostor/osc", "d-kuro/kubectl-fuzzy",
  "nektos/act", "FiloSottile/age", "marcosnils/bin", "twpayne/chezmoi", "bitrise-io/envman", "guyfedwards/nom", "joshmedeski/sesh"
  "itchyny/bed", "ddanier/nur", "https://github.com/dbrgn/tealdeer", "dundee/gdu", "tstack/lnav", "stern/stern",
  "pouriyajamshidi/tcping", "sharkdp/hyperfine", "pvolok/mprocs", "GoogleCloudPlatform/kubectl-ai", "mark3labs/kit",
  "charmbracelet/crush", "aaif-goose/goose"
]

def repo [ ] {
  $repo_list | append ($repo_list|each {|it| $it|split row '/'|last })
}

def real_repo [ repo ] {
  let repo = ($repo | str replace 'https://github.com/' '')
  if ($repo | str contains '/') {
    $repo
  } else {
    $repo_list | where {|it| ($it|split row '/'|last) == $repo } | get 0
  }
}

def github-link [context: string] {
  let rows = ($context | str trim|split row ' ')
  let repo = (if (($rows|length) == 3) { $rows|get 1 } else { $rows | last })
  let repo = (real_repo $repo)
  mut links = (http get $"https://api.github.com/repos/($repo)/releases/latest"|get assets |get browser_download_url)
  mut archs = [(^uname -m)]
  if (($archs|get 0) == "x86_64") {
    $archs = ($archs | append ["amd64" "x64"])
  }
  let $archs = $archs
  let filtered = ($links|where {|it| $it|str contains -i (^uname) })
  if (not ($filtered|is-empty)) {
    $links = $filtered
  }
  let filtered = ($links|where {|it| ($archs | each {|a| $it|str contains -i $a}|any {|it| $it}) })
  if (not ($filtered|is-empty)) {
    $links = $filtered
  }
  $links
}

def download-github [ repo: string@repo ] {
  let tmpdir = (mktemp -t -d download-github.XXXXX)
  cd $tmpdir
  let repo = (real_repo $repo)
  let link_list = (github-link $repo | where {|it| $it !~ '.*sha256'} )
  let link = ($link_list | get ($link_list | each {|it| $it |split row '/' | last} | input list --fuzzy --index)|str trim)

  let name = (http get $"https://api.github.com/repos/($repo)/releases/latest"|get assets |where {$in.browser_download_url == $link } |get name|get 0)
  wget $link -O $name
  rm -rf /tmp/aa
  mkdir /tmp/aa
  if ( $name | str ends-with '.gz' ) {
    tar zxvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.tgz' ) {
    tar zxvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.zip' ) {
    unzip $name -d /tmp/aa
  } else if ( $name | str ends-with '.tar.bz2') {
    tar xvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.tar') {
    tar xvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.xz') {
    tar xvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.deb') {
    sudo dpkg -i $name
    return
  } else {
    chmod +x $name
    let new = ($name|str replace -a - _|split column -c _ name|get 0.name)
    mv $name $"/tmp/aa/($new)"
  }
  ^find /tmp/aa/ -type f -executable|lines|each {|it| mv $it ~/bin/ }
}

def download-link [ link: string ] {
  rm /tmp/a
  mkdir /tmp/a
  mkdir /tmp/a/a
  cd /tmp/a
  wget $link
  let name = (ls | get 0.name)
  if ( $name | str ends-with 'tar.gz' ) {
    tar zxvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.zip' ) {
    unzip $name -d /tmp/aa
  } else if ( $name | str ends-with '.tar') {
    tar xvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.xz') {
    tar xvf $name -C /tmp/aa
  } else if ( $name | str ends-with '.gz' ) {
    mv $name aa/
    gzip -d $name
    chmod +x aa/*
  }
  ^find /tmp/aa/ -type f -executable|lines|each {|it| cp $it ~/bin/ }
}

def github-readme [ repo ] {
  let repo = ($repo | str replace 'https://github.com/' '')
  http get $"https://raw.githubusercontent.com/($repo)/master/README.md" | glow
}

def retry [ count:int, block:closure ] {
  mut _count = $count
  mut out = {}
  while $_count > 0 {
    $_count = $_count - 1
    let c = $_count
    try {
      return {
        "result": (do $block),
        "retries": ($count - $c - 1),
        "error": null
      }
    } catch {
      if $c == 0 {
        return {
          "result": null,
          "retries": ($count - $c),
          "error": $in.debug
        }
      }
    }
  }
}

# POSIX profile import runs once per login via login.nu, not in every child shell.

def contains [lst ele] {
  $lst | each {|it| $it == $ele}|reduce {|a, b| $a or $b}
}

def list-diff [a b] {
  $a | where {|it| not (contains $b $it) }
}

let carapace_completer = {|place| shell-complete $place }

$new_config = ($new_config | upsert completions  {
    case_sensitive: false
    quick: true
    partial: true
    external: {
        enable: true
        completer: $carapace_completer
    }
})


$env._out = []
$new_config.hooks.display_output = {
  let stdin  = $in

  update-nushell-theme
  #
  # try {
  #   if (($stdin|get out?) == "out") {
  #     $stdin |get stdout | if (term size).columns >= 100 { table -e } else { table }
  #   }
  # } catch {
  #
  # }
  # $env._out = ($env._out | prepend [$stdin] | uniq)
  # let l = ($env._out | length)
  # if ( $l > 10) {
  #   $env._out = ($env._out | first 10)
  # }
  $stdin | if (term size).columns >= 100 { table -e } else { table }
}

def out [ index?: int ] {
  let stdin = $in
  if ($index == null) {
    return {
      out: out
      stdout: $env._out
    }
  } else {
    try {
      return ($env._out | get ($index - 1))
    } catch {
      return {
        out: out
        stdout: null
      }
    }
  }
}

$env.reg = { }
def --env reg [ name?: string ] {
  let stdin = $in
  if ($name == null ) {
    return $env.reg
  } else {
    if ($stdin == null) {
      return ($env.reg | get $name)
    } else {
      $env.reg = ($env.reg | upsert $name $stdin)
      return $stdin
    }
  }
}

export def r-nu [ host: string, command:string ] {
  let code = $in
  $code | ssh -t $host tee /tmp/tmp.nu
  ssh $host nu --config /tmp/tmp.nu -c $command
}

# $new_config.hooks.pre_execution = ($new_config.hooks.pre_execution | append [
#         {
#             code: '
#               print $"(ansi title)(pwd)> (history | last | get command)(ansi st)"
#             '
#         }
# ])
# $new_config.hooks.pre_prompt = ($new_config.hooks.pre_prompt | append [
#         {
#             code: '
#               print $"(ansi title)(pwd)> nu (ansi st)"
#             '
#         }
# ])

export def --wrapped tr [ ...command] {
  let path = (pwd)
  tmux new-window -b -c $path direnv exec $path bash -c $'"($command)"'
}

def "nu-complete just" [] {
    (^just --dump --unstable --dump-format json | from json).recipes | transpose recipe data | flatten | where {|row| $row.private == false } | select recipe doc parameters | rename value description
}

# Just: A Command Runner
export extern "just" [
    ...recipe: string@"nu-complete just", # Recipe(s) to run, may be with argument(s)
]


def notica [ text:string ] {
  curl --data $"d:($text)" $"https://notica.us/($env.notica_key?)" ;
}

$env.max_jobs = 9

$new_config.keybindings = ($new_config.keybindings | where {|it| $it.name !~ "completion_menu"})
$new_config.keybindings = ($new_config.keybindings | append {
  name: completion_menu
  modifier: none
  keycode: tab
  mode: [emacs vi_normal vi_insert]
  event: {
      until: [
          { send: menu name: ide_completion_menu }
          { send: menunext }
          { edit: complete }
      ]
  }
})

if (($env.IN_VIM? == "1") and (which nvr | is-not-empty)) {
  $env.EDITOR = [nvr --remote-wait-silent -cc vsplit]
}

def "nu-complete t" [ ] {
  tmux list-sessions -F '#S'|lines
}
export extern t [ sessions:string@"nu-complete t" ]

def --wrapped bg [ ...command  ] {
  tmux new-window -c . -t popup: -d ...$command
}

def kaniko-build [ dockerfile: string, context: string, image: string, ...args:string  ] {
  let build_args = ($args | each {|it| ["--build-arg",  $it]}|flatten)
  let dct = {
    "apiVersion": "v1",
    "spec": {
      "containers": [
        {
          "name": "kaniko",
          "image": "gcr.io/kaniko-project/executor:latest",
          "stdin": true,
          "stdinOnce": true,
          "args": [
            "--dockerfile=Dockerfile",
            "--context=tar://stdin",
            "--cache-dir=/workspace/cache",
            $"--destination=($image)",
            ...$build_args
          ],
          "volumeMounts": [
            {
              "name": "docker-config",
              "mountPath": "/kaniko/.docker/"
            }
          ]
        }
      ],
      "volumes": [
        {
          "name": "docker-config",
          "configMap": {
            "name": "docker-config"
          }
        }
      ]
    }
  }
  tar zcvf - $context | kubectl run kaniko --rm --stdin=true --image=gcr.io/kaniko-project/executor:latest --restart=Never $"--overrides=($dct|to json --raw|str trim)"
}

def r [ task:string ] {
  let code = "import os\nos.system('nur " + $task + "')"
  python3 -c $code

}

def vimcopy [ ] { $in | tee { nvim - } }
$env.config = $new_config


def init-daytona-workspaces [ ] {
  docker ps --where ancestor=daytonaio/workspace-project:latest --format "{{.ID}}"|lines| each {|target|
    docker exec $target bash -c "sudo apt update;sudo apt install -y fuse3;touch ~/.config/custom.nu"
    docker cp ~/.config/nvim/ $"($target):/home/daytona/.config/"
    docker cp ~/.config/nushell/ $"($target):/home/daytona/.config/"
    docker cp ~/bin/nvim $"($target):/bin"
    docker cp ~/bin/nu $"($target):/bin"
  }
}


def --env gm [ ] {
  git checkout (git remote show origin|lines|where {|it| $it =~ 'HEAD'}|get 0|split row ':'|get 1|str trim)
  git pull
}

def "complete act path" [ ] {
  gg
  ls $".github/workflows/"|get name
}

def --wrapped "act-wrapper" [ path?:string@"complete act path", ...args] {
  gg
  let all_file = (ls $".github/workflows/"|get name)
  let _path = ( if ($path == null) { (ls .github/workflows/|get name|input list --fuzzy) } else { ($all_file | where {|it| $it =~ $path}|get 0)})
  let args = ($args ++ ($env.act_args? | default []))
  print $args
  mut act_args = []
  act --container-options "--privileged -v /home/linuxbrew/:/home/linuxbrew/ -v /tmp/docker-cache/:/tmp/docker-cache/" -s $"SSH_KEY=(cat ~/.ssh/id_rsa|base64 -w 0)" ...$act_args --detect-event -W $_path --insecure-secrets ...$args
}

def allow-direnv [ ] {
  direnv allow .
  exec nu
}

def wait-for-ready [ code ] {
  loop {
    let result = (do $code | complete)
    if ($result.exit_code == 0) {
      return
    }
    sleep 1sec
  }
}

def wait-or-timeout [ code, --timeout=300 ] {
  mut t = $timeout
  while $t > 0 {
    $t = $t - 1
    let result = (do $code | complete)
    if ($result.exit_code == 0) {
      return
    }
    sleep 1sec
  }
}

# Compatibility names share the controller picker, multiline data and undo.
# Ctrl-R opens local history; Alt-C remains assigned to directory navigation.
def --env FzfHistory [] { menu run history_all }
def --env FzfHistoryPwd [] { menu run history_here }

def --env source-envrc [ path ] {
  open ($path | path expand)| lines | where {|it| $it starts-with "export" }|each {|it| $it |str replace 'export ' '' | split row "=" -n 2 }|reduce -f {} {|it, acc| $acc | upsert $it.0 $it.1 }| load-env
}


def "kube-node" [ ] {
  kubectl get node -o name | str replace -a "node/" ""|lines
}

def kube-node-usage [ node:string@"kube-node" ] {
  def cpu_to_int [ v ] {
    let v = ($v | into string)
    if "m" in $v {
      return ($v | str replace "m" "" -a|into int)
    }
    return (($v | into int) * 1000)

  }
  def memory_to_int [ v ] {
    let v = (echo $v | into filesize |into int)
    return $v
  }

  let pod_list = (kubectl get pods --all-namespaces --field-selector $"spec.nodeName=($node)" -o json|from yaml|get items)
  let resources = ($pod_list |each {|it|
    let cpu_limit = $it.spec.containers| each {|c| $c| get -o resources.limits.cpu |default 0} | reduce --fold 0 {|i, acc| $acc + (cpu_to_int $i)}
    let cpu_request = $it.spec.containers| each {|c| $c| get -o resources.requests.cpu |default 0} | reduce --fold 0 {|i, acc| $acc + (cpu_to_int  $i)}
    let memory_limit = $it.spec.containers| each {|c| $c| get -o resources.limits.memory |default 0} | reduce --fold 0 {|i, acc| $acc + (memory_to_int $i)}
    let memory_request = $it.spec.containers| each {|c| $c| get -o resources.requests.memory |default 0} | reduce --fold 0 {|i, acc| $acc + (memory_to_int  $i)}

    [$cpu_request, $cpu_limit, $memory_request, $memory_limit]
  }) | reduce --fold {node: $node,cpu_request: 0, cpu_limit: 0, memory_request: 0, memory_limit: 0} {|it, acc|
    $acc | upsert cpu_request ($acc.cpu_request + $it.0) | upsert cpu_limit ($acc.cpu_limit + $it.1) | upsert memory_request ($acc.memory_request + $it.2) | upsert memory_limit ($acc.memory_limit + $it.3)
  }
  let node_info = (kubectl get node $node -o json|from json)
  let top = (kubectl top node|from ssv|where NAME == $node|get -o 0|default {"CPU%": -1, "MEMORY%": -1})

  let resources = ($resources | upsert cpu_total (cpu_to_int $node_info.status.allocatable.cpu))
  let resources = ($resources | upsert memory_total (memory_to_int $node_info.status.allocatable.memory))
  let resources = ($resources | upsert cpu_usage ($resources.cpu_request * 100 / $resources.cpu_total))
  let resources = ($resources | upsert CPU% ($top|get "CPU%"))
  let resources = ($resources | upsert memory_usage ($resources.memory_request * 100 / $resources.memory_total))
  let resources = ($resources | upsert MEMORY% ($top|get "MEMORY%"))
  let resources = ($resources | reject cpu_limit memory_limit cpu_request )
  $resources
}

def --wrapped run-k8s-in-docker [ name:string=k0s, ...args ] {
  docker run -d --name $name --hostname $name --privileged --device /dev/kmsg --tmpfs /run -v /var/log/pods -v $"k0s-($name):/var/lib/k0s" ...$args -p 6443:6443 --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw docker.io/k0sproject/k0s:latest k0s server --single
  docker exec -i $name k0s kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.31/deploy/local-path-storage.yaml
}

def pod-last-reason [ pod ] {kubectl get pod $pod -o json |from json|get status.containerStatuses |each {|it| $it.lastState}}

def ssh-host [ ] {
  carapace ssh nushell ""|from json|get value|where {|it| "|" not-in $it}
}

def "scp-wrapper" [ --host:string@"ssh-host", ...args ] {
  ssh $"ubuntu@($host)" mkdir -p jelly
  $args | each {|it|
    if ($it | path exists ) {
      scp $it $"ubuntu@($host):jelly/"
    } else {
      let p = (which $it|get 0.path)
      scp $p $"ubuntu@($host):jelly/"
    }
  }
}

def --wrapped tmux-run [ ...args ] {
  tmux new-window -a -c . ...$args
}

$env._s = [ ]
def --env "s log" [ text ] {
  $env._s = $env._s | append $text
}

def --env "s clear" [ ] {
  $env._s = [ ]
}

def --env "s show" [ ] {
  $env._s |str join '\n'
}

def --env "s delete" [ ] {
  $env._s | drop ($env._s |input list -m -f -i)
}

def --wrapped ask-vlm [ prompt, --model="gemma3:27b", ...args ] {
  let ip = "localhost"
  http post -t application/json $"http://($ip):11434/api/generate" {"model": $model, "prompt": $prompt, "stream": false, "images": ($args | each {|it| base64 $it})} | get response
}

# Generate a hardened Ed25519 SSH key; refuses to overwrite and always prompts for a passphrase.
# Extra arguments are appended to ssh-keygen and override defaults, e.g. -t ed25519-sk -O resident.
def --wrapped sshkey-new [
  key?: string                 # Private key path (default: ~/.ssh/id_ed25519)
  --comment (-C): string       # Key comment embedded in the public key
  --rounds (-a): int = 200     # bcrypt KDF rounds protecting the passphrase
  ...args: string              # Extra ssh-keygen arguments (-N and -f are rejected)
] {
  # --wrapped binds a leading unknown flag to `key`; move it back into args.
  let args = if ($key | default '' | str starts-with '-') { [$key ...$args] } else { $args }
  let key = if ($key | default '' | str starts-with '-') { null } else { $key }
  let blocked = ($args | where {|a| $a =~ '^-(N|f)' })
  if ($blocked | is-not-empty) {
    error make { msg: $"refusing ($blocked | str join ' '): pass the path as the first argument and enter the passphrase interactively" }
  }
  let key = ($key | default ($env.HOME | path join .ssh id_ed25519) | path expand)
  let comment = ($comment | default $"(whoami)@(sys host | get hostname)-(date now | format date '%Y%m%d')")
  if ($key | path exists) or ($"($key).pub" | path exists) {
    error make { msg: $"($key) already exists; choose another path to avoid overwriting" }
  }
  let dir = ($key | path dirname)
  if not ($dir | path exists) {
    mkdir $dir
    chmod 700 $dir
  }
  ^ssh-keygen -t ed25519 -a $rounds -C $comment -f $key ...$args
  chmod 600 $key
}

# Esc opens the menu menu; selections are staged for review before execution.
source scripts/gamepad.nu

# Build a fresh origin snapshot without switching branches or touching local edits.
def go-update [
  repo: path = "."  # Any directory in the repository
  --branch: string  # Default to origin's main or master
  --list            # Show available commands without installing
  --all             # Build all commands before installing any
  --select          # Choose multiple commands interactively
  --target: string  # One local Go command, e.g. ./cmd/hufu
  --name: string    # Override the installed filename
  --dry-run         # Inspect the fetched snapshot without building or installing
  --replace-link    # Replace a symlink in ~/bin, leaving its referent untouched
] {
  if ([$list $all $select ($target != null)] | where $it == true | length) > 1 {
    error make {msg: "Choose only one of --list, --all, --select or --target"}
  }
  if $name != null and ($list or $all or $select) { error make {msg: "--name requires single-command mode"} }
  let root = (^git -C ($repo | path expand) rev-parse --show-toplevel | str trim)
  let choices = if $branch == null { [main master] } else { [$branch] }
  let refs = ($choices | each {|b| $"refs/heads/($b)" })
  let remote = (^git -C $root ls-remote --symref origin HEAD ...$refs | lines | split column (char tab) value ref)
  let preferred = ($remote | where value starts-with 'ref: ' | get -o value.0 | default '' | str replace 'ref: ' '')
  let available = ($remote | where ref in $refs)
  let selected = ($available | where ref == $preferred | get -o 0 | default ($available | get -o 0))
  if $selected == null { error make {msg: $"No matching origin branch: ($choices | str join ', ')"} }
  let sha = $selected.value
  ^git -C $root fetch --quiet --no-tags --no-write-fetch-head origin $sha
  let tmp = (mktemp -dt go-update.XXXXXX)
  let tree = ($tmp | path join src)
  let result = try {
    ^git -C $root worktree add --quiet --detach $tree $sha
    do {
      cd $tree
      $env.GOWORK = "off"
      $env.GOMAXPROCS = "2"
      $env.GOOS = (^go env GOHOSTOS | str trim)
      $env.GOARCH = (^go env GOHOSTARCH | str trim)
      let module = (^go list -m -f '{{.Path}}' | str trim
        | str replace -r '/v([2-9]|[1-9][0-9]+)$' ''
        | path basename)
      let candidates = if $target != null {
        if $target !~ '^([.]|[.]/[a-zA-Z0-9_./+-]+)$' or '..' in $target { error make {msg: "Use . or ./path for --target"} }
        [$target]
      } else {
        glob cmd/* --no-file --no-symlink | each {|p| $"./cmd/($p | path basename)" } | prepend '.'
      }
      let mains = (^go list -find -e -f '{{if eq .Name "main"}}{{.Dir}}{{end}}' ...$candidates | lines | where $it != '')
      if ($mains | is-empty) { error make {msg: "No Go main package found. Check --target."} }
      let packages = ($mains | each {|dir|
        if $dir == $tree { '.' } else { $"./($dir | path relative-to $tree)" }
      })
      let primary = $"./cmd/($module)"
      let preferred_pkg = if $primary in $packages { $primary } else if '.' in $packages { '.' } else if ($packages | length) == 1 { $packages.0 }
      let chosen = if $list or $all {
        $packages
      } else if $select {
        $packages | input list --multi 'Select Go commands to install' | default []
      } else if $preferred_pkg != null {
        [$preferred_pkg]
      } else {
        error make {msg: $"Choose --target, --select or --all. Found: ($packages | str join ', ')"}
      }
      let bin = ($env.HOME | path join bin)
      let plan = ($chosen | each {|pkg|
        let binary = if $name != null { $name } else if $pkg == '.' { $module } else { $pkg | path basename }
        if $binary !~ '^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*$' { error make {msg: "Invalid binary name, specify --name"} }
        let dest = ($bin | path join $binary)
        {target: $pkg, binary: $binary, path: $dest, symlink: (($dest | path type) == 'symlink')}
      })
      if $list {
        $plan | insert primary {|row| $row.target == $preferred_pkg }
      } else if ($plan | is-empty) {
        []
      } else {
        if ($plan.binary | uniq | length) != ($plan | length) {
          error make {msg: "Duplicate output names. Install separately with --target and --name."}
        }
        if not $dry_run {
          for row in $plan {
            if $row.symlink and not $replace_link { error make {msg: $"($row.path) is a symlink. Use --replace-link to replace it."} }
            if ($row.path | path type) == 'dir' { error make {msg: $"($row.path) is a directory"} }
          }
          mkdir $bin
          let stage = (mktemp -d -p $bin .go-update.XXXXXX)
          try {
            for row in $plan {
              ^go build -p 2 -o ($stage | path join $row.binary) $row.target
            }
            for row in $plan {
              ^mv -fT -- ($stage | path join $row.binary) $row.path
            }
          } catch {|err|
            rm -rf $stage
            error make $err.raw
          }
          rm -r $stage
        }
        let results = ($plan | each {|row|
          {branch: ($selected.ref | str replace 'refs/heads/' ''), commit: $sha, target: $row.target, path: $row.path, symlink: $row.symlink, installed: (not $dry_run)}
        })
        if $all or $select { $results } else { $results.0 }
      }
    }
  } catch {|err|
    if ($tree | path exists) { ^git -C $root worktree remove --force $tree }
    rm -r $tmp
    error make $err.raw
  }
  ^git -C $root worktree remove --force $tree
  rm -r $tmp
  $result
}

# Load user overrides after the defaults to allow command redefinitions.
source ~/.config/custom.nu

# Apply after custom.nu so NU_THEME can select auto, light or dark at startup.
update-nushell-theme --force
