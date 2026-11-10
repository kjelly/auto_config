# Project helpers loaded by the configured Nushell directory-change hook.
export def --wrapped tmuxr [...args: string] {
    ^tmux new-window -b -c $env.PWD ...$args
}

# Focus an existing Neovim pane in the selected directory, or open a new window.
export def tn [directory: string = ""] {
    if ($env.TMUX? | default "" | is-empty) {
        error make {msg: "tn must run inside tmux"}
    }
    let selected = (if $directory == "" { ^zoxide query --interactive } else { $directory })
    if ($selected | str trim | is-empty) { return }
    let target = ($selected | str trim --right | path expand)
    let panes = (^tmux list-panes -a -F $"#{pane_current_path}(char tab)#{pane_current_command}(char tab)#{pane_id}" | lines
        | split column (char tab) path command pane)
    let matches = ($panes | where path == $target and command == nvim)
    if ($matches | is-empty) {
        ^tmux new-window -b -c $target nvim
    } else {
        let pane = ($matches | first | get pane)
        ^tmux select-window -t $pane
        ^tmux select-pane -t $pane
    }
}
