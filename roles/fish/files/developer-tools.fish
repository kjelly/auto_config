if test -d "$HOME/.local/bin"; and not contains -- "$HOME/.local/bin" $PATH
    set -gx PATH "$HOME/.local/bin" $PATH
end

if type -q zoxide
    zoxide init fish | source
end
if status is-interactive; and type -q carapace
    carapace _carapace fish | source
end
