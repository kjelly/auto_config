# Path to Oh My Fish install.
alias cd1 "cd .."
alias cd2 "cd ../.."
alias cd3 "cd ../../.."
alias cd4 "cd ../../../.."
alias cd5 "cd ../../../../.."
alias c "vim +Calendar"
alias g "vim +Ag"
alias search "ag .|fzf"
alias enc "openssl enc -aes-256-cbc -a -salt -pass file:$HOME/.ssh/passwd.txt"
alias dec "openssl enc -d -aes-256-cbc -a -salt -pass file:$HOME/.ssh/passwd.txt"
alias nsenter-fzf="nsenter -t (ps aux|fzf|choose 1)"

set fish_color_search_match --background=blue
if not set -q GOPATH
  set -gx GOPATH "$HOME/gohome"
end
if not set -q GOBIN
  if set -q GOPATH[1]; and test -n "$GOPATH[1]"
    set -gx GOBIN "$GOPATH[1]/bin"
  else
    set -gx GOBIN "$HOME/go/bin"
  end
end
set -gx EDITOR nvim
set -gx CDPATH . ~ ~/nfs/
set -gx __fish_git_prompt_showdirtystate 1
set -gx VIM_CONFIG "$HOME/.config/nvim/init.vim"
set -gx XDG_RUNTIME_DIR /run/user/(id -u)
if test -z "$FISH_INIT_PATH"
  set -gx PATH {{ FISH_EXTRA_PATH }} $PATH
end
set -gx FISH_INIT_PATH 1

#set -g __fish_vi_mode 1
set -g fish_key_bindings fish_default_key_bindings

if not test -x "$HOME/.local/bin/asdf"; and test -z "$VIRTUAL_ENV"; and test -f "$HOME/.asdf/asdf.fish"
  source "$HOME/.asdf/asdf.fish"
end

{% if is_wsl.value %}export DISPLAY=127.0.0.1:0.0{% endif %}

if type -q direnv
    direnv hook fish | source
end

function vagrant
  docker run -it --rm \
    -e LIBVIRT_DEFAULT_URI \
    -v /var/run/libvirt/:/var/run/libvirt/ \
    -v ~/.vagrant.d:/.vagrant.d \
    -v (realpath "$PWD"):$PWD \
    -w (realpath "$PWD") \
    --network host \
    vagrantlibvirt/vagrant-libvirt:latest \
      vagrant $argv
end

function vim
  if test -n "$IN_VIM"
    nvr $argv
  else if type -q nvim
    nvim $argv
  else
    vim $argv
  end
end


if test -n "$IN_VIM"
  alias gl="git log --reverse -20"
else
  alias gl="git log"
end

if test -x "$HOME/.local/bin/mise"
  "$HOME/.local/bin/mise" hook-env --shell fish | source
end

if status is-interactive; and type -q starship
  starship init fish | source
end
